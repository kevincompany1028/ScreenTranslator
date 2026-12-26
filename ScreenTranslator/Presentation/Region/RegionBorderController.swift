import AppKit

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
final class RegionBorderController: RegionBorderDisplaying {
    var isVisible: Bool { border?.isVisible == true }
    private var border: NSPanel?
    private var close: NSPanel?
    private var move: NSPanel?
    private var handles: [NSPanel] = []
    private var region: CaptureRegion?
    private var dragOrigin: CaptureRegion?
    private var onResize: ((CaptureRegion) -> Void)?
    private let controlHeight: CGFloat = 24
    private let moveWidth: CGFloat = 44
    private let controlGap: CGFloat = 4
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
        // Keep both controls on-screen, separate from the eight resize handles.
        // Prefer the top of the rectangle, then the bottom, then just inside
        // the top edge when the rectangle fills most of the display.
        let groupWidth = controlHeight + controlGap + moveWidth
        let x = max(screen.minX, min(r.midX - groupWidth / 2, screen.maxX - groupWidth))
        let y: CGFloat
        if r.maxY + controlGap + controlHeight <= screen.maxY {
            y = r.maxY + controlGap
        } else if r.minY - controlGap - controlHeight >= screen.minY {
            y = r.minY - controlGap - controlHeight
        } else {
            y = max(screen.minY, r.maxY - 12 - controlGap - controlHeight)
        }
        close?.setFrame(NSRect(x: x, y: y, width: controlHeight, height: controlHeight), display: true)
        move?.setFrame(NSRect(x: x + controlHeight + controlGap, y: y,
                              width: moveWidth, height: controlHeight), display: true)
    }

    private func beginDrag() { dragOrigin = region }

    private func finishDrag() {
        guard let origin = dragOrigin, let current = region else { return }
        dragOrigin = nil
        // Both movement and resizing use the same existing geometry callback.
        // A live capture restarts once at mouse-up, rather than on every drag event.
        if origin.rect != current.rect { onResize?(current) }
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
            view.onBegin = { [weak self] in self?.beginDrag() }
            view.onDrag = { [weak self] delta in
                guard let self, let origin = self.dragOrigin else { return }
                self.region = origin.resized(edges: edge, delta: delta)
                self.layout()
            }
            view.onEnd = { [weak self] in self?.finishDrag() }
            handle.contentView = view; handles.append(handle); handle.orderFrontRegardless()
        }
        let closeFrame = NSRect(x: 0, y: 0, width: controlHeight, height: controlHeight)
        let button = panel(frame: closeFrame, ignoresMouse: false)
        let view = RegionCloseView(frame: closeFrame)
        view.onClose = { [weak self] in self?.hide() }
        button.contentView = view
        close = button

        let moveFrame = NSRect(x: 0, y: 0, width: moveWidth, height: controlHeight)
        let movePanel = panel(frame: moveFrame, ignoresMouse: false)
        let moveView = RegionMoveHandleView(frame: moveFrame)
        moveView.onBegin = { [weak self] in self?.beginDrag() }
        moveView.onDrag = { [weak self] delta in
            guard let self, let origin = self.dragOrigin else { return }
            self.region = origin.moved(by: delta)
            self.layout()
        }
        moveView.onEnd = { [weak self] in self?.finishDrag() }
        movePanel.contentView = moveView
        move = movePanel

        // Show a stable border immediately, without the previous flashing animation.
        layout()
        button.orderFrontRegardless()
        movePanel.orderFrontRegardless()
    }

    func hide() {
        border?.orderOut(nil)
        close?.orderOut(nil)
        move?.orderOut(nil)
        handles.forEach { $0.orderOut(nil) }
        border = nil
        close = nil
        move = nil
        handles = []
        region = nil
        dragOrigin = nil
        onResize = nil
    }
}
