import AppKit
import CryptoKit
import Vision

enum OCRFailure: LocalizedError {
    case displayUnavailable
    var errorDescription: String? { "Captured display is no longer available." }
}

struct VisionOCRService: OCRService {
    @MainActor static func screenFrame(for displayID: CGDirectDisplayID) -> CGRect? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }?.frame
    }

    nonisolated static func screenBounds(_ box: CGRect, in screen: CGRect) -> CGRect {
        CGRect(x: screen.minX + box.minX * screen.width,
               y: screen.minY + box.minY * screen.height,
               width: box.width * screen.width,
               height: box.height * screen.height)
    }

    func recognize(_ frame: CapturedFrame) async throws -> [RecognizedText] {
        let displayID = frame.displayID
        guard let screen = await MainActor.run(body: { Self.screenFrame(for: displayID) }) else {
            throw OCRFailure.displayUnavailable
        }
        return try await recognize(frame, screenFrame: frame.captureRect ?? screen)
    }

    @concurrent func recognize(_ frame: CapturedFrame, screenFrame: CGRect) async throws -> [RecognizedText] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = try request.supportedRecognitionLanguages()
        let languages = ["zh-Hant", "en-US", "zh-Hans"].filter { supported.contains($0) }
        if !languages.isEmpty { request.recognitionLanguages = languages }
        let handler = VNImageRequestHandler(cgImage: frame.image, options: [:])
        // TODO: Revisit the QoS priority inversion warning here and check whether changes are needed.
        request.minimumTextHeight = 0.015625
        try handler.perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.5 else { return nil }
            return RecognizedText(text: candidate.string,
                                  bounds: Self.screenBounds(observation.boundingBox, in: screenFrame),
                                  confidence: candidate.confidence)
        }
    }
}

struct TextMeasurementGate {
    private var signature: [String]?

    mutating func changed(_ texts: [String]) -> Bool {
        let next = texts.map { $0.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }.sorted()
        guard signature != next else { return false }
        signature = next
        return true
    }

    mutating func reset() { signature = nil }
}

@MainActor final class OCRDebugImageView: NSImageView {
    private var busy = false
    private var screenFrame = CGRect.zero
    private var regions: [RecognizedText] = []
    var onResults: (([RecognizedText]) -> Void)?
    private let tracker = NearestTextTracker()
    private var latest: (CapturedFrame, CGRect)?
    private var latestAt: TimeInterval = 0
    private var measurementGate = TextMeasurementGate()
    private var frameGate = ExactFrameGate()
    private var version = 0
    private var attemptedVersion = -1
    private var invalidation = 0

    func submit(_ frame: CapturedFrame) {
        guard let screen = VisionOCRService.screenFrame(for: frame.displayID) else {
            
            latest = nil; measurementGate.reset(); frameGate.reset()
            invalidation += 1; version += 1
            regions = []
            onResults?([])
            needsDisplay = true
            return
        }
        guard frameGate.changed(frame.image, displayID: frame.displayID) else { return }
        latest = (frame, frame.captureRect ?? screen)
        latestAt = ProcessInfo.processInfo.systemUptime
        screenFrame = frame.captureRect ?? screen
        image = NSImage(cgImage: frame.image, size: NSSize(width: CGFloat(frame.image.width), height: CGFloat(frame.image.height)))
        version += 1
        needsDisplay = true
        startIfStable()
    }

    private func startIfStable() {
        guard !busy, attemptedVersion != version, let (frame, screen) = latest else { return }
        let requestedVersion = version; let epoch = invalidation; let requestedAt = latestAt
        attemptedVersion = requestedVersion
        busy = true
        Task { [weak self] in
            do {
                let found = try await Task.detached { () async throws -> [RecognizedText] in
                    if #available(macOS 26.0, *) {
                        return try await DocumentOCRService().recognize(frame, screenFrame: screen)
                    } else {
                        return try await VisionOCRService().recognize(frame, screenFrame: screen)
                    }
                }.value
                guard let self else { return }
                if self.latest != nil && self.invalidation == epoch {
                    let tracked = self.tracker.update(found)
                    if self.measurementGate.changed(tracked.map { $0.text }) {
                        LatencyMetrics.shared.begin(at: requestedAt)
                        LatencyMetrics.shared.finishOCR()
                    }
                    self.regions = tracked
                    if self.regions.isEmpty { LatencyMetrics.shared.noTranslation() }
                    self.onResults?(self.regions)
                    self.needsDisplay = true
                    print("OCR regions: \(found.count)")
                } else {
                    print("Discarded obsolete OCR")
                }
            } catch {
                print("OCR error: \(error)")
                if let self, self.version == requestedVersion {
                self.frameGate.reset()
                LatencyMetrics.shared.noTranslation()
            }
            }
            guard let self else { return }
            self.busy = false
            self.startIfStable()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let image = image, image.size.width > 0, image.size.height > 0,
              screenFrame.width > 0, screenFrame.height > 0 else { return }
        let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let imageRect = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                               width: size.width, height: size.height)
        NSColor.systemGreen.setStroke()
        for region in regions {
            let b = region.bounds
            let rect = CGRect(x: imageRect.minX + (b.minX - screenFrame.minX) / screenFrame.width * imageRect.width,
                              y: imageRect.minY + (b.minY - screenFrame.minY) / screenFrame.height * imageRect.height,
                              width: b.width / screenFrame.width * imageRect.width,
                              height: b.height / screenFrame.height * imageRect.height)
            let path = NSBezierPath(rect: rect)
            path.lineWidth = 1
            path.stroke()
        }
    }
}
@MainActor final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
struct CheckboxDwell {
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

    /*
    private func overlayLayout(_ item: RecognizedText) -> (rect: NSRect, box: NSRect, fontSize: CGFloat, multiline: Bool)? {
        guard let translation = item.translation else { return nil }
        let label = translation as NSString
        let size = NSSize(width: max(1, min(bounds.width - 60, item.bounds.width) - 6), height: max(1, min(bounds.height, item.bounds.height) - 4))
        var low: CGFloat = 0.1
        var high: CGFloat = 72
        for _ in 0..<14 {
            let mid = (low + high) / 2
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: mid)]
            let measured = label.boundingRect(with: NSSize(width: size.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
            if measured.width <= size.width && measured.height <= size.height { low = mid } else { high = mid }
        }
        let fontSize = low
        let multiline = translation.contains("\n") || label.size(withAttributes: [.font: NSFont.systemFont(ofSize: fontSize)]).width > size.width
        let x = item.bounds.maxX - screenFrame.minX + 4
        let y = item.bounds.minY - screenFrame.minY
        let fitsRight = x + size.width + 6 <= bounds.width
        let px = !multiline && fitsRight ? x : max(0, item.bounds.minX - screenFrame.minX)
        let py = multiline ? item.bounds.maxY - screenFrame.minY - size.height - 4 : (fitsRight ? y : y - size.height - 4)
        let offset = moveOffsets[item.id] ?? .zero
        let rect = NSRect(x: max(64, min(px + offset.x, bounds.width - size.width - 6)), y: max(0, min(py + offset.y, bounds.height - size.height - 4)), width: size.width + 6, height: size.height + 4)
        let box = NSRect(x: max(0, rect.minX - 32), y: max(0, min(bounds.height - 28, rect.maxY - 28)), width: 28, height: 28)
        return (rect, box, fontSize, multiline)
    }
    */
    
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
@MainActor final class TransparentOverlayRenderer: OverlayRenderer {
    static let shared = TransparentOverlayRenderer()
    private var window: OverlayWindow?
    private var canvas: OverlayCanvas?
    private var enabled = true
    func render(_ items: [RecognizedText]) {
        guard let frame = VisionOCRService.screenFrame(for: CGMainDisplayID()) else { return }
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


@MainActor final class NearestTextTracker: TextTracker {
    private var previous: [RecognizedText] = []
    private func key(_ text: String) -> String {
        text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    private func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let dx = a.midX - b.midX, dy = a.midY - b.midY
        return dx * dx + dy * dy
    }
    func update(_ items: [RecognizedText]) -> [RecognizedText] {
        var remaining = previous
        var tracked: [RecognizedText] = []
        var matched = 0
        for item in items {
            var result = item
            var candidates = remaining.indices.filter { key(remaining[$0].text) == key(item.text) }
            if candidates.isEmpty { candidates = remaining.indices.filter { let old = key(remaining[$0].text); let new = key(item.text); return !items.contains(where: { key($0.text) == old }) && !old.isEmpty && new.count > old.count && new.hasPrefix(old) && distance(remaining[$0].bounds, item.bounds) <= 80 * 80 } }
            if let best = candidates.min(by: { distance(remaining[$0].bounds, item.bounds) < distance(remaining[$1].bounds, item.bounds) }), distance(remaining[best].bounds, item.bounds) <= 500 * 500 {
                result.id = remaining[best].id
                remaining.remove(at: best)
                matched += 1
            }
            tracked.append(result)
        }
        previous = tracked
        print("Tracked matches: \(matched)/\(items.count)")
        return tracked
    }
}

// Exact full-resolution pixels prevent a tiny local update from being dropped.
struct ExactFrameGate {
    private var previous: FrameFingerprint?
    mutating func changed(_ image: CGImage, displayID: CGDirectDisplayID) -> Bool {
        guard let next = FrameFingerprint(image: image, displayID: displayID) else {
            previous = nil
            return true
        }
        let changed = previous != next
        previous = next
        return changed
    }
    mutating func reset() { previous = nil }
}

private struct FrameFingerprint: Equatable {
    let displayID: CGDirectDisplayID
    let width: Int
    let height: Int
    let digest: SHA256.Digest
    let pixels: Data

    init?(image: CGImage, displayID: CGDirectDisplayID) {
        let width = image.width, height = image.height
        guard width > 0, height > 0, width <= Int.max / 4,
              height <= Int.max / (width * 4) else { return nil }
        var pixels = Data(count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress,
                  let context = CGContext(data: base, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            return true
        }
        guard drawn else { return nil }
        self.displayID = displayID
        self.width = width
        self.height = height
        self.digest = SHA256.hash(data: pixels)
        self.pixels = pixels
    }
}
