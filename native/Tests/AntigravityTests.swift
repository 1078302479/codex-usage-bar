import Foundation
import AppKit

private actor MockAntigravityClient: AntigravityQuotaClient {
    var result: Result<AntigravitySnapshot, Error>
    var timestamp: Date?

    init(result: Result<AntigravitySnapshot, Error>, timestamp: Date? = nil) {
        self.result = result
        self.timestamp = timestamp
    }

    func setResult(_ next: Result<AntigravitySnapshot, Error>) { result = next }

    func fetch(mode: AntigravityDataSourceMode, customCLIPath: String) async throws -> AntigravitySnapshot {
        try result.get()
    }

    func statuslineTimestamp() async -> Date? { timestamp }
}

private actor NoopCodexClient: QuotaClient {
    func setHandler(_ value: @escaping @Sendable (CodexSignal) -> Void) async {}
    func fetch(customPath: String) async throws -> QuotaSnapshot { throw CodexFailure.noQuota }
    func fetchUsage(expectedScope: String) async throws -> TokenActivity { throw CodexFailure.unsupported }
    func shutdown() async {}
}

@main struct AntigravityTests {
    @MainActor static func main() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // 1. Official statusLine JSON parsing: dual groups, media exclusion, zero/fraction handling, masking & scope
        let statuslineJSON = """
        {
          "product": "antigravity",
          "email": "developer@example.com",
          "plan_tier": "Google AI Pro",
          "quota": {
            "gemini-5h": { "remaining_fraction": 0.82, "reset_in_seconds": 14400 },
            "gemini-weekly": { "remaining_fraction": 0.64, "reset_time": "2027-01-20T09:00:00Z" },
            "claude-5h": { "remaining_fraction": 0.14, "reset_in_seconds": 7200 },
            "claude-weekly": { "remaining_fraction": 0.58, "reset_in_seconds": 432000 },
            "imagen-5h": { "remaining_fraction": 0.95, "reset_in_seconds": 14400 }
          }
        }
        """.data(using: .utf8)!
        let parsed = try AntigravityParser.parseStatuslineJSON(statuslineJSON, observedAt: now)
        precondition(parsed.accountLabel == "de***@example.com")
        precondition(parsed.accountScope != nil)
        precondition(parsed.planTier == "Google AI Pro")
        precondition(parsed.groups.count == 2)
        precondition(parsed.groups[0].id == "gemini" && parsed.groups[1].id == "claude")
        precondition(abs((parsed.groups[0].primary?.remaining ?? -1) - 82) < 0.01)
        precondition(abs((parsed.groups[0].secondary?.remaining ?? -1) - 64) < 0.01)
        precondition(abs((parsed.groups[1].primary?.remaining ?? -1) - 14) < 0.01)
        precondition(parsed.groups[0].primary?.resetDate != nil && parsed.groups[0].secondary?.resetDate != nil)
        print("PASS: Antigravity statusline JSON parses model groups, excludes media buckets, and masks email")

        // 2. Weekly-only quota + CLI text fallback + auth-required error detection
        let weekOnlyJSON = """
        {
          "email": "solo@example.com",
          "quota": {
            "gemini-weekly": { "remaining_fraction": 0.0, "reset_in_seconds": 86400 }
          }
        }
        """.data(using: .utf8)!
        let weekSnap = try AntigravityParser.parseStatuslineJSON(weekOnlyJSON, observedAt: now)
        precondition(weekSnap.groups.count == 1 && weekSnap.groups[0].isWeekOnly)
        precondition(weekSnap.groups[0].secondary?.remaining == 0)

        let textUsage = """
        Account: textuser@example.com (Google AI Pro)
        Gemini 5h remaining: 75%
        Claude weekly remaining: 40%
        """.data(using: .utf8)!
        let textSnap = try AntigravityParser.parseCLIOutput(textUsage, observedAt: now)
        precondition(textSnap.groups.count == 2)
        precondition(abs((textSnap.groups[0].primary?.remaining ?? -1) - 75) < 0.01)
        precondition(abs((textSnap.groups[1].secondary?.remaining ?? -1) - 40) < 0.01)

        // Official `agy -p /usage --output-format json` nested command.data.groups[].buckets[] format
        let cliEnvelopeJSON = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini Models",
                  "description": "Models within this group: Gemini 4 Neon, Gemini 4 Carbon",
                  "buckets": [
                    { "id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.782, "reset_time": "2026-12-01T06:08:24Z" },
                    { "id": "gemini-5h", "window": "5h", "remaining_fraction": 0.736, "reset_time": "2026-11-25T06:24:34Z" }
                  ]
                },
                {
                  "name": "Claude and GPT models",
                  "description": "Models within this group: Claude Opus 5.5, GPT-OSS 120B",
                  "buckets": [
                    { "id": "3p-weekly", "window": "weekly", "remaining_fraction": 0.686, "reset_time": "2026-12-02T01:43:51Z" },
                    { "id": "3p-5h", "window": "5h", "remaining_fraction": 0.372, "reset_time": "2026-11-25T06:43:51Z" }
                  ]
                }
              ]
            }
          }
        }
        """.data(using: .utf8)!
        let cliSnap = try AntigravityParser.parseCLIOutput(cliEnvelopeJSON, observedAt: now)
        precondition(cliSnap.accountScope == "antigravity-cli-local")
        precondition(cliSnap.groups.count == 2)
        precondition(cliSnap.groups[0].id == "gemini" && cliSnap.groups[1].id == "claude")
        precondition(cliSnap.groups[0].modelsDescription.contains("Gemini 4 Neon"))
        precondition(abs((cliSnap.groups[0].primary?.remaining ?? -1) - 74) < 0.01)
        precondition(abs((cliSnap.groups[0].secondary?.remaining ?? -1) - 78) < 0.01)
        precondition(abs((cliSnap.groups[1].primary?.remaining ?? -1) - 37) < 0.01)
        precondition(abs((cliSnap.groups[1].secondary?.remaining ?? -1) - 69) < 0.01)

        var caughtAuth = false
        do {
            _ = try AntigravityParser.parseCLIOutput("Error: not logged in. Please login first.".data(using: .utf8)!, observedAt: now)
        } catch let failure as AntigravityFailure {
            caughtAuth = (failure == .authRequired)
        }
        precondition(caughtAuth)
        print("PASS: Antigravity weekly-only, zero allowance, CLI text fallback and auth failure detection")

        // 3. Preferences persistence (backwards-compatible optional fields & remembered overview style)
        let suiteName = "com.guoyuming.UsageBar.test.antigravity.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var prefs = Preferences()
        precondition(!prefs.isAntigravityEnabled)
        precondition(prefs.effectiveAntigravityOverviewStyle == .detail)
        precondition(prefs.effectiveDualMenuBarMode == .dual)

        prefs.isAntigravityEnabled = true
        prefs.effectiveAntigravitySourceMode = .statusline
        prefs.effectiveAntigravityPinnedGroup = "claude"
        prefs.effectiveAntigravityOverviewStyle = .rings
        prefs.effectiveDualMenuBarMode = .smart
        prefs.effectiveDualMenuBarSinglePin = .antigravity
        let encoded = try JSONEncoder().encode(prefs)
        let decoded = try JSONDecoder().decode(Preferences.self, from: encoded)
        precondition(decoded.isAntigravityEnabled)
        precondition(decoded.effectiveAntigravitySourceMode == .statusline)
        precondition(decoded.effectiveAntigravityPinnedGroup == "claude")
        precondition(decoded.effectiveAntigravityOverviewStyle == .rings)
        precondition(decoded.effectiveDualMenuBarMode == .smart)
        precondition(decoded.effectiveDualMenuBarSinglePin == .antigravity)

        // Legacy preferences JSON without any Antigravity keys still decodes cleanly
        let legacyJSON = #"{"showIcon":true,"showPrimary":true,"showSecondary":true,"showPrimaryReset":false,"showSecondaryReset":false,"showPlan":false,"showLabels":true,"useSeparator":true,"separator":"|","refreshMode":"followClient","appearance":"light","selectedBucket":"codex","cliPath":""}"#.data(using: .utf8)!
        let legacyDecoded = try JSONDecoder().decode(Preferences.self, from: legacyJSON)
        precondition(!legacyDecoded.isAntigravityEnabled && legacyDecoded.effectiveAntigravityOverviewStyle == .detail)
        print("PASS: Antigravity preferences persist and remain backwards-compatible with legacy preferences.v1")

        // 4. DualTideMenuPicture: disabled returns nil; dual/smart/single strategies & low-quota alert
        let mockAG = MockAntigravityClient(result: .success(parsed))
        let owner = AppState(
            defaults: defaults,
            client: NoopCodexClient(),
            reminderCenter: MonitoringOnlyReminderCenter(),
            antigravityClient: mockAG
        )
        let codexBucket = QuotaBucket(
            limitId: "codex", limitName: "Codex",
            primary: QuotaWindow(usedPercent: 24, windowDurationMins: 300, resetsAt: now.addingTimeInterval(3600).timeIntervalSince1970),
            secondary: QuotaWindow(usedPercent: 9, windowDurationMins: 10080, resetsAt: now.addingTimeInterval(86400).timeIntervalSince1970),
            planType: "pro", spendControlReached: nil, rateLimitReachedType: nil
        )
        owner.snapshot = QuotaSnapshot(observedAt: now, accountScope: "codex-a", accountLabel: "gu***@gmail.com", planType: "pro", buckets: [codexBucket])
        owner.verified = true
        owner.now = now

        // Disabled -> nil
        precondition(DualTideMenuPicture.make(owner: owner, preferences: owner.preferences) == nil)
        precondition(owner.effectivePlatformTab == .codex)

        // Enable Antigravity and refresh
        owner.preferences.isAntigravityEnabled = true
        owner.preferences.effectiveDualMenuBarMode = .dual
        owner.preferences.effectiveAntigravityPinnedGroup = "gemini"
        owner.antigravity.refresh(manual: true)
        try await Task.sleep(for: .milliseconds(80))
        owner.antigravity.tick(now: now)
        precondition(owner.antigravity.verified)
        precondition(owner.antigravity.groups.count == 2)

        // Dual mode renders 2 segments (C + G) with compact stacked layout & configurable separator
        let dualPic = DualTideMenuPicture.make(owner: owner, preferences: owner.preferences)!
        precondition(dualPic.segments.count == 2)
        precondition(dualPic.segments[0].badge == "C" && dualPic.segments[1].badge == "G")
        precondition(dualPic.image(dark: false).size.width > 30)
        precondition(dualPic.image(dark: true).size.width > 30)
        let dualStackPic = DualTideMenuPicture.make(owner: owner, preferences: owner.preferences, style: .stack)!
        precondition(dualStackPic.segments[0].shortReset != nil && dualStackPic.segments[1].shortReset != nil)
        precondition(dualStackPic.separator == "|" && dualStackPic.useSeparator)
        precondition(dualStackPic.image(dark: false).size.width > 40 && dualStackPic.image(dark: false).size.width < 110)

        for remaining in [20.0, 20.01, 50.0, 50.01] {
            let expected = PanelPalette.remainingQuotaColor(remaining)
            precondition(dualStackPic.percentageColors(remaining, shortWindow: true) == [expected])
            precondition(dualStackPic.percentageColors(remaining, shortWindow: false) == [expected])
        }
        var customColors = owner.preferences
        customColors.tideLowThreshold = 20
        customColors.primaryColorRules = [PercentageColorRule(lower: 0, upper: 20, hex: "0055AA")]
        let customPic = DualTideMenuPicture.make(owner: owner, preferences: customColors, style: .stack)!
        precondition(customPic.percentageColors(20, shortWindow: true) == [MenuBarRenderer.color("0055AA")])
        precondition(customPic.percentageColors(20, shortWindow: false) == [TidePalette.rgb(0xFFB020)])
        precondition(customPic.percentageColors(50, shortWindow: false) == [.systemGreen])
        precondition(customPic.percentageColors(nil, shortWindow: false).isEmpty)

        // Smart mode detects low Claude (14% < 20%) and adds !G alert segment
        owner.preferences.effectiveDualMenuBarMode = .smart
        let smartAlertPic = DualTideMenuPicture.make(owner: owner, preferences: owner.preferences)!
        precondition(smartAlertPic.segments.count == 2)
        precondition(smartAlertPic.segments[1].kind == .alert && smartAlertPic.segments[1].badge == "!G")

        // Single mode shows only pinned platform; stacked single-source keeps 7d+5h with both reset times
        owner.preferences.effectiveDualMenuBarMode = .single
        owner.preferences.effectiveDualMenuBarSinglePin = .antigravity
        let singleAgPic = DualTideMenuPicture.make(owner: owner, preferences: owner.preferences)!
        precondition(singleAgPic.segments.count == 1 && singleAgPic.segments[0].badge == "G")
        let singleStackPic = DualTideMenuPicture.make(owner: owner, preferences: owner.preferences, style: .stack)!
        precondition(singleStackPic.segments[0].shortReset != nil && singleStackPic.segments[0].longReset != nil)
        precondition(singleStackPic.image(dark: false).size.width > 55)

        // Browsing another group does not alter pinned menu bar group
        owner.antigravity.selectedGroupID = "claude"
        precondition(owner.antigravity.pinnedGroupID == "gemini")

        // Auth failure clears cached Antigravity snapshot
        await mockAG.setResult(.failure(AntigravityFailure.authRequired))
        owner.antigravity.refresh(manual: true)
        try await Task.sleep(for: .milliseconds(80))
        precondition(!owner.antigravity.verified && owner.antigravity.snapshot == nil && owner.antigravity.lastFailure == .authRequired)

        await owner.stop()
        print("PASS: DualTideMenuPicture strategies, browsing vs pinning isolation, and Antigravity state recovery")
    }
}
