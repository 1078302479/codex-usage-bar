import AppKit

@main struct MenuColorTests {
    @MainActor static func main() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let red = PercentageColorRule(lower: 0, upper: 60, hex: "FF0000")
        let blue = PercentageColorRule(lower: 40, upper: 100, hex: "0000FF")
        precondition(red.matches(0) && red.matches(60) && !red.matches(60.01) && !red.matches(.nan))
        precondition(!PercentageColorRule(lower: 30, upper: 20, hex: "FF0000").matches(25))
        precondition(!PercentageColorRule(lower: 0, upper: 100, hex: "wrong!").matches(20))
        let w = QuotaWindow(usedPercent: 50, windowDurationMins: 300, resetsAt: now.addingTimeInterval(3600).timeIntervalSince1970)
        let bucket = QuotaBucket(limitId: "codex", limitName: nil, primary: w, secondary: w, planType: nil, spendControlReached: nil, rateLimitReachedType: nil)
        let snap = QuotaSnapshot(observedAt: now, accountScope: "test", accountLabel: "Test", planType: "plus", buckets: [bucket])
        var p = Preferences()
        let low = PanelPalette.remainingQuotaColor(3)
        let medium = PanelPalette.remainingQuotaColor(37)
        let high = PanelPalette.remainingQuotaColor(58)
        precondition(Set([low, medium, high]).count == 3)
        func resolvedPalette(in appearance: NSAppearance.Name) -> [NSColor] {
            var colors: [NSColor] = []
            NSAppearance(named: appearance)!.performAsCurrentDrawingAppearance {
                colors = [low, medium, high].compactMap { $0.usingColorSpace(.sRGB) }
            }
            return colors
        }
        let lightPalette = resolvedPalette(in: .aqua)
        let darkPalette = resolvedPalette(in: .darkAqua)
        precondition(lightPalette.count == 3 && darkPalette.count == 3 && lightPalette != darkPalette)
        for (remaining, expected) in [(0.0, low), (20, low), (20.01, medium), (50, medium), (50.01, high), (100, high)] {
            precondition(MenuBarRenderer.percentageColor(remaining: remaining, rules: []) == expected)
        }
        precondition(MenuBarRenderer.percentageColors(snapshot: snap, preferences: p, verified: true, now: now) == [medium, medium])
        precondition(MenuBarRenderer.percentageColor(remaining: 58, rules: [PercentageColorRule(lower: 0, upper: 20)]) == high)
        precondition(high == .systemGreen)
        precondition(MenuBarRenderer.percentageColors(snapshot: snap, preferences: p, verified: true, now: now.addingTimeInterval(3601)).isEmpty)
        p.isStacked = true; p.showIcon = false
        let defaultRows = MenuBarRenderer.stackedColors(snapshot: snap, preferences: p, verified: true, now: now)
        precondition(defaultRows == [[medium], [medium]])
        precondition(!MenuBarRenderer.stackedImage(lines: ["50%", "50%"], showIcon: false, colors: defaultRows).isTemplate)
        p = Preferences()
        p.primaryColorRules = [red, blue]; p.secondaryColorRules = [blue]
        let title = MenuBarRenderer.title(snapshot: snap, preferences: p, verified: true, now: now)
        let matches = try NSRegularExpression(pattern: "50%").matches(in: title.string, range: NSRange(location: 0, length: title.length))
        precondition(matches.count == 2)
        precondition((title.attribute(.foregroundColor, at: matches[0].range.location, effectiveRange: nil) as? NSColor) == MenuBarRenderer.color("FF0000"))
        precondition((title.attribute(.foregroundColor, at: matches[1].range.location, effectiveRange: nil) as? NSColor) == MenuBarRenderer.color("0000FF"))
        precondition((title.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor) == NSColor.labelColor)
        precondition(MenuBarRenderer.percentageColors(snapshot: snap, preferences: p, verified: false, now: now).isEmpty)
        precondition(MenuBarRenderer.colorHex(window: w, rules: [red], verified: true, now: now.addingTimeInterval(3601)) == nil)
        p.isStacked = true; p.showIcon = false
        let rows = MenuBarRenderer.stackedColors(snapshot: snap, preferences: p, verified: true, now: now)
        precondition(rows == [[MenuBarRenderer.color("0000FF")], [MenuBarRenderer.color("FF0000")]])
        precondition(!MenuBarRenderer.stackedImage(lines: ["50%", "50%"], showIcon: false, colors: rows).isTemplate)
        p.showSecondary = false
        precondition(MenuBarRenderer.stackedColors(snapshot: snap, preferences: p, verified: true, now: now) == [[MenuBarRenderer.color("FF0000")]])
        let encoded = try JSONEncoder().encode(p)
        let decoded = try JSONDecoder().decode(Preferences.self, from: encoded)
        precondition(decoded == p)
        var legacy = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        legacy.removeValue(forKey: "primaryColorRules"); legacy.removeValue(forKey: "secondaryColorRules")
        legacy.removeValue(forKey: "panelCompact"); legacy.removeValue(forKey: "panelFitsScreen")
        let old = try JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: legacy))
        precondition(old.primaryColorRules == nil && old.secondaryColorRules == nil)
        precondition(MenuBarRenderer.percentageColors(snapshot: snap, preferences: old, verified: true, now: now) == [medium])
        precondition(old.panelCompact == nil && old.panelFitsScreen == nil)
        p.panelCompact = true; p.panelFitsScreen = true
        let orbitPreferences = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        precondition(orbitPreferences.panelCompact == true && orbitPreferences.panelFitsScreen == true)
        try testMiniBottles(now: now)
        testShareCard(now: now)
        print("PASS: menu color boundaries, overlap priority, percent-only styling, independent identical values, unknown/expired quotas, stacked/no-icon colors, persistence and legacy defaults")
    }

    @MainActor
    private static func testMiniBottles(now: Date) throws {
        let suite = "MenuColorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let account = AppState(defaults: defaults)
        account.now = now
        account.verified = true
        let reset = now.addingTimeInterval(3600).timeIntervalSince1970
        let short = QuotaWindow(usedPercent: 22, windowDurationMins: 300, resetsAt: reset)
        let long = QuotaWindow(usedPercent: 36, windowDurationMins: 10080, resetsAt: reset)
        let bucket = QuotaBucket(limitId: "codex", limitName: nil, primary: short, secondary: long, planType: nil,
                                 spendControlReached: nil, rateLimitReachedType: nil)
        account.snapshot = QuotaSnapshot(observedAt: now, accountScope: "test", accountLabel: "Test",
                                         planType: "plus", buckets: [bucket])
        var preferences = Preferences()
        preferences.tideMenuStyle = .bottles
        preferences.tideLiquidPalette = .custom
        preferences.customWaveHex = "01AB23"
        preferences.customTideHex = "AB2345"
        let decoded = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(preferences))
        precondition(decoded == preferences && decoded.menuStyle == .bottles)
        let picture = TideMenuPicture.make(account: account, preferences: decoded)
        precondition(picture.text == "78/64")
        let image = picture.image(dark: false)
        precondition(image.size.width > 20 && image.size.height == 22 && image.tiffRepresentation?.isEmpty == false)
        var menu = decoded
        menu.showIcon = true
        menu.isAntigravityEnabled = true
        menu.effectiveDualMenuBarMode = .dual
        func compare(_ normal: NSImage, _ preview: NSImage, changed: Bool = true) {
            precondition(normal.size == preview.size)
            precondition((normal.tiffRepresentation != preview.tiffRepresentation) == changed)
        }
        for badge in [RadarBadge.preview, .reset] {
            precondition(badge.glyph.isTemplate)
            compare(MenuBarRenderer.stackedImage(lines: [], showIcon: true, foreground: .white, radarBadge: badge),
                    MenuBarRenderer.stackedImage(lines: [], showIcon: true, foreground: .black, radarBadge: badge))
        }
        compare(TideAppIcon.menuGlyph, RadarBadge.reset.glyph)
        let lines = ["7d 64%", "5h 78%"]
        compare(MenuBarRenderer.stackedImage(lines: lines, showIcon: true),
                MenuBarRenderer.stackedImage(lines: lines, showIcon: true, radarBadge: .reset))
        compare(MenuBarRenderer.stackedImage(lines: lines, showIcon: true, radarBadge: .preview),
                MenuBarRenderer.stackedImage(lines: lines, showIcon: true, radarBadge: .reset))
        for style in TideMenuStyle.allCases {
            var dual = DualTideMenuPicture.make(owner: account, preferences: menu, style: style)!
            let original = dual.image(dark: false)
            dual.radarBadge = .reset
            compare(original, dual.image(dark: false))
            let bolt = dual.image(dark: false)
            dual.radarBadge = .preview
            compare(original, dual.image(dark: false))
            compare(bolt, dual.image(dark: false))
            dual.radarBadge = nil
            compare(original, dual.image(dark: false), changed: false)
            if style != .stack && style != .legacy {
                var single = TideMenuPicture.make(account: account, preferences: menu, style: style)
                let base = single.image(dark: true)
                single.radarBadge = .reset
                compare(base, single.image(dark: true))
                let bolt = single.image(dark: true)
                single.radarBadge = .preview
                compare(bolt, single.image(dark: true))
            }
        }
        menu.effectiveDualMenuBarMode = .single
        menu.effectiveDualMenuBarSinglePin = .antigravity
        var ag = DualTideMenuPicture.make(owner: account, preferences: menu)!
        let agBase = ag.image()
        ag.radarBadge = .reset
        compare(agBase, ag.image(), changed: false)
        print("PASS: fixed-size radar and reset bolt, original artwork restored, Antigravity unchanged")
        let accents = picture.accents.colors(dark: false)
        precondition(accents.wave.usingColorSpace(.sRGB)!.greenComponent > 0.65)
        preferences.showSecondary = false
        precondition(TideMenuPicture.make(account: account, preferences: preferences).text == "78%")
        account.verified = false
        precondition(TideMenuPicture.make(account: account, preferences: preferences).text == "--")
        print("PASS: Mini Bottles quota text, artwork, custom accents and preference persistence")
    }

    @MainActor
    private static func testShareCard(now: Date) {
        let activity = TokenActivity(
            summary: .init(lifetimeTokens: 120_000_000, peakDailyTokens: 15_000_000,
                           longestRunningTurnSec: 4500, currentStreakDays: 7, longestStreakDays: 12),
            dailyUsageBuckets: [.init(startDate: TokenActivity.dayKey(now), tokens: 15_000_000)]
        )
        for (ratio, width, height) in [(TideShareRatio.landscape16x9, 1120, 630), (.portrait4x5, 840, 1050)] {
            for dark in [false, true] {
                let image = TideShareCardRenderer.render(activity: activity, now: now, ratio: ratio, dark: dark,
                                                         heatmapTheme: .lava, waveColor: .systemOrange, tideColor: .systemIndigo)
                precondition(image.size == NSSize(width: width, height: height))
                guard let png = TideShareCardRenderer.pngData(from: image), !png.isEmpty,
                      let bitmap = NSBitmapImageRep(data: png) else {
                    preconditionFailure("Tide report must encode a valid PNG")
                }
                precondition(bitmap.pixelsWide == width && bitmap.pixelsHigh == height)
                precondition(bitmap.colorAt(x: 0, y: 0)?.alphaComponent == 1)
            }
        }
        print("PASS: Tide share cards encode both exact PNG sizes in light and dark mode")
    }
}
