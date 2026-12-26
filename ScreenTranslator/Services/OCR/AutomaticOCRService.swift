import Foundation

@MainActor
struct AutomaticOCRService: OCRService {
    private let implementation: any OCRService

    init() {
        if #available(macOS 26.0, *) {
            implementation = DocumentOCRService()
        } else {
            implementation = VisionOCRService()
        }
    }

    func recognize(_ frame: CapturedFrame) async throws -> [RecognizedText] {
        try await implementation.recognize(frame)
    }
}
