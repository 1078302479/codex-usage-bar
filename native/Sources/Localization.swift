import Foundation

enum TimeZonePreference: String, Codable, CaseIterable, Sendable {
    case system, beijing

    var title: String {
        switch self {
        case .system: L10n.t("跟随系统", en: "System")
        case .beijing: L10n.t("北京时间 (UTC+8)", en: "Beijing (UTC+8)")
        }
    }
}

enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case system, zhHans, en

    var title: String {
        switch self {
        case .system: L10n.t("跟随系统", en: "System")
        case .zhHans: "简体中文"
        case .en: "English"
        }
    }
}

enum AppLocalization {
    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var settings: (timeZone: TimeZonePreference, language: AppLanguage) = (.system, .system)

        func read() -> (timeZone: TimeZonePreference, language: AppLanguage) {
            lock.withLock { settings }
        }

        func apply(timeZone: TimeZonePreference, language: AppLanguage) {
            lock.withLock { settings = (timeZone, language) }
        }
    }

    private static let state = State()

    static var timeZonePreference: TimeZonePreference { state.read().timeZone }
    static var language: AppLanguage { state.read().language }

    static var activeTimeZone: TimeZone {
        switch timeZonePreference {
        case .system: .autoupdatingCurrent
        case .beijing: TimeZone(identifier: "Asia/Shanghai") ?? .autoupdatingCurrent
        }
    }

    static var isEnglish: Bool {
        switch language {
        case .en: true
        case .zhHans: false
        case .system: !(Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? true)
        }
    }

    static var activeLocale: Locale { Locale(identifier: isEnglish ? "en_US_POSIX" : "zh_CN") }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = activeTimeZone
        return calendar
    }

    static var timeZoneNoteSuffix: String {
        timeZonePreference == .beijing ? L10n.t("（北京时间）", en: " (Beijing Time)") : ""
    }

    static func apply(timeZone: TimeZonePreference, language: AppLanguage) {
        state.apply(timeZone: timeZone, language: language)
    }

    static func formatDate(_ date: Date, format: String, calendar: Calendar = calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = activeLocale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

enum L10n {
    static func t(_ zh: String, en: String) -> String { AppLocalization.isEnglish ? en : zh }
}
