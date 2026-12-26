import AppKit

@MainActor
final class RegionSelectionWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class RegionSelectionView: NSView {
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
