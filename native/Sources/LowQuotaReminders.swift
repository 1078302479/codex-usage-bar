import Combine
import CryptoKit
import Foundation

struct LowQuotaReminder: Equatable, Sendable {
    let identifier: String
    let resetsAt: Date
    let body: String
    var title: String? = nil
    var recommendedProfileID: String? = nil

    static let forecastCategory = "usagebar.tide.forecast"
    static let showRecommendation = "usagebar.tide.show-account"
    static let later = "usagebar.tide.later"

    static func forecast(snapshot: QuotaSnapshot?, bucket: QuotaBucket?, projection: TideQuotaHistory.Projection?,
                         recommendation: (id: String, label: String, remaining: Double)?, now: Date) -> Self? {
        guard let scope = snapshot?.accountScope, let bucket, let projection, let exhaustion = projection.exhaustion,
              exhaustion > now, exhaustion.timeIntervalSince(now) <= 90 * 60 else { return nil }
        let key = [scope, bucket.id, String(projection.reset.timeIntervalSince1970)].joined(separator: "|")
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let early = max(1, Int(projection.reset.timeIntervalSince(exhaustion) / 60))
        let zone = AppLocalization.timeZoneNoteSuffix
        let time = QuotaPresentation.time(exhaustion)
        let label = bucket.primary?.shortLabel ?? "Codex"
        var body = L10n.t("比重置早约 \(early) 分钟\(zone)。", en: "About \(early) min before reset\(zone).")
        if let recommendation {
            let remaining = QuotaPresentation.percent(recommendation.remaining)
            body += L10n.t(" 备用账号 \(recommendation.label) 还剩 \(remaining)。",
                           en: " Backup account \(recommendation.label) has \(remaining) left.")
        }
        return Self(identifier: "usagebar.forecast." + digest, resetsAt: projection.reset, body: body,
                    title: L10n.t("\(label) 额度预计 \(time) 用完", en: "\(label) quota may run out at \(time)"),
                    recommendedProfileID: recommendation?.id)
    }

    static func plan(snapshot: QuotaSnapshot?, threshold: Int, now: Date) -> [Self] {
        guard let snapshot, let scope = snapshot.accountScope, !scope.isEmpty,
              (-60...QuotaPresentation.staleAfter).contains(now.timeIntervalSince(snapshot.observedAt)),
              let bucket = QuotaPresentation.selectedBucket(snapshot, preferences: Preferences()) else { return [] }
        return [bucket.primary, bucket.secondary].enumerated().compactMap { index, window in
            guard let window, let remaining = window.remaining, remaining <= Double(threshold),
                  let reset = window.resetDate, reset > now else { return nil }
            let key = [scope, bucket.id, String(index), String(reset.timeIntervalSince1970)].joined(separator: "|")
            let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
            let amount = QuotaPresentation.percent(remaining)
            let resetLabel = QuotaPresentation.resetLabel(window, now: now) + AppLocalization.timeZoneNoteSuffix
            return Self(identifier: "usagebar.low-quota." + digest, resetsAt: reset,
                        body: L10n.t("\(window.label)剩余 \(amount)，\(resetLabel)。",
                                     en: "\(window.label): \(amount) left. \(resetLabel)."))
        }
    }
}

struct TrackedLowWindow: Codable, Equatable, Sendable {
    let resetAt: Date
    let label: String
    let platform: String
}

@MainActor
final class LowQuotaReminderController: ObservableObject {
    static let thresholds = [5, 10, 15, 20, 25, 30]
    private enum NotificationSetting: String {
        case low = "low-quota-reminders.enabled.v1"
        case forecast = "forecast-reminders.enabled.v1"
        case recovery = "quota-recovery-reminders.enabled.v1"
    }
    private static let thresholdKey = "low-quota-reminders.threshold.v1"
    private static let ledgerKey = "low-quota-reminders.ledger.v1"
    private static let trackedKey = "quota-recovery-reminders.tracked.v1"

    @Published private(set) var enabled: Bool
    @Published private(set) var forecastEnabled: Bool
    @Published private(set) var recoveryEnabled: Bool
    @Published private(set) var threshold: Int
    @Published private(set) var permission: ReminderPermission = .unknown
    @Published private(set) var isUpdating = false
    var activeSnapshot: (() -> QuotaSnapshot?)?
    var activeBucket: ((QuotaSnapshot) -> QuotaBucket?)?
    var activeAntigravitySnapshot: (() -> AntigravitySnapshot?)?
    var activeForecast: ((Date) -> LowQuotaReminder?)?
    var onNeedsRefresh: (() -> Void)?

    private let defaults: UserDefaults
    private let center: any ReminderNotificationCenter
    private let clock: () -> Date
    private var sent: [String: Date]
    private var tracked: [String: TrackedLowWindow]
    private var worker: Task<Void, Never>?
    private var needsCheck = false

    init(defaults: UserDefaults, center: any ReminderNotificationCenter, clock: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.center = center
        self.clock = clock
        enabled = defaults.bool(forKey: NotificationSetting.low.rawValue)
        forecastEnabled = defaults.bool(forKey: NotificationSetting.forecast.rawValue)
        recoveryEnabled = defaults.bool(forKey: NotificationSetting.recovery.rawValue)
        let savedThreshold = defaults.integer(forKey: Self.thresholdKey)
        threshold = Self.thresholds.contains(savedThreshold) ? savedThreshold : 10
        sent = defaults.dictionary(forKey: Self.ledgerKey) as? [String: Date] ?? [:]
        tracked = defaults.data(forKey: Self.trackedKey)
            .flatMap { try? JSONDecoder().decode([String: TrackedLowWindow].self, from: $0) } ?? [:]
    }

    func setEnabled(_ value: Bool) async { await setNotification(value, for: .low) }
    func setForecastEnabled(_ value: Bool) async { await setNotification(value, for: .forecast) }
    func setRecoveryEnabled(_ value: Bool) async { await setNotification(value, for: .recovery) }

    private func setNotification(_ value: Bool, for setting: NotificationSetting) async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        if value {
            permission = await center.permission()
            if permission == .unknown {
                _ = try? await center.requestPermission()
                permission = await center.permission()
            }
            guard permission == .allowed else { return }
        }
        switch setting {
        case .low: enabled = value
        case .forecast: forecastEnabled = value
        case .recovery: recoveryEnabled = value
        }
        defaults.set(value, forKey: setting.rawValue)
        if value { onNeedsRefresh?() }
    }

    func setThreshold(_ value: Int) {
        guard Self.thresholds.contains(value), value != threshold else { return }
        threshold = value
        defaults.set(value, forKey: Self.thresholdKey)
        if enabled || recoveryEnabled { onNeedsRefresh?() }
    }

    func refreshPermission() async {
        guard !isUpdating else { return }
        permission = await center.permission()
    }

    func check() {
        guard enabled || forecastEnabled || recoveryEnabled else { return }
        needsCheck = true
        guard worker == nil else { return }
        worker = Task { [weak self] in
            guard let self else { return }
            while needsCheck {
                needsCheck = false
                await notify()
            }
            worker = nil
        }
    }

    func flush() async {
        while let worker { await worker.value }
    }

    private struct Candidate {
        let reminder: LowQuotaReminder
        var trackKey: String? = nil
    }

    private func persistTracked() {
        if let data = try? JSONEncoder().encode(tracked) { defaults.set(data, forKey: Self.trackedKey) }
    }

    private func recoveryCandidates(snapshot: QuotaSnapshot?, now: Date) -> [Candidate] {
        let previous = tracked
        tracked = tracked.filter { $0.value.resetAt.addingTimeInterval(48 * 3600) > now }
        defer { if tracked != previous { persistTracked() } }
        let limit = Double(threshold)
        var candidates: [Candidate] = []

        func observe(_ remaining: Double, reset: Date?, observedAt: Date, key: String, label: String, platform: String) {
            if remaining <= limit {
                if let reset, reset > now {
                    tracked[key] = TrackedLowWindow(resetAt: reset, label: label, platform: platform)
                }
                return
            }
            guard let low = tracked[key] else { return }
            let newCycle = reset.map { $0 > low.resetAt.addingTimeInterval(60) } == true
            // A cached group can appear to recover as its expired window drops out of the minimum.
            let verifiedAfterReset = low.resetAt <= now && observedAt >= low.resetAt
            guard newCycle || (verifiedAfterReset && remaining >= max(limit + 10, 50)) else { return }
            let cycle = reset ?? low.resetAt
            let identity = key + "|" + String(Int(cycle.timeIntervalSince1970))
            let digest = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
            let identifier = "usagebar.quota-recovered." + digest
            if sent[identifier] != nil {
                tracked.removeValue(forKey: key)
                return
            }
            let reminder = LowQuotaReminder(identifier: identifier,
                                            resetsAt: cycle > now ? cycle : now.addingTimeInterval(3600),
                                            body: L10n.t("当前剩余 \(QuotaPresentation.percent(remaining))，可以继续使用了。",
                                                         en: "\(QuotaPresentation.percent(remaining)) is now available."),
                                            title: L10n.t("\(label) 额度已重置", en: "\(label) quota reset"))
            candidates.append(Candidate(reminder: reminder, trackKey: key))
        }

        if let snapshot, let scope = snapshot.accountScope, !scope.isEmpty,
           let bucket = activeBucket?(snapshot) ?? QuotaPresentation.selectedBucket(snapshot, preferences: Preferences()) {
            for (index, window) in [bucket.primary, bucket.secondary].enumerated() {
                guard let window, let remaining = window.remaining else { continue }
                observe(remaining, reset: window.resetDate, observedAt: snapshot.observedAt, key: "codex|\(scope)|\(bucket.id)|\(index)",
                        label: window.shortLabel, platform: "codex")
            }
        }
        if let snapshot = activeAntigravitySnapshot?(), let scope = snapshot.accountScope, !scope.isEmpty {
            for group in snapshot.groups {
                guard let remaining = group.minimumRemaining(at: now) else { continue }
                let reset = [group.primary?.resetDate, group.secondary?.resetDate].compactMap { $0 }.min()
                observe(remaining, reset: reset, observedAt: snapshot.observedAt, key: "antigravity|\(scope)|\(group.id)",
                        label: group.name, platform: "antigravity")
            }
        }
        return candidates
    }

    private func candidates() -> [Candidate] {
        let now = clock()
        let snapshot = enabled || recoveryEnabled ? activeSnapshot?() : nil
        var candidates = enabled ? LowQuotaReminder.plan(snapshot: snapshot, threshold: threshold, now: now)
            .map { Candidate(reminder: $0) } : []
        if forecastEnabled, let forecast = activeForecast?(now) { candidates.append(Candidate(reminder: forecast)) }
        if recoveryEnabled { candidates += recoveryCandidates(snapshot: snapshot, now: now) }
        return candidates.filter { sent[$0.reminder.identifier] == nil }
    }

    private func notify() async {
        let retained = sent.filter { $0.value > clock() }
        if retained != sent {
            sent = retained
            defaults.set(sent, forKey: Self.ledgerKey)
        }
        guard !candidates().isEmpty else { return }
        await refreshPermission()
        guard permission == .allowed else { return }
        for candidate in candidates() {
            guard let current = candidates().first(where: { $0.reminder.identifier == candidate.reminder.identifier }) else { continue }
            let reminder = current.reminder
            do {
                try await center.add(reminder)
                sent[reminder.identifier] = reminder.resetsAt
                defaults.set(sent, forKey: Self.ledgerKey)
                if let key = current.trackKey {
                    tracked.removeValue(forKey: key)
                    persistTracked()
                }
            } catch {
                // A later successful quota check can retry delivery.
            }
        }
    }
}
