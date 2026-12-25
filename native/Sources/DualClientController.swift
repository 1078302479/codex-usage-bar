import AppKit
import Combine
import Darwin
import OSLog

@MainActor
final class DualClientController: ObservableObject {
    struct DesktopBackend: Equatable, Sendable {
        let profileID: String
        let serverPIDs: Set<Int32>
    }
    enum SwitchPhase: Equatable {
        case idle
        case verifying(profileID: String, label: String, launching: Bool)
        case closing(profileID: String, label: String, slow: Bool)
        case launching(profileID: String, label: String)
        case succeeded(profileID: String, label: String, launched: Bool)
    }
    enum DetectionIssue: String {
        case desktopMissing = "找不到 Codex 客户端，请检查安装。"
        case desktopClosed = "Codex 客户端未运行。打开后会自动识别当前账号。"
        case backendUnavailable = "暂时无法识别 Codex 后端，请确认客户端已打开。"
        case unknownProfile = "客户端使用的登录目录未在工具中登记。"
        case loginUnavailable = "Codex 后端没有返回已登录账号，请检查客户端登录。"
        case readFailed = "暂时无法读取 Codex 当前账号。"
    }
    @Published private(set) var message: String?
    @Published private(set) var switchPhase: SwitchPhase = .idle
    var isDesktopClosed: Bool { !detected && detectionIssue == .desktopClosed }
    var isWaitingForSlowClose: Bool {
        if case .closing(_, _, true) = switchPhase { return true }
        return false
    }
    static var root: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CodexUsageBar/account-switch") }
    static var primaryHome: URL { CodexClient.primaryHome() }
    static var profile: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Codex") }
    static func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static func shareSessions(primary: URL, secondary: URL) throws {
        let fm = FileManager.default
        for name in ["sessions", "archived_sessions", "worktrees", "attachments"] {
            let source = primary.appendingPathComponent(name)
            let target = secondary.appendingPathComponent(name)
            try fm.createDirectory(at: source, withIntermediateDirectories: true)
            if let link = try? fm.destinationOfSymbolicLink(atPath: target.path) {
                guard URL(fileURLWithPath: link).resolvingSymlinksInPath() == source.resolvingSymlinksInPath() else { throw CodexFailure.invalidResponse }
                continue
            }
            if fm.fileExists(atPath: target.path) {
                // The primary local workspace is authoritative. Preserve the secondary
                // history as a backup without importing it into the shared workspace.
                try fm.moveItem(at: target, to: secondary.appendingPathComponent(name + ".backup-" + UUID().uuidString))
            }
            try fm.createSymbolicLink(at: target, withDestinationURL: source)
        }
    }
    // Keep provider definitions and model settings available under either login home.
    // Credentials remain in each home's auth.json; preserve any previous secondary config.
    static func shareConfiguration(primary: URL, secondary: URL) throws {
        let fm = FileManager.default
        let source = primary.appendingPathComponent("config.toml")
        let target = secondary.appendingPathComponent("config.toml")
        if let link = try? fm.destinationOfSymbolicLink(atPath: target.path),
           URL(fileURLWithPath: link, relativeTo: secondary).standardizedFileURL == source.standardizedFileURL { return }
        if fm.fileExists(atPath: target.path) || (try? fm.destinationOfSymbolicLink(atPath: target.path)) != nil {
            try fm.moveItem(at: target, to: secondary.appendingPathComponent("config.toml.backup-" + UUID().uuidString))
        }
        // A dangling link is intentional when the primary has no configuration yet.
        try fm.createSymbolicLink(at: target, withDestinationURL: source)
    }
    // New desktop versions also read project state through the backend's CODEX_HOME.
    // Share only local workspace metadata; account UI state and credentials stay isolated.
    static func repairAccountWorkspaceState(home: URL) throws {
        let fm = FileManager.default
        let file = home.appendingPathComponent(".codex-global-state.json")
        guard fm.fileExists(atPath: file.path) else { return }
        let data = try Data(contentsOf: file)
        guard var state = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var accounts = state["electron-account-renderer-state-v1"] as? [String: Any],
              var inactive = accounts["inactive"] as? [String: [String: Any]] else { return }
        let keys = ["local-projects", "selected-project", "project-order", "project-appearances",
                    "app-server-project-id-by-legacy-project-id-by-host", "app-server-projects-migration-by-host",
                    "sidebar-project-thread-orders", "thread-project-assignments", "thread-project-membership-host-ids",
                    "thread-writable-roots", "thread-workspace-root-hints", "projectless-thread-ids",
                    "thread-projectless-output-directories", "pinned-thread-ids", "app-server-migrated-pinned-thread-ids-by-host"]
        // The current local state is authoritative, including an empty project list.
        // Never restore or merge another account's cached projects or conversations.
        for (owner, var entry) in inactive {
            var globals = entry["globals"] as? [String: Any] ?? [:]
            for key in keys { globals[key] = state[key] }
            entry["globals"] = globals
            inactive[owner] = entry
        }
        accounts["inactive"] = inactive
        state["electron-account-renderer-state-v1"] = accounts
        if (state as NSDictionary).isEqual(to: try JSONSerialization.jsonObject(with: data) as! [String: Any]) { return }
        try fm.copyItem(at: file, to: home.appendingPathComponent(".codex-global-state.json.workspace-backup-" + UUID().uuidString))
        let updated = try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])
        try updated.write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    static func syncWorkspaceState(primary: URL, secondary: URL) throws {
        let fm = FileManager.default
        let name = ".codex-global-state.json"
        let source = primary.appendingPathComponent(name)
        guard fm.fileExists(atPath: source.path) else { return }
        let target = secondary.appendingPathComponent(name)
        guard let original = try JSONSerialization.jsonObject(with: Data(contentsOf: source)) as? [String: Any] else {
            throw CodexFailure.invalidResponse
        }
        var result: [String: Any] = [:]
        let existing = fm.fileExists(atPath: target.path) ? try Data(contentsOf: target) : nil
        if let existing {
            guard let value = try JSONSerialization.jsonObject(with: existing) as? [String: Any] else { throw CodexFailure.invalidResponse }
            result = value
        }
        let keys = ["local-projects", "selected-project", "project-order", "project-appearances",
                    "sidebar-project-thread-orders", "thread-project-assignments", "thread-project-membership-host-ids",
                    "thread-writable-roots", "thread-workspace-root-hints", "projectless-thread-ids",
                    "thread-projectless-output-directories", "pinned-thread-ids", "app-server-migrated-pinned-thread-ids-by-host"]
        for key in keys {
            result[key] = original[key]
        }
        for key in ["app-server-project-id-by-legacy-project-id-by-host", "app-server-projects-migration-by-host"] {
            result.removeValue(forKey: key)
            if var hosts = original[key] as? [String: Any] {
                if let state = hosts["local:" + primary.path] { hosts["local:" + secondary.path] = state }
                result[key] = hosts
            }
        }
        let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
        if let existing, let old = try JSONSerialization.jsonObject(with: existing) as? NSDictionary,
           old.isEqual(to: result) { return }
        if fm.fileExists(atPath: target.path) {
            try fm.copyItem(at: target, to: secondary.appendingPathComponent(name + ".workspace-backup-" + UUID().uuidString))
        }
        try data.write(to: target, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    }
    static func prepareLauncher(cliPath: String, home: URL, profileID: String,
                                primary: URL = primaryHome, launcherRoot: URL = root) throws -> URL {
        let cli = try CodexClient.discover(custom: cliPath)
        let fm = FileManager.default
        for folder in [launcherRoot, home] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try shareConfiguration(primary: primary, secondary: home)
        try shareSessions(primary: primary, secondary: home)
        try syncWorkspaceState(primary: primary, secondary: home)
        let launcher = launcherRoot.appendingPathComponent("codex-" + profileID)
        let sqliteOverride = quote("sqlite_home=\"" + primary.path + "\"")
        let source = """
        #!/bin/sh
        unset OPENAI_API_KEY CODEX_API_KEY CODEX_ACCESS_TOKEN CODEX_APP_SERVER_WS_URL
        export CODEX_HOME=\(quote(home.path))
        exec \(quote(cli)) -c 'cli_auth_credentials_store="file"' -c \(sqliteOverride) "$@"

        """
        try source.write(to: launcher, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcher.path)
        return launcher
    }
    private let defaults: UserDefaults
    var profiles: (() -> [(id: String, home: URL?, scope: String?)])?
    var profileLabel: ((String) -> String?)?
    var onActiveProfile: ((String) -> Void)?
    @Published private(set) var activeProfileID: String?
    private var activeScope: String?
    private var forceTerminateRequested = false
    private var pendingSwitchBundleID: String?
    private var clearSuccessTask: Task<Void, Never>?
    var confirmedScope: String? { detected ? activeScope : nil }
    func mayDiscardInactiveLogin(_ id: String) -> Bool {
        guard !isSwitching else { return false }
        if detected { return activeProfileID != id }
        guard let bundleID = Bundle(url: URL(fileURLWithPath: "/Applications/ChatGPT.app"))?.bundleIdentifier else { return true }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }
    @Published var targetProfileID = "primary"
    var accountScopes: (() -> (primary: String?, secondary: String?))?
    var cliPath: (() -> String)?
    var onAccountUncertain: (() -> Void)?
    var onRestartSucceeded: ((Bool) -> Void)?
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selectedSecondary = defaults.bool(forKey: "execution-account.secondary.v1")
        activeSecondary = selectedSecondary
        activeProfileID = defaults.string(forKey: "execution-account.profile.v1") ?? (selectedSecondary ? "secondary" : "primary")
    }
    @Published private(set) var detected = false
    @Published private(set) var detectionIssue: DetectionIssue?
    @Published private(set) var detecting = false
    private var lastDetection = Date.distantPast
    private var detectionTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var retriesRemaining = 3
    private var confirmedBackend: DesktopBackend?
    private var firstReadFailureAt: Date?
    private var detectionGeneration = 0
    private static let detectionLog = Logger(subsystem: "com.guoyuming.UsageBar", category: "DesktopAccount")
    nonisolated static func detectBackend(processList: String, desktopPIDs: Set<Int32>,
                                          codexHome: (Int32) throws -> String?) -> DesktopBackend? {
        let rows = processList.split(separator: "\n").compactMap { line -> (Int32, Int32, String)? in
            let parts = line.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 3, let pid = Int32(parts[0]), let parent = Int32(parts[1]) else { return nil }
            return (pid, parent, String(parts[2]))
        }
        var descendants = desktopPIDs
        for _ in 0..<12 {
            let before = descendants.count
            for (pid, parent, _) in rows where descendants.contains(parent) { descendants.insert(pid) }
            if descendants.count == before { break }
        }
        let candidates = rows.filter { row in
            guard descendants.contains(row.0), let executableEnd = row.2.range(of: "/codex ")?.upperBound else { return false }
            return row.2[executableEnd...].split(whereSeparator: \.isWhitespace).contains("app-server")
        }
        let serverIDs = Set(candidates.map { $0.0 })
        let parents = Dictionary(rows.map { ($0.0, $0.1) }, uniquingKeysWith: { first, _ in first })
        // Tools launched inside a chat may themselves spawn quota app-servers.
        // Only the outermost desktop backend identifies the client's login.
        let servers = candidates.filter { server in
            var parent = server.1
            var visited = Set<Int32>()
            while parent > 0 && visited.insert(parent).inserted {
                if serverIDs.contains(parent) { return false }
                parent = parents[parent] ?? 0
            }
            return true
        }
        guard !servers.isEmpty else { return nil }
        let primary = CodexClient.primaryHome().standardizedFileURL.path
        let accounts = AppState.secondAccountHome.deletingLastPathComponent().standardizedFileURL.path
        let identities = try? Set(servers.map { server -> String in
            guard let path = try codexHome(server.0), !path.isEmpty else { return "primary" }
            let home = URL(fileURLWithPath: path).standardizedFileURL
            if home.path == primary { return "primary" }
            let id = home.lastPathComponent
            guard home.deletingLastPathComponent().path == accounts,
                  id == "secondary" || UUID(uuidString: id) != nil else { throw CodexFailure.invalidResponse }
            return id
        })
        guard let identities, identities.count == 1, let profileID = identities.first else { return nil }
        return DesktopBackend(profileID: profileID, serverPIDs: Set(servers.map { $0.0 }))
    }

    nonisolated static func readCodexHome(pid: Int32) throws -> String? {
        // Read only the chosen backend. Unlike the printable ps output, the
        // kernel's NUL-separated entries preserve spaces and distinguish argv from env.
        var query = [CTL_KERN, KERN_PROCARGS2, pid]
        let count = u_int(query.count)
        let headerSize = MemoryLayout<Int32>.size
        var size = 0
        guard sysctl(&query, count, nil, &size, nil, 0) == 0, size > headerSize else {
            throw CodexFailure.invalidResponse
        }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, count, &buffer, &size, nil, 0) == 0, size > headerSize else {
            throw CodexFailure.invalidResponse
        }
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        let bytes = buffer.prefix(size)
        // The header is followed by the executable path, padding, argc strings, then env.
        guard argc > 0, let executableEnd = bytes[headerSize...].firstIndex(of: 0),
              var cursor = bytes[executableEnd...].firstIndex(where: { $0 != 0 }) else {
            throw CodexFailure.invalidResponse
        }
        for _ in 0..<argc {
            guard let end = bytes[cursor...].firstIndex(of: 0) else { throw CodexFailure.invalidResponse }
            cursor = end + 1
        }
        let environment = bytes[cursor...].split(separator: 0)
        guard environment.first?.contains(UInt8(ascii: "=")) == true else { throw CodexFailure.invalidResponse }
        let prefix = "CODEX_HOME=".utf8
        return environment.first(where: { $0.starts(with: prefix) })
            .map { String(decoding: $0.dropFirst(prefix.count), as: UTF8.self) }
    }
    nonisolated static let desktopPath = "/Applications/ChatGPT.app"
    private static func desktopPIDs(bundleID: String) -> Set<Int32> {
        Set(NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier))
    }
    nonisolated private static func readBackend(desktopPIDs: Set<Int32>) async -> DesktopBackend? {
        await Task.detached(priority: .utility) {
            let process = Process(); let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/ps")
            process.arguments = ["-ww", "-axo", "pid=,ppid=,command="]
            process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return detectBackend(processList: String(decoding: data, as: UTF8.self), desktopPIDs: desktopPIDs, codexHome: readCodexHome)
        }.value
    }
    func stopDesktopDetection() {
        detectionGeneration += 1
        detectionTask?.cancel(); detectionTask = nil
        retryTask?.cancel(); retryTask = nil
        detecting = false
        lastDetection = .distantPast
        clearConfirmedLogin()
        detectionIssue = nil
    }
    func desktopProcessChanged() {
        guard !isSwitching else { return }
        stopDesktopDetection()
        detectRunningAccount(force: true)
    }
    func detectRunningAccount(force: Bool = false) {
        guard !isSwitching, !detecting, force || Date().timeIntervalSince(lastDetection) >= 2 else { return }
        retryTask?.cancel(); retryTask = nil
        if force { retriesRemaining = 3 }
        lastDetection = Date()
        guard let bundleID = Bundle(url: URL(fileURLWithPath: Self.desktopPath))?.bundleIdentifier else {
            reportDetectionIssue(.desktopMissing); return
        }
        let pids = Self.desktopPIDs(bundleID: bundleID)
        guard !pids.isEmpty else { reportDetectionIssue(.desktopClosed); return }
        detecting = true
        let generation = detectionGeneration
        detectionTask = Task {
            defer {
                if generation == detectionGeneration {
                    detecting = false
                    detectionTask = nil
                }
            }
            let backend = await Self.readBackend(desktopPIDs: pids)
            guard !isSwitching, generation == detectionGeneration else { return }
            guard let backend, Self.desktopPIDs(bundleID: bundleID) == pids else {
                reportDetectionIssue(.backendUnavailable, retry: true); return
            }
            if confirmedBackend != nil && confirmedBackend != backend { clearConfirmedLogin() }
            let profile = profiles?().first { $0.id == backend.profileID }
            let id = backend.profileID
            guard profiles == nil || (profile != nil && (id == "primary" || id == "secondary" || profile?.home != nil)) else {
                reportDetectionIssue(.unknownProfile); return
            }
            let probeHome = profile?.home ?? (id == "secondary" ? AppState.secondAccountHome : nil)
            let probe = CodexClient(requestTimeout: 4, codexHome: probeHome)
            defer { Task { await probe.shutdown() } }
            let identity: Result<String?, Error>
            do { identity = .success(try await probe.readAccountScope(customPath: Self.desktopPath)) }
            catch { identity = .failure(error) }
            let sameBackend = await Self.readBackend(desktopPIDs: pids) == backend
            guard !isSwitching, generation == detectionGeneration else { return }
            guard sameBackend, Self.desktopPIDs(bundleID: bundleID) == pids else {
                reportDetectionIssue(.backendUnavailable, retry: true); return
            }
            let scope: String
            switch identity {
            case .success(let value?):
                scope = value
            case .success(nil), .failure(CodexFailure.authRequired):
                reportDetectionIssue(.loginUnavailable, retry: true); return
            case .failure:
                reportDetectionIssue(.readFailed, backend: backend, retry: true); return
            }
            if profiles != nil {
                guard profiles?().contains(where: { $0.id == id }) == true else {
                    reportDetectionIssue(.unknownProfile); return
                }
                _ = confirmDesktopLogin(profileID: id, scope: scope, backend: backend)
                return
            }
            let scopes = accountScopes?()
            guard let matched = Self.matchAccount(scope: scope, primary: scopes?.primary, secondary: scopes?.secondary) else {
                reportDetectionIssue(.unknownProfile); return
            }
            acceptDetectedAccount(matched)
        }
    }
    private func clearConfirmedLogin() {
        activeScope = nil
        confirmedBackend = nil
        firstReadFailureAt = nil
        if detected {
            detected = false
            onAccountUncertain?()
        }
    }
    func reportDetectionIssue(_ issue: DetectionIssue, backend: DesktopBackend? = nil, retry: Bool = false) {
        if detectionIssue != issue { Self.detectionLog.notice("Desktop account check: \(issue.rawValue, privacy: .public)") }
        detectionIssue = issue
        // An RPC failure on the same running backend can be transient. Keep the
        // last live confirmation briefly, but never carry it across a restart.
        let now = Date()
        if issue == .readFailed && firstReadFailureAt == nil { firstReadFailureAt = now }
        let keepConfirmation = issue == .readFailed && retry && retriesRemaining > 0 && backend != nil && backend == confirmedBackend
            && firstReadFailureAt.map { now.timeIntervalSince($0) < 15 } == true
        if !keepConfirmation { clearConfirmedLogin() }
        retryTask?.cancel(); retryTask = nil
        guard retry, retriesRemaining > 0 else { return }
        retriesRemaining -= 1
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.detectRunningAccount()
        }
    }
    // The live identity is read from the home identified by the running backend.
    // Quota snapshots in other homes may be stale or contain the same login.
    @discardableResult
    func confirmDesktopLogin(profileID: String, scope: String, backend: DesktopBackend? = nil) -> Bool {
        guard profiles?().contains(where: { $0.id == profileID }) == true else { return false }
        let changed = !detected || activeProfileID != profileID || activeScope != scope
        confirmedBackend = backend
        firstReadFailureAt = nil
        detectionIssue = nil
        retriesRemaining = 3
        activeScope = scope
        activeProfileID = profileID
        defaults.set(profileID, forKey: "execution-account.profile.v1")
        activeSecondary = profileID != "primary"
        detected = true
        if changed {
            Self.detectionLog.notice("Desktop login verified from the running backend's home")
            onActiveProfile?(profileID)
        }
        return true
    }
    @discardableResult
    func confirmProfile(scope: String?, preferredProfileID: String? = nil) -> Bool {
        guard let scope else { return false }
        let matches = (profiles?() ?? []).filter { $0.scope == scope }
        // The same login can be saved in multiple monitoring profiles. The desktop
        // backend identifies its login home; accept that hint only after its live
        // account/read identity matches the profile's independently verified scope.
        let match: (id: String, home: URL?, scope: String?)?
        if matches.count == 1 { match = matches.first }
        else if let preferredProfileID { match = matches.first { $0.id == preferredProfileID } }
        else { match = nil }
        guard let match else { return false }
        return confirmDesktopLogin(profileID: match.id, scope: scope)
    }
    nonisolated static func matchAccount(scope: String?, primary: String?, secondary: String?) -> Bool? {
        guard let scope else { return nil }
        let matchesPrimary = scope == primary
        let matchesSecondary = scope == secondary
        guard matchesPrimary != matchesSecondary else { return nil }
        return matchesSecondary
    }
    func acceptDetectedAccount(_ result: Bool) {
        let changed = activeSecondary != result || !detected
        detectionIssue = nil
        retriesRemaining = 3
        detected = true; activeSecondary = result
        activeProfileID = result ? "secondary" : "primary"
        if changed {
            selectedSecondary = result
            defaults.set(result, forKey: "execution-account.secondary.v1")
            onRestartSucceeded?(result)
        }
    }
    func restartSucceeded(secondary: Bool, label: String) {
        activeScope = nil
        selectedSecondary = secondary
        activeSecondary = secondary
        activeProfileID = secondary ? "secondary" : "primary"
        detected = false
        defaults.set(secondary, forKey: "execution-account.secondary.v1")
        lastOpened = label
        onRestartSucceeded?(secondary)
    }
    @Published private(set) var activeSecondary = false
    var orderedSecondary: [Bool] { activeSecondary ? [true, false] : [false, true] }
    @Published var selectedSecondary = false
    @Published private(set) var isSwitching = false
    @Published private(set) var lastOpened: String?
    func switchToOtherAccount(cliPath: String) {
        guard detected, !isSwitching else { return }
        selectedSecondary = !activeSecondary
        switchAndRestart(cliPath: cliPath)
    }
    func profileSignedOut(_ id: String) {
        if activeProfileID == id {
            stopDesktopDetection()
            detectionIssue = .loginUnavailable
        }
    }
    func canLaunchDirectly(_ id: String) -> Bool {
        let entries = profiles?() ?? []
        guard isDesktopClosed, !isSwitching,
              let scope = entries.first(where: { $0.id == id })?.scope,
              entries.first(where: { $0.scope == scope })?.id == id else { return false }
        return true
    }
    func canSwitchToProfile(_ id: String) -> Bool {
        if canLaunchDirectly(id) { return true }
        let entries = profiles?() ?? []
        guard detected, !isSwitching, id != activeProfileID, let activeScope,
              let scope = entries.first(where: { $0.id == id })?.scope, scope != activeScope,
              entries.first(where: { $0.scope == scope })?.id == id else { return false }
        let current = entries.first { $0.id == activeProfileID }?.scope
        return current == nil || current == activeScope
    }
    func activateDesktopClient() {
        let bundleID = pendingSwitchBundleID ?? Bundle(url: URL(fileURLWithPath: Self.desktopPath))?.bundleIdentifier
        guard let bundleID else { return }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) where !app.isTerminated {
            _ = app.activate(options: [.activateAllWindows])
        }
    }
    func forceRestartPendingSwitch() {
        guard isSwitching else { return }
        forceTerminateRequested = true
        guard let bundleID = pendingSwitchBundleID else { return }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) where !app.isTerminated {
            _ = app.forceTerminate()
        }
    }
    func dismissSwitchStatus() {
        clearSuccessTask?.cancel(); clearSuccessTask = nil
        if case .succeeded = switchPhase { switchPhase = .idle }
        if !isSwitching { message = nil }
    }
    func switchToProfile(_ id: String, cliPath: String) {
        guard canSwitchToProfile(id) else { return }
        targetProfileID = id
        selectedSecondary = id != "primary"
        switchAndRestart(cliPath: cliPath)
    }
    private func switchAndRestart(cliPath: String) {
        guard !isSwitching else { return }
        let profileID = profiles == nil ? (selectedSecondary ? "secondary" : "primary") : targetProfileID
        let useSecondary = profileID != "primary"
        let expectedScope = profiles?().first(where: { $0.id == profileID })?.scope
        let label = profileLabel?(profileID) ?? (useSecondary ? L10n.t("备用账号", en: "Backup account") : L10n.t("主账号", en: "Primary account"))
        let directLaunch = isDesktopClosed
        retryTask?.cancel(); retryTask = nil
        clearSuccessTask?.cancel(); clearSuccessTask = nil
        forceTerminateRequested = false
        message = nil
        isSwitching = true
        switchPhase = .verifying(profileID: profileID, label: label, launching: directLaunch)
        Task {
            defer {
                isSwitching = false
                forceTerminateRequested = false
                pendingSwitchBundleID = nil
                if case .succeeded = switchPhase {} else { switchPhase = .idle }
                desktopProcessChanged()
            }
            do {
                let app = URL(fileURLWithPath: Self.desktopPath)
                guard let bundle = Bundle(url: app), let bundleID = bundle.bundleIdentifier else { throw CodexFailure.missingCLI }
                pendingSwitchBundleID = bundleID
                let home = profiles?().first(where: { $0.id == profileID })?.home ?? (useSecondary ? AppState.secondAccountHome : Self.primaryHome)
                // Verify the intended native login locally before closing any window.
                let check = CodexClient(requestTimeout: 6, codexHome: useSecondary ? home : nil)
                let verifiedScope: String?
                do { verifiedScope = try await check.readAccountScope(customPath: cliPath); await check.shutdown() }
                catch { await check.shutdown(); throw error }
                guard let scope = verifiedScope else { throw CodexFailure.authRequired }
                let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                let launchingWithoutClose = apps.isEmpty
                if profiles != nil {
                    guard scope == expectedScope,
                          profiles?().first(where: { $0.id == profileID })?.scope == scope else {
                        message = L10n.t("所选账号登录已变化，请重新核验后再切换。", en: "The selected account's login changed. Verify it before switching.")
                        return
                    }
                    if !launchingWithoutClose {
                        guard detected, scope != activeScope else {
                            message = L10n.t("所选账号与当前登录相同，或客户端状态已变化，请重新核验后再切换。", en: "The selected account matches the active login or client state changed. Verify before switching.")
                            return
                        }
                    }
                }
                if !apps.isEmpty {
                    switchPhase = .closing(profileID: profileID, label: label, slow: false)
                    for running in apps { _ = running.terminate() }
                    for tick in 0..<150 {
                        if apps.allSatisfy({ $0.isTerminated }) { break }
                        if forceTerminateRequested {
                            for running in apps where !running.isTerminated { _ = running.forceTerminate() }
                        } else if tick == 30 {
                            switchPhase = .closing(profileID: profileID, label: label, slow: true)
                        }
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    guard apps.allSatisfy({ $0.isTerminated }) else {
                        message = L10n.t("客户端尚未退出，请处理未保存内容后重试。", en: "The client did not quit in time. Save your work and try again.")
                        return
                    }
                }
                switchPhase = .launching(profileID: profileID, label: label)
                try Self.repairAccountWorkspaceState(home: Self.primaryHome)
                let wrapper: URL
                if useSecondary { wrapper = try Self.prepareLauncher(cliPath: cliPath, home: home, profileID: profileID) }
                else { wrapper = URL(fileURLWithPath: try CodexClient.discover(custom: cliPath)) }
                // Keep desktop workspace state on the original home; only the child login differs.
                try FileManager.default.createDirectory(at: Self.profile, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                process.arguments = ["-n", "--env", "CODEX_HOME=" + Self.primaryHome.path,
                    "--env", "CODEX_CLI_PATH=" + wrapper.path, "--env", "CODEX_APP_SERVER_FORCE_CLI=1",
                    "--env", "CODEX_APP_SERVER_WS_URL=", "--env", "OPENAI_API_KEY=", "--env", "CODEX_API_KEY=", "--env", "CODEX_ACCESS_TOKEN=",
                    "--env", "CODEX_ELECTRON_USER_DATA_PATH=",
                    app.path]
                let exit: Int32 = try await withCheckedThrowingContinuation { continuation in
                    process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                    do { try process.run() } catch { continuation.resume(throwing: error) }
                }
                guard exit == 0 else { throw CodexFailure.processStopped }
                restartSucceeded(secondary: useSecondary, label: label)
                activeProfileID = profileID
                defaults.set(profileID, forKey: "execution-account.profile.v1")
                onActiveProfile?(profileID)
                switchPhase = .succeeded(profileID: profileID, label: label, launched: launchingWithoutClose)
                message = launchingWithoutClose
                    ? L10n.t("已按所选账号启动，请在客户端核对 Codex 账号。", en: "Launched with the selected account. Verify it in the client.")
                    : L10n.t("已按所选账号重启，请在客户端核对 Codex 账号。", en: "Restarted with the selected account. Verify it in the client.")
                let successPhase = switchPhase
                scheduleSuccessDismiss(for: successPhase)
            } catch {
                message = L10n.t("切换未完成，请先核验所选账号登录，并检查 Codex 路径。", en: "Switch failed. Verify the selected account login and check the Codex path.")
            }
        }
    }

    private func scheduleSuccessDismiss(for phase: SwitchPhase) {
        clearSuccessTask?.cancel()
        clearSuccessTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard let self, self.switchPhase == phase else { return }
            self.switchPhase = .idle
        }
    }
}
