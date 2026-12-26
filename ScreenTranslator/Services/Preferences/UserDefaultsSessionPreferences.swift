import Foundation

/// Reads the original app's preference keys, including the previous toolbar scope key.
@MainActor
struct UserDefaultsSessionPreferences: SessionPreferences {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> TranslationConfiguration {
        TranslationConfiguration(
            scope: TranslationConfiguration.CaptureScope(rawValue: defaults.string(forKey: "translationToolbarCaptureScope") ?? "") ?? .selectedRegion,
            mode: TranslationMode(rawValue: defaults.string(forKey: "translationMode") ?? "") ?? .general,
            targetLanguage: TranslationTarget(rawValue: defaults.string(forKey: "targetLanguage") ?? "") ?? .traditionalChinese
        )
    }

    func save(_ configuration: TranslationConfiguration) {
        defaults.set(configuration.scope.rawValue, forKey: "translationToolbarCaptureScope")
        defaults.set(configuration.mode.rawValue, forKey: "translationMode")
        defaults.set(configuration.targetLanguage.rawValue, forKey: "targetLanguage")
    }
}
