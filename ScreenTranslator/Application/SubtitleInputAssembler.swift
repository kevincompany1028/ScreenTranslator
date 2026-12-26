import Foundation
import CoreGraphics

/// Converts the selected subtitle region into a single translation input.
/// Every distinct subtitle gets a new identity, so the existing coordinator
/// cannot render a result belonging to an earlier subtitle.
@MainActor
final class SubtitleInputAssembler {
    private var previous: RecognizedText?

    func reset() {
        previous = nil
    }

    func assemble(_ items: [RecognizedText]) -> [RecognizedText] {
        let nonempty = items.filter {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !nonempty.isEmpty else {
            reset()
            return []
        }

        // AppKit uses a bottom-left origin. Read higher rows before lower rows.
        // Group boxes with substantially overlapping vertical spans, then sort
        // each group left to right. Multi-line OCR blocks are kept intact.
        let sorted = nonempty.sorted {
            if $0.bounds.midY != $1.bounds.midY {
                return $0.bounds.midY > $1.bounds.midY
            }
            return $0.bounds.minX < $1.bounds.minX
        }

        var rows: [[RecognizedText]] = []
        for item in sorted {
            if let last = rows.indices.last,
               let anchor = rows[last].first,
               isSameRow(anchor.bounds, item.bounds) {
                rows[last].append(item)
            } else {
                rows.append([item])
            }
        }

        let ordered = rows.flatMap { row in
            row.sorted { $0.bounds.minX < $1.bounds.minX }
        }

        // Ignore OCR whitespace changes and line wrapping when deciding identity.
        let text = ordered
            .map(\.text)
            .joined(separator: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")

        guard !text.isEmpty, let first = ordered.first else {
            reset()
            return []
        }

        let union = ordered.dropFirst().reduce(first.bounds) {
            $0.union($1.bounds)
        }
        let confidence = ordered.map(\.confidence).min() ?? 0
        let id = previous?.text == text ? (previous?.id ?? UUID()) : UUID()

        let combined = RecognizedText(
            id: id,
            text: text,
            bounds: union,
            confidence: confidence,
            translation: nil,
            sourceLineCount: max(rows.count, ordered.map(\.sourceLineCount).max() ?? 1)
        )
        previous = combined
        return [combined]
    }

    private func isSameRow(_ a: CGRect, _ b: CGRect) -> Bool {
        let height = min(a.height, b.height)
        guard height > 0 else { return false }
        let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return overlap >= height * 0.5
    }
}
