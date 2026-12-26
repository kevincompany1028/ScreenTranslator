//
//  ScreenTranslatorTests.swift
//  ScreenTranslatorTests
//
//  Created by K on 2026/12/23.
//

import XCTest
@testable import ScreenTranslator

final class ScreenTranslatorTests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testExample() throws {
        // This is an example of a functional test case.
        // Use XCTAssert and related functions to verify your tests produce the correct results.
        // Any test you write for XCTest can be annotated as throws and async.
        // Mark your test throws to produce an unexpected failure when your test encounters an uncaught error.
        // Mark your test async to allow awaiting for asynchronous code to complete. Check the results with assertions afterwards.
        // XCTest Documentation
        // https://developer.apple.com/documentation/xctest
    }

    func testPerformanceExample() throws {
        // This is an example of a performance test case.
        self.measure {
            // Put the code you want to measure the time of here.
        }
    }

}
final class TextTrackerTests: XCTestCase {
    func testNearestMatchAndRemoval() async {
        await MainActor.run {
            let tracker = NearestTextTracker()
            let first = RecognizedText(text: "Hello   world", bounds: CGRect(x: 10, y: 10, width: 80, height: 20), confidence: 1)
            let moved = RecognizedText(text: "hello world", bounds: CGRect(x: 10, y: 160, width: 80, height: 20), confidence: 1)
            let initial = tracker.update([first])
            let next = tracker.update([moved])
            XCTAssertEqual(initial[0].id, next[0].id)
            XCTAssertEqual(next[0].bounds, moved.bounds)
            XCTAssertTrue(tracker.update([]).isEmpty)
            let reappeared = tracker.update([moved])
            XCTAssertNotEqual(reappeared[0].id, next[0].id)
            let duplicates = NearestTextTracker()
            let a = RecognizedText(text: "same", bounds: CGRect(x: 0, y: 0, width: 40, height: 20), confidence: 1)
            let b = RecognizedText(text: "same", bounds: CGRect(x: 300, y: 0, width: 40, height: 20), confidence: 1)
            let old = duplicates.update([a, b])
            let nearB = RecognizedText(text: "same", bounds: CGRect(x: 310, y: 0, width: 40, height: 20), confidence: 1)
            let nearA = RecognizedText(text: "same", bounds: CGRect(x: 10, y: 0, width: 40, height: 20), confidence: 1)
            let matched = duplicates.update([nearB, nearA])
            XCTAssertEqual(matched[0].id, old[1].id)
            XCTAssertEqual(matched[1].id, old[0].id)
        }
    }
    @MainActor func testGrowingTextKeepsIdentity() { let tracker = NearestTextTracker(); let bounds = CGRect(x: 100, y: 100, width: 80, height: 20); let first = tracker.update([RecognizedText(text: "hello", bounds: bounds, confidence: 1)]); let grown = tracker.update([RecognizedText(text: "hello world", bounds: bounds, confidence: 1)]); XCTAssertEqual(grown[0].id, first[0].id); let replaced = tracker.update([RecognizedText(text: "goodbye", bounds: bounds, confidence: 1)]); XCTAssertNotEqual(replaced[0].id, grown[0].id) }
    @MainActor func testUnchangedMatchReservedBeforeGrowth() { let tracker = NearestTextTracker(); let bounds = CGRect(x: 100, y: 100, width: 80, height: 20); let original = RecognizedText(text: "hello", bounds: bounds, confidence: 1); let initial = tracker.update([original]); let extended = RecognizedText(text: "hello world", bounds: bounds, confidence: 1); let matched = tracker.update([extended, original]); XCTAssertNotEqual(matched[0].id, initial[0].id); XCTAssertEqual(matched[1].id, initial[0].id) }
}

@MainActor final class ProbeTranslationProvider: TranslationProvider {
    var calls: [String] = []
    func translate(_ text: String, targetLanguage: String) async throws -> String {
        calls.append("\(targetLanguage):\(text)")
        try await Task.sleep(nanoseconds: text == "old" ? 300_000_000 : 80_000_000)
        return "\(targetLanguage):\(text)"
    }
}

@MainActor final class TranslationPipelineTests: XCTestCase {
    func testCacheReuseAndKeys() async throws {
        let provider = ProbeTranslationProvider()
        let cache = TranslationCache(provider: provider)
        async let first = cache.translate("  hello   world ", target: "zh-Hant", version: "v1")
        async let second = cache.translate("hello world", target: "zh-Hant", version: "v1")
        let (a, b) = try await (first, second)
        XCTAssertEqual(a, b)
        XCTAssertEqual(provider.calls.count, 1)
        _ = try await cache.translate("hello world", target: "zh-Hant", version: "v1")
        XCTAssertEqual(provider.calls.count, 1)
        _ = try await cache.translate("hello world", target: "en", version: "v1")
        _ = try await cache.translate("hello world", target: "zh-Hant", version: "v2")
        XCTAssertEqual(provider.calls.count, 3)
    }
    func testObsoleteResultsAndClear() async throws {
        let provider = ProbeTranslationProvider()
        let cache = TranslationCache(provider: provider)
        var renders: [[RecognizedText]] = []
        let coordinator = TranslationCoordinator(cache: cache) { renders.append($0) }
        let old = RecognizedText(text: "old", bounds: .zero, confidence: 1)
        let new = RecognizedText(text: "new", bounds: .zero, confidence: 1)
        coordinator.update([old])
        try await Task.sleep(nanoseconds: 30_000_000)
        coordinator.update([new])
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(renders.filter { !$0.isEmpty }.map { $0[0].text }, ["new"])
        XCTAssertEqual(renders.last?.first?.translation, "zh-Hant:new")
        let late = RecognizedText(text: "late", bounds: .zero, confidence: 1)
        coordinator.update([late])
        try await Task.sleep(nanoseconds: 30_000_000)
        coordinator.update([])
        let count = renders.count
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(renders.count, count)
        XCTAssertTrue(renders.last?.isEmpty == true)
    }
    
    func testIncrementalUpdatesPreserveUnchanged() async throws {
        let provider = ProbeTranslationProvider()
        let cache = TranslationCache(provider: provider)
        var renders: [[RecognizedText]] = []
        let coordinator = TranslationCoordinator(cache: cache, shouldSkip: { _, _ in false }) { renders.append($0) }
        let keep = RecognizedText(text: "keep", bounds: .zero, confidence: 1)
        let first = RecognizedText(text: "first", bounds: .zero, confidence: 1)
        coordinator.update([keep, first])
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(renders.last?.count, 2)
        var moved = RecognizedText(text: "keep", bounds: CGRect(x: 0, y: 50, width: 20, height: 10), confidence: 1)
        moved.id = keep.id
        let replacement = RecognizedText(text: "replacement", bounds: .zero, confidence: 1)
        coordinator.update([moved, replacement])
        XCTAssertEqual(renders.last?.map { $0.text }, ["keep"])
        XCTAssertEqual(renders.last?.first?.bounds, moved.bounds)
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(renders.last?.map { $0.text }, ["keep", "replacement"])
        XCTAssertEqual(provider.calls.filter { $0.hasSuffix(":keep") }.count, 1)
        coordinator.update([])
        XCTAssertTrue(renders.last?.isEmpty == true)
    }
    func testInFlightTranslationUsesLatestBounds() async throws {
        let provider = ProbeTranslationProvider()
        let cache = TranslationCache(provider: provider)
        var renders: [[RecognizedText]] = []
        let coordinator = TranslationCoordinator(cache: cache, shouldSkip: { _, _ in false }) { renders.append($0) }
        let old = RecognizedText(text: "old", bounds: .zero, confidence: 1)
        coordinator.update([old])
        try await Task.sleep(nanoseconds: 30_000_000)
        var moved = RecognizedText(text: "old", bounds: CGRect(x: 0, y: 40, width: 20, height: 10), confidence: 1)
        moved.id = old.id
        coordinator.update([moved])
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(renders.last?.first?.bounds, moved.bounds)
        XCTAssertEqual(provider.calls.count, 1)
    }
    
    func testRecentChangesPrioritized() async throws {
        let provider = ProbeTranslationProvider()
        let cache = TranslationCache(provider: provider)
        let coordinator = TranslationCoordinator(cache: cache, shouldSkip: { _, _ in false }) { _ in }
        let old = RecognizedText(text: "old", bounds: .zero, confidence: 1)
        let queued = RecognizedText(text: "queued", bounds: .zero, confidence: 1)
        let caption = RecognizedText(text: "caption", bounds: .zero, confidence: 1)
        coordinator.update([old, queued])
        try await Task.sleep(nanoseconds: 30_000_000)
        coordinator.update([old, queued, caption])
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(provider.calls, ["zh-Hant:old", "zh-Hant:caption", "zh-Hant:queued"])
    }
    
    func testGrowingTextKeepsTranslationUntilReplacement() async throws {
        let provider = ProbeTranslationProvider(); let cache = TranslationCache(provider: provider)
        var renders: [[RecognizedText]] = []
        let coordinator = TranslationCoordinator(cache: cache, shouldSkip: { _, _ in false }) { renders.append($0) }
        let first = RecognizedText(text: "hello", bounds: .zero, confidence: 1)
        coordinator.update([first])
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(renders.last?.first?.translation, "zh-Hant:hello")
        var grown = RecognizedText(text: "hello world", bounds: CGRect(x: 10, y: 20, width: 80, height: 24), confidence: 1)
        grown.id = first.id
        coordinator.update([grown])
        XCTAssertEqual(renders.last?.first?.translation, "zh-Hant:hello")
        XCTAssertEqual(renders.last?.first?.bounds, grown.bounds)
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(renders.last?.first?.translation, "zh-Hant:hello world")
        var replacement = RecognizedText(text: "goodbye", bounds: grown.bounds, confidence: 1)
        replacement.id = first.id
        coordinator.update([replacement])
        XCTAssertTrue(renders.last?.isEmpty == true)
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(renders.last?.first?.translation, "zh-Hant:goodbye")
        
    }
}

@MainActor final class OllamaProviderTests: XCTestCase {
    func testRequestAndResponse() async throws {
        let endpoint = URL(string: "http://localhost:11434/api/chat")!
        let provider = OllamaTranslationProvider(endpoint: endpoint) { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            let body = try XCTUnwrap(request.httpBody)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "gemma4:latest")
            XCTAssertEqual(json["stream"] as? Bool, false)
            XCTAssertEqual(json["think"] as? Bool, false)
            let messages = try XCTUnwrap(json["messages"] as? [[String: String]])
            XCTAssertEqual(messages.last?["content"], "Hello, world!")
            let response = HTTPURLResponse(url: endpoint, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(#"{"message":{"role":"assistant","content":"你好！"}}"#.utf8)
            return (data, response)
        }
        let result = try await provider.translate("Hello, world!", targetLanguage: "zh-Hant")
        XCTAssertEqual(result, "你好！")
    }
    func testHTTPAndEmptyResponseErrors() async throws {
        let endpoint = URL(string: "http://localhost:11434/api/chat")!
        let failing = OllamaTranslationProvider(endpoint: endpoint) { _ in
            (Data(), HTTPURLResponse(url: endpoint, statusCode: 503, httpVersion: nil, headerFields: nil)!)
        }
        do {
            _ = try await failing.translate("test", targetLanguage: "zh-Hant")
            XCTFail("Expected HTTP error")
        } catch OllamaTranslationProvider.ProviderError.httpStatus(let status) {
            XCTAssertEqual(status, 503)
        }
        let empty = OllamaTranslationProvider(endpoint: endpoint) { _ in
            let data = Data(#"{"message":{"role":"assistant","content":"  "}}"#.utf8)
            return (data, HTTPURLResponse(url: endpoint, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        do {
            _ = try await empty.translate("test", targetLanguage: "zh-Hant")
            XCTFail("Expected empty response error")
        } catch OllamaTranslationProvider.ProviderError.emptyResponse {}
    }
}

@MainActor final class CacheCaseTests: XCTestCase {
    func testCaseDistinguishesInputs() async throws {
        let provider = ProbeTranslationProvider()
        let cache = TranslationCache(provider: provider)
        let upper = try await cache.translate("US", target: "zh-Hant", version: "v1")
        let lower = try await cache.translate("us", target: "zh-Hant", version: "v1")
        XCTAssertNotEqual(upper, lower)
        XCTAssertEqual(provider.calls.count, 2)
    }
}

@MainActor final class TargetLanguageTests: XCTestCase {
    func testMatcher() {
        let sentence = "This is a complete English sentence with enough words to identify the language reliably."
        XCTAssertTrue(SourceLanguageMatcher.isAlreadyTarget(sentence, target: .english))
        XCTAssertFalse(SourceLanguageMatcher.isAlreadyTarget(sentence, target: .japanese))
        XCTAssertFalse(SourceLanguageMatcher.isAlreadyTarget("", target: .english))
    }
    func testSkipAndRefresh() async throws {
        let provider = ProbeTranslationProvider()
        let cache = TranslationCache(provider: provider)
        var target: TranslationTarget = .english
        var renders: [[RecognizedText]] = []
        let coordinator = TranslationCoordinator(cache: cache, targetLanguage: { target }, shouldSkip: { text, target in text == "already" && target == .english }) { renders.append($0) }
        let items = [RecognizedText(text: "already", bounds: .zero, confidence: 1), RecognizedText(text: "foreign", bounds: .zero, confidence: 1)]
        coordinator.update(items)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(provider.calls, ["en:foreign"])
        XCTAssertEqual(renders.last?.map { $0.text }, ["foreign"])
        target = .japanese
        coordinator.targetLanguageDidChange()
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(provider.calls, ["en:foreign", "ja:already", "ja:foreign"])
        XCTAssertEqual(renders.last?.map { $0.translation }, ["ja:already", "ja:foreign"])
    }
}
@MainActor private final class RecordingOverlayCanvas: OverlayCanvas {
    var invalidations: [NSRect] = []
    override func setNeedsDisplay(_ invalidRect: NSRect) {
        invalidations.append(invalidRect)
        super.setNeedsDisplay(invalidRect)
    }
}
@MainActor final class OverlayIncrementalTests: XCTestCase {
    func testAppendAndReplacementInvalidation() {
        let canvas = RecordingOverlayCanvas(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
        canvas.screenFrame = canvas.bounds
        var old = RecognizedText(text: "source", bounds: NSRect(x: 100, y: 100, width: 60, height: 20), confidence: 1)
        old.translation = "這是原本的長譯文內容"
        canvas.updateItems([old])
        // Current layout places the translation box at the source box's top-left.
        // Include the two-point invalidation padding.
        if let dirty = canvas.invalidations.last {
            XCTAssertEqual(dirty.maxX, old.bounds.maxX + 2, accuracy: 0.01)
            XCTAssertEqual(dirty.maxY, old.bounds.maxY + 2, accuracy: 0.01)
        } else {
            XCTFail("First translation must invalidate its overlay")
        }
        canvas.invalidations.removeAll()
        canvas.updateItems([old])
        XCTAssertTrue(canvas.invalidations.isEmpty)

        var extended = old
        extended.translation = "這是原本的長譯文內容接著增加"
        canvas.updateItems([extended])
        // Font fitting can change when text length changes. Either a partial
        // invalidation or invalidating old and new geometry is valid.
        XCTAssertFalse(canvas.invalidations.isEmpty)
        XCTAssertEqual(canvas.items.first?.translation, extended.translation)

        canvas.invalidations.removeAll()
        var replacement = extended
        replacement.translation = "完全不同"
        canvas.updateItems([replacement])
        XCTAssertEqual(canvas.invalidations.count, 2)
        if let dirty = canvas.invalidations.last {
            XCTAssertEqual(dirty.maxX, old.bounds.maxX + 2, accuracy: 0.01)
            XCTAssertEqual(dirty.maxY, old.bounds.maxY + 2, accuracy: 0.01)
        }
    }
    func testMovedAppendInvalidatesOldAndNew() {
        let canvas = RecordingOverlayCanvas(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
        canvas.screenFrame = canvas.bounds
        var old = RecognizedText(text: "source", bounds: NSRect(x: 100, y: 100, width: 60, height: 20), confidence: 1)
        old.translation = "這是原本的長譯文內容"
        canvas.updateItems([old])
        canvas.invalidations.removeAll()
        var moved = RecognizedText(text: "source", bounds: NSRect(x: 150, y: 100, width: 60, height: 20), confidence: 1)
        moved.id = old.id
        moved.translation = "這是原本的長譯文內容接著增加"
        canvas.updateItems([moved])
        XCTAssertEqual(canvas.invalidations.count, 2)
    }
    func testSourceGrowthKeepsAnchorAndRefreshesGeometry() {
        let canvas = RecordingOverlayCanvas(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
        canvas.screenFrame = canvas.bounds
        var old = RecognizedText(text: "source", bounds: NSRect(x: 100, y: 100, width: 60, height: 20), confidence: 1)
        old.translation = "這是原本的長譯文內容"
        canvas.updateItems([old])
        canvas.invalidations.removeAll()
        var growing = RecognizedText(text: "source extended", bounds: NSRect(x: 101, y: 101, width: 120, height: 20), confidence: 1)
        growing.id = old.id
        growing.translation = old.translation
        canvas.updateItems([growing])
        XCTAssertFalse(canvas.invalidations.isEmpty)
        XCTAssertEqual(canvas.items.first?.bounds, NSRect(x: 100, y: 100, width: 120, height: 20))

        canvas.invalidations.removeAll()
        growing.translation = "這是原本的長譯文內容接著增加"
        canvas.updateItems([growing])
        XCTAssertFalse(canvas.invalidations.isEmpty)
        XCTAssertEqual(canvas.items.first?.bounds, NSRect(x: 100, y: 100, width: 120, height: 20))
    }
    
    
}

    

final class TextMeasurementGateTests: XCTestCase {
    @MainActor func testUnchangedTextPreservesMetricsAndChangeStartsNewCycle() {
        var gate = TextMeasurementGate()
        let metrics = LatencyMetrics()
        XCTAssertTrue(gate.changed(["Alpha text", "Beta"]))
        metrics.begin(at: ProcessInfo.processInfo.systemUptime - 1)
        metrics.finishOCR()
        metrics.record(text: "Alpha text", duration: 3.5)
        metrics.finishAll()
        XCTAssertFalse(gate.changed(["Beta", "Alpha  text"]))
        XCTAssertEqual(metrics.lines.count, 1)
        XCTAssertEqual(metrics.totalTranslation, 3.5)
        XCTAssertNotNil(metrics.firstTranslation)
        XCTAssertTrue(gate.changed(["Alpha text", "Gamma"]))
        metrics.begin()
        XCTAssertTrue(metrics.lines.isEmpty)
        XCTAssertNil(metrics.totalTranslation)
        gate.reset()
        XCTAssertTrue(gate.changed([]))
        XCTAssertFalse(gate.changed([]))
    }
}

import CoreGraphics

final class ExactFrameGateTests: XCTestCase {
    private func image(mark: Bool, width: Int = 32) -> CGImage {
        let context = CGContext(data: nil, width: width, height: 32, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: 32))
        if mark {
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 2, y: 2, width: 1, height: 1))
        }
        return context.makeImage()!
    }

    @MainActor func testIdenticalFramesPreserveMetricsAndTinyChangePasses() {
        var gate = ExactFrameGate()
        let metrics = LatencyMetrics()
        XCTAssertTrue(gate.changed(image(mark: false), displayID: 1))
        metrics.begin(at: ProcessInfo.processInfo.systemUptime - 1)
        metrics.finishOCR()
        metrics.record(text: "Alpha", duration: 3.5)
        metrics.finishAll()
        if gate.changed(image(mark: false), displayID: 1) { metrics.begin() }
        XCTAssertEqual(metrics.lines.count, 1)
        XCTAssertEqual(metrics.totalTranslation, 3.5)
        XCTAssertTrue(gate.changed(image(mark: true), displayID: 1))
        XCTAssertFalse(gate.changed(image(mark: true), displayID: 1))
        XCTAssertTrue(gate.changed(image(mark: false), displayID: 1))
    }

    @MainActor func testDisplaySizeAndResetInvalidateFingerprint() {
        var gate = ExactFrameGate()
        XCTAssertTrue(gate.changed(image(mark: false), displayID: 1))
        XCTAssertTrue(gate.changed(image(mark: false), displayID: 2))
        XCTAssertTrue(gate.changed(image(mark: false, width: 33), displayID: 2))
        gate.reset()
        XCTAssertTrue(gate.changed(image(mark: false, width: 33), displayID: 2))
    }
}

final class CheckboxDwellTests: XCTestCase {
    func testFiresOnceAfterOneSecondAndRearmsOnLeave() {
        var dwell = CheckboxDwell()
        let id = UUID()
        XCTAssertNil(dwell.update(target: id, now: 10))
        XCTAssertNil(dwell.update(target: id, now: 10.99))
        XCTAssertEqual(dwell.update(target: id, now: 11), id)
        XCTAssertNil(dwell.update(target: id, now: 15))
        dwell.reset()
        XCTAssertNil(dwell.update(target: id, now: 20))
        XCTAssertEqual(dwell.update(target: id, now: 21), id)
    }
    func testSwitchingTargetsRestartsDwell() {
        var dwell = CheckboxDwell()
        let first = UUID(), second = UUID()
        XCTAssertNil(dwell.update(target: first, now: 0))
        XCTAssertNil(dwell.update(target: second, now: 0.5))
        XCTAssertNil(dwell.update(target: second, now: 1))
        XCTAssertEqual(dwell.update(target: second, now: 1.5), second)
        XCTAssertNil(dwell.update(target: first, now: 2))
        XCTAssertEqual(dwell.update(target: first, now: 3), first)
    }
}

final class CaptureRegionTests: XCTestCase {
    @MainActor func testRegionCoordinatesAndOCRMapping() {
        let screen = CGRect(x: 1000, y: -200, width: 1280, height: 720)
        let rect = CGRect(x: 1100, y: 100, width: 400, height: 200)
        let region = CaptureRegion(displayID: 1, rect: rect, screenFrame: screen)
        XCTAssertEqual(region.sourceRect, CGRect(x: 100, y: 220, width: 400, height: 200))
        let bounds = ScreenGeometry.screenBounds(CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5), in: rect)
        XCTAssertEqual(bounds, CGRect(x: 1200, y: 150, width: 200, height: 100))
    }
}
final class RegionResizeTests: XCTestCase {
    private let region = CaptureRegion(displayID: 1, rect: CGRect(x: 200, y: 100, width: 400, height: 200), screenFrame: CGRect(x: 100, y: -200, width: 1200, height: 720))
    func testEdgesAndCornersKeepOppositeSidesFixed() {
        let cases: [(RegionResizeEdges, CGPoint, CGRect)] = [
            (.left, CGPoint(x: -50, y: 99), CGRect(x: 150, y: 100, width: 450, height: 200)),
            (.right, CGPoint(x: 50, y: 99), CGRect(x: 200, y: 100, width: 450, height: 200)),
            (.bottom, CGPoint(x: 99, y: -50), CGRect(x: 200, y: 50, width: 400, height: 250)),
            (.top, CGPoint(x: 99, y: 50), CGRect(x: 200, y: 100, width: 400, height: 250)),
            ([.left, .bottom], CGPoint(x: -50, y: -50), CGRect(x: 150, y: 50, width: 450, height: 250)),
            ([.right, .bottom], CGPoint(x: 50, y: -50), CGRect(x: 200, y: 50, width: 450, height: 250)),
            ([.right, .top], CGPoint(x: 50, y: 50), CGRect(x: 200, y: 100, width: 450, height: 250)),
            ([.left, .top], CGPoint(x: -50, y: 50), CGRect(x: 150, y: 100, width: 450, height: 250))
        ]
        for (edges, delta, expected) in cases { XCTAssertEqual(region.resized(edges: edges, delta: delta).rect, expected) }
        let adjusted = region.resized(edges: [.right, .top], delta: CGPoint(x: 50, y: 50))
        XCTAssertEqual(adjusted.displayID, 1)
        XCTAssertEqual(adjusted.sourceRect, CGRect(x: 100, y: 170, width: 450, height: 250))
    }
    func testClampsToScreenAndMinimumSize() {
        XCTAssertEqual(region.resized(edges: [.left, .bottom], delta: CGPoint(x: -1000, y: -1000)).rect, CGRect(x: 100, y: -200, width: 500, height: 500))
        XCTAssertEqual(region.resized(edges: [.right, .top], delta: CGPoint(x: 2000, y: 2000)).rect, CGRect(x: 200, y: 100, width: 1100, height: 420))
        XCTAssertEqual(region.resized(edges: [.left, .top], delta: CGPoint(x: 1000, y: -1000)).rect, CGRect(x: 596, y: 100, width: 4, height: 4))
    }
}


final class RegionMovementTests: XCTestCase {
    func testDefaultRegionIsCenteredInVisibleScreen() throws {
        let screen = CGRect(x: 100, y: -200, width: 1200, height: 800)
        let visible = CGRect(x: 100, y: -160, width: 1200, height: 750)
        let region = try XCTUnwrap(CaptureRegion.centered(displayID: 42,
                                                         screenFrame: screen,
                                                         visibleFrame: visible))
        XCTAssertEqual(region.displayID, 42)
        XCTAssertEqual(region.screenFrame, screen)
        XCTAssertEqual(region.rect, CGRect(x: 340, y: 65, width: 720, height: 300))
        XCTAssertTrue(visible.contains(region.rect))
    }

    func testCenteredRegionFallsBackToScreenIfVisibleFrameIsUnavailable() throws {
        let screen = CGRect(x: 100, y: -200, width: 1200, height: 800)
        let region = try XCTUnwrap(CaptureRegion.centered(displayID: 1,
                                                         screenFrame: screen,
                                                         visibleFrame: .zero))
        XCTAssertEqual(region.rect, CGRect(x: 340, y: 40, width: 720, height: 320))
        XCTAssertNil(CaptureRegion.centered(displayID: 1, screenFrame: .zero, visibleFrame: .zero))
    }

    func testMovePreservesSizeAndCoordinates() {
        let screen = CGRect(x: 100, y: -200, width: 1200, height: 720)
        let origin = CaptureRegion(displayID: 9,
                                   rect: CGRect(x: 200, y: 100, width: 400, height: 200),
                                   screenFrame: screen)
        let moved = origin.moved(by: CGPoint(x: 50, y: -100))
        XCTAssertEqual(moved.rect, CGRect(x: 250, y: 0, width: 400, height: 200))
        XCTAssertEqual(moved.sourceRect, CGRect(x: 150, y: 320, width: 400, height: 200))
        XCTAssertEqual(moved.displayID, origin.displayID)
        XCTAssertEqual(moved.screenFrame, origin.screenFrame)
        XCTAssertEqual(moved.rect.size, origin.rect.size)

        XCTAssertEqual(origin.moved(by: CGPoint(x: -2000, y: -2000)).rect,
                       CGRect(x: 100, y: -200, width: 400, height: 200))
        XCTAssertEqual(origin.moved(by: CGPoint(x: 2000, y: 2000)).rect,
                       CGRect(x: 900, y: 320, width: 400, height: 200))
    }
}
