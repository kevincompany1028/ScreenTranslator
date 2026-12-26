import Foundation
import CoreGraphics

@MainActor final class NearestTextTracker: TextTracker {
    private var previous: [RecognizedText] = []
    func reset() { previous.removeAll() }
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
