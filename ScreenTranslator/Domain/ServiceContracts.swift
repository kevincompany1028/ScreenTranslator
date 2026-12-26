import Foundation
import CoreGraphics
import Combine

@MainActor
protocol CaptureService: AnyObject {
    func start(
        region: CaptureRegion?,
        onFrame: @escaping @MainActor (CapturedFrame) -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) async throws
    func stop() async
}

@MainActor
protocol OCRService {
    func recognize(_ frame: CapturedFrame) async throws -> [RecognizedText]
}

@MainActor
protocol TextTracker: AnyObject {
    func update(_ items: [RecognizedText]) -> [RecognizedText]
    func reset()
}

@MainActor
protocol TranslationProvider {
    func translate(_ text: String, targetLanguage: String) async throws -> String
}

@MainActor
protocol OverlayRenderer: AnyObject {
    func start()
    func render(_ items: [RecognizedText])
    func hide()
    func toggle()
    func reset()
}

@MainActor
protocol RegionSelecting: AnyObject {
    func select() async -> CaptureRegion?
    func cancel()
}

@MainActor
protocol RegionBorderDisplaying: AnyObject {
    var isVisible: Bool { get }
    func show(_ region: CaptureRegion, onResize: @escaping (CaptureRegion) -> Void)
    func hide()
}

@MainActor
protocol ScreenCaptureAuthorizing {
    func authorizeCapture() -> Bool
}

@MainActor
protocol SessionPreferences {
    func load() -> TranslationConfiguration
    func save(_ configuration: TranslationConfiguration)
}
