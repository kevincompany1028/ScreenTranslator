import AppKit

@MainActor final class OCRDebugImageView: NSImageView {
    private var screenFrame = CGRect.zero
    private var regions: [RecognizedText] = []

    func display(_ snapshot: OCRPreviewSnapshot?) {
        guard let snapshot else {
            image = nil
            screenFrame = .zero
            regions = []
            needsDisplay = true
            return
        }
        let frame = snapshot.frame
        screenFrame = snapshot.screenFrame
        regions = snapshot.regions
        image = NSImage(cgImage: frame.image, size: NSSize(width: CGFloat(frame.image.width), height: CGFloat(frame.image.height)))
        needsDisplay = true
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
