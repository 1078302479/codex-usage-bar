import Foundation
import CryptoKit

struct QuotaWindow: Codable, Sendable, Equatable {
    let usedPercent: Double?
    let windowDurationMins: Int?
    let resetsAt: Double?

    var remaining: Double? {
        guard let usedPercent, usedPercent.isFinite, (0...100).contains(usedPercent) else { return nil }
        return 100 - usedPercent
    }
    var resetDate: Date? {
        guard let resetsAt, resetsAt.isFinite, resetsAt > 0, resetsAt <= 253402300799 else { return nil }
        return Date(timeIntervalSince1970: resetsAt)
    }
    var shortLabel: String {
        guard let n = windowDurationMins, n > 0 else { return L10n.t("额度", en: "Quota") }
        if n % 1440 == 0 { return "\(n / 1440)d" }
        if n % 60 == 0 { return "\(n / 60)h" }
        return "\(n)m"
    }
    var label: String {
        guard let n = windowDurationMins, n > 0 else { return L10n.t("额度窗口", en: "Quota window") }
        if n % 1440 == 0 { return L10n.t("\(n / 1440) 天窗口", en: "\(n / 1440)d window") }
        if n % 60 == 0 { return L10n.t("\(n / 60) 小时窗口", en: "\(n / 60)h window") }
        return L10n.t("\(n) 分钟窗口", en: "\(n)m window")
    }
    func isResetPending(at now: Date) -> Bool { resetDate.map { $0 <= now } ?? false }
}

struct QuotaBucket: Codable, Sendable, Equatable, Identifiable {
    let limitId: String?
    let limitName: String?
    let primary: QuotaWindow?
    let secondary: QuotaWindow?
    let planType: String?
    let spendControlReached: Bool?
    let rateLimitReachedType: String?
    var id: String { limitId ?? "legacy" }
    var displayName: String { limitName ?? limitId ?? "Codex" }
}

struct AccountInfo: Codable, Sendable, Equatable {
    let type: String?
    let id: String?
    let chatgptAccountId: String?
    let workspaceId: String?
    let email: String?
    let planType: String?

    var name: String? = nil

    var scopeKey: String? {
        guard let identifier = chatgptAccountId ?? id ?? email else { return nil }
        let value = [type ?? "unknown", identifier, workspaceId ?? "workspace-unavailable"].joined(separator: "|")
        return SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    var maskedLabel: String {
        guard let email, let at = email.lastIndex(of: "@") else { return "Codex 当前登录" }
        return String(email.prefix(2)) + "***" + email[at...]
    }
}

struct AccountResponse: Decodable, Sendable { let account: AccountInfo? }
struct RateLimitsResponse: Decodable, Sendable {
    let rateLimits: QuotaBucket?
    let rateLimitsByLimitId: [String: QuotaBucket]?
    let rateLimitResetCredits: ResetCreditSummary?
    private enum CodingKeys: String, CodingKey { case rateLimits, rateLimitsByLimitId, rateLimitResetCredits }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rateLimits = try c.decodeIfPresent(QuotaBucket.self, forKey: .rateLimits)
        rateLimitsByLimitId = try c.decodeIfPresent([String: QuotaBucket].self, forKey: .rateLimitsByLimitId)
        // An optional reward schema must never break ordinary quota validation.
        rateLimitResetCredits = try? c.decodeIfPresent(ResetCreditSummary.self, forKey: .rateLimitResetCredits)
    }
    func buckets() -> [QuotaBucket] {
        if let map = rateLimitsByLimitId, !map.isEmpty {
            return map.keys.sorted { a, b in a == "codex" ? b != "codex" : b == "codex" ? false : a < b }.compactMap { key in
                guard let bucket = map[key] else { return nil }
                return QuotaBucket(limitId: bucket.limitId ?? key, limitName: bucket.limitName,
                                   primary: bucket.primary, secondary: bucket.secondary, planType: bucket.planType,
                                   spendControlReached: bucket.spendControlReached, rateLimitReachedType: bucket.rateLimitReachedType)
            }
        }
        return rateLimits.map { [$0] } ?? []
    }
}

struct QuotaSnapshot: Codable, Sendable, Equatable {
    let observedAt: Date
    let accountScope: String?
    let accountLabel: String
    let planType: String?
    let buckets: [QuotaBucket]
    var accountName: String? = nil
    var accountEmail: String? = nil

    var displayEmail: String { accountEmail ?? accountLabel }
    var resetCredits: ResetCreditSummary? = nil
}

enum RefreshMode: String, Codable, CaseIterable, Sendable {
    case followClient, everyMinute, everyFiveMinutes, everyFifteenMinutes
    var title: String {
        switch self {
        case .followClient: return L10n.t("跟随 Codex 客户端（默认）", en: "Follow Codex client (default)")
        case .everyMinute: return L10n.t("每 1 分钟", en: "Every minute")
        case .everyFiveMinutes: return L10n.t("每 5 分钟", en: "Every 5 minutes")
        case .everyFifteenMinutes: return L10n.t("每 15 分钟", en: "Every 15 minutes")
        }
    }
    var interval: TimeInterval? {
        switch self {
        case .followClient: return nil
        case .everyMinute: return 60
        case .everyFiveMinutes: return 300
        case .everyFifteenMinutes: return 900
        }
    }
}

enum AppAppearance: String, Codable, CaseIterable, Sendable {
    case dark, light, system
    var title: String { self == .dark ? L10n.t("深色", en: "Dark") : self == .light ? L10n.t("浅色", en: "Light") : L10n.t("跟随系统", en: "System") }
}

struct PercentageColorRule: Codable, Sendable, Equatable, Identifiable {
    var id = UUID()
    var lower = 0
    var upper = 20
    var hex = "FF9F0A"
    func matches(_ value: Double) -> Bool {
        (0...100).contains(lower) && (lower...100).contains(upper) && value.isFinite &&
        value >= Double(lower) && value <= Double(upper) &&
        hex.count == 6 && hex.allSatisfy { $0.isHexDigit }
    }
}

enum TideMenuStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case ring, stack, bars, mini, legacy, bottles

    var id: Self { self }
    var title: String {
        switch self {
        case .ring: "双环"
        case .stack: "堆叠文字"
        case .bars: "双色条"
        case .mini: "信号灯"
        case .legacy: "单行文字"
        case .bottles: L10n.t("迷你液位瓶", en: "Mini Bottles")
        }
    }
}

enum TideMenuElement: String, CaseIterable, Codable, Sendable, Identifiable {
    case icon, shortQuota, longQuota, reset, plan, forecast, separator

    var id: Self { self }
    var title: String {
        switch self {
        case .icon: "图标"
        case .shortQuota: "5h 剩余"
        case .longQuota: "7d 剩余"
        case .reset: "重置时间"
        case .plan: "套餐名称"
        case .forecast: "预计用完"
        case .separator: "分隔符"
        }
    }

    func enabled(in p: Preferences) -> Bool {
        switch self {
        case .icon: p.showIcon
        case .shortQuota: p.showPrimary
        case .longQuota: p.showSecondary
        case .reset: p.showPrimaryReset || p.showSecondaryReset
        case .plan: p.showPlan
        case .forecast: p.tideShowForecast == true
        case .separator: p.useSeparator
        }
    }

    func toggle(in p: inout Preferences) {
        let next = !enabled(in: p)
        switch self {
        case .icon: p.showIcon = next
        case .shortQuota: p.showPrimary = next
        case .longQuota: p.showSecondary = next
        case .reset: p.showPrimaryReset = next; p.showSecondaryReset = next
        case .plan: p.showPlan = next
        case .forecast: p.tideShowForecast = next
        case .separator: p.useSeparator = next
        }
    }
}

enum TideSkin: String, Codable, CaseIterable, Sendable, Identifiable {
    case tide, glass, mono, terminal

    var id: Self { self }
    var title: String {
        switch self {
        case .tide: L10n.t("潮汐", en: "Tide")
        case .glass: L10n.t("玻璃", en: "Glass")
        case .mono: L10n.t("黑白", en: "Monochrome")
        case .terminal: L10n.t("终端", en: "Terminal")
        }
    }

    var subtitle: String {
        switch self {
        case .tide: L10n.t("暖纸与炭灰", en: "Warm paper and charcoal")
        case .glass: L10n.t("半透明磨砂", en: "Translucent frosted glass")
        case .mono: L10n.t("高对比度黑白", en: "High-contrast monochrome")
        case .terminal: L10n.t("等宽字与荧光绿", en: "Monospaced type and phosphor green")
        }
    }

    func recommendedHeatmapTheme(for palette: TideLiquidPalette) -> HeatmapColorTheme {
        switch self {
        case .mono: .mono
        case .terminal: .github
        case .tide, .glass: palette.recommendedHeatmapTheme
        }
    }
}

enum TideLiquidPalette: String, Codable, CaseIterable, Sendable, Identifiable {
    case classic, aurora, sunset, ocean, matcha, custom

    var id: Self { self }
    var title: String {
        switch self {
        case .classic: L10n.t("经典", en: "Classic")
        case .aurora: L10n.t("极光", en: "Aurora")
        case .sunset: L10n.t("日落", en: "Sunset")
        case .ocean: L10n.t("海洋", en: "Ocean")
        case .matcha: L10n.t("抹茶", en: "Matcha")
        case .custom: L10n.t("自定义", en: "Custom")
        }
    }

    var recommendedHeatmapTheme: HeatmapColorTheme {
        switch self {
        case .sunset: .lava
        case .matcha: .github
        case .classic, .aurora, .ocean, .custom: .indigo
        }
    }
}

enum TideViewMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case mini, standard, full

    var id: Self { self }
    var title: String {
        switch self {
        case .mini: L10n.t("迷你", en: "Mini")
        case .standard: L10n.t("标准", en: "Standard")
        case .full: L10n.t("完整", en: "Full")
        }
    }
}

enum TidePanelModule: String, Codable, CaseIterable, Sendable, Identifiable {
    case tanks, forecast, credits, summary, heatmap

    var id: Self { self }
    var title: String {
        switch self {
        case .tanks: L10n.t("浪 / 潮 液面卡", en: "Liquid Tanks")
        case .forecast: L10n.t("用完预测", en: "Forecast")
        case .credits: L10n.t("重置卡", en: "Reset Credits")
        case .summary: L10n.t("用量概览", en: "Usage Summary")
        case .heatmap: L10n.t("26 周热力图", en: "26-Week Heatmap")
        }
    }
}

enum HeatmapColorTheme: String, Codable, CaseIterable, Sendable, Identifiable {
    case indigo, github, lava, mono

    var id: Self { self }
    var title: String {
        switch self {
        case .indigo: L10n.t("靛蓝", en: "Indigo")
        case .github: L10n.t("GitHub 绿", en: "GitHub Green")
        case .lava: L10n.t("熔岩", en: "Lava")
        case .mono: L10n.t("黑白", en: "Monochrome")
        }
    }
}

enum TidePace: Equatable, Sendable {
    case calm, surging, low, full

    var badgeTitle: String {
        switch self {
        case .calm: L10n.t("🌊 平稳", en: "🌊 Calm")
        case .surging: L10n.t("🏄 冲浪中", en: "🏄 Surging")
        case .low: L10n.t("🌙 退潮", en: "🌙 Low Tide")
        case .full: L10n.t("✨ 满血", en: "✨ Full")
        }
    }
}

enum FloatingWidgetStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case seamless, pill, hairline

    var id: Self { self }
    var isCodexStyle: Bool { true }
    var title: String {
        switch self {
        case .seamless: L10n.t("无框纯融", en: "Seamless")
        case .pill: L10n.t("微灰嵌槽", en: "Soft Pill")
        case .hairline: L10n.t("同色细线", en: "Hairline")
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "seamless", "pill", "hairline":
            self = Self(rawValue: raw)!
        case "orb", "pillars", "arcs", "dots", "tanks", "rings", "singleWave", "codexCard", "codexSplit", "codexStrip", "codexSidebar":
            self = .seamless
        default:
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown FloatingWidgetStyle: \(raw)"))
        }
    }
}

enum FloatingWidgetAppRule: String, Codable, CaseIterable, Sendable, Identifiable {
    case always, frontmostApps, runningApps

    var id: Self { self }
    var title: String {
        switch self {
        case .always: L10n.t("始终显示", en: "Always Show")
        case .frontmostApps: L10n.t("指定应用在前台时", en: "When Selected Apps Active")
        case .runningApps: L10n.t("指定应用运行时", en: "When Selected Apps Running")
        }
    }
}

struct Preferences: Codable, Sendable, Equatable {
    static let floatingWidthRange = 160.0...560.0
    static let floatingHeightRange = 52.0...360.0
    var panelCompact: Bool? = nil
    var panelFitsScreen: Bool? = nil
    var primaryColorRules: [PercentageColorRule]? = nil
    var secondaryColorRules: [PercentageColorRule]? = nil
    var quotaCardColorLink: Bool? = nil
    var followsQuotaColors: Bool {
        get { quotaCardColorLink ?? true }
        set { quotaCardColorLink = newValue }
    }
    // Optional for backwards-compatible decoding of existing preferences.v1.
    var stackedDisplay: Bool? = nil
    var tideMenuStyle: TideMenuStyle? = nil
    var tideMenuOrder: [TideMenuElement]? = nil
    var tideShowForecast: Bool? = nil
    var tideLowThreshold: Double? = nil
    var tideHighThreshold: Double? = nil
    var tideSkin: TideSkin? = nil
    var tideLiquidPalette: TideLiquidPalette? = nil
    var customWaveHex: String? = nil
    var customTideHex: String? = nil
    var tideViewMode: TideViewMode? = nil
    var tideModuleOrder: [TidePanelModule]? = nil
    var tideHiddenModules: [TidePanelModule]? = nil
    var heatmapTheme: HeatmapColorTheme? = nil
    var showMoodBadge: Bool? = nil
    var soundFeedbackEnabled: Bool? = nil
    var hapticFeedbackEnabled: Bool? = nil
    var floatingWidgetOpacity: Double? = nil
    var floatingWidgetStyle: FloatingWidgetStyle? = nil
    var floatingWidgetWidth: Double? = nil
    var floatingWidgetHeight: Double? = nil
    var floatingWidgetX: Double? = nil
    var floatingWidgetY: Double? = nil
    var floatingWidgetPinned: Bool? = nil
    var floatingWidgetAppRule: FloatingWidgetAppRule? = nil
    var floatingWidgetBundleIDs: [String]? = nil

    var effectiveSkin: TideSkin { tideSkin ?? .tide }
    var effectiveLiquidPalette: TideLiquidPalette { tideLiquidPalette ?? .classic }
    var effectiveViewMode: TideViewMode { tideViewMode ?? .full }
    var effectiveModuleOrder: [TidePanelModule] {
        var seen = Set<TidePanelModule>()
        return ((tideModuleOrder ?? []) + TidePanelModule.allCases).filter { seen.insert($0).inserted }
    }
    var effectiveHiddenModules: Set<TidePanelModule> {
        Set(tideHiddenModules ?? []).subtracting([.tanks])
    }
    var effectiveHeatmapTheme: HeatmapColorTheme { heatmapTheme ?? .indigo }
    var effectiveShowMoodBadge: Bool { showMoodBadge ?? true }
    var effectiveSoundEnabled: Bool { soundFeedbackEnabled ?? false }
    var effectiveHapticEnabled: Bool { hapticFeedbackEnabled ?? true }
    var effectiveFloatingOpacity: Double {
        let opacity = floatingWidgetOpacity ?? 0.94
        return opacity.isNaN ? 0.94 : min(1, max(0.45, opacity))
    }
    var effectiveFloatingStyle: FloatingWidgetStyle { floatingWidgetStyle ?? .seamless }
    var effectiveFloatingWidth: Double {
        let width = floatingWidgetWidth ?? 224
        return width.isNaN ? 224 : min(Self.floatingWidthRange.upperBound, max(Self.floatingWidthRange.lowerBound, width))
    }
    var effectiveFloatingHeight: Double {
        let height = floatingWidgetHeight ?? 100
        return height.isNaN ? 100 : min(Self.floatingHeightRange.upperBound, max(Self.floatingHeightRange.lowerBound, height))
    }
    var effectiveFloatingAppRule: FloatingWidgetAppRule { floatingWidgetAppRule ?? .always }
    var effectiveFloatingBundleIDs: [String] {
        var seen = Set<String>()
        return (floatingWidgetBundleIDs ?? []).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    func shouldShowFloatingWidget(frontmostBundleID: String?, runningBundleIDs: Set<String>, allowSelf: Bool = false) -> Bool {
        let selected = effectiveFloatingBundleIDs
        guard !selected.isEmpty else { return true }
        switch effectiveFloatingAppRule {
        case .always: return true
        case .frontmostApps:
            guard let frontmostBundleID else { return false }
            return (allowSelf && frontmostBundleID == Bundle.main.bundleIdentifier) || selected.contains(frontmostBundleID)
        case .runningApps: return !runningBundleIDs.isDisjoint(with: selected)
        }
    }

    var menuStyle: TideMenuStyle { tideMenuStyle ?? stackedDisplay.map { $0 ? .stack : .legacy } ?? .ring }
    var menuElements: [TideMenuElement] {
        var seen = Set<TideMenuElement>()
        return ((tideMenuOrder ?? []) + TideMenuElement.allCases).filter { seen.insert($0).inserted }
    }
    var isStacked: Bool {
        get { stackedDisplay == true }
        set { stackedDisplay = newValue; tideMenuStyle = newValue ? .stack : .legacy }
    }
    var showIcon = true
    var showPrimary = true
    var showSecondary = true
    var showPrimaryReset = false
    var showSecondaryReset = false
    var showPlan = false
    var showLabels = true
    var resetDescriptions: Bool? = nil
    var showResetDescriptions: Bool {
        get { resetDescriptions ?? showLabels }
        set { resetDescriptions = newValue }
    }
    var useSeparator = true
    var separator = "|"
    var refreshMode: RefreshMode = .followClient
    var appearance: AppAppearance = .light
    var timeZoneMode: TimeZonePreference? = nil
    var appLanguage: AppLanguage? = nil
    var effectiveTimeZoneMode: TimeZonePreference { timeZoneMode ?? .system }
    var effectiveAppLanguage: AppLanguage { appLanguage ?? .system }
    var selectedBucket = "codex"
    var cliPath = ""
    // Optional fields for Antigravity dual-platform mode (backwards-compatible with preferences.v1).
    var antigravityEnabled: Bool? = nil
    var antigravitySourceMode: String? = nil
    var antigravityCLIPath: String? = nil
    var antigravityPinnedGroup: String? = nil
    var antigravityOverviewStyle: String? = nil
    var dualMenuBarMode: String? = nil
    var dualMenuBarSinglePin: String? = nil
    var antigravityPlanOverride: String? = nil
}

enum QuotaPresentation {
    static let staleAfter: TimeInterval = 300
    static func percent(_ value: Double) -> String {
        if value > 0 && value < 1 { return "<1%" }
        // Never round a nonzero allowance to zero, or a partially used allowance to 100%.
        if value == 100 { return "100%" }
        if value == 0 { return "0%" }
        if value == value.rounded() { return String(format: "%.0f%%", value) }
        return String(format: "%.1f%%", min(99.9, value))
    }
    static func value(_ window: QuotaWindow?, verified: Bool, now: Date) -> String {
        guard verified, let window, let remaining = window.remaining, !window.isResetPending(at: now) else { return "--" }
        return percent(remaining)
    }
    static func time(_ date: Date) -> String {
        AppLocalization.formatDate(date, format: "HH:mm")
    }
    static func resetLabel(_ window: QuotaWindow?, now: Date) -> String {
        guard let date = window?.resetDate else { return L10n.t("重置时间未知", en: "Reset time unknown") }
        if date <= now { return L10n.t("预计重置时间已到，待确认", en: "Reset due, awaiting verification") }
        let calendar = AppLocalization.calendar
        let sameDay = calendar.isDate(date, inSameDayAs: now)
        let time = AppLocalization.formatDate(date, format: sameDay ? "HH:mm" : "MM-dd HH:mm", calendar: calendar)
        let label = sameDay ? L10n.t("今天 \(time)", en: "today at \(time)") : time
        return L10n.t("\(label) 重置", en: "Resets \(label)")
    }
    static func resetCountdown(_ window: QuotaWindow?, now: Date) -> String? {
        guard let interval = window?.resetDate?.timeIntervalSince(now), interval.isFinite, interval > 0 else { return nil }
        let minutes = Int(ceil(interval / 60))
        let hours = minutes / 60
        if hours >= 24 { return L10n.t("剩 \(hours / 24)d \(hours % 24)h", en: "\(hours / 24)d \(hours % 24)h left") }
        if hours > 0 { return L10n.t("剩 \(hours)h \(minutes % 60)m", en: "\(hours)h \(minutes % 60)m left") }
        return L10n.t("剩 \(minutes)m", en: "\(minutes)m left")
    }
    static func selectedBucket(_ snapshot: QuotaSnapshot?, preferences: Preferences) -> QuotaBucket? {
        snapshot?.buckets.first { $0.id == preferences.selectedBucket } ?? snapshot?.buckets.first { $0.id == "codex" } ?? snapshot?.buckets.first
    }
    struct AccountQuota {
        let windows: [AccountQuotaWindow]
        let cached: Bool

        var summary: String {
            guard !windows.isEmpty else { return L10n.t("额度待核验", en: "Quota awaiting verification") }
            let parts = windows.map { "\($0.label) \($0.remaining.map(QuotaPresentation.percent) ?? L10n.t("待核验", en: "Unverified"))" }
            return (parts + (cached ? [L10n.t("上次核验", en: "Cached")] : [])).joined(separator: " · ")
        }
    }

    struct AccountQuotaWindow: Identifiable {
        let id: Int
        let label: String
        let remaining: Double?
    }

    static func accountQuota(snapshot: QuotaSnapshot?, verified: Bool, now: Date) -> AccountQuota {
        guard let snapshot, let bucket = selectedBucket(snapshot, preferences: Preferences()),
              bucket.primary != nil || bucket.secondary != nil else { return AccountQuota(windows: [], cached: false) }
        let isFree = (snapshot.planType ?? bucket.planType)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "free"
        let windows = [(bucket.primary, L10n.t("短周期", en: "Short")), (bucket.secondary, L10n.t("长期", en: "Long"))]
        let columns = windows.enumerated().compactMap { index, pair -> AccountQuotaWindow? in
            let (window, fallback) = pair
            if window == nil && isFree { return nil }
            let remaining = window?.isResetPending(at: now) == true ? nil : window?.remaining
            return AccountQuotaWindow(id: index, label: window?.shortLabel ?? fallback, remaining: remaining)
        }
        let cached = columns.contains { $0.remaining != nil } && (!verified || now.timeIntervalSince(snapshot.observedAt) > staleAfter)
        return AccountQuota(windows: columns, cached: cached)
    }
    static func stackedLines(snapshot: QuotaSnapshot?, preferences p: Preferences, verified: Bool, now: Date) -> [String] {
        // Reuse the exact accuracy/formatting rules of the normal menu title.
        var top = p
        top.isStacked = false; top.showIcon = true
        top.showPrimary = false; top.showPrimaryReset = false
        var bottom = p
        bottom.isStacked = false; bottom.showIcon = true
        bottom.showSecondary = false; bottom.showSecondaryReset = false; bottom.showPlan = false
        let rows = [menuTitle(snapshot: snapshot, preferences: top, verified: verified, now: now),
                    menuTitle(snapshot: snapshot, preferences: bottom, verified: verified, now: now)].filter { !$0.isEmpty }
        return rows.isEmpty && !p.showIcon ? ["CodexUsageBar"] : rows
    }
    static func menuTitle(snapshot: QuotaSnapshot?, preferences p: Preferences, verified: Bool, now: Date) -> String {
        let bucket = selectedBucket(snapshot, preferences: p)
        var fields: [String] = []
        let stale = snapshot.map { now.timeIntervalSince($0.observedAt) > staleAfter } ?? false
        func remaining(_ w: QuotaWindow?, fallback: String) -> String {
            let number = value(w, verified: verified, now: now)
            let label = p.showLabels ? "\(w?.shortLabel ?? fallback) " : ""
            return label + number + (number != "--" && stale ? "*" : "")
        }
        if p.showPrimary { fields.append(remaining(bucket?.primary, fallback: L10n.t("短期", en: "Short"))) }
        if p.showSecondary { fields.append(remaining(bucket?.secondary, fallback: L10n.t("长期", en: "Long"))) }
        if p.showPrimaryReset {
            let text = verified ? bucket?.primary?.resetDate.map(time) ?? "--" : "--"
            fields.append((p.showResetDescriptions ? L10n.t("短期重置 ", en: "Short reset ") : "") + text)
        }
        if p.showSecondaryReset {
            let date = bucket?.secondary?.resetDate
            fields.append((p.showResetDescriptions ? L10n.t("长期重置 ", en: "Long reset ") : "") + (verified ? date.map { AppLocalization.formatDate($0, format: "MM-dd") } ?? "--" : "--"))
        }
        if p.showPlan { fields.append(verified ? snapshot?.planType?.capitalized ?? L10n.t("套餐未知", en: "Unknown plan") : L10n.t("账号待核验", en: "Unverified account")) }
        if fields.isEmpty { return p.showIcon ? "" : "CodexUsageBar" }
        let separator = ["|", "·", "/", "—"].contains(p.separator) ? p.separator : "|"
        return fields.joined(separator: p.useSeparator ? " \(separator) " : " ")
    }
}

enum CodexFailure: Error, LocalizedError, Sendable, Equatable {
    case missingCLI, authRequired, unsupported, timeout, processStopped, invalidResponse, accountChanged, noQuota, permissionDenied
    case networkUnavailable, serviceUnavailable

    var canRetry: Bool {
        switch self {
        case .networkUnavailable, .serviceUnavailable, .timeout, .processStopped, .accountChanged, .noQuota: return true
        case .missingCLI, .authRequired, .unsupported, .permissionDenied, .invalidResponse: return false
        }
    }
    var errorDescription: String? {
        switch self {
        case .missingCLI: return L10n.t("所选路径中未找到 Codex CLI。请在设置中选择 Codex / ChatGPT 应用或 codex 可执行文件，也可留空自动发现。", en: "Codex CLI was not found at the selected path. In Settings, choose the Codex or ChatGPT app or the codex executable. Leave the path blank for auto-detection.")
        case .authRequired: return L10n.t("本机 Codex 尚未提供可用的 ChatGPT 登录，请在终端完成 codex login 后重试。", en: "No active ChatGPT login was found. Run codex login in Terminal and try again.")
        case .unsupported: return L10n.t("当前 Codex 版本不支持额度读取，请更新 Codex。", en: "Update Codex to a version that supports quota checks.")
        case .timeout: return L10n.t("额度查询超时，将自动重新核验，也可点击刷新立即重试。", en: "The quota check timed out. It will retry automatically. Choose Refresh to retry now.")
        case .processStopped: return L10n.t("Codex 连接已断开，将自动重连，也可点击刷新立即重试。", en: "Codex disconnected. It will reconnect automatically. Choose Refresh to reconnect now.")
        case .invalidResponse: return L10n.t("返回的数据格式无法确认。请检查或更新本机 Codex，再点击刷新重试。", en: "The Codex response could not be read. Check or update the local client and refresh.")
        case .accountChanged: return L10n.t("查询期间登录账号发生变化，正在等待重新核验。", en: "The active account changed during the check. Waiting for verification.")
        case .noQuota: return L10n.t("当前账号未返回可展示的套餐额度。", en: "The provider did not return plan quota for this account.")
        case .permissionDenied: return L10n.t("当前运行环境阻止了 Codex 启动，请确认应用有正常的本机运行权限。", en: "The current environment blocked Codex from launching. Check the app’s local permissions.")
        case .networkUnavailable: return L10n.t("网络请求失败，请检查网络或代理。将自动重试，也可点击刷新立即重试。", en: "The network request failed. Check your network or proxy. The check will retry automatically. Choose Refresh to retry now.")
        case .serviceUnavailable: return L10n.t("服务暂时不可用或请求受限，将稍后自动重试。", en: "The service is unavailable or rate limited. The check will retry automatically.")
        }
    }
}
