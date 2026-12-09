import Foundation
import Combine
import UserNotifications
import AppKit

enum ReminderPermission: Sendable, Equatable { case unknown, allowed, denied, unavailable }
private enum ReminderSchedulingError: Error { case expired }

protocol ReminderNotificationCenter: Sendable {
    func permission() async -> ReminderPermission
    func requestPermission() async throws -> Bool
    func pendingIDs() async -> Set<String>
    func deliveredIDs() async -> Set<String>
    func add(_ reminder: ResetCreditReminder) async throws
    func add(_ reminder: LowQuotaReminder) async throws
    func removePending(_ ids: [String]) async
    func removeDelivered(_ ids: [String]) async
}

extension ReminderNotificationCenter {
    func add(_ reminder: LowQuotaReminder) async throws { throw CocoaError(.featureUnsupported) }
}

struct SystemReminderCenter: ReminderNotificationCenter {
    // Command-line probes/tests have no app bundle. Do not instantiate UN there.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }
    func permission() async -> ReminderPermission {
        guard let center else { return .unavailable }
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: return .allowed
        case .notDetermined: return .unknown
        default: return .denied
        }
    }
    func requestPermission() async throws -> Bool {
        guard let center else { return false }
        return try await center.requestAuthorization(options: [.alert, .sound])
    }
    func pendingIDs() async -> Set<String> {
        guard let center else { return [] }
        return Set(await center.pendingNotificationRequests().map(\.identifier))
    }
    func deliveredIDs() async -> Set<String> {
        guard let center else { return [] }
        return Set(await center.deliveredNotifications().map { $0.request.identifier })
    }
    func add(_ reminder: ResetCreditReminder) async throws {
        guard let center else { throw CocoaError(.featureUnsupported) }
        guard reminder.expiresAt.timeIntervalSinceNow > 1 else { throw ReminderSchedulingError.expired }
        let content = UNMutableNotificationContent()
        content.title = L10n.t("重置卡即将过期", en: "Reset credit expiring soon")
        content.body = reminder.body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, reminder.fireAt.timeIntervalSinceNow), repeats: false)
        try await center.add(UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger))
    }
    func add(_ reminder: LowQuotaReminder) async throws {
        guard let center else { throw CocoaError(.featureUnsupported) }
        guard reminder.resetsAt > Date() else { throw ReminderSchedulingError.expired }
        let content = UNMutableNotificationContent()
        content.title = reminder.title ?? L10n.t("Codex 额度即将用完", en: "Codex quota running low")
        if let id = reminder.recommendedProfileID {
            content.categoryIdentifier = LowQuotaReminder.forecastCategory
            content.userInfo = ["recommendedProfileID": id]
        }
        content.body = reminder.body
        content.sound = .default
        try await center.add(UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: nil))
    }
    func removePending(_ ids: [String]) async { center?.removePendingNotificationRequests(withIdentifiers: ids) }
    func removeDelivered(_ ids: [String]) async { center?.removeDeliveredNotifications(withIdentifiers: ids) }
}

enum ResetCreditReminderScope: String, Codable, CaseIterable, Sendable {
    case activeOnly, allAccounts

    var title: String {
        switch self {
        case .activeOnly: return L10n.t("仅当前登录账号", en: "Active account only")
        case .allAccounts: return L10n.t("所有已监测账号", en: "All monitored accounts")
        }
    }
}

@MainActor
final class ResetCreditReminderController: ObservableObject {
    @Published private(set) var enabled: Bool
    @Published private(set) var scope: ResetCreditReminderScope
    @Published private(set) var permission: ReminderPermission = .unknown
    @Published private(set) var isUpdating = false
    @Published private(set) var scheduledCount = 0
    @Published private var messageCopy = (zh: "开启后，在重置卡到期前 24 小时提醒。", en: "Get a reminder 24 hours before a reset credit expires.")
    var message: String { L10n.t(messageCopy.zh, en: messageCopy.en) }
    var onConfigurationChange: (() -> Void)?
    var onNeedsRefresh: (() -> Void)?

    private struct Record: Codable { let fireAt: Date; let expiresAt: Date }
    private let defaults: UserDefaults
    private let center: any ReminderNotificationCenter
    private let clock: () -> Date
    private var records: [String: Record]
    private var entries: [(snapshot: QuotaSnapshot?, verified: Bool)] = []
    private var revision = 0
    private var worker: Task<Void, Never>?
    private static let enabledKey = "reset-credit-reminders.enabled.v1"
    private static let scopeKey = "reset-credit-reminders.scope.v1"
    private static let ledgerKey = "reset-credit-reminders.ledger.v1"

    init(defaults: UserDefaults, center: any ReminderNotificationCenter = SystemReminderCenter(), clock: @escaping () -> Date = Date.init) {
        self.defaults = defaults; self.center = center; self.clock = clock
        enabled = defaults.bool(forKey: Self.enabledKey)
        scope = defaults.string(forKey: Self.scopeKey).flatMap(ResetCreditReminderScope.init(rawValue:)) ?? .activeOnly
        records = defaults.data(forKey: Self.ledgerKey).flatMap { try? JSONDecoder().decode([String: Record].self, from: $0) } ?? [:]
    }

    func start() { enqueue() }
    func refreshPermission() { enqueue() }

    func setEnabled(_ value: Bool) async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        if value {
            var status = await center.permission()
            if status == .unknown {
                do { _ = try await center.requestPermission(); status = await center.permission() }
                catch { messageCopy = (zh: "无法请求系统通知权限，请稍后重试。", en: "Couldn’t request notification permission. Please try again later."); return }
            }
            permission = status
            guard status == .allowed else {
                messageCopy = status == .unavailable ? (zh: "请从已构建的应用中开启通知。", en: "Open the macOS app to enable notifications.") : (zh: "系统通知尚未允许，请在系统设置中允许 CodexUsageBar 通知。", en: "Allow CodexUsageBar notifications in System Settings.")
                return
            }
        }
        enabled = value; defaults.set(value, forKey: Self.enabledKey)
        // Opt-in requires a new service validation, not just a recently viewed
        // snapshot: the card may have been consumed on another device meanwhile.
        if value { entries = [] }
        enqueue(); onConfigurationChange?()
        if value { onNeedsRefresh?() }
    }

    func setScope(_ value: ResetCreditReminderScope) {
        guard scope != value else { return }
        scope = value
        defaults.set(value.rawValue, forKey: Self.scopeKey)
        enqueue(); onConfigurationChange?()
        if enabled { onNeedsRefresh?() }
    }

    func update(snapshot: QuotaSnapshot?, verified: Bool) {
        update(entries: [(snapshot, verified)])
    }

    func update(entries: [(snapshot: QuotaSnapshot?, verified: Bool)]) {
        self.entries = entries
        // Disabled users never prompt for permission or schedule notifications.
        if enabled || worker != nil { enqueue() }
    }

    func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    func flush() async {
        while let task = worker { await task.value }
    }

    private func enqueue() {
        revision += 1
        guard worker == nil else { return }
        worker = Task { [weak self] in
            guard let self else { return }
            while true {
                let token = revision
                await reconcile(token)
                if token == revision { break }
            }
            worker = nil
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: Self.ledgerKey) }
    }

    private func reconcile(_ token: Int) async {
        let status = await center.permission()
        guard token == revision else { return }
        permission = status
        let pending = await center.pendingIDs().filter { $0.hasPrefix(ResetCreditReminder.prefix) }
        guard token == revision else { return }
        let delivered = await center.deliveredIDs().filter { $0.hasPrefix(ResetCreditReminder.prefix) }
        guard token == revision else { return }
        let now = clock()
        records = records.filter { $0.value.expiresAt.addingTimeInterval(86400) > now }
        let snapshots = entries.compactMap {
            ResetCreditReminder.verifiedSnapshot($0.snapshot, verified: $0.verified, now: now)
        }
        var identifiers = Set<String>()
        let plan = enabled && status == .allowed ? snapshots.flatMap {
            ResetCreditReminder.plan(snapshot: $0, verified: true, now: now)
        }.filter { identifiers.insert($0.identifier).inserted } : []
        let desired = Set(plan.map(\.identifier))
        let cancelled = pending.subtracting(desired)
        await center.removePending(Array(cancelled))
        // A cancelled pending notification has not been delivered. Allow a later
        // verified snapshot or re-enable to reschedule it, including a catch-up.
        for id in cancelled where !delivered.contains(id) { records.removeValue(forKey: id) }
        await center.removeDelivered(Array(delivered.subtracting(desired)))
        persist()
        guard token == revision else { return }
        scheduledCount = pending.intersection(desired).count
        guard enabled, status == .allowed, !snapshots.isEmpty else {
            if !enabled { messageCopy = (zh: "提醒已关闭。", en: "Reminders are off.") }
            else if status == .denied { messageCopy = (zh: "系统通知被关闭，请在系统设置中允许通知。", en: "Notifications are disabled. Allow them in System Settings.") }
            else if status == .unavailable { messageCopy = (zh: "通知需要从原生应用运行。", en: "Notifications require the macOS app.") }
            else { messageCopy = scope == .activeOnly ? (zh: "等待成功核验当前账号后安排提醒。", en: "Reminders will be scheduled after the active account is verified.") : (zh: "等待成功核验已监测账号后安排提醒。", en: "Reminders will be scheduled after monitored accounts are verified.") }
            return
        }
        var failed = false
        for reminder in plan {
            guard token == revision else { return }
            if pending.contains(reminder.identifier) { continue }
            if delivered.contains(reminder.identifier) { continue }
            // Past reservations that are no longer pending were already handled
            // by Notification Center, including while the app was not running.
            if let record = records[reminder.identifier], record.fireAt <= now { continue }
            do {
                try await center.add(reminder)
                guard token == revision else {
                    await center.removePending([reminder.identifier])
                    return
                }
                records[reminder.identifier] = Record(fireAt: reminder.fireAt, expiresAt: reminder.expiresAt)
                persist(); scheduledCount += 1
            } catch { failed = true }
        }
        let summaries = snapshots.compactMap(\.resetCredits)
        if failed { messageCopy = (zh: "部分提醒安排失败，将在下次核验时重试。", en: "Some reminders could not be scheduled. They will be retried after the next verification.") }
        else if scheduledCount > 0 { messageCopy = (zh: "已安排 \(scheduledCount) 条到期提醒；每张卡仅提醒一次。", en: "Scheduled \(scheduledCount) expiry reminders, one per credit.") }
        else if summaries.isEmpty { messageCopy = (zh: "当前服务未返回重置卡信息。", en: "The service did not return reset credit information.") }
        else if summaries.allSatisfy({ $0.availableCount == 0 }) { messageCopy = (zh: "当前没有可用重置卡。", en: "No reset credits available.") }
        else if summaries.allSatisfy({ $0.credits == nil || $0.availableCount == 0 }) {
            messageCopy = (zh: "仅返回数量，尚无到期明细，无法安排过期提醒。", en: "The service returned a count without expiry dates. Reminders cannot be scheduled.")
        } else { messageCopy = (zh: "暂无待发送的到期提醒。", en: "No upcoming expiry reminders.") }
    }
}
