import Foundation

protocol AntigravityQuotaClient: Sendable {
    func fetch(mode: AntigravityDataSourceMode, customCLIPath: String) async throws -> AntigravitySnapshot
    func statuslineTimestamp() async -> Date?
}

actor AntigravityClient: AntigravityQuotaClient {
    private let requestTimeout: TimeInterval
    private let statuslineFile: URL

    init(requestTimeout: TimeInterval = 35, statuslineFile: URL = AntigravityClient.defaultStatuslineFileURL) {
        precondition(requestTimeout > 0 && requestTimeout.isFinite)
        self.requestTimeout = requestTimeout
        self.statuslineFile = statuslineFile
    }

    static var supportDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/CodexUsageBar/antigravity", isDirectory: true)
    }

    static var defaultStatuslineFileURL: URL {
        supportDirectory.appendingPathComponent("statusline-latest.json")
    }

    static var statuslineBridgeScriptURL: URL {
        supportDirectory.appendingPathComponent("statusline-bridge.sh")
    }

    static func ensureStatuslineBridgeScript() throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        let target = defaultStatuslineFileURL.path
        let scriptURL = statuslineBridgeScriptURL
        let script = """
        #!/bin/sh
        # CodexUsageBar Antigravity statusline bridge (read-only snapshot forwarder)
        set -eu
        TARGET='\(target.replacingOccurrences(of: "'", with: "'\\''"))'
        TMP="${TARGET}.tmp.$$"
        cat > "$TMP"
        mv -f "$TMP" "$TARGET"
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        return scriptURL
    }

    static func statuslineConfigureCommand() -> String {
        let path = (try? ensureStatuslineBridgeScript().path) ?? statuslineBridgeScriptURL.path
        return "/statusline \(path)"
    }

    static func discoverCLI(custom: String) throws -> String {
        let fm = FileManager.default
        func executableFile(_ path: String) -> Bool {
            var isDirectory: ObjCBool = false
            return fm.fileExists(atPath: path, isDirectory: &isDirectory)
                && !isDirectory.boolValue && fm.isExecutableFile(atPath: path)
        }
        let trimmed = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            if trimmed.lowercased().hasSuffix(".app") {
                let bundle = URL(fileURLWithPath: trimmed)
                let candidates = [
                    "Contents/Resources/app/bin/agy",
                    "Contents/Resources/bin/agy",
                    "Contents/Resources/agy",
                    "Contents/MacOS/agy"
                ].map { bundle.appendingPathComponent($0).path }
                guard let found = candidates.first(where: executableFile) else { throw AntigravityFailure.missingCLI }
                return found
            }
            guard executableFile(trimmed) else { throw AntigravityFailure.missingCLI }
            return trimmed
        }
        let home = fm.homeDirectoryForCurrentUser.path
        let known = [
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            home + "/.local/bin/agy",
            home + "/.antigravity/bin/agy",
            "/Applications/Antigravity.app/Contents/Resources/app/bin/agy",
            "/Applications/Antigravity.app/Contents/Resources/agy"
        ]
        let pathEntries = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":").map { "\($0)/agy" }
        guard let found = (pathEntries + known).first(where: executableFile) else {
            throw AntigravityFailure.missingCLI
        }
        return found
    }

    func statuslineTimestamp() -> Date? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: statuslineFile.path) else {
            return nil
        }
        return attrs[.modificationDate] as? Date
    }

    func fetch(mode: AntigravityDataSourceMode, customCLIPath: String) async throws -> AntigravitySnapshot {
        switch mode {
        case .cli:
            return try await fetchViaCLI(customPath: customCLIPath)
        case .statusline:
            return try fetchViaStatusline()
        }
    }

    private func fetchViaStatusline() throws -> AntigravitySnapshot {
        let fm = FileManager.default
        guard fm.fileExists(atPath: statuslineFile.path) else {
            throw AntigravityFailure.statuslineWaiting
        }
        let data: Data
        do {
            data = try Data(contentsOf: statuslineFile)
        } catch {
            throw AntigravityFailure.statuslineWaiting
        }
        guard !data.isEmpty else { throw AntigravityFailure.statuslineWaiting }
        let observedAt = statuslineTimestamp() ?? Date()
        return try AntigravityParser.parseStatuslineJSON(data, observedAt: observedAt)
    }

    private func fetchViaCLI(customPath: String) async throws -> AntigravitySnapshot {
        try Task.checkCancellation()
        let executable = try Self.discoverCLI(custom: customPath)
        let result = try await runProcess(executable: executable, arguments: ["-p", "/usage", "--output-format", "json", "--print-timeout", "30s"])
        if result.exitCode != 0 {
            let combined = (result.stderr + "\n" + result.stdout).lowercased()
            if combined.contains("login") || combined.contains("auth") || combined.contains("sign in") {
                throw AntigravityFailure.authRequired
            }
            if combined.contains("timeout") || combined.contains("network") || combined.contains("unavailable") {
                throw AntigravityFailure.serviceUnavailable
            }
            if result.stdoutData.isEmpty {
                throw AntigravityFailure.processStopped
            }
        }
        return try AntigravityParser.parseCLIOutput(result.stdoutData, observedAt: Date())
    }

    private struct ProcessOutput: Sendable {
        let exitCode: Int32
        let stdoutData: Data
        let stdout: String
        let stderr: String
    }

    private func runProcess(executable: String, arguments: [String]) async throws -> ProcessOutput {
        let timeout = requestTimeout
        return try await withThrowingTaskGroup(of: ProcessOutput.self) { group in
            let process = Process()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            group.addTask {
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { continuation in
                        process.terminationHandler = { proc in
                            let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                            let outText = String(data: outData, encoding: .utf8) ?? ""
                            let errText = String(data: errData, encoding: .utf8) ?? ""
                            continuation.resume(returning: ProcessOutput(
                                exitCode: proc.terminationStatus,
                                stdoutData: outData,
                                stdout: outText,
                                stderr: errText
                            ))
                        }
                        do {
                            try process.run()
                        } catch {
                            process.terminationHandler = nil
                            continuation.resume(throwing: AntigravityFailure.missingCLI)
                        }
                    }
                } onCancel: {
                    if process.isRunning { process.terminate() }
                }
            }

            group.addTask {
                try await Task.sleep(for: .seconds(timeout))
                if process.isRunning { process.terminate() }
                throw AntigravityFailure.timeout
            }

            let output = try await group.next()!
            group.cancelAll()
            return output
        }
    }
}
