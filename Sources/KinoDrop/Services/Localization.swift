import Foundation

enum AppLanguage: String, Codable, CaseIterable, Hashable, Identifiable {
    case ru = "ru"
    case en = "en"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ru: return "Русский"
        case .en: return "English"
        }
    }

    var tmdbCode: String {
        switch self {
        case .ru: return "ru-RU"
        case .en: return "en-US"
        }
    }
}

/// Lightweight instant-switching localization helper (Russian / English).
/// `current` stays synced with `AppStore.settings.language` so non-SwiftUI errors/formatters
/// always match the user's selected UI language immediately.
enum L10n {
    private static let lock = NSLock()
    private static var _current: AppLanguage = .ru

    static var current: AppLanguage {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _current
        }
        set {
            lock.lock()
            _current = newValue
            lock.unlock()
        }
    }

    static func t(_ ru: String, _ en: String, lang: AppLanguage? = nil) -> String {
        switch lang ?? current {
        case .ru: return ru
        case .en: return en
        }
    }

    static func pluralSeasons(_ n: Int, lang: AppLanguage? = nil) -> String {
        switch lang ?? current {
        case .en:
            return n == 1 ? "season" : "seasons"
        case .ru:
            let mod10 = n % 10
            let mod100 = n % 100
            if mod10 == 1 && mod100 != 11 { return "сезон" }
            if (2...4).contains(mod10) && !(12...14).contains(mod100) { return "сезона" }
            return "сезонов"
        }
    }
}
