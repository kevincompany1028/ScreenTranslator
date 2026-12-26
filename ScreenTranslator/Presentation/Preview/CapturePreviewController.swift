import AppKit
import Combine

/// Optional debug UI. Capture/OCR runs without creating this window.
@MainActor
final class CapturePreviewController: NSObject, NSWindowDelegate {
    private let session: any TranslationSessionControlling
    private let stream: any OCRPreviewStreaming
    private var window: NSWindow?
    private var imageView: OCRDebugImageView?
    private var previewObservation: AnyCancellable?
    private var stateObservation: AnyCancellable?

    init(session: any TranslationSessionControlling, stream: any OCRPreviewStreaming) {
        self.session = session
        self.stream = stream
        super.init()
        stateObservation = session.statePublisher.sink { [weak self] state in
            if state.phase == .idle || state.phase == .stopping || state.phase == .selectingRegion {
                self?.hide()
            }
        }
    }

    func show() {
        guard session.state.isActive else { return }
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let view = OCRDebugImageView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        view.imageScaling = .scaleProportionallyUpOrDown
        let preview = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
                               styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        preview.title = "擷取預覽（本 App 視窗已排除）"
        preview.isReleasedWhenClosed = false
        preview.contentView = view
        preview.delegate = self
        preview.center()
        window = preview
        imageView = view
        previewObservation = stream.previewPublisher.sink { [weak view] snapshot in
            view?.display(snapshot)
        }
        preview.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func hide() {
        previewObservation = nil
        window?.delegate = nil
        window?.orderOut(nil)
        window = nil
        imageView = nil
    }

    func windowWillClose(_ notification: Notification) {
        hide()
        Task { @MainActor [session] in await session.stop() }
    }
}
