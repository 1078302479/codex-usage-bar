import Foundation
import Combine

@MainActor
final class AntigravityState: ObservableObject {
    @Published var snapshot: AntigravitySnapshot?
    @Published var verified = false
    @Published var isRefreshing = false
    @Published var now = Date()
    @Published var lastFailure: AntigravityFailure?
    @Published var lastSuccessfulAt: Date?
    @Published var nextRetryAt: Date?
    @Published var paused = false
    @Published var selectedGroupID: String
    @Published var cliDraft = ""
    @Published var actionHint: String?

    private(set) var enabled: Bool
    private(set) var sourceMode: AntigravityDataSourceMode
    private(set) var cliPath: String
    private(set) var pinnedGroupID: String

    var onDisplayChange: (() -> Void)?

    private let defaults: UserDefaults
    private let client: any AntigravityQuotaClient
    private let recovery: RecoveryPolicy
    private var tideHistory: TideQuotaHistory
    private var pollTimer: Timer?
    private var refreshTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var activeRequest: UUID?
    private var configurationEpoch = 0
    private var retryAttempt = 0
    private var lastObservedStatuslineDate: Date?
    private var started = false
    private(set) var panelVisible = false

    private static let cacheKey = "antigravity-quota-cache.v1"

    init(
        defaults: UserDefaults = .standard,
        client: any AntigravityQuotaClient = AntigravityClient(),
        recovery: RecoveryPolicy = RecoveryPolicy(),
        preferences: Preferences = Preferences()
    ) {
        self.defaults = defaults
        self.tideHistory = TideQuotaHistory(defaults: defaults, storageKey: "antigravity-tide-history.v1")
        self.client = client
        self.recovery = recovery
        self.enabled = preferences.isAntigravityEnabled
        self.sourceMode = preferences.effectiveAntigravitySourceMode
        self.cliPath = preferences.antigravityCLIPath ?? ""
        self.cliDraft = self.cliPath
        self.pinnedGroupID = preferences.effectiveAntigravityPinnedGroup
        self.selectedGroupID = self.pinnedGroupID
        if let data = defaults.data(forKey: Self.cacheKey),
           let cached = try? JSONDecoder().decode(AntigravitySnapshot.self, from: data) {
            self.snapshot = cached
            if !cached.groups.contains(where: { $0.id == self.selectedGroupID }), let first = cached.groups.first {
                self.selectedGroupID = first.id
            }
        }
    }

    var groups: [AntigravityQuotaGroup] { snapshot?.groups ?? [] }

    var selectedGroup: AntigravityQuotaGroup? {
        snapshot?.group(id: selectedGroupID)
    }

    var pinnedGroup: AntigravityQuotaGroup? {
        snapshot?.group(id: pinnedGroupID)
    }

    var isStale: Bool {
        snapshot.map { now.timeIntervalSince($0.observedAt) > QuotaPresentation.staleAfter } ?? false
    }

    var statusTitle: String {
        if !enabled { return L10n.t("未启用", en: "Disabled") }
        if paused { return L10n.t("休眠中", en: "Paused") }
        if isRefreshing { return L10n.t("读取中", en: "Checking") }
        if let lastFailure { return lastFailure.title }
        guard verified else { return snapshot == nil ? L10n.t("等待核验", en: "Awaiting verification") : L10n.t("缓存", en: "Cached") }
        return isStale ? L10n.t("缓存", en: "Cached") : L10n.t("已核验", en: "Verified")
    }

    var statusDetail: String {
        if let lastFailure {
            var base = lastFailure.localizedDescription
            if let nextRetryAt {
                let retryTime = AppLocalization.formatDate(nextRetryAt, format: "HH:mm:ss")
                base += L10n.t(" 下次自动重试 \(retryTime)。", en: " Next automatic retry at \(retryTime).")
            }
            return base
        }
        if verified {
            return sourceMode == .cli
                ? L10n.t("已通过 agy CLI 核验模型组额度。", en: "Model group quota verified via the agy CLI.")
                : L10n.t("已接收 Antigravity 状态栏 JSON 额度快照。", en: "Received an Antigravity status bar JSON snapshot.")
        }
        if snapshot != nil {
            return L10n.t("当前显示上次核验缓存，点击刷新重新核验。", en: "Showing the last verified quota. Refresh to check again.")
        }
        return sourceMode == .cli ? L10n.t("尚未取得 Antigravity 额度，点击刷新立即核验。", en: "Refresh to verify Antigravity quota.") : L10n.t("等待 Antigravity CLI 状态栏推送 JSON。", en: "Waiting for status bar JSON from the Antigravity CLI.")
    }

    var timestampLabel: String {
        if let date = lastSuccessfulAt { return L10n.t("最近核验 ", en: "Last verified at ") + QuotaPresentation.time(date) }
        if let date = snapshot?.observedAt { return L10n.t("上次缓存 ", en: "Cached at ") + QuotaPresentation.time(date) }
        return L10n.t("尚未核验", en: "Unverified")
    }

    func projection(for group: AntigravityQuotaGroup?) -> TideQuotaHistory.Projection? {
        guard verified, !paused, lastFailure == nil, let group else { return nil }
        return tideHistory.projection(bucket: group.asQuotaBucket, now: now)
    }

    func lowestGroup(at referenceDate: Date? = nil) -> (group: AntigravityQuotaGroup, remaining: Double)? {
        guard verified, !paused else { return nil }
        let date = referenceDate ?? now
        var best: (AntigravityQuotaGroup, Double)?
        for group in groups {
            guard let remaining = group.minimumRemaining(at: date) else { continue }
            if best == nil || remaining < best!.1 {
                best = (group, remaining)
            }
        }
        return best
    }

    func applyPreferences(_ preferences: Preferences) {
        let nextEnabled = preferences.isAntigravityEnabled
        let nextSource = preferences.effectiveAntigravitySourceMode
        let nextCLI = preferences.antigravityCLIPath ?? ""
        let nextPinned = preferences.effectiveAntigravityPinnedGroup

        let enabledChanged = nextEnabled != enabled
        let sourceChanged = nextSource != sourceMode
        let cliChanged = nextCLI != cliPath

        enabled = nextEnabled
        sourceMode = nextSource
        cliPath = nextCLI
        pinnedGroupID = nextPinned

        if !enabled {
            stopPollingAndTasks()
            onDisplayChange?()
            return
        }

        if enabledChanged || sourceChanged || cliChanged {
            configurationEpoch += 1
            cancelRetry()
            lastFailure = nil
            retryAttempt = 0
            lastObservedStatuslineDate = nil
            if started && !paused {
                configurePolling()
                refresh(manual: true)
            }
        }
        onDisplayChange?()
    }

    func start() {
        guard !started else { return }
        started = true
        paused = false
        guard enabled else { return }
        configurePolling()
        refresh(manual: false)
    }

    func setPanelVisible(_ visible: Bool) {
        guard panelVisible != visible else { return }
        panelVisible = visible
        if enabled && started && !paused {
            configurePolling()
        }
    }

    func panelOpened() {
        now = Date()
        guard enabled, started, !paused else { return }
        if !verified || isStale || sourceMode == .statusline {
            refresh(manual: false)
        }
    }

    func tick(now date: Date = Date()) {
        now = date
    }

    func refresh(manual: Bool = true) {
        guard enabled, !paused else { return }
        if manual {
            cancelRetry()
            retryAttempt = 0
            lastFailure = nil
        } else if retryTask != nil {
            return
        }
        if isRefreshing && !manual { return }

        refreshTask?.cancel()
        let requestID = UUID()
        activeRequest = requestID
        let epoch = configurationEpoch
        let mode = sourceMode
        let path = cliPath
        isRefreshing = true
        onDisplayChange?()

        refreshTask = Task { [weak self, client] in
            guard let self else { return }
            do {
                let result = try await client.fetch(mode: mode, customCLIPath: path)
                guard self.isCurrent(requestID, epoch: epoch) else { return }
                self.applySuccess(result)
            } catch {
                guard self.isCurrent(requestID, epoch: epoch) else { return }
                let failure = (error as? AntigravityFailure) ?? .invalidResponse
                self.applyFailure(failure)
            }
            guard self.isCurrent(requestID, epoch: epoch) else { return }
            self.isRefreshing = false
            self.activeRequest = nil
            self.refreshTask = nil
            self.onDisplayChange?()
        }
    }

    private func applySuccess(_ result: AntigravitySnapshot) {
        tideHistory.record(result.asQuotaSnapshot())
        snapshot = result
        verified = true
        lastFailure = nil
        lastSuccessfulAt = result.observedAt
        now = Date()
        retryAttempt = 0
        cancelRetry()
        if !result.groups.contains(where: { $0.id == selectedGroupID }), let first = result.groups.first {
            selectedGroupID = first.id
        }
        if result.accountScope != nil, let encoded = try? JSONEncoder().encode(result) {
            defaults.set(encoded, forKey: Self.cacheKey)
        }
    }

    private func applyFailure(_ failure: AntigravityFailure) {
        lastFailure = failure
        now = Date()
        verified = false
        if failure == .authRequired || failure == .missingCLI {
            clearCache()
        }
        if failure.canRetry {
            scheduleRetry()
        } else {
            cancelRetry()
        }
    }

    private func clearCache() {
        snapshot = nil
        lastSuccessfulAt = nil
        tideHistory.reset()
        defaults.removeObject(forKey: Self.cacheKey)
    }

    private func scheduleRetry() {
        guard enabled, !paused, retryTask == nil else { return }
        let delay = recovery.delay(at: retryAttempt)
        retryAttempt = min(retryAttempt + 1, recovery.retryDelays.count - 1)
        nextRetryAt = Date().addingTimeInterval(delay)
        let epoch = configurationEpoch
        retryTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
                try Task.checkCancellation()
            } catch { return }
            guard let self, self.enabled, !self.paused, self.configurationEpoch == epoch else { return }
            self.retryTask = nil
            self.nextRetryAt = nil
            self.refresh(manual: false)
        }
    }

    private func cancelRetry() {
        retryTask?.cancel()
        retryTask = nil
        nextRetryAt = nil
    }

    private func isCurrent(_ requestID: UUID, epoch: Int) -> Bool {
        enabled && !paused && !Task.isCancelled && configurationEpoch == epoch && activeRequest == requestID
    }

    private func configurePolling() {
        pollTimer?.invalidate()
        pollTimer = nil
        guard enabled, !paused else { return }
        let interval: TimeInterval = sourceMode == .statusline ? (panelVisible ? 5 : 15) : (panelVisible ? 30 : 60)
        pollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                await self.pollTick()
            }
        }
    }

    private func pollTick() async {
        guard enabled, !paused else { return }
        now = Date()
        if sourceMode == .statusline {
            let modDate = await client.statuslineTimestamp()
            if modDate != lastObservedStatuslineDate || !verified {
                lastObservedStatuslineDate = modDate
                refresh(manual: false)
            } else {
                onDisplayChange?()
            }
        } else {
            refresh(manual: false)
        }
    }

    func pause() {
        guard !paused else { return }
        paused = true
        verified = false
        stopPollingAndTasks()
        now = Date()
        onDisplayChange?()
    }

    func resume() {
        guard paused else { return }
        paused = false
        verified = false
        now = Date()
        guard enabled else { return }
        configurePolling()
        refresh(manual: false)
    }

    func stop() async {
        paused = true
        stopPollingAndTasks()
        started = false
    }

    private func stopPollingAndTasks() {
        configurationEpoch += 1
        pollTimer?.invalidate()
        pollTimer = nil
        refreshTask?.cancel()
        refreshTask = nil
        activeRequest = nil
        isRefreshing = false
        cancelRetry()
    }
}
