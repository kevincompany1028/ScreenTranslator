import AppKit

@MainActor final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
nonisolated struct CheckboxDwell {
    private var target: UUID?
    private var since: TimeInterval = 0
    private var fired = false

    mutating func reset() { target = nil; fired = false }

    mutating func update(target id: UUID, now: TimeInterval) -> UUID? {
        if target != id { target = id; since = now; fired = false; return nil }
        guard !fired, now - since >= 1 else { return nil }
        fired = true
        return id
    }
}

@MainActor  class OverlayCanvas: NSView {
    var items: [RecognizedText] = []
    var screenFrame: CGRect = .zero
    private var hiddenIDs = Set<UUID>()
    private var checkboxes: [(id: UUID, rect: NSRect)] = []
    private var checkboxDwell = CheckboxDwell()
    private var moveHandles: [(id: UUID, rect: NSRect)] = []
    private var moveOffsets: [UUID: NSPoint] = [:]
    private var hoverMoveID: UUID?
    private var hoverMoveSince: TimeInterval = 0
    private var activeMoveID: UUID?
    private var lockedMoveID: UUID?
    private var moveLastPoint = NSPoint.zero
    private var moveStillSince: TimeInterval = 0
    private var mouseTimer: Timer?
    func startMonitoring() { guard mouseTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.pollPointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        mouseTimer = timer
    }
    func stopMonitoring() { mouseTimer?.invalidate(); mouseTimer = nil; checkboxDwell.reset() }
    private func pollPointer() {
        guard window?.isVisible == true else { checkboxDwell.reset(); hoverMoveID = nil; activeMoveID = nil; lockedMoveID = nil; return }
        let mouse = NSEvent.mouseLocation
        let point = NSPoint(x: mouse.x - screenFrame.minX, y: mouse.y - screenFrame.minY)
        let now = ProcessInfo.processInfo.systemUptime
        if let id = activeMoveID {
            checkboxDwell.reset()
            guard let item = items.first(where: { $0.id == id }), let layout = overlayLayout(item) else {
                activeMoveID = nil
                needsDisplay = true
                return
            }
            let dx = point.x - moveLastPoint.x
            let dy = point.y - moveLastPoint.y
            if hypot(dx, dy) >= 0.5 {
                let offset = moveOffsets[id] ?? .zero
                let appliedX = max(54 - layout.rect.minX, min(dx, bounds.width - layout.rect.maxX))
                let appliedY = max(-layout.rect.minY, min(dy, bounds.height - layout.rect.maxY))
                moveOffsets[id] = NSPoint(x: offset.x + appliedX, y: offset.y + appliedY)
                moveLastPoint = point
                moveStillSince = now
                needsDisplay = true
            } else if now - moveStillSince >= 1 {
                activeMoveID = nil
                lockedMoveID = id
                needsDisplay = true
            }
            return
        }
        if let id = lockedMoveID {
            checkboxDwell.reset()
            if let handle = moveHandles.first(where: { $0.id == id }), handle.rect.contains(point) { return }
            lockedMoveID = nil
        }
        if let target = checkboxes.first(where: { $0.rect.contains(point) }) {
            hoverMoveID = nil
            if let id = checkboxDwell.update(target: target.id, now: now) {
                if hiddenIDs.contains(id) { hiddenIDs.remove(id) } else { hiddenIDs.insert(id) }
                print("TOGGLE_DEBUG", id, hiddenIDs.contains(id))
                needsDisplay = true
            }
            return
        }
        checkboxDwell.reset()
        if let handle = moveHandles.first(where: { $0.rect.contains(point) }) {
            if hoverMoveID != handle.id {
                hoverMoveID = handle.id
                hoverMoveSince = now
            } else if now - hoverMoveSince >= 1 {
                activeMoveID = handle.id
                hoverMoveID = nil
                moveLastPoint = point
                moveStillSince = now
                needsDisplay = true
            }
            return
        }
        hoverMoveID = nil

    }

    
    private func overlayLayout(
        _ item: RecognizedText
    ) -> (
        rect: NSRect,
        box: NSRect,
        fontSize: CGFloat,
        multiline: Bool
    )? {
        guard let translation = item.translation else {
            return nil
        }

        let label = translation as NSString

        let size = NSSize(
            width: max(
                1,
                min(bounds.width - 60, item.bounds.width) - 6
            ),
            height: max(
                1,
                min(bounds.height, item.bounds.height) - 4
            )
        )

        // Calculate the appropriate font size.
        var low: CGFloat = 0.1
        var high: CGFloat = 72

        for _ in 0..<14 {
            let mid = (low + high) / 2

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: mid)
            ]

            let measured = label.boundingRect(
                with: NSSize(
                    width: size.width,
                    height: .greatestFiniteMagnitude
                ),
                options: [
                    .usesLineFragmentOrigin,
                    .usesFontLeading
                ],
                attributes: attrs
            )

            if measured.width <= size.width &&
                measured.height <= size.height {
                low = mid
            } else {
                high = mid
            }
        }

        let fontSize = low

        let multiline =
            translation.contains("\n") ||
            label.size(withAttributes: [
                .font: NSFont.systemFont(ofSize: fontSize)
            ]).width > size.width

        // Align the translation box with the OCR box's top-left corner.
        let width = size.width + 6
        let height = size.height + 4

        let x = item.bounds.minX - screenFrame.minX
        let y = item.bounds.maxY - screenFrame.minY - height

        // Preserve manual repositioning.
        let offset = moveOffsets[item.id] ?? .zero

        let rect = NSRect(
            x: x + offset.x,
            y: y + offset.y,
            width: width,
            height: height
        )

        // Checkbox position.
        let box = NSRect(
            x: max(0, rect.minX - 32),
            y: max(0, min(bounds.height - 28, rect.maxY - 28)),
            width: 28,
            height: 28
        )

        return (rect, box, fontSize, multiline)
    }


    
    private func moveHandleRect(_ box: NSRect, in rect: NSRect) -> NSRect {
        let size: CGFloat = 28
        let x = box.minX - size - 4
        let y = box.midY - size / 2
        return NSRect(x: max(0, min(x, bounds.width - size)), y: max(0, min(y, bounds.height - size)), width: size, height: size)
    }
    func updateItems(_ newItems: [RecognizedText]) {
        let oldItems = items
        // Keep the display anchor stable while a source line grows in place.
        let newItems = newItems.map { item -> RecognizedText in
            guard let old = oldItems.first(where: { $0.id == item.id }), !old.text.isEmpty, item.text.hasPrefix(old.text), item.sourceLineCount == old.sourceLineCount, abs(item.bounds.minX - old.bounds.minX) <= 2, abs(item.bounds.minY - old.bounds.minY) <= 2, abs(item.bounds.height - old.bounds.height) <= 2 else { return item }
            return RecognizedText(id: item.id, text: item.text, bounds: NSRect(x: old.bounds.minX, y: old.bounds.minY, width: item.bounds.width, height: item.bounds.height), confidence: item.confidence, translation: item.translation, sourceLineCount: item.sourceLineCount)
        }
        
        for id in hiddenIDs where !newItems.contains(where: { $0.id == id && $0.translation != nil }) { print("HIDDEN_MISSING_DEBUG", id, newItems.first(where: { $0.id == id }) != nil) }
        items = newItems
        let oldIDs = oldItems.map(\.id), newIDs = newItems.map(\.id)
        if oldIDs.filter({ newIDs.contains($0) }) != newIDs.filter({ oldIDs.contains($0) }) { needsDisplay = true; return }
        for id in Set(oldIDs).union(newIDs) {
            let old = oldItems.first { $0.id == id }
            let new = newItems.first { $0.id == id }
            let a = old.flatMap { overlayLayout($0) }
            let b = new.flatMap { overlayLayout($0) }
            if let old, let new, let a, let b {
                if old.translation == new.translation && a.rect == b.rect && a.box == b.box && a.fontSize == b.fontSize { continue }
                if let before = old.translation, let after = new.translation, !before.isEmpty, after != before, after.hasPrefix(before), after.unicodeScalars.allSatisfy({ (0x20...0x7e).contains($0.value) || (0x3000...0x9fff).contains($0.value) || (0xff00...0xffef).contains($0.value) }), !a.multiline, !b.multiline, a.fontSize == b.fontSize, a.rect.minX == b.rect.minX, a.rect.minY == b.rect.minY, a.rect.height == b.rect.height, a.box == b.box, b.rect.maxX >= a.rect.maxX, !hiddenIDs.contains(id) {
                    let left = max(a.rect.minX, a.rect.maxX - max(a.fontSize * 2, 12))
                    setNeedsDisplay(NSRect(x: left, y: a.rect.minY, width: b.rect.maxX - left, height: a.rect.height).insetBy(dx: -2, dy: -2))
                    continue
                }
            }
            if let a { setNeedsDisplay(a.rect.union(a.box).union(moveHandleRect(a.box, in: a.rect)).insetBy(dx: -2, dy: -2)) }
            if let b { setNeedsDisplay(b.rect.union(b.box).union(moveHandleRect(b.box, in: b.rect)).insetBy(dx: -2, dy: -2)) }
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        // Clear only the damaged area; unchanged backing pixels stay visible.
        NSColor.clear.setFill()
        NSGraphicsContext.current?.cgContext.clear(dirtyRect)
        var attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.white]
        checkboxes.removeAll()
        moveHandles.removeAll()
        for item in items {
            guard let translation = item.translation else { continue }
            guard let layout = overlayLayout(item) else { continue }
            attrs[.font] = NSFont.systemFont(ofSize: layout.fontSize)
            let label = translation as NSString
            let rect = layout.rect
            let box = layout.box
            checkboxes.append((item.id, box))
            NSColor.black.withAlphaComponent(0.85).setFill()
            NSBezierPath(roundedRect: box, xRadius: 2, yRadius: 2).fill()
            NSColor.white.setStroke()
            let border = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
            border.lineWidth = 1
            border.stroke()
            if !hiddenIDs.contains(item.id) {
                NSColor.systemYellow.setStroke()
            let check = NSBezierPath()
                check.move(to: NSPoint(x: box.minX + 5, y: box.midY))
                check.line(to: NSPoint(x: box.minX + 11, y: box.minY + 6))
                check.line(to: NSPoint(x: box.maxX - 5, y: box.maxY - 6))
                check.lineWidth = 3
                check.stroke()
            }
            let handle = moveHandleRect(box, in: rect)
            moveHandles.append((item.id, handle))
            NSColor.black.withAlphaComponent(0.85).setFill()
            NSBezierPath(roundedRect: handle, xRadius: 2, yRadius: 2).fill()
            (activeMoveID == item.id ? NSColor.systemYellow : NSColor.lightGray).setStroke()
            let arrow = NSBezierPath()
            let cx = handle.midX, cy = handle.midY
            arrow.move(to: NSPoint(x: cx, y: handle.minY + 4))
            arrow.line(to: NSPoint(x: cx, y: handle.maxY - 4))
            arrow.move(to: NSPoint(x: handle.minX + 4, y: cy))
            arrow.line(to: NSPoint(x: handle.maxX - 4, y: cy))
            arrow.move(to: NSPoint(x: cx - 4, y: handle.minY + 8))
            arrow.line(to: NSPoint(x: cx, y: handle.minY + 4))
            arrow.line(to: NSPoint(x: cx + 4, y: handle.minY + 8))
            arrow.move(to: NSPoint(x: cx - 4, y: handle.maxY - 8))
            arrow.line(to: NSPoint(x: cx, y: handle.maxY - 4))
            arrow.line(to: NSPoint(x: cx + 4, y: handle.maxY - 8))
            arrow.move(to: NSPoint(x: handle.minX + 8, y: cy - 4))
            arrow.line(to: NSPoint(x: handle.minX + 4, y: cy))
            arrow.line(to: NSPoint(x: handle.minX + 8, y: cy + 4))
            arrow.move(to: NSPoint(x: handle.maxX - 8, y: cy - 4))
            arrow.line(to: NSPoint(x: handle.maxX - 4, y: cy))
            arrow.line(to: NSPoint(x: handle.maxX - 8, y: cy + 4))
            arrow.lineWidth = 2
            arrow.stroke()
            guard !hiddenIDs.contains(item.id) else { continue }
            NSColor.black.withAlphaComponent(0.8).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
            label.draw(with: rect.insetBy(dx: 3, dy: 2), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
        }
    }
}
