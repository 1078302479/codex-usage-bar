import Foundation

@main struct CoreTests {
    @MainActor static func main() async throws {
        var count = 0
        func check(_ condition: @autoclosure () -> Bool, _ label: String) {
            guard condition() else { fatalError("FAIL: \(label)") }
            count += 1; print("PASS: \(label)")
        }
        check(AppLocalization.timeZonePreference == .system && AppLocalization.language == .system,
              "Localization starts with system preferences")
        let systemUsesEnglish = !(Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? true)
        check(AppLocalization.isEnglish == systemUsesEnglish, "System language follows the preferred language")
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        check(AppLocalization.activeTimeZone == .autoupdatingCurrent &&
              AppLocalization.calendar.timeZone.secondsFromGMT(for: date) == TimeZone.autoupdatingCurrent.secondsFromGMT(for: date) &&
              AppLocalization.timeZoneNoteSuffix.isEmpty, "System uses the current time zone without a suffix")
        let systemTime = QuotaPresentation.time(date)

        let reset = QuotaWindow(usedPercent: 20, windowDurationMins: 300, resetsAt: date.timeIntervalSince1970)
        let beforeReset = date.addingTimeInterval(-600)
        AppLocalization.apply(timeZone: .beijing, language: .en)
        check(AppLocalization.calendar.timeZone.secondsFromGMT(for: date) == 8 * 3600 &&
              AppLocalization.timeZoneNoteSuffix == " (Beijing Time)", "Beijing uses UTC+8 and an English suffix")
        let beijingTime = QuotaPresentation.time(date)
        check(beijingTime == "16:00" && (TimeZone.autoupdatingCurrent.secondsFromGMT(for: date) == 8 * 3600 || systemTime != beijingTime),
              "The same instant displays in the selected time zone")
        check(L10n.t("重置", en: "Reset") == "Reset" && AppLocalization.activeLocale.identifier == "en_US_POSIX" &&
              QuotaPresentation.resetLabel(reset, now: beforeReset) == "Resets today at 16:00" &&
              QuotaPresentation.resetCountdown(reset, now: beforeReset) == "10m left", "English quota labels and countdown")

        let beijingMidnight = Date(timeIntervalSince1970: 1_800_028_800)
        let followingMidnight = QuotaWindow(usedPercent: 20, windowDurationMins: 300,
                                            resetsAt: beijingMidnight.timeIntervalSince1970)
        check(QuotaPresentation.resetLabel(followingMidnight, now: beijingMidnight.addingTimeInterval(-60)) ==
              "Resets 01-16 00:00", "Reset labels use the selected time zone’s day boundary")

        AppLocalization.apply(timeZone: .beijing, language: .zhHans)
        defer { AppLocalization.apply(timeZone: .system, language: .system) }
        check(L10n.t("重置", en: "Reset") == "重置" && AppLocalization.activeLocale.identifier == "zh_CN" &&
              AppLocalization.timeZoneNoteSuffix == "（北京时间）" &&
              QuotaPresentation.resetLabel(reset, now: beforeReset) == "今天 16:00 重置" &&
              QuotaPresentation.resetCountdown(reset, now: beforeReset) == "剩 10m", "Chinese quota labels and countdown")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var preferences = Preferences()
        preferences.showPlan = true
        let encoder = JSONEncoder()
        let defaults = try encoder.encode(preferences)
        var legacyPreferences = try JSONSerialization.jsonObject(with: defaults) as! [String: Any]
        legacyPreferences["tideAppIcon"] = "prompt"
        legacyPreferences["tideIconFinish"] = "clear"
        let restoredPreferences = try JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: legacyPreferences))
        check(restoredPreferences == preferences, "Legacy icon selections are ignored while other preferences are preserved")
        let savedPreferences = try JSONSerialization.jsonObject(with: encoder.encode(restoredPreferences)) as! [String: Any]
        check(savedPreferences["tideAppIcon"] == nil && savedPreferences["tideIconFinish"] == nil,
              "Saving preferences drops legacy icon selections")
        check(restoredPreferences.timeZoneMode == nil && restoredPreferences.appLanguage == nil &&
              restoredPreferences.effectiveTimeZoneMode == .system && restoredPreferences.effectiveAppLanguage == .system,
              "Legacy preferences without localization fields follow the system")
        check(restoredPreferences.effectiveSkin == .tide &&
              restoredPreferences.effectiveLiquidPalette == .classic &&
              restoredPreferences.effectiveViewMode == .full &&
              restoredPreferences.effectiveHeatmapTheme == .indigo &&
              restoredPreferences.effectiveShowMoodBadge &&
              !restoredPreferences.effectiveSoundEnabled &&
              restoredPreferences.effectiveHapticEnabled, "Legacy preferences use Stage 1 defaults")
        check(restoredPreferences.effectiveModuleOrder == TidePanelModule.allCases &&
              restoredPreferences.effectiveHiddenModules.isEmpty &&
              restoredPreferences.effectiveFloatingOpacity == 0.94, "Legacy module and widget defaults")

        var craftedPreferences = restoredPreferences
        craftedPreferences.tideMenuStyle = .bottles
        craftedPreferences.tideSkin = .terminal
        craftedPreferences.tideLiquidPalette = .custom
        craftedPreferences.customWaveHex = "#AC31FC"
        craftedPreferences.customTideHex = "102A88"
        craftedPreferences.tideViewMode = .mini
        craftedPreferences.tideModuleOrder = [.heatmap, .credits, .heatmap, .tanks]
        craftedPreferences.tideHiddenModules = [.tanks, .summary, .summary]
        craftedPreferences.heatmapTheme = .lava
        craftedPreferences.showMoodBadge = false
        craftedPreferences.soundFeedbackEnabled = true
        craftedPreferences.hapticFeedbackEnabled = false
        craftedPreferences.floatingWidgetOpacity = 0.25
        let restoredCrafted = try JSONDecoder().decode(Preferences.self, from: encoder.encode(craftedPreferences))
        check(restoredCrafted == craftedPreferences && TideMenuStyle.allCases.contains(.bottles),
              "Stage 1 preferences and the bottles menu style survive a JSON round trip")
        check(restoredCrafted.effectiveModuleOrder == [.heatmap, .credits, .tanks, .forecast, .summary] &&
              restoredCrafted.effectiveHiddenModules == [.summary], "Saved module order is completed and tanks remain visible")
        check(restoredCrafted.effectiveFloatingOpacity == 0.45, "Widget opacity clamps to its lower bound")
        craftedPreferences.floatingWidgetOpacity = 1.2
        check(craftedPreferences.effectiveFloatingOpacity == 1, "Widget opacity clamps to its upper bound")

        check(restoredPreferences.effectiveFloatingStyle == .seamless &&
              restoredPreferences.effectiveFloatingWidth == 224 && restoredPreferences.effectiveFloatingHeight == 100 &&
              restoredPreferences.effectiveFloatingAppRule == .always && restoredPreferences.effectiveFloatingBundleIDs.isEmpty,
              "Legacy preferences use the default widget style, size, and visibility")
        let terminal = "com.apple.Terminal"
        let xcode = "com.apple.dt.Xcode"
        var widgetPreferences = restoredPreferences
        widgetPreferences.floatingWidgetStyle = .hairline
        widgetPreferences.floatingWidgetWidth = 320.5
        widgetPreferences.floatingWidgetHeight = 140
        widgetPreferences.floatingWidgetAppRule = .frontmostApps
        widgetPreferences.floatingWidgetBundleIDs = [terminal, "", terminal, xcode]
        let savedWidget = try JSONDecoder().decode(Preferences.self, from: encoder.encode(widgetPreferences))
        check(savedWidget == widgetPreferences && savedWidget.effectiveFloatingStyle == .hairline &&
              savedWidget.effectiveFloatingWidth == 320.5 && savedWidget.effectiveFloatingHeight == 140 &&
              savedWidget.effectiveFloatingBundleIDs == [terminal, xcode],
              "Widget customizations round trip and blank or duplicate bundle IDs are ignored")
        widgetPreferences.floatingWidgetWidth = 100
        widgetPreferences.floatingWidgetHeight = 400
        check(widgetPreferences.effectiveFloatingWidth == 160 && widgetPreferences.effectiveFloatingHeight == 360,
              "Widget clamps narrow widths and tall heights")
        widgetPreferences.floatingWidgetWidth = 700
        widgetPreferences.floatingWidgetHeight = 50
        check(widgetPreferences.effectiveFloatingWidth == 560 && widgetPreferences.effectiveFloatingHeight == 52,
              "Widget clamps wide widths and short heights")
        check(widgetPreferences.shouldShowFloatingWidget(frontmostBundleID: terminal, runningBundleIDs: []) &&
              !widgetPreferences.shouldShowFloatingWidget(frontmostBundleID: "com.apple.finder", runningBundleIDs: [terminal]) &&
              !widgetPreferences.shouldShowFloatingWidget(frontmostBundleID: nil, runningBundleIDs: [terminal]),
              "Frontmost visibility requires a selected foreground app")
        let selfBundleID = try requireTestBundleID()
        check(!widgetPreferences.shouldShowFloatingWidget(frontmostBundleID: selfBundleID, runningBundleIDs: []) &&
              widgetPreferences.shouldShowFloatingWidget(frontmostBundleID: selfBundleID, runningBundleIDs: [], allowSelf: true),
              "Frontmost visibility only allows CodexUsageBar itself when explicitly permitted")
        widgetPreferences.floatingWidgetAppRule = .runningApps
        check(widgetPreferences.shouldShowFloatingWidget(frontmostBundleID: nil, runningBundleIDs: [xcode]) &&
              !widgetPreferences.shouldShowFloatingWidget(frontmostBundleID: terminal, runningBundleIDs: [selfBundleID]),
              "Running visibility matches selected running apps")
        widgetPreferences.floatingWidgetAppRule = .always
        check(widgetPreferences.shouldShowFloatingWidget(frontmostBundleID: nil, runningBundleIDs: []),
              "Always visibility ignores the app list")
        widgetPreferences.floatingWidgetBundleIDs = [""]
        widgetPreferences.floatingWidgetAppRule = .frontmostApps
        check(widgetPreferences.shouldShowFloatingWidget(frontmostBundleID: nil, runningBundleIDs: []),
              "An empty frontmost app list keeps the widget visible")
        widgetPreferences.floatingWidgetAppRule = .runningApps
        check(widgetPreferences.shouldShowFloatingWidget(frontmostBundleID: nil, runningBundleIDs: []),
              "An empty running app list keeps the widget visible")

        var localizedPreferences = restoredPreferences
        localizedPreferences.timeZoneMode = .beijing
        localizedPreferences.appLanguage = .en
        let restoredLocalization = try JSONDecoder().decode(Preferences.self, from: encoder.encode(localizedPreferences))
        check(restoredLocalization == localizedPreferences && restoredLocalization.effectiveTimeZoneMode == .beijing &&
              restoredLocalization.effectiveAppLanguage == .en, "Time zone and language preferences survive a JSON round trip")
        let short = QuotaWindow(usedPercent: 16, windowDurationMins: 300, resetsAt: now.addingTimeInterval(3600).timeIntervalSince1970)
        let long = QuotaWindow(usedPercent: 3, windowDurationMins: 10080, resetsAt: now.addingTimeInterval(86400).timeIntervalSince1970)
        let bucket = QuotaBucket(limitId: "codex", limitName: nil, primary: short, secondary: long, planType: "plus", spendControlReached: false, rateLimitReachedType: nil)
        let snapshot = QuotaSnapshot(observedAt: now, accountScope: "account-a", accountLabel: "te***@example.com", planType: "plus", buckets: [bucket])
        check(QuotaPresentation.accountQuota(snapshot: snapshot, verified: true, now: now).summary == "5h 84% · 7d 97%",
              "Account comparison shows both remaining quotas")
        check(QuotaPresentation.accountQuota(snapshot: snapshot, verified: false, now: now).summary == "5h 84% · 7d 97% · 上次核验",
              "Account comparison labels unverified cache")
        check(QuotaPresentation.accountQuota(snapshot: snapshot, verified: true, now: now.addingTimeInterval(3600)).summary ==
                "5h 待核验 · 7d 97% · 上次核验", "Account comparison distinguishes elapsed windows from stale values")
        let freeBucket = QuotaBucket(limitId: "codex", limitName: nil, primary: nil, secondary: long, planType: "free",
                                     spendControlReached: nil, rateLimitReachedType: nil)
        let free = QuotaSnapshot(observedAt: now, accountScope: "free", accountLabel: "Free", planType: nil, buckets: [freeBucket])
        check(QuotaPresentation.accountQuota(snapshot: free, verified: true, now: now).summary == "7d 97%",
              "Free accounts show the actual window, including secondary-only responses")
        check(QuotaPresentation.accountQuota(snapshot: nil, verified: false, now: now).summary == "额度待核验",
              "Missing quota is displayed as pending")
        let legacyData = try JSONEncoder().encode(snapshot)
        let legacySnapshot = try JSONDecoder().decode(QuotaSnapshot.self, from: legacyData)
        check(legacySnapshot.accountEmail == nil && legacySnapshot.displayEmail == snapshot.accountLabel, "cached masked labels remain readable without email")
        var complete = snapshot
        complete.accountEmail = "test.account@example.com"
        let completeData = try JSONEncoder().encode(complete)
        let restoredEmail = try JSONDecoder().decode(QuotaSnapshot.self, from: completeData)
        check(restoredEmail.displayEmail == "test.account@example.com" && restoredEmail.accountLabel == snapshot.accountLabel, "full email survives cache without changing masked labels")
        let activity = try JSONDecoder().decode(TokenActivity.self, from: Data(#"{"summary":{"lifetimeTokens":1500000000,"peakDailyTokens":250000000,"longestRunningTurnSec":57120,"currentStreakDays":2,"longestStreakDays":5},"dailyUsageBuckets":[{"startDate":"2026-10-19","tokens":0},{"startDate":"2026-10-20","tokens":25},{"startDate":"2026-10-20","tokens":30},{"startDate":"2026-02-30","tokens":99},{"startDate":"2026-10-18","tokens":null}]}"#.utf8))
        check(TokenActivity.count(activity.summary?.lifetimeTokens) == "15亿", "official lifetime summary formatting")
        check(TokenActivity.duration(activity.summary?.longestRunningTurnSec) == "15 小时 52 分", "longest turn preserves official seconds")
        check(activity.dailyValues["2026-10-19"] == 0 && activity.dailyValues["2026-10-18"] == nil, "missing daily usage differs from zero")
        check(activity.dailyValues.count == 2 && activity.dailyValues["2026-10-20"] == 30, "daily rows validate dates and do not double count duplicates")
        check(TokenActivity.count(nil) == "暂无数据" && TokenActivity.count(-1) == "暂无数据", "missing and invalid metrics are not invented")
        let emptyActivity = try JSONDecoder().decode(TokenActivity.self, from: Data(#"{"summary":null,"dailyUsageBuckets":null}"#.utf8))
        check(emptyActivity.dailyUsageBuckets == nil, "nullable official activity supported")
        check(TokenActivity.heatmapDays(now: now).count == 182, "heatmap has 26 complete weeks")
        var p = Preferences()
        check(p.followsQuotaColors, "Quota card color linking defaults to enabled")
        var unlinked = p
        unlinked.followsQuotaColors = false
        let restoredUnlinked = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(unlinked))
        check(!restoredUnlinked.followsQuotaColors, "Quota card color linking can be disabled across restarts")
        check(p.refreshMode == .followClient && p.refreshMode.interval == nil, "default follows client, not fixed polling")
        check(QuotaPresentation.menuTitle(snapshot: snapshot, preferences: p, verified: true, now: now) == "5h 84% | 7d 97%", "both independent windows with separator")
        p.isStacked = true
        check(QuotaPresentation.stackedLines(snapshot: snapshot, preferences: p, verified: true, now: now) == ["7d 97%", "5h 84%"], "stacked menu puts seven-day above five-hour")
        check(QuotaPresentation.stackedLines(snapshot: snapshot, preferences: p, verified: false, now: now) == ["7d --", "5h --"], "stacked menu preserves unknown state")
        var onlyWeek = p; onlyWeek.showPrimary = false
        check(QuotaPresentation.stackedLines(snapshot: snapshot, preferences: onlyWeek, verified: true, now: now) == ["7d 97%"], "stacked menu respects selected metrics")
        var oldJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(p)) as! [String: Any]
        oldJSON.removeValue(forKey: "stackedDisplay")
        let migrated = try JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: oldJSON))
        check(!migrated.isStacked && migrated.showSecondary, "old preferences migrate without losing choices")
        let restoredStack = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
        check(restoredStack.isStacked, "stacked menu preference survives restart")
        var resetPrefs = Preferences()
        resetPrefs.showPrimary = false; resetPrefs.showSecondary = false
        resetPrefs.showPrimaryReset = true; resetPrefs.showSecondaryReset = true
        resetPrefs.showResetDescriptions = false
        let iso = ISO8601DateFormatter()
        let resetBucket = QuotaBucket(limitId: "codex", limitName: nil,
            primary: QuotaWindow(usedPercent: 10, windowDurationMins: 300, resetsAt: iso.date(from: "2026-10-21T05:51:00Z")!.timeIntervalSince1970),
            secondary: QuotaWindow(usedPercent: 20, windowDurationMins: 10080, resetsAt: iso.date(from: "2026-10-27T06:34:00Z")!.timeIntervalSince1970),
            planType: "plus", spendControlReached: false, rateLimitReachedType: nil)
        let resetSnapshot = QuotaSnapshot(observedAt: now, accountScope: "a", accountLabel: "masked", planType: "plus", buckets: [resetBucket])
        check(QuotaPresentation.menuTitle(snapshot: resetSnapshot, preferences: resetPrefs, verified: true, now: now) == "13:51 | 10-27", "short reset shows only time and long reset only month-day")
        check(QuotaPresentation.stackedLines(snapshot: resetSnapshot, preferences: resetPrefs, verified: true, now: now) == ["10-27", "13:51"], "stacked reset formats preserve long-above-short order")
        resetPrefs.showLabels = false; resetPrefs.showResetDescriptions = true
        check(QuotaPresentation.menuTitle(snapshot: resetSnapshot, preferences: resetPrefs, verified: true, now: now) == "短期重置 13:51 | 长期重置 10-27", "reset descriptions toggle independently of quota labels")
        check(QuotaPresentation.menuTitle(snapshot: resetSnapshot, preferences: resetPrefs, verified: false, now: now) == "短期重置 -- | 长期重置 --", "unverified resets remain unknown")
        let savedReset = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(resetPrefs))
        check(savedReset.showResetDescriptions && !savedReset.showLabels, "reset description preference persists independently")
        var resetLegacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(resetPrefs)) as! [String: Any]
        resetLegacy.removeValue(forKey: "resetDescriptions")
        let migratedReset = try JSONDecoder().decode(Preferences.self, from: JSONSerialization.data(withJSONObject: resetLegacy))
        check(!migratedReset.showResetDescriptions && migratedReset.showPrimaryReset, "old reset description preference follows previous labels without data loss")
        p.isStacked = false
        p.useSeparator = false
        check(QuotaPresentation.menuTitle(snapshot: snapshot, preferences: p, verified: true, now: now) == "5h 84% 7d 97%", "separator can be removed")
        p.useSeparator = true; p.separator = "·"
        check(QuotaPresentation.menuTitle(snapshot: snapshot, preferences: p, verified: true, now: now) == "5h 84% · 7d 97%", "custom separator")
        p.showPrimary = false
        check(QuotaPresentation.menuTitle(snapshot: snapshot, preferences: p, verified: true, now: now) == "7d 97%", "seven-day remaining alone")
        p.showPrimary = true; p.showLabels = false
        check(QuotaPresentation.menuTitle(snapshot: snapshot, preferences: p, verified: true, now: now) == "84% · 97%", "compact display without labels")
        p = Preferences()
        check(QuotaPresentation.menuTitle(snapshot: snapshot, preferences: p, verified: false, now: now) == "5h -- | 7d --", "cached or changed account never appears verified")
        check(QuotaPresentation.menuTitle(snapshot: snapshot, preferences: p, verified: true, now: now.addingTimeInterval(301)) == "5h 84%* | 7d 97%*", "stale values are marked")
        let expired = QuotaWindow(usedPercent: 100, windowDurationMins: 300, resetsAt: now.timeIntervalSince1970)
        check(QuotaPresentation.value(expired, verified: true, now: now) == "--", "reset boundary does not fabricate 100 percent")
        check(QuotaPresentation.resetCountdown(short, now: now.addingTimeInterval(-15 * 60)) == "剩 1h 15m", "short reset countdown shows hours and minutes")
        check(QuotaPresentation.resetCountdown(long, now: now.addingTimeInterval(-3600)) == "剩 1d 1h", "long reset countdown shows days and hours")
        check(QuotaPresentation.resetCountdown(short, now: now.addingTimeInterval(3599)) == "剩 1m", "last second does not show zero minutes")
        check(QuotaPresentation.resetCountdown(expired, now: now) == nil &&
              QuotaPresentation.resetCountdown(nil, now: now) == nil, "elapsed and missing resets have no countdown")
        func observation(_ used: Double, at date: Date, scope: String = "account-a", reset: Date = now.addingTimeInterval(3600),
                         secondaryUsed: Double = 3, secondaryReset: Date = now.addingTimeInterval(86_400)) -> QuotaSnapshot {
            let window = QuotaWindow(usedPercent: used, windowDurationMins: 300, resetsAt: reset.timeIntervalSince1970)
            let secondary = QuotaWindow(usedPercent: secondaryUsed, windowDurationMins: 10_080, resetsAt: secondaryReset.timeIntervalSince1970)
            let bucket = QuotaBucket(limitId: "codex", limitName: nil, primary: window, secondary: secondary,
                                     planType: "plus", spendControlReached: nil, rateLimitReachedType: nil)
            return QuotaSnapshot(observedAt: date, accountScope: scope, accountLabel: "test", planType: "plus", buckets: [bucket])
        }
        var history = TideQuotaHistory()
        let last = observation(70, at: now)
        history.record(observation(50, at: now.addingTimeInterval(-1200)))
        history.record(observation(60, at: now.addingTimeInterval(-600)))
        check(history.projection(bucket: last.buckets.first, now: now) == nil, "two observations do not establish a forecast")
        history.record(last)
        let forecast = history.projection(bucket: last.buckets.first, now: now)
        check(forecast?.exhaustion == now.addingTimeInterval(1800), "recent short-window use predicts exhaustion before reset")
        check(history.projection(bucket: last.buckets.first, now: now.addingTimeInterval(301)) == nil, "stale forecasts are suppressed")
        let refill = observation(20, at: now.addingTimeInterval(10))
        history.record(refill)
        check(history.projection(bucket: refill.buckets.first, now: refill.observedAt) == nil, "a refill breaks the quota trend")
        let otherScope = observation(10, at: now.addingTimeInterval(20), scope: "account-b")
        history.record(otherScope)
        check(history.projection(bucket: otherScope.buckets.first, now: otherScope.observedAt) == nil, "forecast does not cross account scopes")

        var accelerating = TideQuotaHistory()
        var decelerating = TideQuotaHistory()
        let firstPaceSample = observation(50, at: now.addingTimeInterval(-1200))
        accelerating.record(firstPaceSample)
        decelerating.record(firstPaceSample)
        accelerating.record(observation(54, at: now.addingTimeInterval(-600)))
        decelerating.record(observation(66, at: now.addingTimeInterval(-600)))
        accelerating.record(last)
        decelerating.record(last)
        let earlier = accelerating.projection(bucket: last.buckets.first, now: now)?.exhaustion
        let later = decelerating.projection(bucket: last.buckets.first, now: now)?.exhaustion
        check(earlier.map { $0 < now.addingTimeInterval(1800) } == true &&
              later.map { $0 > now.addingTimeInterval(1800) } == true,
              "the weighted short-window forecast favors the recent pace at equal start and end usage")

        let safeProjection = TideQuotaHistory.Projection(samples: [], reset: now.addingTimeInterval(1800), exhaustion: nil, remainingAtReset: 10)
        let tightProjection = TideQuotaHistory.Projection(samples: [], reset: now.addingTimeInterval(1800), exhaustion: nil, remainingAtReset: 0.4)
        let exhaustProjection = TideQuotaHistory.Projection(samples: [], reset: now.addingTimeInterval(1800), exhaustion: now.addingTimeInterval(600), remainingAtReset: 0)
        check(safeProjection.paceStatus == .safe &&
              tightProjection.paceStatus == .tight &&
              exhaustProjection.paceStatus == .willExhaust,
              "projection pace status distinguishes safe, tight (<10% including <1%), and will-exhaust states")

        var weekly = TideQuotaHistory()
        let weeklyReset = now.addingTimeInterval(3 * 86_400)
        let weeklyLast = observation(70, at: now, secondaryUsed: 50, secondaryReset: weeklyReset)
        weekly.record(observation(70, at: now.addingTimeInterval(-1800), secondaryUsed: 49, secondaryReset: weeklyReset))
        let tooSoon = observation(70, at: now.addingTimeInterval(-1), secondaryUsed: 49, secondaryReset: weeklyReset)
        weekly.record(tooSoon)
        check(weekly.longTermProjection(bucket: tooSoon.buckets.first, now: tooSoon.observedAt) == nil,
              "the weekly trend needs a full 30-minute span")
        weekly.reset()
        weekly.record(observation(70, at: now.addingTimeInterval(-1800), secondaryUsed: 49, secondaryReset: weeklyReset))
        weekly.record(weeklyLast)
        let weeklyForecast = weekly.longTermProjection(bucket: weeklyLast.buckets.first, now: now)
        check(weeklyForecast?.windowLabel == "7d" &&
              abs((weeklyForecast?.estimatedDaysRemaining ?? -1) - (50 * 1800.0 / 86_400)) < 0.00001 &&
              weeklyForecast?.exhaustion == now.addingTimeInterval(90_000) && weeklyForecast?.remainingAtReset == 0,
              "the weekly trend estimates days remaining and exhaustion before reset")
        check(weekly.longTermProjection(bucket: weeklyLast.buckets.first, now: now.addingTimeInterval(301)) == nil,
              "the weekly trend expires when its last observation is stale")
        let weeklyOtherScope = observation(70, at: now.addingTimeInterval(1), scope: "account-b",
                                           secondaryUsed: 50, secondaryReset: weeklyReset)
        weekly.record(weeklyOtherScope)
        check(weekly.longTermProjection(bucket: weeklyOtherScope.buckets.first, now: weeklyOtherScope.observedAt) == nil,
              "weekly samples do not cross account scopes")
        let safeReset = now.addingTimeInterval(86_400)
        let safeLast = observation(70, at: now, secondaryUsed: 50, secondaryReset: safeReset)
        weekly.reset()
        weekly.record(observation(70, at: now.addingTimeInterval(-3600), secondaryUsed: 49, secondaryReset: safeReset))
        weekly.record(safeLast)
        let safeWeeklyForecast = weekly.longTermProjection(bucket: safeLast.buckets.first, now: now)
        check(safeWeeklyForecast?.exhaustion == nil &&
              abs((safeWeeklyForecast?.remainingAtReset ?? -1) - 26) < 0.00001,
              "the weekly trend reports projected remaining quota when it lasts until reset")
        let weeklyRefill = observation(70, at: now.addingTimeInterval(1), secondaryUsed: 49, secondaryReset: safeReset)
        weekly.record(weeklyRefill)
        check(weekly.longTermProjection(bucket: weeklyRefill.buckets.first, now: weeklyRefill.observedAt) == nil,
              "a weekly refill starts a new trend")

        let suite = "TideQuotaHistoryTests.\(UUID().uuidString)"
        let historyDefaults = UserDefaults(suiteName: suite)!
        defer { historyDefaults.removePersistentDomain(forName: suite) }
        let storageKey = "test-history"
        let current = Date()
        let shortReset = current.addingTimeInterval(3600)
        let longReset = current.addingTimeInterval(86_400)
        func liveObservation(_ used: Double, weeklyUsed: Double, offset: TimeInterval, scope: String = "account-a",
                             primaryReset: Date = shortReset) -> QuotaSnapshot {
            observation(used, at: current.addingTimeInterval(offset), scope: scope, reset: primaryReset,
                        secondaryUsed: weeklyUsed, secondaryReset: longReset)
        }
        var persistent = TideQuotaHistory(defaults: historyDefaults, storageKey: storageKey)
        persistent.record(liveObservation(48, weeklyUsed: 43, offset: -18_001))
        persistent.record(liveObservation(50, weeklyUsed: 45, offset: -1200))
        persistent.record(liveObservation(60, weeklyUsed: 46, offset: -600))
        let liveLast = liveObservation(70, weeklyUsed: 47, offset: 0)
        persistent.record(liveLast)
        var restoredHistory = TideQuotaHistory(defaults: historyDefaults, storageKey: storageKey)
        let liveBucket = liveLast.buckets.first
        let restoredShort = restoredHistory.projection(bucket: liveBucket, now: current)
        let restoredLong = restoredHistory.longTermProjection(bucket: liveBucket, now: current)
        check(restoredShort?.exhaustion == current.addingTimeInterval(1800) && restoredShort?.samples.count == 3 &&
              restoredLong != nil && restoredLong == persistent.longTermProjection(bucket: liveBucket, now: current),
              "both forecasts survive a restart and retain samples for their respective windows")

        let savedHistory = historyDefaults.data(forKey: storageKey)
        restoredHistory.record(liveObservation(70.5, weeklyUsed: 47.5, offset: 10))
        check(historyDefaults.data(forKey: storageKey) == savedHistory, "sub-point changes are throttled within one minute")
        restoredHistory.record(liveObservation(71, weeklyUsed: 47.5, offset: 20))
        let afterDelta = historyDefaults.data(forKey: storageKey)
        check(afterDelta != savedHistory, "a cumulative one-point change persists immediately")
        restoredHistory.record(liveObservation(71, weeklyUsed: 47.5, offset: 80))
        let afterInterval = historyDefaults.data(forKey: storageKey)
        check(afterInterval != afterDelta, "unchanged quota persists after one minute")
        restoredHistory.record(liveObservation(71, weeklyUsed: 47.5, offset: 81, primaryReset: shortReset.addingTimeInterval(60)))
        let afterReset = historyDefaults.data(forKey: storageKey)
        check(afterReset != afterInterval, "a changed reset persists immediately")
        let liveOtherScope = liveObservation(71, weeklyUsed: 47.5, offset: 82, scope: "account-b", primaryReset: shortReset.addingTimeInterval(60))
        restoredHistory.record(liveOtherScope)
        check(historyDefaults.data(forKey: storageKey) != afterReset, "an account scope change persists immediately")
        var switchedHistory = TideQuotaHistory(defaults: historyDefaults, storageKey: storageKey)
        check(switchedHistory.projection(bucket: liveOtherScope.buckets.first, now: liveOtherScope.observedAt) == nil &&
              switchedHistory.longTermProjection(bucket: liveOtherScope.buckets.first, now: liveOtherScope.observedAt) == nil,
              "a restart cannot restore short or long samples from the previous scope")
        switchedHistory.reset()
        check(historyDefaults.data(forKey: storageKey) == nil, "clearing history removes its stored samples")
        switchedHistory.record(liveLast)
        check(historyDefaults.data(forKey: storageKey) != nil, "clearing history preserves its storage configuration")

        check(QuotaPresentation.value(short, verified: true, now: now) == "84%", "remaining subtracts used")
        check(QuotaWindow(usedPercent: 0, windowDurationMins: 300, resetsAt: nil).remaining == 100, "zero usage is a valid full allowance")
        check(QuotaWindow(usedPercent: nil, windowDurationMins: 300, resetsAt: nil).remaining == nil, "unknown is not zero")
        check(QuotaWindow(usedPercent: 101, windowDurationMins: 300, resetsAt: nil).remaining == nil, "invalid usage rejected")
        check(QuotaPresentation.percent(0.4) == "<1%", "small remaining not rounded to exhausted")
        check(QuotaPresentation.percent(2.5) == "2.5%", "fractional percentage preserved")
        check(QuotaPresentation.percent(99.99) != "100%", "partially used allowance never rounded to full")
        let raw = Data(#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":99}},"rateLimitsByLimitId":{"other":{"primary":{"usedPercent":42}},"codex":{"primary":{"usedPercent":16}}}}"#.utf8)
        let response = try JSONDecoder().decode(RateLimitsResponse.self, from: raw)
        check(response.buckets().count == 2 && response.buckets().first?.id == "codex", "multi-bucket view replaces legacy without duplication")
        let account = AccountInfo(type: "chatgpt", id: "account-a", chatgptAccountId: nil, workspaceId: "work-a", email: "testing@example.com", planType: "plus")
        let other = AccountInfo(type: "chatgpt", id: "account-a", chatgptAccountId: nil, workspaceId: "work-b", email: "testing@example.com", planType: "plus")
        check(account.maskedLabel == "te***@example.com", "account label is masked")
        check(account.scopeKey != other.scopeKey, "different workspaces isolated when supplied")
        let encoded = try JSONEncoder().encode(p)
        let restored = try JSONDecoder().decode(Preferences.self, from: encoded)
        check(restored == p, "display preferences survive persistence")
        p.showPrimary = false; p.showSecondary = false; p.showIcon = false
        check(QuotaPresentation.menuTitle(snapshot: snapshot, preferences: p, verified: true, now: now) == "CodexUsageBar", "all metrics disabled leaves accessible app entry")

        let paceSuite = "CodexUsageBar.CoreTests.TidePace.\(UUID())"
        let paceDefaults = UserDefaults(suiteName: paceSuite)!
        defer { paceDefaults.removePersistentDomain(forName: paceSuite) }
        let client = TidePaceClient()
        let state = AppState(defaults: paceDefaults, client: client, reminderCenter: CoreTestReminderCenter(),
                             codexHome: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(paceSuite))
        let clientActivityAt = Date()
        let liveReset = clientActivityAt.addingTimeInterval(3600).timeIntervalSince1970
        func reading(used: Double, scope: String = "pace-a", reset: Double? = nil) -> QuotaSnapshot {
            let window = QuotaWindow(usedPercent: used, windowDurationMins: 300, resetsAt: reset ?? liveReset)
            let bucket = QuotaBucket(limitId: "codex", limitName: nil, primary: window, secondary: nil,
                                     planType: "plus", spendControlReached: nil, rateLimitReachedType: nil)
            return QuotaSnapshot(observedAt: Date(), accountScope: scope, accountLabel: scope, planType: "plus", buckets: [bucket])
        }
        state.snapshot = reading(used: 16)
        state.verified = true
        state.lastClientChange = clientActivityAt
        state.now = clientActivityAt.addingTimeInterval(30)
        check(state.tidePace == .surging, "Recent Codex activity triggers Surfing through the 30-second boundary")
        state.now = clientActivityAt.addingTimeInterval(31)
        check(state.tidePace == .calm, "Surfing returns to Calm after 30 seconds of inactivity")
        state.snapshot = reading(used: 0)
        state.now = clientActivityAt
        check(state.tidePace == .surging, "Surfing takes precedence over Full")
        state.snapshot = reading(used: 90)
        check(state.tidePace == .low, "Low quota takes precedence over Surfing")
        state.lastClientChange = nil

        func verify(_ result: QuotaSnapshot) async throws {
            await client.setSnapshot(result)
            state.refresh()
            for _ in 0..<200 where state.isRefreshing {
                try await Task.sleep(for: .milliseconds(5))
            }
            check(state.verified && state.snapshot == result && !state.isRefreshing, "Quota fixture reached the verified refresh path")
        }
        try await verify(reading(used: 16))
        check(state.lastQuotaDropAt == nil, "The first verified reading establishes a baseline")
        try await verify(reading(used: 17))
        check(state.lastQuotaDropAt == state.snapshot?.observedAt && state.tidePace == .surging,
              "A same-account, same-window 5h drop triggers Surfing without a forecast")
        try await verify(reading(used: 18, reset: liveReset + 60))
        check(state.lastQuotaDropAt == nil && state.tidePace == .calm, "A new reset window does not count as a drop")
        try await verify(reading(used: 19, scope: "pace-b", reset: liveReset + 60))
        check(state.lastQuotaDropAt == nil && state.tidePace == .calm, "A change of account does not count as a drop")

        state.lastClientChange = Date().addingTimeInterval(-29)
        check(state.tidePace == .surging, "Surfing starts before the scheduled inactivity tick")
        for _ in 0..<80 where state.tidePace == .surging {
            try await Task.sleep(for: .milliseconds(50))
        }
        check(state.tidePace == .calm, "The delayed tick ends Surfing without a refresh or clock timer")
        await state.stop()
        print("\(count) core checks passed")
    }

    private static func requireTestBundleID() throws -> String {
        guard let id = Bundle.main.bundleIdentifier else { throw CocoaError(.fileReadCorruptFile) }
        return id
    }
}

private actor TidePaceClient: QuotaClient {
    private var snapshot: QuotaSnapshot?

    func setSnapshot(_ snapshot: QuotaSnapshot) { self.snapshot = snapshot }
    func setHandler(_ value: @escaping @Sendable (CodexSignal) -> Void) {}
    func fetch(customPath: String) throws -> QuotaSnapshot {
        guard let snapshot else { throw CodexFailure.invalidResponse }
        return snapshot
    }
    func fetchUsage(expectedScope: String) throws -> TokenActivity { throw CodexFailure.unsupported }
    func shutdown() {}
}

private struct CoreTestReminderCenter: ReminderNotificationCenter {
    func permission() async -> ReminderPermission { .unavailable }
    func requestPermission() async throws -> Bool { false }
    func pendingIDs() async -> Set<String> { [] }
    func deliveredIDs() async -> Set<String> { [] }
    func add(_ reminder: ResetCreditReminder) async throws {}
    func removePending(_ ids: [String]) async {}
    func removeDelivered(_ ids: [String]) async {}
}
