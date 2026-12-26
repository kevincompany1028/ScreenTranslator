import AppKit

@MainActor final class TransparentOverlayRenderer: OverlayRenderer {
    private var window: OverlayWindow?
    private var canvas: OverlayCanvas?
    private var enabled = true
    func start() {}
    func render(_ items: [RecognizedText]) {
        guard let frame = ScreenGeometry.screenFrame(for: CGMainDisplayID()) else { return }
        if window == nil {
            let w = OverlayWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.level = .floating
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            w.isReleasedWhenClosed = false
            let v = OverlayCanvas(frame: NSRect(origin: .zero, size: frame.size))
            w.contentView = v
            window = w
            canvas = v;
            v.startMonitoring()
        }
        let frameChanged = window?.frame != frame
        if frameChanged { window?.setFrame(frame, display: false) }
        canvas?.screenFrame = frame
        canvas?.updateItems(items)
        if frameChanged { canvas?.needsDisplay = true }
        if enabled && window?.isVisible == false { window?.orderFrontRegardless() }
    }
    func hide() { enabled = false; window?.orderOut(nil) }
    func toggle() { enabled.toggle(); if enabled { window?.orderFrontRegardless() } else { window?.orderOut(nil) } }
    func reset() { canvas?.stopMonitoring(); window?.orderOut(nil); window = nil; canvas = nil; enabled = true }
}
