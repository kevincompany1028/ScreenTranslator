import XCTest
import CoreGraphics
@testable import ScreenTranslator

@MainActor
final class TranslationOutputPipelineTests: XCTestCase {
    private final class Renderer: OverlayRenderer {
        var started = 0
        var resets = 0
        var rendered: [[RecognizedText]] = []
        func start() { started += 1 }
        func render(_ items: [RecognizedText]) { rendered.append(items) }
        func hide() {}
        func toggle() {}
        func reset() { resets += 1 }
    }

    private struct Provider: TranslationProvider {
        func translate(_ text: String, targetLanguage: String) async throws -> String {
            "\(targetLanguage):\(text)"
        }
    }

    func testModeHandlersAreSelectedAndOldRendererIsReset() async {
        let general = Renderer()
        let subtitle = Renderer()
        let pipeline = TranslationOutputPipeline(
            handlers: [
                .general: TranslationModeHandler(input: GeneralInputPreparer(), renderer: general),
                .subtitle: TranslationModeHandler(input: SubtitleInputAssembler(), renderer: subtitle)
            ],
            provider: Provider(),
            cacheVersion: "test",
            metrics: LatencyMetrics()
        )
        pipeline.start(mode: .general, target: .japanese)
        pipeline.submit([RecognizedText(text: "Hello world, this is a test.", bounds: CGRect(x: 0, y: 0, width: 100, height: 20), confidence: 1)])
        XCTAssertEqual(general.started, 1)
        XCTAssertEqual(subtitle.started, 0)
        pipeline.stop()
        let generalCount = general.rendered.count
        XCTAssertEqual(general.resets, 1)

        pipeline.start(mode: .subtitle, target: .japanese)
        pipeline.submit([
            RecognizedText(text: "This is the first line.", bounds: CGRect(x: 0, y: 30, width: 100, height: 20), confidence: 1),
            RecognizedText(text: "This is the second line.", bounds: CGRect(x: 0, y: 0, width: 100, height: 20), confidence: 1)
        ])
        for _ in 0..<1000 {
            if subtitle.rendered.last?.first?.translation != nil { break }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertEqual(subtitle.started, 1)
        XCTAssertEqual(subtitle.rendered.last?.count, 1)
        XCTAssertEqual(subtitle.rendered.last?.first?.translation, "ja:This is the first line. This is the second line.")
        XCTAssertEqual(general.rendered.count, generalCount)
        pipeline.stop()
        XCTAssertEqual(subtitle.resets, 1)
    }

    func testLiveSwitchReusesLatestRawOCRWithoutNewFrame() async {
        let general = Renderer()
        let subtitle = Renderer()
        let pipeline = TranslationOutputPipeline(
            handlers: [
                .general: TranslationModeHandler(input: GeneralInputPreparer(), renderer: general),
                .subtitle: TranslationModeHandler(input: SubtitleInputAssembler(), renderer: subtitle)
            ],
            provider: Provider(),
            cacheVersion: "test",
            metrics: LatencyMetrics()
        )
        let raw = [
            RecognizedText(text: "This is the first line.", bounds: CGRect(x: 0, y: 30, width: 100, height: 20), confidence: 1),
            RecognizedText(text: "This is the second line.", bounds: CGRect(x: 0, y: 0, width: 100, height: 20), confidence: 1)
        ]
        pipeline.start(mode: .general, target: .japanese)
        pipeline.submit(raw)
        let generalBeforeSwitch = general.rendered.count

        // Simulate a static screen: no submit() follows either switch.
        pipeline.switchMode(.subtitle)
        for _ in 0..<1000 {
            if subtitle.rendered.last?.first?.translation != nil { break }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertEqual(general.resets, 1)
        XCTAssertEqual(general.rendered.count, generalBeforeSwitch)
        XCTAssertEqual(subtitle.started, 1)
        XCTAssertEqual(subtitle.rendered.last?.count, 1)
        XCTAssertEqual(subtitle.rendered.last?.first?.translation, "ja:This is the first line. This is the second line.")

        let subtitleBeforeSwitch = subtitle.rendered.count
        pipeline.switchMode(.general)
        for _ in 0..<1000 {
            if general.rendered.last?.count == 2 { break }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertEqual(subtitle.resets, 1)
        XCTAssertEqual(subtitle.rendered.count, subtitleBeforeSwitch)
        XCTAssertEqual(general.started, 2)
        XCTAssertEqual(Set(general.rendered.last?.map(\.text) ?? []), Set(raw.map(\.text)))
        XCTAssertEqual(Set(general.rendered.last?.compactMap(\.translation) ?? []),
                       Set(raw.map { "ja:\($0.text)" }))
        pipeline.stop()
    }

}
