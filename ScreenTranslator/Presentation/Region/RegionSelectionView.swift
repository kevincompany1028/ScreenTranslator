import AppKit

/// Drag handle for the editable selection frame. The former full-screen dimming
/// view is intentionally replaced by this small, nonactivating control.
@MainActor
final class RegionMoveHandleView: NSView {
    var onBegin: (() -> Void)?
    var onDrag: ((CGPoint) -> Void)?
    var onEnd: (() -> Void)?
    private var dragStart: CGPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        dragStart = NSEvent.mouseLocation
        NSCursor.closedHand.set()
        onBegin?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        let current = NSEvent.mouseLocation
        onDrag?(CGPoint(x: current.x - dragStart.x, y: current.y - dragStart.y))
        NSCursor.closedHand.set()
    }

    override func mouseUp(with event: NSEvent) {
        guard dragStart != nil else { return }
        mouseDragged(with: event)
        dragStart = nil
        NSCursor.openHand.set()
        onEnd?()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemBlue.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1),
                     xRadius: 6, yRadius: 6).fill()

        // Four-way arrow, drawn directly so it does not require new UI strings.
        let x = bounds.midX, y = bounds.midY
        let path = NSBezierPath()
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.move(to: NSPoint(x: x - 8, y: y))
        path.line(to: NSPoint(x: x + 8, y: y))
        path.move(to: NSPoint(x: x, y: y - 8))
        path.line(to: NSPoint(x: x, y: y + 8))

        path.move(to: NSPoint(x: x - 4, y: y - 3))
        path.line(to: NSPoint(x: x - 8, y: y))
        path.line(to: NSPoint(x: x - 4, y: y + 3))
        path.move(to: NSPoint(x: x + 4, y: y - 3))
        path.line(to: NSPoint(x: x + 8, y: y))
        path.line(to: NSPoint(x: x + 4, y: y + 3))
        path.move(to: NSPoint(x: x - 3, y: y + 4))
        path.line(to: NSPoint(x: x, y: y + 8))
        path.line(to: NSPoint(x: x + 3, y: y + 4))
        path.move(to: NSPoint(x: x - 3, y: y - 4))
        path.line(to: NSPoint(x: x, y: y - 8))
        path.line(to: NSPoint(x: x + 3, y: y - 4))
        NSColor.white.setStroke()
        path.stroke()
    }
}
