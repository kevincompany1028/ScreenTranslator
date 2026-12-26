import Foundation

nonisolated enum TranslationMode: String, CaseIterable, Sendable {
    case general
    case subtitle

    var requiresRegion: Bool { self == .subtitle }

    var displayName: String {
        switch self {
        case .general: String(localized: "General Mode")
        case .subtitle: String(localized: "Subtitle Mode")
        }
    }

}
