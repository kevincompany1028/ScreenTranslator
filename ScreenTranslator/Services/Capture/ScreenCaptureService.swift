import AppKit
import ScreenCaptureKit
import CoreImage
import CoreMedia

/// ScreenCaptureKit adapter. The session serializes every start/stop transition.
@MainActor
final class ScreenCaptureService: CaptureService {
    private var stream: SCStream?
    private var output: FrameOutput?
    private var failureObserver: StreamFailureObserver?
    private let queue = DispatchQueue(label: "ScreenTranslator.capture")

    func start(
        region: CaptureRegion?,
        onFrame: @escaping @MainActor (CapturedFrame) -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == (region?.displayID ?? CGMainDisplayID()) }) else {
            throw NSError(domain: "ScreenCapture", code: 1, userInfo: [NSLocalizedDescriptionKey: "找不到可擷取的螢幕"])
        }
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        guard !ownApps.isEmpty else {
            throw NSError(domain: "ScreenCapture", code: 2, userInfo: [NSLocalizedDescriptionKey: "找不到本 App，無法安全排除視窗"])
        }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.width = CGDisplayPixelsWide(display.displayID)
        config.height = CGDisplayPixelsHigh(display.displayID)
        if let region {
            guard region.screenFrame.width > 0, region.screenFrame.height > 0,
                  region.rect.width >= 4, region.rect.height >= 4,
                  region.screenFrame.contains(region.rect) else {
                throw NSError(domain: "ScreenCapture", code: 3, userInfo: [NSLocalizedDescriptionKey: "指定的翻譯區域無效"])
            }
            config.sourceRect = region.sourceRect
            config.width = max(1, Int((region.rect.width * CGFloat(CGDisplayPixelsWide(display.displayID)) / region.screenFrame.width).rounded()))
            config.height = max(1, Int((region.rect.height * CGFloat(CGDisplayPixelsHigh(display.displayID)) / region.screenFrame.height).rounded()))
        }
        config.minimumFrameInterval = CMTime(value: 1, timescale: 2)
        config.queueDepth = 3
        config.showsCursor = false

        let output = FrameOutput(displayID: display.displayID, captureRect: region?.rect) { frame in
            Task { @MainActor in onFrame(frame) }
        }
        let observer = StreamFailureObserver { error in
            Task { @MainActor in onFailure(error) }
        }
        let stream = SCStream(filter: filter, configuration: config, delegate: observer)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: queue)
        self.output = output
        self.failureObserver = observer
        self.stream = stream
        do {
            try await stream.startCapture()
            try Task.checkCancellation()
            print("Capture started:", config.width, "x", config.height, "scale:", filter.pointPixelScale)
        } catch {
            await stop()
            throw error
        }
    }

    func stop() async {
        guard let current = stream else { return }
        stream = nil
        let retainedOutput = output
        let retainedObserver = failureObserver
        output = nil
        failureObserver = nil
        let cleanup = Task { try await current.stopCapture() }
        do {
            try await cleanup.value
            print("Capture stopped")
        } catch {
            print("Stop error:", error)
        }
        _ = retainedOutput
        _ = retainedObserver
    }
}

/// The callback runs on ScreenCaptureKit's serial queue, not the main actor.
nonisolated final class FrameOutput: NSObject, SCStreamOutput {
    private let displayID: CGDirectDisplayID
    private let captureRect: CGRect?
    private let handler: @Sendable (CapturedFrame) -> Void
    private let context = CIContext()

    init(displayID: CGDirectDisplayID, captureRect: CGRect?, handler: @escaping @Sendable (CapturedFrame) -> Void) {
        self.displayID = displayID
        self.captureRect = captureRect
        self.handler = handler
        super.init()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int,
              SCFrameStatus(rawValue: raw) == .complete else { return }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = context.createCGImage(image, from: image.extent) else { return }
        handler(CapturedFrame(image: cgImage, displayID: displayID, captureRect: captureRect))
    }
}

private nonisolated final class StreamFailureObserver: NSObject, SCStreamDelegate {
    private let handler: @Sendable (Error) -> Void

    init(handler: @escaping @Sendable (Error) -> Void) {
        self.handler = handler
        super.init()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        handler(error)
    }
}
