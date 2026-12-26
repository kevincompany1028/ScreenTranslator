import Foundation
import CoreGraphics

nonisolated struct CapturedFrame: @unchecked Sendable {
    let image: CGImage
    let displayID: CGDirectDisplayID
    var captureRect: CGRect? = nil
}

nonisolated struct RecognizedText: Sendable {
    var id = UUID()
    let text: String
    let bounds: CGRect
    let confidence: Float
    var translation: String? = nil
    var sourceLineCount: Int = 1
}

nonisolated struct CaptureRegion: Equatable, Sendable {
    let displayID: CGDirectDisplayID
    let rect: CGRect
    let screenFrame: CGRect
    var sourceRect: CGRect {
        CGRect(x: rect.minX - screenFrame.minX, y: screenFrame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
}

nonisolated struct RegionResizeEdges: OptionSet, Sendable {
    let rawValue: Int
    static let left = Self(rawValue: 1 << 0)
    static let right = Self(rawValue: 1 << 1)
    static let bottom = Self(rawValue: 1 << 2)
    static let top = Self(rawValue: 1 << 3)
}
extension CaptureRegion {
    /// Default editable rectangle in the usable area of the main display.
    /// Geometry is expressed in AppKit screen points, not capture pixels.
    static func centered(displayID: CGDirectDisplayID,
                         screenFrame: CGRect, visibleFrame: CGRect) -> CaptureRegion? {
        guard screenFrame.width >= 4, screenFrame.height >= 4 else { return nil }
        let intersection = screenFrame.intersection(visibleFrame)
        let usable = intersection.isNull || intersection.width < 4 || intersection.height < 4
            ? screenFrame : intersection
        let width = min(usable.width, max(4, floor(usable.width * 0.6)))
        let height = min(usable.height, max(4, floor(usable.height * 0.4)))
        let rect = CGRect(x: usable.midX - width / 2, y: usable.midY - height / 2,
                          width: width, height: height)
        return CaptureRegion(displayID: displayID, rect: rect, screenFrame: screenFrame)
    }

    /// Move the rectangle without changing its size or display.
    func moved(by delta: CGPoint) -> CaptureRegion {
        let x = min(max(rect.minX + delta.x, screenFrame.minX), screenFrame.maxX - rect.width)
        let y = min(max(rect.minY + delta.y, screenFrame.minY), screenFrame.maxY - rect.height)
        return CaptureRegion(displayID: displayID,
                             rect: CGRect(origin: CGPoint(x: x, y: y), size: rect.size),
                             screenFrame: screenFrame)
    }

    func resized(edges: RegionResizeEdges, delta: CGPoint) -> CaptureRegion {
        var x1 = rect.minX, x2 = rect.maxX, y1 = rect.minY, y2 = rect.maxY
        if edges.contains(.left) { x1 = min(max(rect.minX + delta.x, screenFrame.minX), x2 - 4) }
        if edges.contains(.right) { x2 = max(min(rect.maxX + delta.x, screenFrame.maxX), x1 + 4) }
        if edges.contains(.bottom) { y1 = min(max(rect.minY + delta.y, screenFrame.minY), y2 - 4) }
        if edges.contains(.top) { y2 = max(min(rect.maxY + delta.y, screenFrame.maxY), y1 + 4) }
        return CaptureRegion(displayID: displayID, rect: CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1), screenFrame: screenFrame)
    }
}
