import Foundation

/// The shared, UI-independent configuration.
nonisolated struct TranslationConfiguration: Equatable, Sendable {
    enum CaptureScope: String, CaseIterable, Sendable {
        case fullScreen
        case selectedRegion
    }

    private(set) var scope: CaptureScope
    private(set) var mode: TranslationMode
    private(set) var targetLanguage: TranslationTarget

    init(scope: CaptureScope, mode: TranslationMode, targetLanguage: TranslationTarget) {
        self.scope = mode.requiresRegion ? .selectedRegion : scope
        self.mode = mode
        self.targetLanguage = targetLanguage
    }

    mutating func selectScope(_ scope: CaptureScope) {
        self.scope = scope
        if scope == .fullScreen && mode.requiresRegion {
            mode = .general
        }
    }

    mutating func selectMode(_ mode: TranslationMode) {
        self.mode = mode
        if mode.requiresRegion {
            scope = .selectedRegion
        }
    }

    mutating func selectLanguage(_ language: TranslationTarget) {
        targetLanguage = language
    }

}
