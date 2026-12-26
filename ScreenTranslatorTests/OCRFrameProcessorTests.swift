import XCTest
import CoreGraphics
@testable import ScreenTranslator

@MainActor
final class OCRFrameProcessorTests: XCTestCase {
    private final class DelayedOCR: OCRService {
        var calls: [CapturedFrame] = []
        var continuation: CheckedContinuation<[RecognizedText], Never>?

        func recognize(_ frame: CapturedFrame) async throws -> [RecognizedText] {
            calls.append(frame)
            return await withCheckedContinuation { continuation = $0 }
        }

        func finish(_ items: [RecognizedText]) {
            let pending = continuation
            continuation = nil
            pending?.resume(returning: items)
        }
    }

    private let screen = CGRect(x: 0, y: 0, width: 800, height: 600)

    private func frame(gray: CGFloat) -> CapturedFrame {
        let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8,
                                bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(gray: gray, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return CapturedFrame(image: context.makeImage()!, displayID: 1)
    }

    private func waitFor(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<1000 {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("Timed out waiting for OCR")
        return false
    }

    func testResetRejectsOldOCRAndProcessesNewFrameWithoutPreviewWindow() async {
        let ocr = DelayedOCR()
        let processor = OCRFrameProcessor(ocr: ocr, tracker: NearestTextTracker(),
                                          metrics: LatencyMetrics(), displayFrame: { [screen] _ in screen })
        var results: [[RecognizedText]] = []
        processor.onResults = { results.append($0) }
        processor.submit(frame(gray: 0))
        guard await waitFor({ ocr.continuation != nil }) else { ocr.finish([]); return }
        processor.reset()
        processor.submit(frame(gray: 1))
        // The previous request is still running; the new frame must remain pending.
        XCTAssertEqual(ocr.calls.count, 1)
        ocr.finish([RecognizedText(text: "old", bounds: screen, confidence: 1)])
        guard await waitFor({ ocr.calls.count == 2 && ocr.continuation != nil }) else { ocr.finish([]); return }
        XCTAssertTrue(results.isEmpty)
        ocr.finish([RecognizedText(text: "new", bounds: screen, confidence: 1)])
        let delivered = await waitFor { results.count == 1 }
        XCTAssertTrue(delivered)
        XCTAssertEqual(results.last?.first?.text, "new")
        processor.reset()
    }

    func testIdenticalFramesDoNotCreateDuplicateOCRRequests() async {
        let ocr = DelayedOCR()
        let processor = OCRFrameProcessor(ocr: ocr, tracker: NearestTextTracker(),
                                          metrics: LatencyMetrics(), displayFrame: { [screen] _ in screen })
        let same = frame(gray: 0.5)
        processor.submit(same)
        guard await waitFor({ ocr.continuation != nil }) else { ocr.finish([]); return }
        processor.submit(same)
        processor.submit(same)
        XCTAssertEqual(ocr.calls.count, 1)
        ocr.finish([])
        // An identical pending frame must not be scheduled after OCR completes either.
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(ocr.calls.count, 1)
        processor.reset()
        ocr.finish([])
    }
}
