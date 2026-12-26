import Foundation

@MainActor
enum TranslationMode: String, CaseIterable {
    case general
    case subtitle

    var displayName: String {
        switch self {
        case .general: String(localized: "General Mode")
        case .subtitle: String(localized: "Subtitle Mode")
        }
    }

    static var selected: TranslationMode {
        get {
            let rawValue = UserDefaults.standard.string(forKey: "translationMode") ?? ""
            return TranslationMode(rawValue: rawValue) ?? .general
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "translationMode")
        }
    }
}
