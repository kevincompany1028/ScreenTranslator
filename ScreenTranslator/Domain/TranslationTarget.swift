import Foundation

nonisolated enum TranslationTarget: String, CaseIterable, Sendable {
    case traditionalChinese = "zh-Hant"
    case simplifiedChinese = "zh-Hans"
    case english = "en"
    case japanese = "ja"
    case korean = "ko"
    case spanish = "es"
    case french = "fr"
    case german = "de"
    case portuguese = "pt"
    case italian = "it"

    var names: (String, String) {
        switch self {
        case .traditionalChinese: return ("繁體中文", "Traditional Chinese")
        case .simplifiedChinese: return ("简体中文", "Simplified Chinese")
        case .english: return ("English", "English")
        case .japanese: return ("日本語", "Japanese")
        case .korean: return ("한국어", "Korean")
        case .spanish: return ("Español", "Spanish")
        case .french: return ("Français", "French")
        case .german: return ("Deutsch", "German")
        case .portuguese: return ("Português", "Portuguese")
        case .italian: return ("Italiano", "Italian")
        }
    }
    var displayName: String { names.0 }
    var promptName: String { names.1 }
}
