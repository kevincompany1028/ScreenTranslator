import AppKit
import Vision

@available(macOS 26.0, *)
struct DocumentOCRService: OCRService {
    func recognize(_ frame: CapturedFrame) async throws -> [RecognizedText] {
        guard let screen = await MainActor.run(body: { VisionOCRService.screenFrame(for: frame.displayID) }) else {
            throw OCRFailure.displayUnavailable
        }
        return try await recognize(frame, screenFrame: frame.captureRect ?? screen)
    }

    @concurrent func recognize(_ frame: CapturedFrame, screenFrame: CGRect) async throws -> [RecognizedText] {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.minimumTextHeightFraction = 0.015625
        request.textRecognitionOptions.automaticallyDetectLanguage = true
        request.textRecognitionOptions.useLanguageCorrection = true
        request.barcodeDetectionOptions.enabled = false
        let documents = try await request.perform(on: frame.image)
        let parts: [(item: RecognizedText, lines: Int)] = documents.flatMap { observation in
            observation.document.paragraphs.compactMap { paragraph in
                let text = paragraph.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                let confidences = paragraph.lines.map(\.confidence)
                let confidence = confidences.isEmpty ? observation.confidence : confidences.reduce(0, +) / Float(confidences.count)
                let box = paragraph.boundingRegion.normalizedPath.boundingBoxOfPath
                let item = RecognizedText(text: text, bounds: VisionOCRService.screenBounds(box, in: screenFrame), confidence: confidence, sourceLineCount: paragraph.lines.count)
                return (item, max(1, paragraph.lines.count))
            }
        }
        let blocks = Self.joinContinuations(parts, screenWidth: screenFrame.width)
        print("Document OCR: \(parts.count) paragraphs, \(blocks.count) blocks")
        return blocks
    }

    // Join only wide, aligned multi-line fragments with an unfinished sentence.
    nonisolated static func joinContinuations(_ parts: [(item: RecognizedText, lines: Int)], screenWidth: CGFloat) -> [RecognizedText] {
        var used = Set<Int>()
        var result: [RecognizedText] = []
        for index in parts.indices where !used.contains(index) {
            var last = parts[index]
            var merged = last.item
            while last.lines >= 2,
                  let end = last.item.text.trimmingCharacters(in: .whitespacesAndNewlines).last,
                  !".?!:;。！？：；".contains(end),
                  last.item.bounds.width >= screenWidth * 0.12 {
                let candidates = parts.indices.filter { j in
                    guard j > index, !used.contains(j), parts[j].lines >= 2,
                          let first = parts[j].item.text.trimmingCharacters(in: .whitespacesAndNewlines).first,
                          first.isLowercase else { return false }
                    let a = last.item.bounds, b = parts[j].item.bounds
                    let width = min(a.width, b.width)
                    let gap = a.minY - b.maxY
                    let lineHeight = min(a.height / CGFloat(last.lines), b.height / CGFloat(parts[j].lines))
                    let overlap = max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
                    return width >= screenWidth * 0.12 && abs(a.minX - b.minX) <= max(6, width * 0.05)
                        && overlap >= width * 0.85 && gap >= -2 && gap <= max(3, lineHeight * 0.75)
                }
                guard let j = candidates.min(by: { last.item.bounds.minY - parts[$0].item.bounds.maxY < last.item.bounds.minY - parts[$1].item.bounds.maxY }) else { break }
                let next = parts[j]
                used.insert(j)
                merged = RecognizedText(text: merged.text + " " + next.item.text,
                                        bounds: merged.bounds.union(next.item.bounds),
                                        confidence: min(merged.confidence, next.item.confidence), sourceLineCount: merged.sourceLineCount + next.item.sourceLineCount)
                last = next
            }
            result.append(merged)
        }
        return result
    }
}
