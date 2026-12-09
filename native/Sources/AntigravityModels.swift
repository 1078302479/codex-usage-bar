import Foundation
import CryptoKit

enum AntigravityDataSourceMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case cli
    case statusline

    var id: Self { self }
    var title: String {
        switch self {
        case .cli: return "agy CLI (/usage)"
        case .statusline: return L10n.t("状态栏 JSON 监听", en: "Watch Status Bar JSON")
        }
    }
    var shortTitle: String {
        switch self {
        case .cli: return "agy CLI"
        case .statusline: return L10n.t("状态栏 JSON", en: "Status Bar JSON")
        }
    }
    var detail: String {
        switch self {
        case .cli: return L10n.t("按需调用本机 agy CLI 获取 /usage，支持手动刷新与后台核验。", en: "Read /usage from the local agy CLI during manual refresh and background checks.")
        case .statusline: return L10n.t("监听活跃会话通过 /statusline 推送的状态 JSON，无需额外查询。", en: "Watch for JSON updates from /statusline in the active session.")
        }
    }
}

enum AntigravityOverviewStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case detail
    case rings
    case bars

    var id: Self { self }
    var title: String {
        switch self {
        case .detail: return L10n.t("详细卡片", en: "Detailed Cards")
        case .rings: return L10n.t("极简双环", en: "Compact Rings")
        case .bars: return L10n.t("紧凑色条", en: "Compact Bars")
        }
    }
}

enum DualMenuBarMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case dual
    case smart
    case single

    var id: Self { self }
    var title: String {
        switch self {
        case .dual: return "双源同显"
        case .smart: return "低额优先"
        case .single: return "单源固定"
        }
    }
    var subtitle: String {
        switch self {
        case .dual: return "同时展示 Codex + 固定的 AG 组"
        case .smart: return "平时仅 Codex，AG 低于阈值浮显"
        case .single: return "极简占位，只显示当前固定源"
        }
    }
}

enum DualPlatformPin: String, Codable, CaseIterable, Sendable, Identifiable {
    case codex
    case antigravity

    var id: Self { self }
    var title: String {
        switch self {
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }
}

enum PanelPlatformTab: String, Codable, CaseIterable, Sendable, Identifiable {
    case overview
    case codex
    case antigravity

    var id: Self { self }
    var title: String {
        switch self {
        case .overview: return L10n.t("总览", en: "Overview")
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }
}

extension Preferences {
    var isAntigravityEnabled: Bool {
        get { antigravityEnabled == true }
        set { antigravityEnabled = newValue }
    }

    var effectiveAntigravitySourceMode: AntigravityDataSourceMode {
        get { antigravitySourceMode.flatMap(AntigravityDataSourceMode.init(rawValue:)) ?? .cli }
        set { antigravitySourceMode = newValue.rawValue }
    }

    var effectiveAntigravityPinnedGroup: String {
        get {
            let trimmed = antigravityPinnedGroup?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? "gemini" : trimmed
        }
        set { antigravityPinnedGroup = newValue }
    }

    var effectiveAntigravityOverviewStyle: AntigravityOverviewStyle {
        get { antigravityOverviewStyle.flatMap(AntigravityOverviewStyle.init(rawValue:)) ?? .detail }
        set { antigravityOverviewStyle = newValue.rawValue }
    }

    var effectiveDualMenuBarMode: DualMenuBarMode {
        get { dualMenuBarMode.flatMap(DualMenuBarMode.init(rawValue:)) ?? .dual }
        set { dualMenuBarMode = newValue.rawValue }
    }

    var effectiveDualMenuBarSinglePin: DualPlatformPin {
        get { dualMenuBarSinglePin.flatMap(DualPlatformPin.init(rawValue:)) ?? .codex }
        set { dualMenuBarSinglePin = newValue.rawValue }
    }

    var effectiveAntigravityPlanOverride: String {
        get { antigravityPlanOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            antigravityPlanOverride = trimmed.isEmpty ? nil : trimmed
        }
    }
}

struct AntigravityQuotaGroup: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let shortTag: String
    let modelsDescription: String
    let primary: QuotaWindow?
    let secondary: QuotaWindow?
    let remainingAmount: Double?
    let unit: String?
    let disabled: Bool

    init(
        id: String,
        name: String,
        shortTag: String,
        modelsDescription: String,
        primary: QuotaWindow?,
        secondary: QuotaWindow?,
        remainingAmount: Double? = nil,
        unit: String? = nil,
        disabled: Bool = false
    ) {
        self.id = id
        self.name = name
        self.shortTag = shortTag
        self.modelsDescription = modelsDescription
        self.primary = primary
        self.secondary = secondary
        self.remainingAmount = remainingAmount
        self.unit = unit
        self.disabled = disabled
    }

    var isWeekOnly: Bool { primary == nil && secondary != nil }

    func minimumRemaining(at now: Date) -> Double? {
        guard !disabled else { return nil }
        let values = [primary, secondary].compactMap { window -> Double? in
            guard let window, !window.isResetPending(at: now) else { return nil }
            return window.remaining
        }
        return values.min()
    }

    var asQuotaBucket: QuotaBucket {
        QuotaBucket(
            limitId: id,
            limitName: name,
            primary: primary,
            secondary: secondary,
            planType: nil,
            spendControlReached: disabled ? true : nil,
            rateLimitReachedType: nil
        )
    }
}

struct AntigravitySnapshot: Codable, Sendable, Equatable {
    let observedAt: Date
    let source: AntigravityDataSourceMode
    let accountScope: String?
    let accountLabel: String
    let accountEmail: String?
    let planTier: String?
    let groups: [AntigravityQuotaGroup]

    var displayEmail: String { accountEmail ?? accountLabel }

    func group(id: String) -> AntigravityQuotaGroup? {
        groups.first { $0.id == id } ?? groups.first
    }

    func asQuotaSnapshot() -> QuotaSnapshot {
        QuotaSnapshot(
            observedAt: observedAt,
            accountScope: accountScope,
            accountLabel: accountLabel,
            planType: planTier,
            buckets: groups.map(\.asQuotaBucket),
            accountName: nil,
            accountEmail: accountEmail,
            resetCredits: nil
        )
    }

    static func scopeKey(email: String?) -> String? {
        guard let raw = email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return nil
        }
        let value = "antigravity|" + raw
        return SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func maskedLabel(email: String?) -> String {
        guard let raw = email?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
              let at = raw.lastIndex(of: "@") else {
            return "Antigravity 当前账号"
        }
        return String(raw.prefix(2)) + "***" + raw[at...]
    }
}

enum AntigravityFailure: Error, LocalizedError, Sendable, Equatable {
    case missingCLI
    case authRequired
    case statuslineWaiting
    case timeout
    case processStopped
    case invalidResponse
    case noQuota
    case serviceUnavailable

    var canRetry: Bool {
        switch self {
        case .timeout, .processStopped, .serviceUnavailable, .noQuota:
            return true
        case .missingCLI, .authRequired, .statuslineWaiting, .invalidResponse:
            return false
        }
    }

    var title: String {
        switch self {
        case .missingCLI: return L10n.t("缺少 CLI", en: "CLI missing")
        case .authRequired: return L10n.t("等待登录", en: "Awaiting sign-in")
        case .statuslineWaiting: return L10n.t("等待推送", en: "Awaiting JSON")
        case .timeout: return L10n.t("核验超时", en: "Check timed out")
        case .processStopped: return L10n.t("进程中断", en: "Process stopped")
        case .invalidResponse: return L10n.t("格式异常", en: "Unrecognized response")
        case .noQuota: return L10n.t("无可用额度", en: "No quota available")
        case .serviceUnavailable: return L10n.t("服务暂不可用", en: "Service unavailable")
        }
    }

    var errorDescription: String? {
        switch self {
        case .missingCLI:
            return "未检测到本机 agy 可执行文件。请先安装 Antigravity CLI，或在「设置 → 连接与更新」中指定路径。"
        case .authRequired:
            return "本机 Antigravity 尚未登录。请先在终端完成 agy 登录，再点击重新核验。"
        case .statuslineWaiting:
            return "尚未收到状态栏 JSON 推送。请先在 Antigravity CLI 中执行 /statusline 配置桥接脚本并启动一次会话。"
        case .timeout:
            return "Antigravity 核验超时，将自动重试，也可手动刷新。"
        case .processStopped:
            return "Antigravity CLI 进程意外退出，将自动重试。"
        case .invalidResponse:
            return "Antigravity 返回的数据格式无法解析，请确认 CLI 版本后重试。"
        case .noQuota:
            return "当前 Antigravity 响应中未包含可展示的模型组额度。"
        case .serviceUnavailable:
            return "Antigravity 额度服务暂时不可用，将稍后自动重试。"
        }
    }
}

enum AntigravityParser {
    private struct ParsedBucket {
        let key: String
        let groupID: String
        let groupName: String
        let shortTag: String
        let modelsDescription: String
        let isLongWindow: Bool
        let window: QuotaWindow
        let amount: Double?
        let unit: String?
        let disabled: Bool
    }

    static func parseStatuslineJSON(_ data: Data, observedAt: Date = Date()) throws -> AntigravitySnapshot {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AntigravityFailure.invalidResponse
        }
        return try parseStructuredObject(root, source: .statusline, observedAt: observedAt)
    }

    static func parseCLIOutput(_ data: Data, observedAt: Date = Date()) throws -> AntigravitySnapshot {
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let unwrapped = unwrapCLIEnvelope(root) {
                if let snap = try? parseStructuredObject(unwrapped, source: .cli, observedAt: observedAt) {
                    return snap
                }
            }
            if let snap = try? parseStructuredObject(root, source: .cli, observedAt: observedAt) {
                return snap
            }
            // Some headless JSON outputs embed human-readable /usage text in `result` or `response`.
            for key in ["result", "response", "text", "output", "message"] {
                if let text = root[key] as? String, !text.isEmpty {
                    if let snap = try? parseUsageText(text, source: .cli, observedAt: observedAt,
                                                      fallbackEmail: extractEmail(from: root),
                                                      fallbackPlan: extractPlan(from: root)) {
                        return snap
                    }
                }
            }
        }
        if let text = String(data: data, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return try parseUsageText(text, source: .cli, observedAt: observedAt)
        }
        throw AntigravityFailure.invalidResponse
    }

    private static func unwrapCLIEnvelope(_ root: [String: Any]) -> [String: Any]? {
        if let command = root["command"] as? [String: Any],
           let data = command["data"] as? [String: Any] {
            var merged = data
            if merged["email"] == nil, let email = extractEmail(from: root) { merged["email"] = email }
            if merged["plan_tier"] == nil, let plan = extractPlan(from: root) { merged["plan_tier"] = plan }
            return merged
        }
        for key in ["usage", "data", "payload", "result", "status"] {
            if let nested = root[key] as? [String: Any] {
                var merged = nested
                if merged["email"] == nil, let email = extractEmail(from: root) { merged["email"] = email }
                if merged["plan_tier"] == nil, let plan = extractPlan(from: root) { merged["plan_tier"] = plan }
                return merged
            }
        }
        return nil
    }

    private static func parseStructuredObject(
        _ root: [String: Any],
        source: AntigravityDataSourceMode,
        observedAt: Date
    ) throws -> AntigravitySnapshot {
        let email = extractEmail(from: root)
        let plan = extractPlan(from: root)
        var parsed: [ParsedBucket] = []

        // Official `agy -p /usage --output-format json` shape: command.data.groups[].buckets[]
        if let groupArray = root["groups"] as? [[String: Any]] {
            for groupDict in groupArray {
                let groupName = (groupDict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let rawDesc = (groupDict["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanedDesc = rawDesc?
                    .replacingOccurrences(of: "Models within this group:", with: "", options: .caseInsensitive)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let groupBuckets = groupDict["buckets"] as? [[String: Any]], !groupBuckets.isEmpty {
                    for bucketDict in groupBuckets {
                        var enriched = bucketDict
                        if enriched["group"] == nil && !groupName.isEmpty { enriched["group"] = groupName }
                        if enriched["models"] == nil, let cleanedDesc, !cleanedDesc.isEmpty { enriched["models"] = cleanedDesc }
                        if let bucket = parseBucketEntry(key: bucketDict["id"] as? String ?? groupName, dict: enriched, observedAt: observedAt) {
                            parsed.append(bucket)
                        }
                    }
                } else if let bucket = parseBucketEntry(key: nil, dict: groupDict, observedAt: observedAt) {
                    parsed.append(bucket)
                }
            }
        } else if let quotaDict = (root["quota"] as? [String: Any]) ?? (root["quotas"] as? [String: Any]) ?? (root["buckets"] as? [String: Any]) {
            if let nestedBuckets = quotaDict["buckets"] as? [[String: Any]] {
                for item in nestedBuckets {
                    if let bucket = parseBucketEntry(key: nil, dict: item, observedAt: observedAt) {
                        parsed.append(bucket)
                    }
                }
            } else {
                for (key, value) in quotaDict {
                    if let dict = value as? [String: Any],
                       let bucket = parseBucketEntry(key: key, dict: dict, observedAt: observedAt) {
                        parsed.append(bucket)
                    }
                }
            }
        } else if let quotaArray = (root["quota"] as? [[String: Any]]) ?? (root["buckets"] as? [[String: Any]]) {
            for item in quotaArray {
                if let bucket = parseBucketEntry(key: nil, dict: item, observedAt: observedAt) {
                    parsed.append(bucket)
                }
            }
        }

        let groups = assembleGroups(from: parsed)
        guard !groups.isEmpty else { throw AntigravityFailure.noQuota }

        let resolvedScope = AntigravitySnapshot.scopeKey(email: email)
            ?? (source == .cli ? "antigravity-cli-local" : "antigravity-statusline-local")
        let resolvedLabel = email != nil ? AntigravitySnapshot.maskedLabel(email: email) : "Antigravity 本机登录"

        return AntigravitySnapshot(
            observedAt: observedAt,
            source: source,
            accountScope: resolvedScope,
            accountLabel: resolvedLabel,
            accountEmail: email,
            planTier: plan,
            groups: groups
        )
    }

    private static func parseBucketEntry(key: String?, dict: [String: Any], observedAt: Date) -> ParsedBucket? {
        let rawKey = (key ?? (dict["id"] as? String) ?? (dict["bucket_id"] as? String) ?? (dict["name"] as? String) ?? (dict["group"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawKey.isEmpty else { return nil }
        let lowered = rawKey.lowercased()

        // Exclude image / media-only buckets as requested.
        if lowered.contains("image") || lowered.contains("imagen") || lowered.contains("media") || lowered.contains("video") || lowered.contains("veo") {
            return nil
        }

        // Check nested primary/secondary group format directly if provided.
        if let primaryDict = dict["primary"] as? [String: Any] {
            if let w = parseWindow(primaryDict, defaultDurationMins: 300, observedAt: observedAt) {
                let meta = classifyGroup(key: rawKey, explicitName: dict["name"] as? String, explicitModels: dict["models"] as? String)
                return ParsedBucket(key: rawKey + "-5h", groupID: meta.id, groupName: meta.name, shortTag: meta.shortTag,
                                    modelsDescription: meta.models, isLongWindow: false, window: w,
                                    amount: doubleValue(primaryDict["remaining_amount"]), unit: primaryDict["unit"] as? String,
                                    disabled: (dict["disabled"] as? Bool) == true)
            }
        }

        let isLong = isLongWindowKey(lowered, dict: dict)
        let defaultMins = isLong ? 10_080 : 300
        guard let window = parseWindow(dict, defaultDurationMins: defaultMins, observedAt: observedAt) else {
            return nil
        }
        let classifyHint = ((dict["group"] as? String) ?? "") + " " + rawKey
        let meta = classifyGroup(key: classifyHint, explicitName: dict["label"] as? String ?? dict["display_name"] as? String ?? dict["group"] as? String, explicitModels: dict["models"] as? String)
        let amount = doubleValue(dict["remaining_amount"] ?? dict["remainingAmount"])
        let unit = (dict["unit"] as? String) ?? (dict["amount_unit"] as? String)
        let disabled = (dict["disabled"] as? Bool) == true
        return ParsedBucket(
            key: rawKey,
            groupID: meta.id,
            groupName: meta.name,
            shortTag: meta.shortTag,
            modelsDescription: meta.models,
            isLongWindow: isLong,
            window: window,
            amount: amount,
            unit: unit,
            disabled: disabled
        )
    }

    private static func parseWindow(_ dict: [String: Any], defaultDurationMins: Int, observedAt: Date) -> QuotaWindow? {
        let disabled = (dict["disabled"] as? Bool) == true
        var usedPercent: Double?

        if let frac = doubleValue(dict["remaining_fraction"] ?? dict["remainingFraction"]), frac.isFinite, (0...1).contains(frac) {
            let rawRemaining = frac * 100
            let normalizedRemaining: Double
            if rawRemaining <= 0 {
                normalizedRemaining = 0
            } else if rawRemaining >= 100 {
                normalizedRemaining = 100
            } else if rawRemaining < 1 {
                normalizedRemaining = rawRemaining
            } else {
                // Match official `agy /usage` whole-percent display and Codex's typography,
                // while never rounding a partially used pool up to 100% or a nonzero pool down to 0%.
                normalizedRemaining = min(99, max(1, rawRemaining.rounded()))
            }
            usedPercent = 100 - normalizedRemaining
        } else if let remPct = doubleValue(dict["remaining_percentage"] ?? dict["remainingPercentage"] ?? dict["remaining_percent"]),
                  remPct.isFinite, (0...100).contains(remPct) {
            usedPercent = 100 - remPct
        } else if let usedPct = doubleValue(dict["used_percentage"] ?? dict["usedPercentage"] ?? dict["used_percent"]),
                  usedPct.isFinite, (0...100).contains(usedPct) {
            usedPercent = usedPct
        }

        guard usedPercent != nil || disabled else { return nil }

        let durationMins: Int
        if let mins = intValue(dict["window_duration_mins"] ?? dict["windowDurationMins"]), mins > 0 {
            durationMins = mins
        } else if let hours = intValue(dict["window_hours"] ?? dict["windowHours"]), hours > 0 {
            durationMins = hours * 60
        } else {
            durationMins = defaultDurationMins
        }

        let resetsAt = parseResetTimestamp(dict, observedAt: observedAt)
        return QuotaWindow(usedPercent: disabled ? nil : usedPercent, windowDurationMins: durationMins, resetsAt: resetsAt)
    }

    private static func parseResetTimestamp(_ dict: [String: Any], observedAt: Date) -> Double? {
        if let iso = (dict["reset_time"] as? String) ?? (dict["resetTime"] as? String) ?? (dict["resets_at"] as? String) ?? (dict["resetsAt"] as? String) {
            if let date = parseISO8601(iso) { return date.timeIntervalSince1970 }
        }
        if let epoch = doubleValue(dict["resets_at"] ?? dict["resetsAt"] ?? dict["reset_timestamp"]), epoch.isFinite, epoch > 1_000_000_000 {
            return epoch > 1_000_000_000_000 ? epoch / 1000 : epoch
        }
        if let seconds = doubleValue(dict["reset_in_seconds"] ?? dict["resetInSeconds"]), seconds.isFinite, seconds > 0 {
            return observedAt.addingTimeInterval(seconds).timeIntervalSince1970
        }
        return nil
    }

    private static func parseISO8601(_ value: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFrac.date(from: value) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: value)
    }

    private static func assembleGroups(from buckets: [ParsedBucket]) -> [AntigravityQuotaGroup] {
        var grouped: [String: (name: String, shortTag: String, models: String, primary: QuotaWindow?, secondary: QuotaWindow?, amount: Double?, unit: String?, disabled: Bool)] = [:]
        var order: [String] = []

        for item in buckets {
            if grouped[item.groupID] == nil {
                order.append(item.groupID)
                grouped[item.groupID] = (item.groupName, item.shortTag, item.modelsDescription, nil, nil, item.amount, item.unit, item.disabled)
            }
            guard var entry = grouped[item.groupID] else { continue }
            if item.isLongWindow {
                if entry.secondary == nil { entry.secondary = item.window }
            } else {
                if entry.primary == nil { entry.primary = item.window }
                else if entry.secondary == nil { entry.secondary = item.window }
            }
            if entry.amount == nil { entry.amount = item.amount; entry.unit = item.unit }
            entry.disabled = entry.disabled && item.disabled
            grouped[item.groupID] = entry
        }

        let priority: [String: Int] = ["gemini": 0, "claude": 1]
        let sortedIDs = order.sorted { lhs, rhs in
            let lp = priority[lhs] ?? 99
            let rp = priority[rhs] ?? 99
            return lp != rp ? lp < rp : lhs < rhs
        }

        return sortedIDs.compactMap { id in
            guard let entry = grouped[id], entry.primary != nil || entry.secondary != nil || entry.disabled else { return nil }
            return AntigravityQuotaGroup(
                id: id,
                name: entry.name,
                shortTag: entry.shortTag,
                modelsDescription: entry.models,
                primary: entry.primary,
                secondary: entry.secondary,
                remainingAmount: entry.amount,
                unit: entry.unit,
                disabled: entry.disabled
            )
        }
    }

    private static func classifyGroup(key: String, explicitName: String?, explicitModels: String?) -> (id: String, name: String, shortTag: String, models: String) {
        let lower = key.lowercased()
        if lower.contains("gemini") || lower.contains("flash") || lower.contains("pro") && !lower.contains("claude") && !lower.contains("gpt") {
            return ("gemini", "Gemini", "Gem", explicitModels ?? "Gemini Pro / Flash 共用额度")
        }
        if lower.contains("claude") || lower.contains("gpt") || lower.contains("anthropic") || lower.contains("openai") || lower.contains("third") || lower.contains("3p") || lower.contains("other") || lower.contains("oss") {
            return ("claude", "Claude / GPT", "Cla", explicitModels ?? "同组第三方模型共用额度")
        }
        let cleaned = key
            .replacingOccurrences(of: "-weekly", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "_weekly", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "-5h", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "_5h", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "-7d", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "_7d", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let id = cleaned.lowercased().replacingOccurrences(of: " ", with: "-")
        let name = (explicitName?.isEmpty == false ? explicitName! : cleaned.capitalized)
        let tag = String(name.prefix(3))
        return (id.isEmpty ? "default" : id, name.isEmpty ? "Antigravity" : name, tag.isEmpty ? "AG" : tag, explicitModels ?? "同组模型共用额度")
    }

    private static func isLongWindowKey(_ lower: String, dict: [String: Any]) -> Bool {
        if let mins = intValue(dict["window_duration_mins"] ?? dict["windowDurationMins"]), mins >= 1440 { return true }
        if let period = (dict["period"] as? String ?? dict["window"] as? String)?.lowercased() {
            if period.contains("week") || period.contains("7d") || period.contains("month") || period.contains("day") { return true }
            if period.contains("5h") || period.contains("hour") { return false }
        }
        return lower.contains("week") || lower.contains("7d") || lower.contains("long") || lower.contains("monthly")
    }

    private static func extractEmail(from root: [String: Any]) -> String? {
        if let email = root["email"] as? String, email.contains("@") { return email }
        if let account = root["account"] as? [String: Any], let email = account["email"] as? String, email.contains("@") { return email }
        if let user = root["user"] as? [String: Any], let email = user["email"] as? String, email.contains("@") { return email }
        return nil
    }

    private static func extractPlan(from root: [String: Any]) -> String? {
        for key in ["plan_tier", "planTier", "plan", "tier"] {
            if let value = root[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value
            }
        }
        if let account = root["account"] as? [String: Any] {
            for key in ["plan_tier", "planTier", "plan", "tier"] {
                if let value = account[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return value
                }
            }
        }
        return nil
    }

    private static func parseUsageText(
        _ text: String,
        source: AntigravityDataSourceMode,
        observedAt: Date,
        fallbackEmail: String? = nil,
        fallbackPlan: String? = nil
    ) throws -> AntigravitySnapshot {
        let loweredAll = text.lowercased()
        if loweredAll.contains("not logged in") || loweredAll.contains("please login") || loweredAll.contains("unauthenticated") || loweredAll.contains("sign in required") {
            throw AntigravityFailure.authRequired
        }

        let lines = text.components(separatedBy: .newlines)
        var email = fallbackEmail
        var plan = fallbackPlan
        var parsed: [ParsedBucket] = []

        let emailRegex = try? NSRegularExpression(pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#)
        let pctRegex = try? NSRegularExpression(pattern: #"(\d{1,3}(?:\.\d+)?)\s*%"#)

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if email == nil, let match = emailRegex?.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let range = Range(match.range, in: trimmed) {
                email = String(trimmed[range])
            }
            let lower = trimmed.lowercased()
            if plan == nil {
                if lower.contains("google ai ultra") { plan = "Google AI Ultra" }
                else if lower.contains("google ai pro") { plan = "Google AI Pro" }
                else if lower.contains("enterprise") { plan = "Enterprise" }
            }

            let groupKey: String?
            if lower.contains("gemini") { groupKey = "gemini" }
            else if lower.contains("claude") || lower.contains("gpt") { groupKey = "claude" }
            else { groupKey = nil }

            guard let groupKey,
                  let match = pctRegex?.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
                  let pctRange = Range(match.range(at: 1), in: trimmed),
                  let pct = Double(trimmed[pctRange]), (0...100).contains(pct) else { continue }

            let isUsed = lower.contains("used") || lower.contains("已用")
            let usedPercent = isUsed ? pct : (100 - pct)
            let isLong = lower.contains("week") || lower.contains("7d") || lower.contains("7 天") || lower.contains("周")
            let meta = classifyGroup(key: groupKey, explicitName: nil, explicitModels: nil)
            let window = QuotaWindow(usedPercent: usedPercent, windowDurationMins: isLong ? 10_080 : 300, resetsAt: nil)
            parsed.append(ParsedBucket(
                key: groupKey + (isLong ? "-weekly" : "-5h"),
                groupID: meta.id,
                groupName: meta.name,
                shortTag: meta.shortTag,
                modelsDescription: meta.models,
                isLongWindow: isLong,
                window: window,
                amount: nil,
                unit: nil,
                disabled: false
            ))
        }

        let groups = assembleGroups(from: parsed)
        guard !groups.isEmpty else { throw AntigravityFailure.noQuota }

        return AntigravitySnapshot(
            observedAt: observedAt,
            source: source,
            accountScope: AntigravitySnapshot.scopeKey(email: email),
            accountLabel: AntigravitySnapshot.maskedLabel(email: email),
            accountEmail: email,
            planTier: plan,
            groups: groups
        )
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let value = raw as? Double { return value }
        if let value = raw as? Int { return Double(value) }
        if let value = raw as? NSNumber { return value.doubleValue }
        if let value = raw as? String { return Double(value) }
        return nil
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let value = raw as? Double, value.isFinite { return Int(value) }
        if let value = raw as? NSNumber { return value.intValue }
        if let value = raw as? String { return Int(value) }
        return nil
    }
}
