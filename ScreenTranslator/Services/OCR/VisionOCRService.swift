import AppKit
import Vision

nonisolated enum OCRFailure: LocalizedError {
    case displayUnavailable
    var errorDescription: String? { "Captured display is no longer available." }
}

nonisolated struct VisionOCRService: OCRService, Sendable {
    @MainActor func recognize(_ frame: CapturedFrame) async throws -> [RecognizedText] {
        let displayID = frame.displayID
        guard let screen = frame.captureRect ?? ScreenGeometry.screenFrame(for: displayID) else {
            throw OCRFailure.displayUnavailable
        }
        return try await recognize(frame, screenFrame: screen)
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
                                  bounds: ScreenGeometry.screenBounds(observation.boundingBox, in: screenFrame),
                                  confidence: candidate.confidence)
        }
    }
}
