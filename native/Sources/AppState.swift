import Foundation
import Combine
import AppKit

enum SettingsTab: String, CaseIterable, Hashable { case accounts, menuBar, appearance, connection, reminders, about }

@MainActor
final class AppState: ObservableObject {
    let appUpdates = AppUpdateController()
    let loginItem = LoginItemController()
    lazy var dualClient: DualClientController = {
        let controller = DualClientController(defaults: defaults)
        controller.profiles = { [weak self] in
            self?.accountEntries.map { ($0.id, $0.state.codexHome, $0.state.verified && !$0.state.isSigningIn && !$0.state.isSigningOut ? $0.state.snapshot?.accountScope : nil) } ?? []
        }
        controller.profileLabel = { [weak self] id in
            guard let self else { return nil }
            let letter = self.tideAvatarLabel(id)
            if let label = self.accountEntries.first(where: { $0.id == id })?.state.snapshot?.accountLabel, !label.isEmpty {
                return "\(letter) · \(label)"
            }
            return letter
        }
        controller.onActiveProfile = { [weak self] id in
            self?.selectedAccountID = id
            self?.syncActiveReminders(force: true)
            self?.removeVerifiedDuplicateLogins()
        }
        controller.cliPath = { [weak self] in self?.preferences.cliPath ?? "" }
        controller.accountScopes = { [weak self] in
            guard let self else { return (nil, nil) }
            return (self.verified ? self.snapshot?.accountScope : nil,
                    self.secondAccount?.verified == true ? self.secondAccount?.snapshot?.accountScope : nil)
        }
        controller.onAccountUncertain = { [weak self] in
            self?.syncActiveReminders(force: true)
            self?.objectWillChange.send()
        }
        controller.onRestartSucceeded = { [weak self] secondary in
            guard let self else { return }
            self.showingSecondAccountDetails = secondary && self.secondAccount != nil
            self.syncActiveReminders(force: true)
            self.displayedAccount.panelOpened()
        }
        return controller
    }()
    private var reminderEntries: [(snapshot: QuotaSnapshot?, verified: Bool)] = []
    private var reminderScope: ResetCreditReminderScope = .activeOnly
    var onReminderDataChange: (() -> Void)?
    private var isDuplicateScope: ((String) -> Bool)?
    private var canDiscardDuplicateLogin: (() -> Bool)?
    var reminderAccount: AppState? {
        if secondAccount == nil && additionalAccounts.isEmpty { return dualClient.activeSecondary ? nil : self }
        if let id = dualClient.activeProfileID {
            guard dualClient.detected else { return nil }
            return accountEntries.first(where: { $0.id == id })?.state
        }
        guard secondAccount != nil else { return dualClient.activeSecondary ? nil : self }
        guard dualClient.detected else { return nil }
        return dualClient.activeSecondary ? secondAccount : self
    }
    private var creditReminderAccounts: [AppState] {
        if reminders.scope == .allAccounts {
            return homeAccounts.map(\.state).filter { !$0.isSigningOut }
        }
        return reminderAccount.map { [$0] } ?? []
    }

    func syncActiveReminders(force: Bool = false) {
        guard codexHome == nil else { onReminderDataChange?(); return }
        if radar.enabled && !paused && !dualClient.isSwitching {
            let now = Date()
            let samples = homeAccounts.compactMap { entry -> RadarSample? in
                let account = entry.state
                guard !account.isSigningOut, account.verified, let snapshot = account.snapshot,
                      let scope = snapshot.accountScope, let bucket = account.bucket,
                      (-60...300).contains(now.timeIntervalSince(snapshot.observedAt)) else { return nil }
                return RadarSample(scope: scope, bucket: bucket, time: snapshot.observedAt,
                                   credits: snapshot.resetCredits?.availableCount, label: tideAvatarLabel(entry.id))
            }
            radar.observe(samples, now: now)
        }
        let entries = creditReminderAccounts.map { (snapshot: $0.snapshot, verified: $0.verified && !paused) }
        guard force || reminderScope != reminders.scope || !entries.elementsEqual(reminderEntries, by: { $0 == $1 }) else { return }
        reminderScope = reminders.scope
        reminderEntries = entries
        reminders.update(entries: entries)
        lowQuotaReminders.check()
        configureCreditCheck()
    }
    private func updateReminderData() {
        if codexHome != nil { onReminderDataChange?() }
        else { syncActiveReminders(force: true) }
    }
    private func recheckDesktopAfterQuotaVerification() {
        guard started, !paused else { return }
        if let confirmedScope = dualClient.confirmedScope, let current = reminderAccount,
           current.verified, let scope = current.snapshot?.accountScope, scope != confirmedScope {
            dualClient.stopDesktopDetection()
            dualClient.detectRunningAccount(force: true)
        } else if !dualClient.detected {
            dualClient.detectRunningAccount()
        }
    }
    private func configureDuplicateLoginChecks(for account: AppState, id: String) {
        account.isDuplicateScope = { [weak self] scope in
            guard let self, !self.dualClient.detected || self.dualClient.activeProfileID != id else { return false }
            return self.dualClient.confirmedScope == scope || self.accountEntries.contains {
                $0.id != id && $0.state.verified && !$0.state.isSigningOut && $0.state.snapshot?.accountScope == scope
            }
        }
        account.canDiscardDuplicateLogin = { [weak self] in
            guard let self else { return false }
            return self.dualClient.mayDiscardInactiveLogin(id)
        }
    }
    private func removeVerifiedDuplicateLogins() {
        guard started else { return }
        let duplicates = duplicateAccountIDs
        for entry in accountEntries where duplicates.contains(entry.id) && entry.state.verified {
            guard let scope = entry.state.snapshot?.accountScope, entry.state.isDuplicateScope?(scope) == true else { continue }
            entry.state.rejectDuplicateLogin()
        }
    }
    private func rejectDuplicateLogin() {
        guard codexHome != nil, canDiscardDuplicateLogin?() == true, !isSigningOut, !isSigningIn else { return }
        invalidateConnection()
        clearAccount()
        isSigningOut = true
        loginMessage = "此账号已登录，正在清除重复登录…"
        lastFailure = .authRequired
        authRecoveryAfter = nil
        let barrier = connectionBarrier
        connectionBarrier = Task { [weak self, client] in
            await barrier?.value
            guard let self else { return }
            defer { isSigningOut = false; onDisplayChange?() }
            do {
                try await client.discardDuplicateLogin()
                loginMessage = "此账号已登录。请登录另一个账号。"
            } catch {
                loginMessage = "此账号已登录，清除重复登录失败。请重新核验后重试。"
            }
        }
    }
    let reminders: ResetCreditReminderController
    let radar: ResetRadarController
    let lowQuotaReminders: LowQuotaReminderController
    @Published var panelHeight: CGFloat = 800
    @Published var settingsTab: SettingsTab = .menuBar
    @Published var activePlatformTab: PanelPlatformTab = .overview {
        didSet {
            guard oldValue != activePlatformTab else { return }
            if activePlatformTab != .codex { accountPickerPresented = false }
            onPanelResize?(nil)
        }
    }
    var effectivePlatformTab: PanelPlatformTab {
        preferences.isAntigravityEnabled ? activePlatformTab : .codex
    }
    let antigravity: AntigravityState
    private var lastCreditDetailsDefault: Bool?
    func applyCreditDetailsDefault(expanded: Bool) {
        guard lastCreditDetailsDefault != expanded else { return }
        lastCreditDetailsDefault = expanded
        resetCreditsExpanded = expanded
    }
    @Published var resetCreditsExpanded = false
    @Published var showingSecondAccountDetails = false {
        didSet {
            guard oldValue != showingSecondAccountDetails else { return }
            onDisplayChange?()
        }
    }
    @Published var accountPickerPresented = false
    @Published var comparisonsExpanded = true
    @Published var pendingSwitchConfirmation: String?
    @Published var managingAccounts = false
    @Published var pendingAccountDeletion: String?
    @Published private(set) var deletingAccountID: String?
    @Published var accountManagementMessage: String?
    @Published private(set) var localAccountRemoved = false
    @Published var selectedAccountID: String? { didSet { onDisplayChange?() } }
    @Published private(set) var additionalAccounts: [String: AppState] = [:]
    @Published private(set) var additionalAccountIDs: [String] = []
    private var tideAvatarSlots: [String: Int] = [:]
    var accountEntries: [(id: String, state: AppState)] {
        (localAccountRemoved ? [] : [("primary", self)]) + (secondAccount.map { [("secondary", $0)] } ?? []) + additionalAccountIDs.compactMap { id in additionalAccounts[id].map { (id, $0) } }
    }
    var expandsCreditDetailsByDefault: Bool { false }
    var showsTokenActivity: Bool { !homeAccounts.isEmpty }
    var duplicateAccountIDs: Set<String> {
        var seen = Set<String>()
        var duplicates = Set<String>()
        let entries = accountEntries
        let active = dualClient.activeProfileID
        for entry in entries.filter({ $0.id == active }) + entries.filter({ $0.id != active }) {
            guard let scope = entry.state.snapshot?.accountScope else { continue }
            if !seen.insert(scope).inserted { duplicates.insert(entry.id) }
        }
        return duplicates
    }
    var homeAccounts: [(id: String, state: AppState)] {
        let duplicates = duplicateAccountIDs
        return orderedAccounts.filter { $0.state.snapshot?.accountScope != nil && !duplicates.contains($0.id) }
    }
    var displayedAccount: AppState {
        let visible = homeAccounts
        if let selectedAccountID, let entry = accountEntries.first(where: { $0.id == selectedAccountID }) {
            if managingAccounts { return entry.state }
            if let scope = entry.state.snapshot?.accountScope,
               let matching = visible.first(where: { $0.state.snapshot?.accountScope == scope }) { return matching.state }
        }
        let legacy = showingSecondAccountDetails ? (secondAccount ?? self) : self
        if managingAccounts || visible.contains(where: { $0.state === legacy }) { return legacy }
        return visible.first?.state ?? self
    }
    /// Browsing another account in the panel never changes the menu bar's source.
    var menuBarAccount: AppState {
        accountEntries.first(where: { $0.id == dualClient.activeProfileID })?.state ?? self
    }
    private func restoreActiveAccountView() {
        let activeID = accountEntries.first(where: { $0.id == dualClient.activeProfileID })?.id
        if selectedAccountID != activeID { selectedAccountID = activeID }
        let secondary = activeID == "secondary"
        if showingSecondAccountDetails != secondary { showingSecondAccountDetails = secondary }
        accountPickerPresented = false
        pendingSwitchConfirmation = nil
    }
    func accountRole(_ id: String) -> String {
        if duplicateAccountIDs.contains(id) { return "重复账号" }
        guard let account = accountEntries.first(where: { $0.id == id })?.state else { return "待登录账号" }
        guard account.snapshot?.accountScope != nil else {
            return dualClient.detected && id == dualClient.activeProfileID ? "主账号" : "待登录账号"
        }
        guard dualClient.detected else { return "已登录" }
        if id == dualClient.activeProfileID { return "主账号" }
        let backups = homeAccounts.filter { $0.id != dualClient.activeProfileID }
        return "备用账号 \( (backups.firstIndex(where: { $0.id == id }) ?? 0) + 1)"
    }
    var orderedBackupAccounts: [(id: String, state: AppState)] {
        accountEntries.enumerated().filter { $0.element.id != dualClient.activeProfileID }
            .sorted { lhs, rhs in
                if lhs.element.state.isPlusAccount != rhs.element.state.isPlusAccount { return lhs.element.state.isPlusAccount }
                return lhs.offset < rhs.offset
            }.map { $0.element }
    }
    var orderedAccounts: [(id: String, state: AppState)] {
        let entries = accountEntries
        return entries.filter { $0.id == dualClient.activeProfileID } + orderedBackupAccounts
    }
    func addAccount(startLogin: Bool = true) {
        guard codexHome == nil else { return }
        if startLogin, dualClient.detected, !dualClient.isSwitching,
           let duplicate = accountEntries.first(where: { $0.id != "primary" && duplicateAccountIDs.contains($0.id)
               && !$0.state.isSigningIn && !$0.state.isSigningOut }) {
            duplicate.state.signInSecondAccount()
            return
        }
        if secondAccount == nil { setSecondAccountEnabled(true); if startLogin { secondAccount?.signInSecondAccount() }; return }
        let id = UUID().uuidString
        additionalAccountIDs.append(id)
        defaults.set(additionalAccountIDs, forKey: "additional-account-ids.v1")
        loadAdditionalAccount(id)
        if startLogin { additionalAccounts[id]?.signInSecondAccount() }
    }
    func canDeleteAccount(_ id: String) -> Bool {
        dualClient.detected && id != dualClient.activeProfileID && !dualClient.isSwitching && deletingAccountID == nil
            && !duplicateAccountIDs.contains(id)
            && accountEntries.contains { $0.id == id && !$0.state.isSigningOut }
    }
    func canSwitchAccount(_ id: String) -> Bool {
        deletingAccountID == nil && !duplicateAccountIDs.contains(id) && dualClient.canSwitchToProfile(id)
    }
    func requestAccountDeletion(_ id: String) {
        guard canDeleteAccount(id) else { return }
        pendingAccountDeletion = id
    }
    func cancelAccountDeletion() { pendingAccountDeletion = nil }
    func confirmAccountDeletion() {
        guard let id = pendingAccountDeletion else { return }
        pendingAccountDeletion = nil
        guard canDeleteAccount(id), let account = accountEntries.first(where: { $0.id == id })?.state else { return }
        deletingAccountID = id
        accountManagementMessage = nil
        account.signOut { [weak self, weak account] success in
            guard let self, let account else { return }
            guard success else {
                self.deletingAccountID = nil
                self.accountManagementMessage = "删除失败，账号已保留，请重试。"
                return
            }
            // Update shared UI/registry synchronously when logout succeeds.
            // Process/notification cleanup must not keep a deleted card on screen.
            do {
                if id != "primary" {
                    account.onSignedOut = nil
                    account.onDisplayChange = nil
                    account.onReminderDataChange = nil
                }
                if id == "primary" {
                    self.localAccountRemoved = true
                    self.defaults.set(true, forKey: "local-account-removed.v1")
                } else if id == "secondary" {
                    self.secondAccount = nil
                    self.defaults.set(false, forKey: "second-account.enabled.v1")
                } else {
                    self.additionalAccounts.removeValue(forKey: id)
                    self.additionalAccountIDs.removeAll { $0 == id }
                    self.defaults.set(self.additionalAccountIDs, forKey: "additional-account-ids.v1")
                    self.tideAvatarSlots.removeValue(forKey: id)
                    self.defaults.set(self.tideAvatarSlots, forKey: "tide.avatar-slots.v1")
                }
                self.selectedAccountID = self.dualClient.activeProfileID
                self.showingSecondAccountDetails = self.selectedAccountID == "secondary"
                self.deletingAccountID = nil
                self.syncActiveReminders(force: true)
                self.onDisplayChange?()
                if id != "primary" { Task { await account.stop() } }
            }
        }
    }
    private func loadAdditionalAccount(_ id: String) {
        guard UUID(uuidString: id) != nil, additionalAccounts[id] == nil else { return }
        if tideAvatarSlots[id] == nil {
            let occupied = Set(tideAvatarSlots.values)
            let slot = (2...max(2, occupied.count + 2)).first { !occupied.contains($0) }!
            tideAvatarSlots[id] = slot
            defaults.set(tideAvatarSlots, forKey: "tide.avatar-slots.v1")
        }
        let home = Self.secondAccountHome.deletingLastPathComponent().appendingPathComponent(id)
        let saved = UserDefaults(suiteName: "com.guoyuming.UsageBar.account." + id)!
        let account = AppState(defaults: saved, client: CodexClient(codexHome: home), reminderCenter: MonitoringOnlyReminderCenter(), codexHome: home)
        account.onSignedOut = { [weak self] in self?.dualClient.profileSignedOut(id) }
        account.preferences = preferences
        configureDuplicateLoginChecks(for: account, id: id)
        account.onDisplayChange = { [weak self] in self?.objectWillChange.send(); self?.onDisplayChange?() }
        account.onReminderDataChange = { [weak self, weak account] in
            self?.syncActiveReminders()
            if account?.verified == true { self?.recheckDesktopAfterQuotaVerification() }
        }
        additionalAccounts[id] = account
        if started { account.start() }
        account.setPanelVisible(panelVisible)
    }
    @Published var isFloatingWidgetPinned = false
    var onToggleFloatingWidget: (() -> Void)?

    var panelContentHeight: CGFloat = 0
    var panelPreferredHeight: CGFloat?
    var panelDragStart: CGFloat?
    var onPanelResize: ((CGFloat?) -> Void)?
    func panelContentMeasured(_ height: CGFloat) {
        guard height.isFinite, height > 0, abs(panelContentHeight - height) > 1 else { return }
        panelContentHeight = height
        onPanelResize?(nil)
    }

    @Published var preferences: Preferences {
        didSet {
            if codexHome == nil {
                AppLocalization.apply(timeZone: preferences.effectiveTimeZoneMode, language: preferences.effectiveAppLanguage)
                if oldValue.effectiveTimeZoneMode != preferences.effectiveTimeZoneMode ||
                    oldValue.effectiveAppLanguage != preferences.effectiveAppLanguage {
                    objectWillChange.send()
                }
            }
            if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: "preferences.v1") }
            if oldValue.refreshMode != preferences.refreshMode { configurePolling() }
            if oldValue.panelFitsScreen != preferences.panelFitsScreen ||
                oldValue.effectiveViewMode != preferences.effectiveViewMode {
                panelPreferredHeight = nil
                onPanelResize?(nil)
            }
            if oldValue.selectedBucket != preferences.selectedBucket { configureResetCheck() }
            if oldValue.cliPath != preferences.cliPath {
                cancelSignIn()
                invalidateConnection()
                clearAccount()
                lastFailure = nil; retryAttempt = 0
                scheduleRefresh(reason: "更换 Codex", delay: 0)
            }
            if let secondAccount, secondAccount.preferences != preferences { secondAccount.preferences = preferences }
            for account in additionalAccounts.values where account.preferences != preferences { account.preferences = preferences }
            if codexHome == nil {
                antigravity.applyPreferences(preferences)
                if !preferences.isAntigravityEnabled && activePlatformTab != .codex {
                    activePlatformTab = .codex
                }
            }
            onDisplayChange?()
        }
    }
    @Published var tokenActivity: TokenActivity?
    @Published var activityError: String?
    @Published var activityUpdatedAt: Date?
    private var activityAttemptAt: Date?
    private(set) var tideHistory: TideQuotaHistory
    @Published var snapshot: QuotaSnapshot?
    @Published var verified = false
    @Published var isRefreshing = false
    @Published var now = Date()
    @Published var lastClientChange: Date? {
        didSet {
            guard lastClientChange != oldValue else { return }
            now = Date()
            scheduleTidePaceExpiry()
            onDisplayChange?()
        }
    }
    @Published private(set) var lastQuotaDropAt: Date? {
        didSet { if lastQuotaDropAt != oldValue { scheduleTidePaceExpiry() } }
    }
    private var previousVerifiedQuota: QuotaSnapshot?
    private var tidePaceExpiry: Task<Void, Never>?
    @Published var lastReason = "启动核验"
    @Published var watchingClient = false
    @Published var cliDraft = ""
    @Published private(set) var secondAccount: AppState?
    @Published private(set) var isSigningIn = false
    @Published private(set) var isSigningOut = false
    var onSignedOut: (() -> Void)?
    @Published private(set) var loginMessage: String?
    private var loginTask: Task<Void, Never>?
    private var loginExpiry: Task<Void, Never>?
    private let codexHome: URL?
    private let loginOpener: (URL) -> Bool
    private let secondaryFactory: (() -> AppState)?
    @Published private(set) var lastFailure: CodexFailure?
    @Published private(set) var lastSuccessfulAt: Date?
    @Published private(set) var nextRetryAt: Date?
    @Published private(set) var paused = false
    var onDisplayChange: (() -> Void)?

    private let defaults: UserDefaults
    private let client: any QuotaClient
    private let recovery: RecoveryPolicy
    private var watcher: ClientLogMonitor?
    private var connectivity: ConnectivityMonitor?
    private var networkAvailable: Bool?
    private var pollTimer: Timer?
    private var clockTimer: Timer?
    private var resetTimer: Timer?
    private var creditCheckTimer: Timer?
    private var scheduledRefresh: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var connectionBarrier: Task<Void, Never>?
    private var activeRequest: UUID?
    private var queuedReason: String?
    private var disconnectDuringRefresh: CodexFailure?
    private var configurationEpoch = 0
    private var accountEpoch = 0
    private var retryAttempt = 0
    private var authRecoveryAfter: Date?
    private var resetKey = ""
    private var resetAttempts = 0
    private var started = false
    private(set) var panelVisible = false
    var quotaPollInterval: TimeInterval { preferences.refreshMode.interval ?? (panelVisible ? 15 : 60) }

    nonisolated static var secondAccountHome: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/CodexUsageBar/accounts/secondary", isDirectory: true)
    }

    func setSecondAccountEnabled(_ enabled: Bool) {
        guard codexHome == nil else { return }
        defaults.set(enabled, forKey: "second-account.enabled.v1")
        if enabled, secondAccount == nil {
            let home = Self.secondAccountHome
            let secondary: AppState
            if let secondaryFactory { secondary = secondaryFactory() }
            else {
                let saved = UserDefaults(suiteName: "com.guoyuming.UsageBar.second-account")!
                secondary = AppState(defaults: saved, client: CodexClient(codexHome: home),
                    reminderCenter: MonitoringOnlyReminderCenter(), codexHome: home)
            }
            secondary.onSignedOut = { [weak self] in self?.dualClient.profileSignedOut("secondary") }
            secondary.preferences = preferences
            configureDuplicateLoginChecks(for: secondary, id: "secondary")
            secondary.onDisplayChange = { [weak self] in self?.objectWillChange.send(); self?.onDisplayChange?() }
            secondary.onReminderDataChange = { [weak self, weak secondary] in
                self?.syncActiveReminders()
                if secondary?.verified == true { self?.recheckDesktopAfterQuotaVerification() }
            }
            secondAccount = secondary
            showingSecondAccountDetails = dualClient.activeSecondary
            if started { secondary.start() }
            secondary.setPanelVisible(panelVisible)
        } else if !enabled, let secondary = secondAccount {
            showingSecondAccountDetails = false
            secondAccount = nil
            secondary.onDisplayChange = nil
            secondary.onReminderDataChange = nil
            Task { await secondary.stop() }
        }
        syncActiveReminders(force: true)
        onDisplayChange?()
    }

    func signInSecondAccount() {
        guard !isSigningIn, !isSigningOut, !paused else { return }
        if codexHome == nil { localAccountRemoved = false; defaults.set(false, forKey: "local-account-removed.v1") }
        invalidateConnection(); clearAccount()
        lastFailure = nil; isSigningIn = true; loginMessage = "正在打开官方登录页面，请选择要登录的账号。"
        onDisplayChange?()
        let epoch = configurationEpoch
        let barrier = connectionBarrier
        loginTask = Task { [weak self, client] in
            guard let self else { return }
            await barrier?.value
            guard !Task.isCancelled, configurationEpoch == epoch, isSigningIn else { return }
            connectionBarrier = nil
            await client.setHandler { [weak self] signal in
                Task { @MainActor in
                    guard let self, self.configurationEpoch == epoch else { return }
                    self.handle(signal)
                }
            }
            do {
                let url = try await client.beginLogin(customPath: preferences.cliPath)
                guard !Task.isCancelled, configurationEpoch == epoch, isSigningIn else { return }
                guard loginOpener(url) else { throw CodexFailure.serviceUnavailable }
                loginMessage = "请在浏览器完成该账号登录。"
                loginExpiry = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(600)) } catch { return }
                    self?.cancelSignIn()
                    self?.loginMessage = "登录等待已超时，请重试。"
                }
            } catch {
                guard configurationEpoch == epoch, !Task.isCancelled else { return }
                isSigningIn = false
                loginMessage = "无法开始官方登录，请检查 Codex 版本或连接后重试。"
                recordFailure(Self.failure(error))
            }
        }
    }

    func signOut(completion: ((Bool) -> Void)? = nil) {
        guard !isSigningOut else { completion?(false); return }
        cancelSignIn()
        invalidateConnection()
        isSigningOut = true
        syncActiveReminders()
        loginMessage = "正在退出登录…"
        let epoch = configurationEpoch
        let barrier = connectionBarrier
        Task { [weak self, client] in
            guard let self else { return }
            var succeeded = false
            defer {
                isSigningOut = false
                syncActiveReminders()
                onDisplayChange?()
                completion?(succeeded)
            }
            await barrier?.value
            guard configurationEpoch == epoch else { return }
            do {
                try await client.logout(customPath: preferences.cliPath)
                guard configurationEpoch == epoch else { return }
                invalidateConnection()
                clearAccount()
                lastFailure = .authRequired
                authRecoveryAfter = nil
                loginMessage = "已退出登录，本地项目、聊天和模型配置已保留。"
                if codexHome == nil { dualClient.profileSignedOut("primary") }
                onSignedOut?()
                succeeded = true
            } catch {
                guard configurationEpoch == epoch else { return }
                loginMessage = "退出登录失败，请检查客户端连接后重试。"
            }
        }
    }

    func cancelSignIn() {
        guard isSigningIn else { return }
        loginTask?.cancel(); loginTask = nil; loginExpiry?.cancel(); loginExpiry = nil
        isSigningIn = false; loginMessage = "已取消登录。"
        invalidateConnection()
        recordFailure(.authRequired)
    }

    func refreshAllAccounts() {
        if codexHome == nil && !paused {
            dualClient.detectRunningAccount(force: true)
            if preferences.isAntigravityEnabled { antigravity.refresh(manual: true) }
        }
        refresh()
        secondAccount?.refresh()
        for account in additionalAccounts.values { account.refresh() }
    }

    init(defaults: UserDefaults = .standard, client: any QuotaClient = CodexClient(), recovery: RecoveryPolicy = RecoveryPolicy(), reminderCenter: any ReminderNotificationCenter = SystemReminderCenter(), codexHome: URL? = nil,
         loginOpener: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }, secondaryFactory: (() -> AppState)? = nil,
         antigravityClient: any AntigravityQuotaClient = AntigravityClient()) {
        precondition(!recovery.retryDelays.isEmpty && recovery.retryDelays.allSatisfy { $0 > 0 && $0.isFinite })
        self.defaults = defaults; self.client = client; self.recovery = recovery
        tideHistory = TideQuotaHistory(defaults: defaults, storageKey: "tide-quota-history.v1")
        self.localAccountRemoved = defaults.bool(forKey: "local-account-removed.v1")
        self.tideAvatarSlots = (defaults.dictionary(forKey: "tide.avatar-slots.v1") as? [String: Int] ?? [:])
            .filter { UUID(uuidString: $0.key) != nil && (2...1_000_000).contains($0.value) }
        self.codexHome = codexHome
        self.loginOpener = loginOpener; self.secondaryFactory = secondaryFactory
        reminders = ResetCreditReminderController(defaults: defaults, center: reminderCenter)
        radar = ResetRadarController(defaults: defaults, center: reminderCenter)
        lowQuotaReminders = LowQuotaReminderController(defaults: defaults, center: reminderCenter)
        let loadedPreferences: Preferences
        if let data = defaults.data(forKey: "preferences.v1"), let saved = try? JSONDecoder().decode(Preferences.self, from: data) { loadedPreferences = saved }
        else { loadedPreferences = Preferences() }
        preferences = loadedPreferences
        if codexHome == nil {
            AppLocalization.apply(timeZone: loadedPreferences.effectiveTimeZoneMode, language: loadedPreferences.effectiveAppLanguage)
        }
        let agPreferences = codexHome == nil ? loadedPreferences : Preferences()
        antigravity = AntigravityState(defaults: defaults, client: antigravityClient, recovery: recovery, preferences: agPreferences)
        reminderScope = reminders.scope
        if !loadedPreferences.isAntigravityEnabled { activePlatformTab = .codex }
        if let data = defaults.data(forKey: "quota-cache.v1") { snapshot = try? JSONDecoder().decode(QuotaSnapshot.self, from: data) }
        if codexHome == nil {
            antigravity.onDisplayChange = { [weak self] in
                self?.objectWillChange.send()
                self?.lowQuotaReminders.check()
                self?.onDisplayChange?()
            }
            lowQuotaReminders.activeAntigravitySnapshot = { [weak self] in
                guard let self, !self.paused, self.preferences.isAntigravityEnabled,
                      self.antigravity.verified, self.antigravity.lastFailure == nil else { return nil }
                return self.antigravity.snapshot
            }
        }
        reminders.onConfigurationChange = { [weak self] in
            guard let self else { return }
            if self.reminderScope != self.reminders.scope {
                self.syncActiveReminders()
                self.objectWillChange.send()
            } else {
                self.configureCreditCheck()
            }
        }
        reminders.onNeedsRefresh = { [weak self] in
            guard let self else { return }
            for account in self.creditReminderAccounts {
                account.scheduleRefresh(reason: "重置卡提醒核验", delay: 0)
            }
        }
        radar.verify = { [weak self] in
            guard let self, !self.paused, !self.dualClient.isSwitching else { return }
            for (index, entry) in self.homeAccounts.enumerated() where !entry.state.isSigningOut {
                entry.state.scheduleRefresh(reason: "Codex 重置核验", delay: 0.2 + Double(index) * 0.25)
            }
        }
        lowQuotaReminders.activeSnapshot = { [weak self] in
            guard let self, !self.paused, !self.dualClient.isSwitching, let account = self.reminderAccount,
                  account.verified, !account.isSigningOut else { return nil }
            return account.snapshot
        }
        lowQuotaReminders.activeBucket = { [weak self] snapshot in
            QuotaPresentation.selectedBucket(snapshot, preferences: self?.preferences ?? Preferences())
        }
        lowQuotaReminders.activeForecast = { [weak self] now in
            guard let self, !self.paused, !self.dualClient.isSwitching, let account = self.reminderAccount else { return nil }
            let recommendation = self.tideRecommendation(for: account).flatMap { entry in
                entry.state.bucket?.primary?.remaining.map {
                    (entry.id, entry.state.snapshot?.accountLabel ?? "备用账号", $0)
                }
            }
            return LowQuotaReminder.forecast(snapshot: account.snapshot, bucket: account.bucket,
                                             projection: account.tideProjection, recommendation: recommendation, now: now)
        }
        lowQuotaReminders.onNeedsRefresh = { [weak self] in
            guard let self else { return }
            self.reminderAccount?.scheduleRefresh(reason: "低额度提醒核验", delay: 0)
            if self.codexHome == nil && self.preferences.isAntigravityEnabled {
                self.antigravity.refresh(manual: false)
            }
        }
    }

    var isPlusAccount: Bool {
        (snapshot?.planType ?? bucket?.planType)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "plus"
    }
    var isFreeAccount: Bool {
        (snapshot?.planType ?? bucket?.planType)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "free"
    }
    var tidePace: TidePace { tidePace(lowThreshold: preferences.tideLowThreshold ?? 20) }

    func tidePace(lowThreshold: Double) -> TidePace {
        var remaining: Double?
        if let window = bucket?.primary, window.windowDurationMins == 300,
           verified, !isSigningOut, !window.isResetPending(at: now) {
            remaining = window.remaining
        }
        if let remaining, remaining < lowThreshold { return .low }
        if !paused, !isSigningOut,
           recentTideActivity.map({ now.timeIntervalSince($0) <= 30 }) == true {
            return .surging
        }
        if let remaining, remaining >= 99.5 { return .full }
        return .calm
    }

    private var recentTideActivity: Date? {
        [lastClientChange, lastQuotaDropAt].compactMap { $0 }.max()
    }

    private func scheduleTidePaceExpiry() {
        tidePaceExpiry?.cancel()
        tidePaceExpiry = nil
        guard !paused, let activity = recentTideActivity else { return }
        let delay = activity.addingTimeInterval(31).timeIntervalSinceNow
        guard delay > 0 else { return }
        tidePaceExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)); try Task.checkCancellation() } catch { return }
            guard let self else { return }
            self.tidePaceExpiry = nil
            self.now = Date()
            self.onDisplayChange?()
        }
    }

    private func recordVerifiedQuotaDrop(_ result: QuotaSnapshot) {
        let previous = previousVerifiedQuota
        previousVerifiedQuota = result
        let currentBucket = QuotaPresentation.selectedBucket(result, preferences: preferences)
        let previousBucket = QuotaPresentation.selectedBucket(previous, preferences: preferences)
        guard let scope = result.accountScope, previous?.accountScope == scope,
              currentBucket?.id == previousBucket?.id,
              result.observedAt >= (previous?.observedAt ?? .distantPast) else {
            lastQuotaDropAt = nil
            return
        }
        func windowChanged(_ current: QuotaWindow?, _ old: QuotaWindow?) -> Bool {
            guard let current, let old,
                  let reset = current.resetDate, reset == old.resetDate,
                  let rem = current.remaining, let oldRem = old.remaining else { return false }
            return rem != oldRem
        }
        if windowChanged(currentBucket?.primary, previousBucket?.primary)
            || windowChanged(currentBucket?.secondary, previousBucket?.secondary) {
            lastQuotaDropAt = result.observedAt
        } else if let prevChange = lastClientChange, result.observedAt.timeIntervalSince(prevChange) <= 20 {
            // Keep surging briefly while client logs are still actively changing.
        } else if lastQuotaDropAt != nil {
            // Quota stabilized on the latest verified poll: return to calm.
            lastQuotaDropAt = nil
        }
    }

    var tideProjection: TideQuotaHistory.Projection? {
        guard verified, !paused, !isSigningOut, lastFailure == nil else { return nil }
        return tideHistory.projection(bucket: bucket, now: now)
    }
    var tideLongTermProjection: TideQuotaHistory.LongTermProjection? {
        guard verified, !paused, !isSigningOut, lastFailure == nil else { return nil }
        return tideHistory.longTermProjection(bucket: bucket, now: now)
    }
    func recordQuotaObservation(_ snapshot: QuotaSnapshot) { tideHistory.record(snapshot) }
    func tideAvatarIndex(_ id: String) -> Int {
        switch id {
        case "primary": 0
        case "secondary": 1
        default: tideAvatarSlots[id] ?? 2
        }
    }
    var bucket: QuotaBucket? { QuotaPresentation.selectedBucket(snapshot, preferences: preferences) }
    var menuTitle: String { QuotaPresentation.menuTitle(snapshot: snapshot, preferences: preferences, verified: verified, now: now) }
    var isStale: Bool { snapshot.map { now.timeIntervalSince($0.observedAt) > QuotaPresentation.staleAfter } ?? false }
    var errorMessage: String? { lastFailure?.localizedDescription }
    var updateStatus: UpdateStatus {
        if paused { return .sleeping }
        if isRefreshing { return .checking }
        if let lastFailure { return .failed(lastFailure) }
        guard verified else { return .waiting }
        if [bucket?.primary, bucket?.secondary].contains(where: { $0?.isResetPending(at: now) == true }) { return .resetPending }
        return isStale ? .stale : .verified
    }
    var statusDetail: String {
        let detail: String
        switch updateStatus {
        case .sleeping: detail = L10n.t("已暂停查询，唤醒后重新核验。", en: "Checks are paused until the Mac wakes.")
        case .checking: detail = L10n.t("正在向服务商核验当前登录账号与额度。", en: "Verifying the active account and quota with the provider.")
        case .waiting: detail = L10n.t("尚未取得当前账号的有效额度，可点击刷新。", en: "Quota for the active account is unavailable. Refresh to check again.")
        case .verified: detail = L10n.t("额度已由服务商确认；其他设备的变化需等下一次核验。", en: "Quota is verified. Changes from other devices appear after the next check.")
        case .stale: detail = L10n.t("超过 5 分钟未成功核验，显示上次记录；菜单栏以 * 标记。", en: "Showing the last verified quota after 5 minutes without a successful check. The menu bar marks it with *.")
        case .resetPending: detail = L10n.t("预计重置时间已到，等待服务商确认，不自动补为 100%。", en: "Reset is due. Waiting for confirmation from the provider.")
        case .failed(let failure): detail = failure.localizedDescription
        }
        if let nextRetryAt {
            let retryTime = AppLocalization.formatDate(nextRetryAt, format: "HH:mm:ss")
            return detail + L10n.t(" 下次自动重试 \(retryTime)。", en: " Next automatic retry at \(retryTime).")
        }
        return detail
    }
    var watchDescription: String {
        if preferences.refreshMode != .followClient { return preferences.refreshMode.title + L10n.t("向服务商核验", en: " quota check") }
        return (watchingClient ? L10n.t("跟随客户端额度变化；", en: "Following client quota changes. ") : L10n.t("未发现本机日志；", en: "Local client logs unavailable. ")) + L10n.t("面板显示时每 15 秒、后台每 60 秒补充核验额度", en: "Checks run every 15 seconds with the panel open and every 60 seconds in the background.")
    }
    var timestampLabel: String {
        if let date = lastSuccessfulAt { return L10n.t("最近成功核验 ", en: "Last verified at ") + QuotaPresentation.time(date) }
        if let date = snapshot?.observedAt { return L10n.t("上次缓存 ", en: "Cached at ") + QuotaPresentation.time(date) + L10n.t("（本次尚未核验）", en: " (unverified this session)") }
        return L10n.t("尚无成功核验记录", en: "No successful checks yet")
    }

    func start() {
        guard !started else { return }
        started = true; paused = false
        if codexHome == nil { radar.start() }
        reminders.start()
        let home = codexHome ?? CodexClient.primaryHome()
        let monitor = ClientLogMonitor(root: home.appendingPathComponent("sessions")) { [weak self] date in
            Task { @MainActor in
                guard let self, self.started, !self.paused else { return }
                if date > (self.lastClientChange ?? .distantPast) { self.lastClientChange = date }
                if self.preferences.refreshMode == .followClient { self.scheduleRefresh(reason: "客户端额度变化", delay: self.recovery.mergeDelay) }
            }
        }
        watcher = monitor; watchingClient = monitor.start()
        let network = ConnectivityMonitor { [weak self] available in Task { @MainActor in self?.networkChanged(available: available) } }
        connectivity = network; network.start()
        configureClock(); configurePolling()
        refresh(reason: "启动核验")
        if codexHome == nil, defaults.bool(forKey: "second-account.enabled.v1") { setSecondAccountEnabled(true) }
        if codexHome == nil {
            additionalAccountIDs = (defaults.stringArray(forKey: "additional-account-ids.v1") ?? []).filter { UUID(uuidString: $0) != nil }
            for id in additionalAccountIDs { loadAdditionalAccount(id) }
            dualClient.detectRunningAccount(force: true)
            antigravity.start()
        }
    }

    private func handle(_ signal: CodexSignal) {
        guard !paused else { return }
        switch signal {
        case .loginCompleted(let success):
            guard isSigningIn else { return }
            isSigningIn = false; loginExpiry?.cancel(); loginExpiry = nil
            loginMessage = success ? "登录完成，正在核验第二账号。" : "登录未完成，请重试。"
            if success { lastFailure = nil; refresh(reason: "登录完成核验") }
            else { recordFailure(.authRequired) }
        case .quotaChanged:
            if preferences.refreshMode == .followClient { scheduleRefresh(reason: "额度变化通知", delay: recovery.mergeDelay) }
        case .accountChanged:
            // App Server also emits account/updated during initialization. Keep
            // this connection alive; invalidate its in-flight data and revalidate
            // on the same connection instead of restarting initialization forever.
            accountEpoch += 1
            clearAccount(preserveTideHistory: true); lastFailure = nil; retryAttempt = 0; cancelRetry()
            resetTimer?.invalidate(); resetTimer = nil
            scheduledRefresh?.cancel(); scheduledRefresh = nil
            if isRefreshing { queuedReason = "登录状态变化" }
            else { scheduleRefresh(reason: "登录状态变化", delay: recovery.mergeDelay) }
            onDisplayChange?()
        case .disconnected(let failure):
            if isSigningIn { isSigningIn = false; loginExpiry?.cancel(); loginMessage = "登录连接已断开，请重新登录。" }
            if isRefreshing { disconnectDuringRefresh = failure }
            else if lastFailure?.canRetry != false { recordFailure(failure) }
        }
    }

    func networkChanged(available: Bool) {
        let previous = networkAvailable
        networkAvailable = available
        guard previous == false, available, !paused else { return }
        if codexHome == nil { radar.networkRestored() }
        guard lastFailure?.canRetry == true, !isRefreshing else { return }
        cancelRetry()
        scheduleRefresh(reason: "网络恢复核验", delay: recovery.mergeDelay)
    }

    func scheduleRefresh(reason: String, delay: TimeInterval) {
        guard !paused, lastFailure?.canRetry != false, nextRetryAt == nil else { return }
        // Debounce the first event rather than postponing indefinitely during a burst.
        guard scheduledRefresh == nil else { return }
        let epoch = configurationEpoch
        scheduledRefresh = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)); try Task.checkCancellation() } catch { return }
            guard let self, epoch == self.configurationEpoch, !self.paused else { return }
            self.scheduledRefresh = nil
            self.refresh(reason: reason)
        }
    }

    func panelOpened() {
        if codexHome == nil && !paused {
            dualClient.detectRunningAccount()
            antigravity.panelOpened()
        }
        secondAccount?.panelOpened()
        for account in additionalAccounts.values { account.panelOpened() }
        guard !isRefreshing, lastFailure?.canRetry != false, nextRetryAt == nil else { return }
        if !verified || snapshot.map({ Date().timeIntervalSince($0.observedAt) > 2 }) != false || activityAttemptAt.map({ Date().timeIntervalSince($0) >= 300 }) != false { refresh(reason: "打开面板核验") }
    }

    func setPanelVisible(_ visible: Bool) {
        if !visible && codexHome == nil { restoreActiveAccountView() }
        guard panelVisible != visible else { return }
        panelVisible = visible
        if codexHome == nil { antigravity.setPanelVisible(visible) }
        secondAccount?.setPanelVisible(visible)
        for account in additionalAccounts.values { account.setPanelVisible(visible) }
        configurePolling()
    }

    func pollQuota(at date: Date = Date()) {
        if codexHome == nil { dualClient.detectRunningAccount() }
        // Login can change in another Codex process without notifying this one.
        // Recreate only the failed auth session, at most once per minute.
        if lastFailure == .authRequired, !paused, !isRefreshing,
           let after = authRecoveryAfter, date >= after {
            invalidateConnection()
            lastFailure = nil
            authRecoveryAfter = nil
            refresh(reason: "重新读取登录状态")
            return
        }
        refresh(reason: preferences.refreshMode == .followClient ? "兜底额度核验" : "定时核验")
    }

    func refresh(reason: String = "手动核验") {
        guard !paused, !isSigningIn, !isSigningOut else { return }
        let manual = reason == "手动核验" || reason == "应用连接设置"
        guard manual || (lastFailure?.canRetry != false && nextRetryAt == nil) else { return }
        if isRefreshing {
            if manual || queuedReason == nil { queuedReason = reason }
            return
        }
        if manual {
            // A different CLI/desktop process may have switched accounts. Do not
            // retry against the old app-server's in-memory authentication.
            invalidateConnection()
            clearAccount(preserveTideHistory: true)
            authRecoveryAfter = nil
        }
        scheduledRefresh?.cancel(); scheduledRefresh = nil
        if manual { cancelRetry(); retryAttempt = 0 }
        isRefreshing = true; lastReason = reason; now = Date(); disconnectDuringRefresh = nil
        onDisplayChange?()
        let epoch = configurationEpoch; let identity = accountEpoch
        let custom = preferences.cliPath; let request = UUID()
        activeRequest = request
        let barrier = connectionBarrier
        refreshTask = Task { [weak self, client] in
            guard let self else { return }
            await barrier?.value
            guard isCurrent(request, epoch: epoch) else { return }
            connectionBarrier = nil
            await client.setHandler { [weak self] signal in
                Task { @MainActor in
                    guard let self, self.configurationEpoch == epoch else { return }
                    self.handle(signal)
                }
            }
            do {
                try Task.checkCancellation()
                if canDiscardDuplicateLogin?() == true {
                    let scope = try? await client.readAccountScope(customPath: custom)
                    guard isCurrent(request, epoch: epoch) else { return }
                    guard identity == accountEpoch else { finishRefresh(request, epoch: epoch); return }
                    if let scope, isDuplicateScope?(scope) == true, canDiscardDuplicateLogin?() == true {
                        rejectDuplicateLogin()
                        return
                    }
                }
                let result = try await client.fetch(customPath: custom)
                guard isCurrent(request, epoch: epoch) else { return }
                guard identity == accountEpoch else { finishRefresh(request, epoch: epoch); return }
                if let scope = result.accountScope, isDuplicateScope?(scope) == true, canDiscardDuplicateLogin?() == true {
                    rejectDuplicateLogin()
                    return
                }
                if snapshot?.accountScope != result.accountScope { tokenActivity = nil; activityUpdatedAt = nil; activityError = nil; activityAttemptAt = nil }
                recordQuotaObservation(result)
                recordVerifiedQuotaDrop(result)
                snapshot = result; verified = true; lastFailure = nil; authRecoveryAfter = nil; lastSuccessfulAt = result.observedAt; now = Date()
                if codexHome != nil { loginMessage = "账号已核验。" }
                updateReminderData()
                if codexHome == nil {
                    recheckDesktopAfterQuotaVerification()
                    removeVerifiedDuplicateLogins()
                }
                configureCreditCheck()
                cancelRetry()
                if result.accountScope != nil, let data = try? JSONEncoder().encode(result) { defaults.set(data, forKey: "quota-cache.v1") }
                configureResetCheck()
                if (reason != "兜底额度核验" || panelVisible), let scope = result.accountScope,
                   manual || activityAttemptAt.map({ Date().timeIntervalSince($0) >= 300 }) != false {
                    activityAttemptAt = Date()
                    do {
                        try Task.checkCancellation()
                        let activity = try await client.fetchUsage(expectedScope: scope)
                        guard isCurrent(request, epoch: epoch) else { return }
                        guard identity == accountEpoch else { finishRefresh(request, epoch: epoch); return }
                        guard snapshot?.accountScope == scope else { finishRefresh(request, epoch: epoch); return }
                        tokenActivity = activity; activityUpdatedAt = Date(); activityError = nil
                    } catch {
                        guard isCurrent(request, epoch: epoch) else { return }
                        guard identity == accountEpoch else { finishRefresh(request, epoch: epoch); return }
                        let failure = Self.failure(error)
                        activityError = failure == .unsupported ? "当前 Codex 不支持官方 Token 活动；额度核验不受影响。" : "官方 Token 活动暂不可用，可点击刷新重试。"
                        if failure == .accountChanged || failure == .authRequired { recordFailure(failure) }
                        else if failure.canRetry { recordFailure(failure, invalidateQuota: false) }
                    }
                }
            } catch {
                guard isCurrent(request, epoch: epoch) else { return }
                guard identity == accountEpoch else { finishRefresh(request, epoch: epoch); return }
                recordFailure(Self.failure(error))
            }
            finishRefresh(request, epoch: epoch)
        }
    }

    private func finishRefresh(_ request: UUID, epoch: Int) {
        guard isCurrent(request, epoch: epoch) else { return }
        isRefreshing = false; activeRequest = nil; refreshTask = nil
        if lastFailure == nil, let failure = disconnectDuringRefresh { recordFailure(failure) }
        disconnectDuringRefresh = nil
        let followup = queuedReason; queuedReason = nil
        if lastFailure == nil { retryAttempt = 0 }
        onDisplayChange?()
        if lastFailure == nil, let followup { scheduleRefresh(reason: followup, delay: recovery.mergeDelay) }
    }

    private func isCurrent(_ request: UUID, epoch: Int) -> Bool {
        !paused && !Task.isCancelled && configurationEpoch == epoch && activeRequest == request
    }

    private static func failure(_ error: Error) -> CodexFailure {
        if let failure = error as? CodexFailure { return failure }
        if let urlError = error as? URLError { return urlError.code == .timedOut ? .timeout : .networkUnavailable }
        return .invalidResponse
    }

    private func recordFailure(_ failure: CodexFailure, invalidateQuota: Bool = true) {
        lastFailure = failure; now = Date()
        authRecoveryAfter = failure == .authRequired ? Date().addingTimeInterval(60) : nil
        if invalidateQuota { verified = false; updateReminderData() }
        resetTimer?.invalidate(); resetTimer = nil
        scheduledRefresh?.cancel(); scheduledRefresh = nil
        queuedReason = nil
        if failure == .authRequired || failure == .accountChanged { clearAccount() }
        if failure.canRetry { scheduleRetry() } else { cancelRetry() }
        onDisplayChange?()
    }

    private func scheduleRetry() {
        guard !paused, retryTask == nil else { return }
        let delay = recovery.delay(at: retryAttempt); retryAttempt = min(retryAttempt + 1, recovery.retryDelays.count - 1)
        nextRetryAt = Date().addingTimeInterval(delay)
        let epoch = configurationEpoch
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)); try Task.checkCancellation() } catch { return }
            guard let self, !self.paused, self.configurationEpoch == epoch else { return }
            self.retryTask = nil; self.nextRetryAt = nil
            self.refresh(reason: "自动恢复核验")
        }
    }

    private func cancelRetry() {
        retryTask?.cancel(); retryTask = nil; nextRetryAt = nil
    }

    private func clearAccount(preserveTideHistory: Bool = false) {
        activityAttemptAt = nil
        if !preserveTideHistory {
            tideHistory.reset()
            previousVerifiedQuota = nil
            lastQuotaDropAt = nil
        }
        verified = false; snapshot = nil; tokenActivity = nil; activityUpdatedAt = nil; activityError = nil; lastSuccessfulAt = nil
        defaults.removeObject(forKey: "quota-cache.v1")
        updateReminderData()
        if codexHome != nil || reminders.scope == .activeOnly {
            creditCheckTimer?.invalidate(); creditCheckTimer = nil
        }
    }

    private func invalidateConnection() {
        configurationEpoch += 1
        scheduledRefresh?.cancel(); scheduledRefresh = nil; cancelRetry()
        refreshTask?.cancel(); refreshTask = nil; activeRequest = nil; isRefreshing = false
        queuedReason = nil; disconnectDuringRefresh = nil
        resetTimer?.invalidate(); resetTimer = nil
        // New requests wait for all older shutdowns; an old task cannot kill a new process.
        let previous = connectionBarrier
        connectionBarrier = Task { [client] in
            await previous?.value
            await client.setHandler { _ in }
            await client.shutdown()
        }
    }

    private func configureClock() {
        clockTimer?.invalidate()
        guard !paused else { clockTimer = nil; return }
        clockTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let date = Date()
                self.now = date
                if self.codexHome == nil { self.antigravity.tick(now: date) }
                self.onDisplayChange?()
            }
        }
    }

    private func configurePolling() {
        pollTimer?.invalidate(); pollTimer = nil
        guard !paused else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: quotaPollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollQuota() }
        }
    }

    private func configureResetCheck() {
        resetTimer?.invalidate(); resetTimer = nil
        guard verified, let bucket, !paused else { return }
        let dates = [bucket.primary?.resetDate, bucket.secondary?.resetDate].compactMap { $0 }
        let key = bucket.id + dates.map { String($0.timeIntervalSince1970) }.joined(separator: "|")
        if resetKey != key { resetKey = key; resetAttempts = 0 }
        let elapsed = dates.contains { $0 <= Date() }
        let next = elapsed && resetAttempts < 3 ? Date().addingTimeInterval(30) : dates.filter { $0 > Date() }.min()
        guard let next else { return }
        resetTimer = Timer.scheduledTimer(withTimeInterval: max(1, next.timeIntervalSinceNow + 1), repeats: false) { [weak self] _ in
            Task { @MainActor in guard let self else { return }; self.resetAttempts += 1; self.refresh(reason: "重置边界核验") }
        }
    }

    private func configureCreditCheck() {
        creditCheckTimer?.invalidate(); creditCheckTimer = nil
        guard reminders.enabled, !paused else { return }
        // Only opt-in reminder users gain periodic checks for cards used elsewhere.
        // Also validate shortly before an upcoming scheduled reminder/expiry.
        let now = Date()
        let boundaries = creditReminderAccounts.flatMap {
            $0.snapshot?.resetCredits?.availableDetails.compactMap(\.expiryDate) ?? []
        }.flatMap {
            [$0.addingTimeInterval(-86430), $0]
        }.filter { $0 > now }
        let interval = max(1, min(900, boundaries.min()?.timeIntervalSince(now) ?? 900))
        creditCheckTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                for account in self.creditReminderAccounts {
                    account.refresh(reason: "重置卡状态核验")
                }
                self.configureCreditCheck()
            }
        }
    }

    func pause() {
        guard !paused else { return }
        secondAccount?.pause(); cancelSignIn()
        for account in additionalAccounts.values { account.pause() }
        if codexHome == nil { radar.pause(); antigravity.pause() }
        paused = true; verified = false; invalidateConnection()
        scheduleTidePaceExpiry()
        if codexHome == nil { dualClient.stopDesktopDetection() }
        updateReminderData()
        creditCheckTimer?.invalidate(); creditCheckTimer = nil
        clockTimer?.invalidate(); clockTimer = nil; pollTimer?.invalidate(); pollTimer = nil
        now = Date(); onDisplayChange?()
    }
    func resume() {
        guard paused else { return }
        paused = false; verified = false; now = Date()
        scheduleTidePaceExpiry()
        secondAccount?.resume()
        for account in additionalAccounts.values { account.resume() }
        if codexHome == nil { radar.start(); antigravity.resume() }
        configureClock(); configurePolling(); scheduleRefresh(reason: "唤醒核验", delay: recovery.wakeDelay)
        if codexHome == nil { dualClient.detectRunningAccount(force: true) }
        onDisplayChange?()
    }
    func stop() async {
        radar.pause()
        if codexHome == nil {
            dualClient.stopDesktopDetection()
            await antigravity.stop()
        }
        cancelSignIn()
        if let secondAccount { await secondAccount.stop() }
        for account in additionalAccounts.values { await account.stop() }
        paused = true; invalidateConnection()
        scheduleTidePaceExpiry()
        watcher?.stop(); watcher = nil; watchingClient = false
        connectivity?.stop(); connectivity = nil
        clockTimer?.invalidate(); clockTimer = nil; pollTimer?.invalidate(); pollTimer = nil
        creditCheckTimer?.invalidate(); creditCheckTimer = nil
        await connectionBarrier?.value
        // Already scheduled local notifications may remain when quitting normally.
        await reminders.flush()
        await lowQuotaReminders.flush()
        connectionBarrier = nil; started = false
    }
}
