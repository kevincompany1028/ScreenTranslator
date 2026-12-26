import Foundation
import CoreGraphics
import CryptoKit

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
