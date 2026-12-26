import AppKit
import ScreenCaptureKit
import CoreImage
import CoreMedia

final class ScreenCaptureService: NSObject, CaptureService, SCStreamOutput, SCStreamDelegate {
    var region: CaptureRegion?
    private var stream: SCStream?
    private var output: FrameOutput?
    private let queue = DispatchQueue(label: "ScreenTranslator.capture")

    func start(onFrame: @escaping (CapturedFrame) -> Void) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == (region?.displayID ?? CGMainDisplayID()) }) else { throw NSError(domain: "ScreenCapture", code: 1, userInfo: [NSLocalizedDescriptionKey: "找不到可擷取的螢幕"]) }
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        guard !ownApps.isEmpty else { throw NSError(domain: "ScreenCapture", code: 2, userInfo: [NSLocalizedDescriptionKey: "找不到本 App，無法安全排除視窗"]) }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.width = CGDisplayPixelsWide(display.displayID)
        config.height = CGDisplayPixelsHigh(display.displayID)
        if let region {
            guard region.screenFrame.width > 0, region.screenFrame.height > 0, region.rect.width >= 4, region.rect.height >= 4, region.screenFrame.contains(region.rect) else { throw NSError(domain: "ScreenCapture", code: 3, userInfo: [NSLocalizedDescriptionKey: "指定的翻譯區域無效"]) }
            config.sourceRect = region.sourceRect
            config.width = max(1, Int((region.rect.width * CGFloat(CGDisplayPixelsWide(display.displayID)) / region.screenFrame.width).rounded()))
            config.height = max(1, Int((region.rect.height * CGFloat(CGDisplayPixelsHigh(display.displayID)) / region.screenFrame.height).rounded()))
        }
        config.minimumFrameInterval = CMTime(value: 1, timescale: 2)
        config.queueDepth = 3
        config.showsCursor = false
        let output = FrameOutput(displayID: display.displayID, captureRect: region?.rect, handler: onFrame)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: queue)
        self.output = output
        self.stream = stream
        do { try await stream.startCapture() } catch { self.stream = nil; self.output = nil; throw error }
        if Task.isCancelled { try? await stream.stopCapture(); self.stream = nil; self.output = nil; throw CancellationError() }
        print("Capture started:", config.width, "x", config.height, "scale:", filter.pointPixelScale)
        
    }
        func stop() {
            guard let current = stream else { return }
            stream = nil
            let retainedOutput = output
            output = nil
            Task {
                do { try await current.stopCapture(); print("Capture stopped") } catch { print("Stop error:", error) }
                _ = retainedOutput
            }
        }
    func stream(_ stream: SCStream, didStopWithError error: Error) { print("Capture error:", error) }
}

final class FrameOutput: NSObject, SCStreamOutput {
    private let displayID: CGDirectDisplayID
    private let captureRect: CGRect?
    private let handler: (CapturedFrame) -> Void
    private let context = CIContext()
    
    init(displayID: CGDirectDisplayID, captureRect: CGRect?, handler: @escaping (CapturedFrame) -> Void) {
        self.displayID = displayID
        self.captureRect = captureRect
        self.handler = handler
        super.init()
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]], let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = context.createCGImage(image, from: image.extent) else { return }
        print("Frame:", cgImage.width, "x", cgImage.height, "time:", sampleBuffer.presentationTimeStamp.seconds)
        handler(CapturedFrame(image: cgImage, displayID: displayID, captureRect: captureRect))
    }
}

@MainActor
final class CapturePreviewController: NSObject, NSWindowDelegate {
    static let shared = CapturePreviewController()
    private let capture = ScreenCaptureService()
    private var selectedRegion: CaptureRegion?
    private var restartTask: Task<Void, Never>?
    private var window: NSWindow?
    private var imageView: OCRDebugImageView?
    private var task: Task<Void, Never>?
    private var starting = false
    private var generation = 0
    private var activeMode: TranslationMode?
    private let subtitleInputAssembler = SubtitleInputAssembler()
    private(set) var isSelectingRegion = false
    private var prefersVisiblePreview = true

    var isCaptureActive: Bool {
        window != nil || restartTask != nil
    }

    var usesSelectedRegion: Bool {
        selectedRegion != nil
    }

    var currentCaptureMode: TranslationMode {
        activeMode ?? TranslationMode.selected
    }

    private lazy var translator = TranslationCoordinator(
        cache: TranslationCache(
            provider: OllamaTranslationProvider()
        ),
        version: "ollama-gemma4-1",
        targetLanguage: { TranslationTarget.selected }
    ) { [weak self] items in

        guard let mode = self?.activeMode else {
            return
        }

        switch mode {
        case .general:
            TransparentOverlayRenderer.shared.render(items)

        case .subtitle:
            SubtitleWindowRenderer.shared.render(items)
        }
    }

    func selectRegion(
        completion: ((Bool) -> Void)? = nil
    ) {
        guard !isSelectingRegion else {
            completion?(false)
            return
        }

        stop()

        isSelectingRegion = true

        let token = generation

        RegionSelectionController.shared.begin {
            [weak self] region in

            guard let self else {
                completion?(false)
                return
            }

            self.isSelectingRegion = false

            guard self.generation == token,
                  let region
            else {
                completion?(false)
                return
            }

            self.selectedRegion = region

            RegionBorderController.shared.show(region) {
                [weak self] adjusted in

                self?.updateRegion(adjusted)
            }

            completion?(true)
        }
    }

    private func updateRegion(_ region: CaptureRegion) {
        let running =
            window != nil ||
            starting ||
            restartTask != nil

        let pending = task
        let oldFrame = window?.frame
        let showPreview = prefersVisiblePreview

        if window != nil || starting {
            stop()
        } else {
            restartTask?.cancel()
            restartTask = nil
        }

        selectedRegion = region

        guard running else { return }

        let token = generation

        restartTask = Task { [weak self] in

            await pending?.value

            guard !Task.isCancelled,
                  let self,
                  self.generation == token
            else {
                return
            }

            self.restartTask = nil

            self.start(showPreview: showPreview)

            if let oldFrame, showPreview {
                self.window?.setFrame(
                    oldFrame,
                    display: true
                )
            }
        }

        TranslationToolbarController.shared.refreshIfVisible()
    }

    func startFromToolbar(
        configuration: TranslationToolbarConfiguration,
        completion: @escaping (Bool) -> Void
    ) {
        guard !isCaptureActive, !isSelectingRegion else {
            completion(false)
            return
        }

        TranslationMode.selected = configuration.mode

        switch configuration.scope {
        case .fullScreen:
            clearRegion()

        case .selectedRegion:
            guard usesSelectedRegion else {
                completion(false)
                return
            }
        }

        startAfterPreviousTask(completion: completion)
    }

    private func startAfterPreviousTask(
        completion: @escaping (Bool) -> Void
    ) {
        let pending = task
        let token = generation

        Task { @MainActor [weak self] in

            await pending?.value

            guard let self,
                  self.generation == token,
                  !self.isCaptureActive,
                  !self.isSelectingRegion
            else {
                completion(false)
                return
            }

            self.start(showPreview: false)

            completion(self.isCaptureActive)
        }
    }


    func clearRegion() {
        stop()
        selectedRegion = nil
        RegionBorderController.shared.hide()
    }

    func targetLanguageDidChange() { translator.targetLanguageDidChange() }

    
    func start(showPreview: Bool = true) {
        if let window {
            if showPreview {
                prefersVisiblePreview = true
                window.makeKeyAndOrderFront(nil)
            }
            return
        }

        guard !starting,
              !isSelectingRegion
        else {
            return
        }

        let mode = TranslationMode.selected

        // Subtitle Mode requires a capture region.
        if mode == .subtitle && selectedRegion == nil {
            selectRegion()
            return
        }

        activeMode = mode
        prefersVisiblePreview = showPreview
        subtitleInputAssembler.reset()

        starting = true
        generation += 1
        let token = generation
        let view = OCRDebugImageView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        view.imageScaling = .scaleProportionallyUpOrDown
        view.onResults = { [weak self] items in

            guard let self,
                  self.generation == token
            else {
                return
            }

            switch mode {
            case .general:
                self.translator.update(items)

            case .subtitle:
                let subtitleItems = self.subtitleInputAssembler
                    .assemble(items)

                self.translator.update(subtitleItems)
            }
        }

        let preview = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 360), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        preview.title = "擷取預覽（本 App 視窗已排除）"
        preview.isReleasedWhenClosed = false
        preview.contentView = view
        preview.delegate = self
        self.window = preview
        self.imageView = view
        preview.center()
        if showPreview {
            preview.makeKeyAndOrderFront(nil)
            NSApp.activate()
        }
        if mode == .subtitle {
            SubtitleWindowRenderer.shared.start()
        }

        capture.region = selectedRegion
        TranslationToolbarController.shared.refreshIfVisible()

        task = Task { [self] in
            defer { starting = false; task = nil }
            do {
                try await capture.start { [weak self] frame in DispatchQueue.main.async { [weak self] in guard let self, self.generation == token else { return }; self.imageView?.submit(frame) } }
                if Task.isCancelled || generation != token { capture.stop() }
            } catch {
                if generation == token { stop(); let alert = NSAlert(error: error); NSApp.activate(); alert.runModal() }
            }
        }
    }

    func stop() {
        restartTask?.cancel()
        restartTask = nil

        generation += 1

        activeMode = nil
        imageView?.onResults = nil

        subtitleInputAssembler.reset()
        translator.update([])

        TransparentOverlayRenderer.shared.reset()
        SubtitleWindowRenderer.shared.reset()

        if starting {
            task?.cancel()
        } else {
            capture.stop()
        }

        window?.delegate = nil
        window?.orderOut(nil)
        window = nil
        imageView = nil
        TranslationToolbarController.shared.refreshIfVisible()
    }

    func toggleTranslationDisplay() {
        guard let activeMode else {
            return
        }

        switch activeMode {
        case .general:
            TransparentOverlayRenderer.shared.toggle()

        case .subtitle:
            SubtitleWindowRenderer.shared.toggle()
        }
    }
    func windowWillClose(_ notification: Notification) { stop() }
}

struct CaptureRegion {
    let displayID: CGDirectDisplayID
    let rect: CGRect
    let screenFrame: CGRect
    var sourceRect: CGRect {
        CGRect(x: rect.minX - screenFrame.minX, y: screenFrame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}

@MainActor
private final class RegionSelectionWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor
private final class RegionSelectionView: NSView {
    var onFinish: ((CGRect?) -> Void)?
    private var startPoint: NSPoint?
    private var selection: CGRect?
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    private func point(_ event: NSEvent) -> NSPoint {
        let p = convert(event.locationInWindow, from: nil)
        return NSPoint(x: min(max(p.x, bounds.minX), bounds.maxX), y: min(max(p.y, bounds.minY), bounds.maxY))
    }
    override func mouseDown(with event: NSEvent) {
        startPoint = point(event)
        selection = nil
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let startPoint else { return }
        let end = point(event)
        selection = CGRect(x: min(startPoint.x, end.x), y: min(startPoint.y, end.y), width: abs(end.x - startPoint.x), height: abs(end.y - startPoint.y))
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        startPoint = nil
        guard let selection, selection.width >= 4, selection.height >= 4 else { self.selection = nil; needsDisplay = true; return }
        onFinish?(selection.integral.intersection(bounds))
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onFinish?(nil) } else { super.keyDown(with: event) }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.3).setFill()
        bounds.fill()
        if let selection {
            NSGraphicsContext.current?.cgContext.clear(selection)
            NSColor.white.setStroke()
            let path = NSBezierPath(rect: selection)
            path.lineWidth = 2
            path.stroke()
        }
        let message = "拖曳指定翻譯區域，按 Esc 取消" as NSString
        message.draw(at: NSPoint(x: 24, y: bounds.maxY - 50), withAttributes: [.font: NSFont.systemFont(ofSize: 18, weight: .medium), .foregroundColor: NSColor.white])
    }
}

@MainActor
private final class RegionSelectionController {
    static let shared = RegionSelectionController()
    private var window: RegionSelectionWindow?
    func begin(completion: @escaping (CaptureRegion?) -> Void) {
        guard let screen = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == CGMainDisplayID() }) else { completion(nil); return }
        window?.orderOut(nil)
        let panel = RegionSelectionWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        let view = RegionSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.onFinish = { [weak self] rect in
            self?.window?.orderOut(nil)
            self?.window = nil
            guard let rect else { completion(nil); return }
            let global = rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
            completion(CaptureRegion(displayID: CGMainDisplayID(), rect: global, screenFrame: screen.frame))
        }
        panel.contentView = view
        window = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
    }
}
@MainActor
private final class RegionBorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemBlue.setStroke()
        let path = NSBezierPath(rect: bounds.insetBy(dx: 2, dy: 2))
        path.lineWidth = 4
        path.stroke()
    }
}
@MainActor
private final class RegionCloseView: NSView {
    var onClose: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClose?() }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemBlue.setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
        NSColor.white.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 2
        path.move(to: NSPoint(x: 8, y: 8))
        path.line(to: NSPoint(x: 16, y: 16))
        path.move(to: NSPoint(x: 8, y: 16))
        path.line(to: NSPoint(x: 16, y: 8))
        path.stroke()
    }
}
struct RegionResizeEdges: OptionSet {
    let rawValue: Int
    static let left = Self(rawValue: 1 << 0)
    static let right = Self(rawValue: 1 << 1)
    static let bottom = Self(rawValue: 1 << 2)
    static let top = Self(rawValue: 1 << 3)
}
extension CaptureRegion {
    func resized(edges: RegionResizeEdges, delta: CGPoint) -> CaptureRegion {
        var x1 = rect.minX, x2 = rect.maxX, y1 = rect.minY, y2 = rect.maxY
        if edges.contains(.left) { x1 = min(max(rect.minX + delta.x, screenFrame.minX), x2 - 4) }
        if edges.contains(.right) { x2 = max(min(rect.maxX + delta.x, screenFrame.maxX), x1 + 4) }
        if edges.contains(.bottom) { y1 = min(max(rect.minY + delta.y, screenFrame.minY), y2 - 4) }
        if edges.contains(.top) { y2 = max(min(rect.maxY + delta.y, screenFrame.maxY), y1 + 4) }
        return CaptureRegion(displayID: displayID, rect: CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1), screenFrame: screenFrame)
    }
}
@MainActor
private final class RegionResizeView: NSView {
    let edges: RegionResizeEdges
    var onBegin: (() -> Void)?
    var onDrag: ((CGPoint) -> Void)?
    var onEnd: (() -> Void)?
    private var start: CGPoint = .zero
    init(edges: RegionResizeEdges) { self.edges = edges; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { start = NSEvent.mouseLocation; onBegin?() }
    override func mouseDragged(with event: NSEvent) {
        let p = NSEvent.mouseLocation
        onDrag?(CGPoint(x: p.x - start.x, y: p.y - start.y))
    }
    override func mouseUp(with event: NSEvent) { mouseDragged(with: event); onEnd?() }
    override func resetCursorRects() {
        let horizontal = edges.contains(.left) || edges.contains(.right)
        let vertical = edges.contains(.top) || edges.contains(.bottom)
        addCursorRect(bounds, cursor: horizontal && vertical ? .crosshair : (horizontal ? .resizeLeftRight : .resizeUpDown))
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemBlue.setFill()
        NSBezierPath(rect: NSRect(x: bounds.midX - 3, y: bounds.midY - 3, width: 6, height: 6)).fill()
    }
}
@MainActor
private final class RegionBorderController {
    static let shared = RegionBorderController()
    private var border: NSPanel?
    private var close: NSPanel?
    private var handles: [NSPanel] = []
    private var region: CaptureRegion?
    private var dragOrigin: CaptureRegion?
    private var onResize: ((CaptureRegion) -> Void)?
    private var generation = 0
    private let edges: [RegionResizeEdges] = [[.left, .bottom], .bottom, [.right, .bottom], .right, [.right, .top], .top, [.left, .top], .left]
    private func panel(frame: NSRect, ignoresMouse: Bool) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = .screenSaver; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false; panel.ignoresMouseEvents = ignoresMouse; panel.isReleasedWhenClosed = false
        return panel
    }
    private func handleFrames(_ r: CGRect) -> [CGRect] {
        let t = min(12, min(r.width / 3, r.height / 3))
        return [
            CGRect(x: r.minX, y: r.minY, width: t, height: t),
            CGRect(x: r.minX + t, y: r.minY, width: r.width - 2*t, height: t),
            CGRect(x: r.maxX - t, y: r.minY, width: t, height: t),
            CGRect(x: r.maxX - t, y: r.minY + t, width: t, height: r.height - 2*t),
            CGRect(x: r.maxX - t, y: r.maxY - t, width: t, height: t),
            CGRect(x: r.minX + t, y: r.maxY - t, width: r.width - 2*t, height: t),
            CGRect(x: r.minX, y: r.maxY - t, width: t, height: t),
            CGRect(x: r.minX, y: r.minY + t, width: t, height: r.height - 2*t)
        ]
    }
    private func layout() {
        guard let region else { return }
        let r = region.rect, screen = region.screenFrame
        border?.setFrame(r, display: true)
        for (panel, frame) in zip(handles, handleFrames(r)) { panel.setFrame(frame, display: true) }
        let x: CGFloat, y: CGFloat
        if r.maxY + 24 <= screen.maxY {
            x = min(r.minX, screen.maxX - 24); y = r.maxY
        } else if r.minX - 24 >= screen.minX {
            x = r.minX - 24; y = max(screen.minY, r.maxY - 24)
        } else {
            x = min(r.minX + 12, screen.maxX - 24); y = max(screen.minY, r.maxY - 24)
        }
        close?.setFrame(NSRect(x: x, y: y, width: 24, height: 24), display: true)
    }
    func show(_ region: CaptureRegion, onResize: @escaping (CaptureRegion) -> Void) {
        hide()
        self.region = region; self.onResize = onResize
        let outline = panel(frame: region.rect, ignoresMouse: true)
        outline.contentView = RegionBorderView(frame: NSRect(origin: .zero, size: region.rect.size))
        border = outline; outline.orderFrontRegardless()
        for (edge, frame) in zip(edges, handleFrames(region.rect)) {
            let handle = panel(frame: frame, ignoresMouse: false)
            let view = RegionResizeView(edges: edge)
            view.onBegin = { [weak self] in self?.dragOrigin = self?.region }
            view.onDrag = { [weak self] delta in
                guard let self, let origin = self.dragOrigin else { return }
                self.region = origin.resized(edges: edge, delta: delta)
                self.layout()
            }
            view.onEnd = { [weak self] in
                guard let self, let origin = self.dragOrigin, let current = self.region else { return }
                self.dragOrigin = nil
                if origin.rect != current.rect { self.onResize?(current) }
            }
            handle.contentView = view; handles.append(handle); handle.orderFrontRegardless()
        }
        let button = panel(frame: NSRect(x: 0, y: 0, width: 24, height: 24), ignoresMouse: false)
        let view = RegionCloseView(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        view.onClose = { [weak self] in self?.hide() }
        button.contentView = view; close = button; layout(); button.orderFrontRegardless()
        let token = generation
        for step in 1...6 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(step) * 0.25) { [weak self] in
                guard let self, self.generation == token else { return }
                self.border?.alphaValue = step.isMultiple(of: 2) ? 1 : 0
            }
        }
    }
    func hide() {
        generation += 1
        border?.orderOut(nil); close?.orderOut(nil); handles.forEach { $0.orderOut(nil) }
        border = nil; close = nil; handles = []; region = nil; dragOrigin = nil; onResize = nil
    }
}
