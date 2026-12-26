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

    private final class LabeledProvider: TranslationProvider {
        let label: String
        var calls = 0
        init(_ label: String) { self.label = label }
        func translate(_ text: String, targetLanguage: String) async throws -> String {
            calls += 1
            return "\(label):\(text)"
        }
    }

    private final class DelayedProvider: TranslationProvider {
        var pending: CheckedContinuation<String, Never>?
        func translate(_ text: String, targetLanguage: String) async throws -> String {
            // Deliberately ignore cancellation, simulating a late network response.
            await withCheckedContinuation { pending = $0 }
        }
        func finish(_ value: String) {
            let continuation = pending
            pending = nil
            continuation?.resume(returning: value)
        }
    }

    private func waitFor(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<2000 {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        return condition()
    }

    func testModelSwitchRetranslatesStaticScreenWithoutRendererRestart() async {
        let general = Renderer()
        let subtitle = Renderer()
        let a = LabeledProvider("A")
        let b = LabeledProvider("B")
        let pipeline = TranslationOutputPipeline(
            handlers: [
                .general: TranslationModeHandler(input: GeneralInputPreparer(), renderer: general),
                .subtitle: TranslationModeHandler(input: SubtitleInputAssembler(), renderer: subtitle)
            ], provider: a, cacheVersion: "a:digest", metrics: LatencyMetrics()
        )
        let text = "Hello world, this is a test."
        pipeline.start(mode: .subtitle, target: .japanese)
        pipeline.submit([RecognizedText(text: text, bounds: .zero, confidence: 1)])
        let first = await waitFor { subtitle.rendered.last?.first?.translation == "A:" + text }
        XCTAssertTrue(first)
        XCTAssertEqual(a.calls, 1)

        // No further OCR event is delivered after switching models.
        pipeline.replaceProvider(b, cacheVersion: "b:digest")
        let second = await waitFor { subtitle.rendered.last?.first?.translation == "B:" + text }
        XCTAssertTrue(second)
        XCTAssertEqual(b.calls, 1)
        XCTAssertEqual(subtitle.started, 1)
        XCTAssertEqual(subtitle.resets, 0)
        pipeline.stop()
    }

    func testLateResultFromRetiredModelCannotOverwriteNewModel() async {
        let general = Renderer()
        let subtitle = Renderer()
        let old = DelayedProvider()
        let new = LabeledProvider("new")
        let pipeline = TranslationOutputPipeline(
            handlers: [
                .general: TranslationModeHandler(input: GeneralInputPreparer(), renderer: general),
                .subtitle: TranslationModeHandler(input: SubtitleInputAssembler(), renderer: subtitle)
            ], provider: old, cacheVersion: "old", metrics: LatencyMetrics()
        )
        defer { old.finish("late obsolete translation"); pipeline.stop() }
        let text = "Hello world, this is a test."
        pipeline.start(mode: .general, target: .japanese)
        pipeline.submit([RecognizedText(text: text, bounds: .zero, confidence: 1)])
        let pending = await waitFor { old.pending != nil }
        guard pending else { XCTFail("Old model did not start"); return }

        pipeline.replaceProvider(new, cacheVersion: "new")
        let translated = await waitFor { general.rendered.last?.first?.translation == "new:" + text }
        XCTAssertTrue(translated)
        old.finish("late obsolete translation")
        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(general.rendered.last?.first?.translation, "new:" + text)
        XCTAssertFalse(general.rendered.flatMap { $0 }.contains { $0.translation == "late obsolete translation" })
        XCTAssertEqual(general.started, 1)
        XCTAssertEqual(general.resets, 0)
    }

    func testProviderCanResumeAfterModelBecomesUnavailable() async {
        let general = Renderer()
        let subtitle = Renderer()
        let provider = LabeledProvider("restored")
        let pipeline = TranslationOutputPipeline(
            handlers: [
                .general: TranslationModeHandler(input: GeneralInputPreparer(), renderer: general),
                .subtitle: TranslationModeHandler(input: SubtitleInputAssembler(), renderer: subtitle)
            ], metrics: LatencyMetrics()
        )
        let text = "Hello world, this is a test."
        pipeline.start(mode: .general, target: .japanese)
        pipeline.submit([RecognizedText(text: text, bounds: .zero, confidence: 1)])
        pipeline.replaceProvider(provider, cacheVersion: "restored")
        let translated = await waitFor { general.rendered.last?.first?.translation == "restored:" + text }
        XCTAssertTrue(translated)
        pipeline.replaceProvider(nil, cacheVersion: "unselected")
        XCTAssertTrue(general.rendered.last?.isEmpty == true)
        XCTAssertEqual(general.started, 1)
        XCTAssertEqual(general.resets, 0)
        pipeline.stop()
    }

}
