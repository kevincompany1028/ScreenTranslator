import Combine

nonisolated enum TranslationSessionError: Error {
    case busy
    case regionRequired
    case permissionDenied
}

@MainActor
protocol TranslationSessionControlling: AnyObject {
    var state: TranslationSessionState { get }
    var statePublisher: AnyPublisher<TranslationSessionState, Never> { get }
    /// Unexpected capture failures are reported once here; expected cancellation/denial is not.
    var errorPublisher: AnyPublisher<Error, Never> { get }

    func start() async throws
    func stop() async
    @discardableResult func selectRegion() async -> Bool
    func useFullScreen() async
    func setMode(_ mode: TranslationMode) async
    func setTargetLanguage(_ language: TranslationTarget)
    func toggleTranslationDisplay()
}
