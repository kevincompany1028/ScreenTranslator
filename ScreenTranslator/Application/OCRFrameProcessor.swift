import Foundation
import CoreGraphics
import Combine

struct OCRPreviewSnapshot {
    let frame: CapturedFrame
    let screenFrame: CGRect
    let regions: [RecognizedText]
}

@MainActor
protocol FrameProcessing: AnyObject {
    var onResults: (([RecognizedText]) -> Void)? { get set }
    func submit(_ frame: CapturedFrame)
    func reset()
}

@MainActor
protocol OCRPreviewStreaming: AnyObject {
    var previewPublisher: AnyPublisher<OCRPreviewSnapshot?, Never> { get }
}

/// Processes frames independently of windows. At most one OCR request runs at a time;
/// frames arriving during OCR replace the pending frame rather than building a queue.
@MainActor
final class OCRFrameProcessor: FrameProcessing, OCRPreviewStreaming {
    private let ocr: any OCRService
    private let tracker: any TextTracker
    private let metrics: LatencyMetrics
    private let displayFrame: (CGDirectDisplayID) -> CGRect?
    private let previews = CurrentValueSubject<OCRPreviewSnapshot?, Never>(nil)

    var onResults: (([RecognizedText]) -> Void)?
    var previewPublisher: AnyPublisher<OCRPreviewSnapshot?, Never> { previews.eraseToAnyPublisher() }

    private var latest: CapturedFrame?
    private var latestAt: TimeInterval = 0
    private var regions: [RecognizedText] = []
    private var measurementGate = TextMeasurementGate()
    private var frameGate = ExactFrameGate()
    private var version = 0
    private var attemptedVersion = -1
    private var invalidation = 0
    private var work: Task<Void, Never>?

    init(ocr: any OCRService, tracker: any TextTracker, metrics: LatencyMetrics,
         displayFrame: @escaping (CGDirectDisplayID) -> CGRect?) {
        self.ocr = ocr
        self.tracker = tracker
        self.metrics = metrics
        self.displayFrame = displayFrame
    }

    func submit(_ frame: CapturedFrame) {
        guard let screen = displayFrame(frame.displayID) else {
            reset()
            metrics.noTranslation()
            onResults?([])
            return
        }
        guard frameGate.changed(frame.image, displayID: frame.displayID) else { return }
        var resolved = frame
        resolved.captureRect = frame.captureRect ?? screen
        latest = resolved
        latestAt = ProcessInfo.processInfo.systemUptime
        version += 1
        publishPreview()
        startIfNeeded()
    }

    func reset() {
        // Keep the in-flight slot occupied until the old request actually exits.
        work?.cancel()
        invalidation += 1
        version += 1
        latest = nil
        frameGate.reset()
        measurementGate.reset()
        tracker.reset()
        regions.removeAll()
        previews.send(nil)
    }

    private func publishPreview() {
        guard let latest, let screen = latest.captureRect else { return }
        previews.send(OCRPreviewSnapshot(frame: latest, screenFrame: screen, regions: regions))
    }

    private func startIfNeeded() {
        guard work == nil, attemptedVersion != version, let frame = latest else { return }
        let requestedVersion = version
        let epoch = invalidation
        let requestedAt = latestAt
        let service = ocr
        attemptedVersion = requestedVersion
        work = Task { @MainActor [weak self] in
            do {
                let found = try await service.recognize(frame)
                guard let self else { return }
                if !Task.isCancelled, self.latest != nil, self.invalidation == epoch {
                    let tracked = self.tracker.update(found)
                    if self.measurementGate.changed(tracked.map { $0.text }) {
                        self.metrics.begin(at: requestedAt)
                        self.metrics.finishOCR()
                    }
                    self.regions = tracked
                    if tracked.isEmpty { self.metrics.noTranslation() }
                    self.onResults?(tracked)
                    self.publishPreview()
                    print("OCR regions: \(found.count)")
                }
            } catch {
                if let self, !Task.isCancelled, self.invalidation == epoch, self.version == requestedVersion {
                    print("OCR error: \(error)")
                    self.frameGate.reset()
                    self.metrics.noTranslation()
                }
            }
            guard let self else { return }
            self.work = nil
            self.startIfNeeded()
        }
    }
}
