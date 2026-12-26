import XCTest
@testable import ScreenTranslator

@MainActor
final class TranslationToolbarConfigurationTests: XCTestCase {
    func testSubtitleModeAlwaysUsesSelectedRegion() {
        let configuration = TranslationToolbarConfiguration(
            scope: .fullScreen,
            mode: .subtitle,
            targetLanguage: .english
        )
        XCTAssertEqual(configuration.scope, .selectedRegion)
        XCTAssertEqual(configuration.mode, .subtitle)
    }

    func testSelectingFullScreenWhileInSubtitleModeSwitchesToGeneral() {
        var configuration = TranslationToolbarConfiguration(
            scope: .selectedRegion,
            mode: .subtitle,
            targetLanguage: .traditionalChinese
        )
        configuration.selectScope(.fullScreen)
        XCTAssertEqual(configuration.scope, .fullScreen)
        XCTAssertEqual(configuration.mode, .general)
    }

    func testSelectingSubtitleModeSwitchesScopeToSelectedRegion() {
        var configuration = TranslationToolbarConfiguration(
            scope: .fullScreen,
            mode: .general,
            targetLanguage: .japanese
        )
        configuration.selectMode(.subtitle)
        XCTAssertEqual(configuration.scope, .selectedRegion)
        XCTAssertEqual(configuration.mode, .subtitle)
    }

    func testChangingLanguageDoesNotAlterCaptureScopeOrMode() {
        var configuration = TranslationToolbarConfiguration(
            scope: .selectedRegion,
            mode: .subtitle,
            targetLanguage: .english
        )
        configuration.selectLanguage(.japanese)
        XCTAssertEqual(configuration.targetLanguage, .japanese)
        XCTAssertEqual(configuration.scope, .selectedRegion)
        XCTAssertEqual(configuration.mode, .subtitle)
    }
}
