import Foundation
import Combine

@MainActor
final class ResetRadarController: ObservableObject {
    enum Alert: String, CaseIterable {
        case preview, reset, credit, recovery
        var headline: String {
            switch self {
            case .preview: L10n.t("Codex 有重置预告", en: "Codex reset signal")
            case .reset: L10n.t("Codex 平台已重置", en: "Codex reset reported")
            case .credit: L10n.t("Codex 正在发放重置卡", en: "Codex reset credits announced")
            case .recovery: L10n.t("你的 Codex 额度已回升", en: "Your Codex quota has recovered")
            }
        }
        var title: String {
            switch self {
            case .preview: L10n.t("官方重置预告信号", en: "Official reset signals")
            case .reset: L10n.t("平台重置记录", en: "Platform resets")
            case .credit: L10n.t("重置卡发放消息", en: "Reset credit announcements")
            case .recovery: L10n.t("监测账号提前恢复", en: "Early recovery on monitored accounts")
            }
        }
    }
    private struct Cache: Codable {
        var report = RadarReport()
        var seen: Set<String> = []
    }
    private let defaults: UserDefaults
    private let center: any ReminderNotificationCenter
    private let client = ResetRadarClient()
    private let cacheKey = "resetRadar.cache.v1"
    private let enabledKey = "resetRadar.enabled"
    private var task: Task<Void, Never>?
    private var fetching = false
    private var retryOnFailure = false
    private var lastSuccess = Date.distantPast
    private var pollFailures = 0
    private var previous: [String: RadarSample] = [:]
    private var recoveries: [String: (time: Date, text: String)] = [:]
    private var accounts: [(scope: String, label: String)] = []
    @Published private(set) var accountResults: [String] = []
    @Published private(set) var deliveryStatus: String?
    var retryDelays: [Duration] = [.seconds(5), .seconds(30), .seconds(120)]
    private var retries: [String: Task<Void, Never>] = [:]
    private var seen: Set<String>
    var verify: (() -> Void)?
    var onMenuChange: (() -> Void)?
    var onShowSimulation: (() -> Void)?
    @Published private(set) var simulation: RadarReport?
    private var simulationTimeout: Task<Void, Never>?

    func simulate(preview: Bool, openPanel: Bool = true) {
        guard enabled, let sample = try? RadarReport.demo(now: Date(), preview: preview) else { return }
        simulationTimeout?.cancel()
        simulation = sample
        simulationTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
            self?.endSimulation()
        }
        onMenuChange?()
        if openPanel { onShowSimulation?() }
    }

    func endSimulation() {
        guard simulation != nil else { return }
        simulationTimeout?.cancel()
        simulationTimeout = nil
        simulation = nil
        onMenuChange?()
    }

    func previousReset(at now: Date, focus: RadarReport.Highlight) -> (date: Date, elapsed: String)? {
        report.previousReset(at: now, excluding: simulation == nil ? focus.event : nil)
    }

    func showsPanelCard(at date: Date) -> Bool {
        enabled && (simulation != nil || report.showsCard(at: date))
    }

    var menuBadge: RadarBadge? {
        let now = Date()
        guard showsPanelCard(at: now) else { return nil }
        return (simulation ?? report).highlight(now: now, recovered: false).kind == .preview ? .preview : .reset
    }
    @Published var expanded = false
    @Published var historyVisible = false
    @Published private(set) var report: RadarReport
    @Published private(set) var enabled: Bool
    @Published private(set) var failed = false
    @Published private(set) var denied = false
    @Published private(set) var localResult: String?
    @Published private(set) var alerts: Set<Alert>

    init(defaults: UserDefaults, center: any ReminderNotificationCenter) {
        self.defaults = defaults
        self.center = center
        enabled = defaults.object(forKey: enabledKey) as? Bool ?? true
        let cache = defaults.data(forKey: cacheKey).flatMap { try? JSONDecoder().decode(Cache.self, from: $0) } ?? Cache()
        report = cache.report
        seen = cache.seen
        alerts = Set(Alert.allCases.filter { defaults.object(forKey: "resetRadar." + $0.rawValue) as? Bool ?? true })
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        defaults.set(value, forKey: enabledKey)
        onMenuChange?()
        if value { start() } else {
            pause()
            expanded = false
            historyVisible = false
        }
    }

    private func checkPermission() async {
        if await center.permission() == .unknown { _ = try? await center.requestPermission() }
        denied = await center.permission() != .allowed
    }

    func toggle(_ alert: Alert, _ value: Bool) async {
        if value {
            await checkPermission()
            guard !denied, enabled else { return }
            alerts.insert(alert)
        } else { alerts.remove(alert) }
        defaults.set(value, forKey: "resetRadar." + alert.rawValue)
    }

    func enableMainAlerts() async {
        await toggle(.preview, true)
        if alerts.contains(.preview) { await toggle(.reset, true) }
    }

    func start() {
        #if STABILITY_TEST
        return // Tests and UI previews inject fixtures without external traffic.
        #else
        guard enabled, task == nil else { return }
        if !alerts.isEmpty {
            Task { await checkPermission() }
        }
        schedulePoll(after: 0)
        #endif
    }

    func networkRestored() {
        guard enabled, task != nil else { return }
        if fetching {
            retryOnFailure = true
            return
        }
        task?.cancel()
        schedulePoll(after: 0)
    }

    func nextPollDelay() -> TimeInterval {
        let delays: [TimeInterval] = [5, 15, 30]
        guard failed, pollFailures < delays.count else {
            pollFailures = 0
            return 300
        }
        defer { pollFailures += 1 }
        return delays[pollFailures]
    }

    private func schedulePoll(after delay: TimeInterval) {
        let wait = max(delay, lastSuccess.addingTimeInterval(60).timeIntervalSinceNow)
        task = Task { [weak self, client] in
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, self != nil else { return }
            self?.retryOnFailure = false
            self?.fetching = true
            if let (timeline, forecast) = await client.fetch(), !Task.isCancelled {
                await self?.apply(timeline, forecast, now: Date())
            }
            guard !Task.isCancelled, let self else { return }
            fetching = false
            if !failed { lastSuccess = Date() }
            schedulePoll(after: failed && retryOnFailure ? 0 : nextPollDelay())
        }
    }

    @Published private(set) var testStatus: String?
    @Published private(set) var testing = false

    func sendTest() async {
        guard enabled, !testing else { return }
        testing = true
        defer { testing = false }
        await checkPermission()
        guard !denied, enabled else { testStatus = nil; return }
        do {
            let sample = try RadarReport.demo(now: Date(), preview: false)
            let count = sample.events.filter { $0.kind == .reset }.count
            try await center.add(LowQuotaReminder(identifier: "usagebar.test.radar", resetsAt: Date().addingTimeInterval(60),
                body: L10n.t("模拟平台重置，近 30 天共 \(count) 次。真实额度未变。", en: "Simulated reset · \(count) in 30 days. Your actual quota is unchanged."),
                title: L10n.t("【测试】Codex 平台已重置", en: "[Test] Codex Reset Radar")))
            testStatus = L10n.t("已提交给系统", en: "Sent to macOS")
        } catch { testStatus = L10n.t("测试发送失败", en: "Test failed") }
    }

    func pause() {
        endSimulation()
        task?.cancel()
        task = nil
        fetching = false
        pollFailures = 0
        retries.values.forEach { $0.cancel() }
        retries.removeAll()
        previous.removeAll()
        recoveries.removeAll()
        accounts.removeAll()
        accountResults = []
        localResult = nil
    }

    func apply(_ timeline: Data?, _ forecast: Data?, now: Date) async {
        let old = report
        var next = old
        var messages: [(Alert, String, String)] = []
        var shouldVerify = false
        var incomplete = false
        do {
            try next.timeline(timeline ?? Data(), now: now)
            for event in next.events {
                guard seen.insert(event.id).inserted, old.updated != nil,
                      now.timeIntervalSince(event.date) < 86400 else { continue }
                let reset = event.kind == .reset
                shouldVerify = shouldVerify || reset
                messages.append((reset ? .reset : .credit, event.id,
                    reset ? L10n.t("\(AppLocalization.formatDate(event.date, format: "MM-dd HH:mm"))（\(RadarReport.zoneLabel)）· 点击查看你的额度是否回升。", en: "Reset reported. Check your account for eligibility.")
                          : L10n.t("有新的发卡消息，请查看本机重置卡数量。", en: "New credit announcement. Check your local balance.")))
            }
            let ids = Set((next.events + old.events).map(\.id))
            seen = seen.filter { key in ids.contains(key) || (key.hasPrefix("local.") && ids.contains { key.hasSuffix("." + $0) }) }
        } catch { incomplete = true }
        do {
            try next.forecast(forecast ?? Data(), now: now)
            if next.signal && !old.signal && !shouldVerify {
                messages.append((.preview, "signal", next.target?.label ?? L10n.t("发现官方预告信号，重置尚未确认。", en: "A signal was detected. Reset not yet confirmed.")))
            }
        } catch { incomplete = true }
        if shouldVerify, next.withinPreviewWindow(at: now),
           let reset = next.events.first(where: { $0.kind == .reset && !old.events.contains($0) }),
           let start = next.previewReceivedAt, reset.date >= start.addingTimeInterval(-300) {
            next.completedResetID = reset.id
        }
        if next.previewReceivedAt != old.previewReceivedAt || !next.showsCard(at: now) { expanded = false }
        report = next
        onMenuChange?()
        failed = incomplete
        save()
        if next.recentReset(at: now)?.id != old.recentReset(at: now)?.id, next.recentReset(at: now) != nil { verify?() }
        messages += matchRecoveries(now: now)
        for (alert, id, body) in messages where !Task.isCancelled {
            await notify(alert, id, body)
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(Cache(report: report, seen: seen)) { defaults.set(data, forKey: cacheKey) }
    }

    func observe(_ samples: [RadarSample], now: Date) {
        guard enabled else { return }
        let scopes = Set(samples.map(\.scope))
        previous = previous.filter { scopes.contains($0.key) }
        recoveries = recoveries.filter { scopes.contains($0.key) }
        accounts = samples.map { ($0.scope, $0.label) }
        for sample in samples {
            let scope = sample.scope
            if let old = previous[scope] {
                guard sample.time > old.time else { continue }
                if old.bucket.id != sample.bucket.id { recoveries[scope] = nil }
                let changes = sample.changes(from: old)
                if !changes.isEmpty { recoveries[scope] = (sample.time, changes.joined(separator: " · ")) }
            }
            previous[scope] = sample
        }
        for (alert, id, body) in matchRecoveries(now: now) {
            Task { await notify(alert, id, body) }
        }
    }

    // Compare each verified account only with its own baseline, even if the public poll arrives later.
    private func matchRecoveries(now: Date) -> [(Alert, String, String)] {
        guard let event = report.recentReset(at: now) else {
            if localResult != nil { localResult = nil }
            if !accountResults.isEmpty { accountResults = [] }
            return []
        }
        var messages: [(Alert, String, String)] = []
        var rows: [String] = []
        var count = 0
        for (scope, label) in accounts {
            guard let recovery = recoveries[scope], abs(event.date.timeIntervalSince(recovery.time)) <= 1800 else {
                rows.append(label + L10n.t(" · 未检测到提前回升", en: " · No early increase observed"))
                continue
            }
            count += 1
            let body = label + " · " + recovery.text
            rows.append(body)
            let key = "local." + scope + "." + event.id
            if seen.insert(key).inserted { messages.append((.recovery, key, body)) }
        }
        let result = count == 0 ? nil : L10n.t("\(count)/\(accounts.count) 个账号已回升", en: "\(count)/\(accounts.count) accounts recovered")
        if localResult != result { localResult = result }
        if accountResults != rows { accountResults = rows }
        if !messages.isEmpty { save() }
        return messages
    }

    private func notify(_ alert: Alert, _ id: String, _ body: String) async {
        guard enabled, alerts.contains(alert), !Task.isCancelled else { return }
        let message = LowQuotaReminder(identifier: "usagebar.radar." + id, resetsAt: Date().addingTimeInterval(3600),
                                       body: body + "\nData: https://codex-reset.com/", title: alert.headline)
        retries[id]?.cancel()
        retries[id] = nil
        await deliver(message, alert: alert, id: id, attempt: 0)
    }

    private func deliver(_ message: LowQuotaReminder, alert: Alert, id: String, attempt: Int) async {
        guard enabled, alerts.contains(alert), !Task.isCancelled else { return }
        denied = await center.permission() != .allowed
        guard !denied, enabled, alerts.contains(alert), !Task.isCancelled else { return }
        if alert == .preview && report.highlight(now: Date(), recovered: false).kind != .preview { return }
        if attempt > 0 {
            guard !(await center.deliveredIDs()).contains(message.identifier),
                  !(await center.pendingIDs()).contains(message.identifier), !Task.isCancelled else { return }
        }
        do {
            try await center.add(message)
            guard !Task.isCancelled else { return }
            retries[id] = nil
            deliveryStatus = alert.headline + L10n.t(" · 已提交给系统 ", en: " · Submitted ") + AppLocalization.formatDate(Date(), format: "HH:mm")
        } catch {
            guard !Task.isCancelled else { return }
            guard attempt < retryDelays.count else {
                deliveryStatus = L10n.t("通知发送失败，已停止重试", en: "Notification failed after retries")
                retries[id] = nil
                return
            }
            deliveryStatus = L10n.t("通知发送失败，等待重试", en: "Notification failed. Retrying…")
            let delay = retryDelays[attempt]
            retries[id] = Task { [weak self] in
                do { try await Task.sleep(for: delay) } catch { return }
                await self?.deliver(message, alert: alert, id: id, attempt: attempt + 1)
            }
        }
    }
}
