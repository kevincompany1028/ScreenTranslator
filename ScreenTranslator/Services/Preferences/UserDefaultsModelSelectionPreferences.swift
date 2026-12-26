import Foundation

@MainActor
struct UserDefaultsModelSelectionPreferences: ModelSelectionPreferences {
    private let defaults: UserDefaults
    private let key = "selectedTranslationModel"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func loadModelName() -> String? { defaults.string(forKey: key) }

    func saveModelName(_ name: String) { defaults.set(name, forKey: key) }
}
