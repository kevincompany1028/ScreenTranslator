import Foundation
import XCTest
@testable import ScreenTranslator

@MainActor
final class SessionPreferencesTests: XCTestCase {
    func testOriginalPreferenceKeysAreMigratedAndPersisted() throws {
        let name = "SessionPreferencesTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("fullScreen", forKey: "translationToolbarCaptureScope")
        defaults.set("subtitle", forKey: "translationMode")
        defaults.set("ja", forKey: "targetLanguage")
        let preferences = UserDefaultsSessionPreferences(defaults: defaults)
        var configuration = preferences.load()
        XCTAssertEqual(configuration.mode, .subtitle)
        XCTAssertEqual(configuration.scope, .selectedRegion)
        XCTAssertEqual(configuration.targetLanguage, .japanese)
        configuration.selectScope(.fullScreen)
        configuration.selectLanguage(.korean)
        preferences.save(configuration)
        XCTAssertEqual(defaults.string(forKey: "translationToolbarCaptureScope"), "fullScreen")
        XCTAssertEqual(defaults.string(forKey: "translationMode"), "general")
        XCTAssertEqual(defaults.string(forKey: "targetLanguage"), "ko")
        XCTAssertEqual(preferences.load(), configuration)
    }
}
