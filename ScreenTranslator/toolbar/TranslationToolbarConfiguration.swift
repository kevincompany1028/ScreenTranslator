import Foundation

/// Toolbar preferences reuse the app's existing mode and target-language settings.
@MainActor
struct TranslationToolbarConfiguration {
    enum CaptureScope: String, CaseIterable {
        case fullScreen
        case selectedRegion
    }

    private static let scopeKey = "translationToolbarCaptureScope"

    private(set) var scope: CaptureScope
    private(set) var mode: TranslationMode
    private(set) var targetLanguage: TranslationTarget

    init(scope: CaptureScope, mode: TranslationMode, targetLanguage: TranslationTarget) {
        self.scope = mode == .subtitle ? .selectedRegion : scope
        self.mode = mode
        self.targetLanguage = targetLanguage
    }

    static func load() -> Self {
        let raw = UserDefaults.standard.string(forKey: scopeKey) ?? ""
        let scope = CaptureScope(rawValue: raw) ?? .selectedRegion
        return Self(
            scope: scope,
            mode: TranslationMode.selected,
            targetLanguage: TranslationTarget.selected
        )
    }

    mutating func selectScope(_ scope: CaptureScope) {
        self.scope = scope
        if scope == .fullScreen && mode == .subtitle {
            mode = .general
        }
    }

    mutating func selectMode(_ mode: TranslationMode) {
        self.mode = mode
        if mode == .subtitle {
            scope = .selectedRegion
        }
    }

    mutating func selectLanguage(_ language: TranslationTarget) {
        targetLanguage = language
    }

    /// Persist the scope, while the existing mode/language settings remain authoritative.
    func saveScope() {
        UserDefaults.standard.set(scope.rawValue, forKey: Self.scopeKey)
    }
}
