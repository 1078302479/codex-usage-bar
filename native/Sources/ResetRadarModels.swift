import Foundation

struct RadarEvent: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case reset, credit }
    let id: String
    let date: Date
    let kind: Kind
    let url: URL?
    let summary: String

    static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        return (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(value, strategy: .iso8601))
    }

    init?(_ row: [String: Any]) {
        guard let key = row["id"] as? String, !key.isEmpty,
              let time = Self.date(row["announced_at"] as? String) else { return nil }
        switch row["group"] as? String {
        case "reset" where row["announcement_state"] as? String == "announced" && row["preview"] as? Bool != true: kind = .reset
        case "credits" where ["announced", "arriving", "available"].contains(row["banked_state"] as? String ?? ""): kind = .credit
        default: return nil
        }
        id = kind.rawValue + "." + key
        date = time
        summary = String((row["summary"] as? String ?? "").prefix(500))
        if let raw = row["url"] as? String, let link = URL(string: raw), link.scheme == "https" {
            url = link
        } else { url = nil }
    }
}

struct RadarReport: Codable {
    var events: [RadarEvent] = []
    var updated: Date?
    var signal = false
    var signalDate: Date?
    private var signalAnnouncedAt: Date?
    // Local receipt time, independent of the feed's rolling updated_at timestamp.
    var previewReceivedAt: Date?
    var completedResetID: String?
    var target: RadarTarget?
    private var timelineTarget: RadarTarget?

    func previousReset(at now: Date, excluding current: RadarEvent?) -> (date: Date, elapsed: String)? {
        guard let event = events.first(where: {
            $0.kind == .reset && $0.date <= now && $0.date < (current?.date ?? .distantFuture)
        }) else { return nil }
        let minutes = Int(now.timeIntervalSince(event.date) / 60)
        let hours = minutes / 60
        let elapsed = switch minutes {
        case 0: L10n.t("不足 1 分钟", en: "<1m ago")
        case 1..<60: L10n.t("已过去 \(minutes) 分钟", en: "\(minutes)m ago")
        case 60..<1440: L10n.t("已过去 \(hours) 小时", en: "\(hours)h ago")
        default: L10n.t("已过去 \(hours / 24) 天", en: "\(hours / 24)d ago")
        }
        return (event.date, elapsed)
    }

    func recentReset(at now: Date) -> RadarEvent? {
        events.first { $0.kind == .reset && (0..<86400).contains(now.timeIntervalSince($0.date)) }
    }

    func withinPreviewWindow(at now: Date) -> Bool {
        guard let start = previewReceivedAt else { return false }
        return (0..<86400).contains(now.timeIntervalSince(start))
    }

    func showsCard(at now: Date) -> Bool {
        recentReset(at: now) != nil || highlight(now: now, recovered: false).kind == .preview
    }

    static var zoneLabel: String {
        let zone = AppLocalization.activeTimeZone
        if zone.identifier == "Asia/Shanghai" || zone.identifier == "Asia/Chongqing" || zone.identifier == "PRC" {
            return L10n.t("北京时间", en: "Beijing time")
        }
        return zone.identifier
    }

    static func parse(_ data: Data, now: Date) throws -> ([String: Any], Date) {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let time = RadarEvent.date(obj["updated_at"] as? String),
              (-300...1800).contains(now.timeIntervalSince(time)) else { throw URLError(.badServerResponse) }
        return (obj, time)
    }

    mutating func timeline(_ data: Data, now: Date) throws {
        let (obj, time) = try Self.parse(data, now: now)
        guard let rows = obj["events"] as? [[String: Any]], time >= updated ?? .distantPast else {
            throw URLError(.badServerResponse)
        }
        var seen = Set<String>()
        let items = rows.compactMap(RadarEvent.init).filter { $0.date <= now && seen.insert($0.id).inserted }
        guard !items.isEmpty else { throw URLError(.cannotParseResponse) }
        timelineTarget = rows.compactMap { row -> RadarTarget? in
            guard row["group"] as? String == "reset", row["preview"] as? Bool == true,
                  let announced = RadarEvent.date(row["announced_at"] as? String),
                  (0..<86400).contains(now.timeIntervalSince(announced)),
                  !items.contains(where: { $0.kind == .reset && $0.date >= announced }) else { return nil }
            return RadarTarget.parse(row, reference: announced)
        }.max { $0.announced < $1.announced }
        events = items.sorted { $0.date > $1.date }
        updated = time
    }

    mutating func forecast(_ data: Data, now: Date) throws {
        let (obj, time) = try Self.parse(data, now: now)
        guard let value = obj["official_signal"], time >= signalDate ?? .distantPast else {
            throw URLError(.cannotParseResponse)
        }
        // Treat this as a lead only. Never infer a reset from a probability.
        let fields = value as? [String: Any] ?? [:]
        let active = (value as? Bool == true) || (!fields.isEmpty && fields["active"] as? Bool != false)
            || !["", "none", "false", "null"].contains((value as? String ?? "").lowercased())
        let announced = RadarEvent.date(fields["announced_at"] as? String) ?? RadarEvent.date(fields["at"] as? String)
        if active && (!signal || previewReceivedAt == nil || announced != nil && announced != signalAnnouncedAt) {
            previewReceivedAt = now
            completedResetID = nil
        }
        if active {
            target = RadarTarget.parse(fields, reference: announced ?? time) ?? timelineTarget.flatMap {
                now.timeIntervalSince($0.announced) < 86400 ? $0 : nil
            }
        } else { target = nil }
        signal = active
        signalAnnouncedAt = announced
        signalDate = time
    }

    func days(ending now: Date) -> [Date] {
        let calendar = AppLocalization.calendar
        let today = calendar.startOfDay(for: now)
        return (-29...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }
}

struct RadarSample {
    let scope: String
    let bucket: QuotaBucket
    let time: Date
    let credits: Int?
    var label: String = "A"

    func changes(from old: Self) -> [String] {
        guard scope == old.scope, bucket.id == old.bucket.id, bucket.planType == old.bucket.planType,
              time > old.time, time.timeIntervalSince(old.time) <= 1200,
              (credits ?? Int.max) >= (old.credits ?? 0) else { return [] }
        return zip([old.bucket.primary, old.bucket.secondary], [bucket.primary, bucket.secondary]).compactMap { before, after in
            guard let before, let after, before.windowDurationMins == after.windowDurationMins,
                  let reset = before.resetDate, reset > time.addingTimeInterval(60),
                  let a = before.remaining, let b = after.remaining, b >= 95, b - a >= 5 else { return nil }
            return "\(after.shortLabel)  \(QuotaPresentation.percent(a)) → \(QuotaPresentation.percent(b))"
        }
    }
}

extension RadarReport {
    // Generate wire-format responses and use the production parsers without touching the live cache.
    static func demo(now: Date, preview: Bool) throws -> Self {
        let calendar = AppLocalization.calendar
        let dates = [26, 25, 19, 16, 15, 8] + (preview ? [] : [0])
        let rows = dates.map { offset -> [String: String] in
            let date = calendar.date(byAdding: .day, value: -offset, to: now) ?? now
            return ["id": "demo-\(offset)", "group": offset == 19 ? "credits" : "reset",
                    "announcement_state": "announced", "banked_state": "available",
                    "announced_at": date.ISO8601Format()]
        }
        let stamp = now.ISO8601Format()
        let timeline = try JSONSerialization.data(withJSONObject: ["updated_at": stamp, "events": rows])
        let details: [String: Any] = ["official_window": ["target_kind": "deadline", "target_at": now.addingTimeInterval(7200).ISO8601Format()]]
        let signal: Any = preview ? details as Any : NSNull()
        let forecast = try JSONSerialization.data(withJSONObject: ["updated_at": stamp, "official_signal": signal])
        var report = Self()
        try report.timeline(timeline, now: now)
        try report.forecast(forecast, now: now)
        return report
    }
}

extension RadarReport {
    struct Highlight {
        enum Kind { case preview, reset, credit, recovery, history }
        let kind: Kind
        let event: RadarEvent?
    }

    func highlight(now: Date, recovered: Bool) -> Highlight {
        let reset = recentReset(at: now)
        // A second forecast can follow a reset within the same poll.
        let pending = signalAnnouncedAt.map { posted in
            !events.contains { $0.kind == .reset && $0.date >= posted && $0.date <= now }
        } ?? (completedResetID == nil)
        if signal, pending, withinPreviewWindow(at: now), let signalDate, now.timeIntervalSince(signalDate) < 1800 {
            return Highlight(kind: .preview, event: nil)
        }
        if let reset { return Highlight(kind: recovered ? .recovery : .reset, event: reset) }
        return Highlight(kind: .history, event: events.first { $0.kind == .reset })
    }
}

struct RadarTarget: Codable {
    let announced: Date
    let date: Date
    let deadline: Bool

    static func parse(_ fields: [String: Any], reference: Date) -> Self? {
        let window = fields["official_window"] as? [String: Any] ?? fields["window"] as? [String: Any] ?? fields
        let target = window["target_at"] ?? window["scheduled_at"] ?? window["reset_at"]
        let end = window["end_at"] ?? window["deadline_at"]
        if let date = RadarEvent.date((target ?? end) as? String), date >= reference {
            return Self(announced: reference, date: date, deadline: target == nil || window["target_kind"] as? String == "deadline")
        }
        // Resolve relative days only against the original post and an explicit timezone.
        guard let text = (fields["text"] ?? fields["summary"]) as? String,
              let posted = RadarEvent.date(fields["announced_at"] as? String),
              let regex = try? NSRegularExpression(pattern: #"(?i)\b(today|tomorrow)\s+(by|at)\s+(1[0-2]|[1-9])(?::([0-5]\d))?\s*(am|pm)\s+(PST|PDT|PT|UTC|GMT)\b"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        func part(_ index: Int) -> String {
            guard let range = Range(match.range(at: index), in: text) else { return "" }
            return text[range].lowercased()
        }
        var calendar = Calendar(identifier: .gregorian)
        let zone = part(6)
        guard let tz = zone == "pt" ? TimeZone(identifier: "America/Los_Angeles") :
            TimeZone(secondsFromGMT: (zone == "pst" ? -8 : zone == "pdt" ? -7 : 0) * 3600),
              let hour = Int(part(3)) else { return nil }
        calendar.timeZone = tz
        guard let day = calendar.date(byAdding: .day, value: part(1) == "tomorrow" ? 1 : 0, to: posted),
              let date = calendar.date(bySettingHour: hour % 12 + (part(5) == "pm" ? 12 : 0),
                                       minute: Int(part(4)) ?? 0, second: 0, of: day), date >= posted else { return nil }
        return Self(announced: posted, date: date, deadline: part(2) == "by")
    }

    var label: String {
        let time = AppLocalization.formatDate(date, format: "MM-dd HH:mm")
        return (deadline ? L10n.t("最晚 ", en: "By ") : L10n.t("预计 ", en: "Expected ")) + time + " · " + RadarReport.zoneLabel
    }

    func countdown(at now: Date) -> String {
        let minutes = Int(ceil(date.timeIntervalSince(now) / 60))
        guard minutes > 0 else { return L10n.t("待核实", en: "Pending") }
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }
}
