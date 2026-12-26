import Foundation

@MainActor
protocol TranslationInputPreparing: AnyObject {
    func prepare(_ items: [RecognizedText]) -> [RecognizedText]
    func reset()
}

@MainActor
final class GeneralInputPreparer: TranslationInputPreparing {
    func prepare(_ items: [RecognizedText]) -> [RecognizedText] { items }
    func reset() {}
}

extension SubtitleInputAssembler: TranslationInputPreparing {
    func prepare(_ items: [RecognizedText]) -> [RecognizedText] { assemble(items) }
}

/// A mode is the combination of an input strategy and an output renderer.
@MainActor
struct TranslationModeHandler {
    let input: any TranslationInputPreparing
    let renderer: any OverlayRenderer
}

@MainActor
protocol TranslationOutputProcessing: AnyObject {
    func start(mode: TranslationMode, target: TranslationTarget)
    func switchMode(_ mode: TranslationMode)
    func submit(_ items: [RecognizedText])
    func setTargetLanguage(_ language: TranslationTarget)
    func toggle()
    func stop()
}

/// No knowledge of which window/menu/hotkey started a session.
@MainActor
final class TranslationOutputPipeline: TranslationOutputProcessing {
    private let handlers: [TranslationMode: TranslationModeHandler]
    private let cache: TranslationCache
    private let cacheVersion: String
    private let metrics: LatencyMetrics
    private var currentHandler: TranslationModeHandler?
    private var latestRawItems: [RecognizedText] = []
    private var target: TranslationTarget = .traditionalChinese

    private lazy var coordinator = TranslationCoordinator(
        cache: cache,
        version: cacheVersion,
        metrics: metrics,
        targetLanguage: { [weak self] in self?.target ?? .traditionalChinese }
    ) { [weak self] items in
        self?.currentHandler?.renderer.render(items)
    }

    init(handlers: [TranslationMode: TranslationModeHandler], provider: any TranslationProvider,
         cacheVersion: String, metrics: LatencyMetrics) {
        precondition(TranslationMode.allCases.allSatisfy { handlers[$0] != nil }, "Register a handler for every translation mode")
        self.handlers = handlers
        self.cache = TranslationCache(provider: provider)
        self.cacheVersion = cacheVersion
        self.metrics = metrics
    }

    func start(mode: TranslationMode, target: TranslationTarget) {
        stop()
        self.target = target
        currentHandler = handlers[mode]
        currentHandler?.input.reset()
        currentHandler?.renderer.start()
    }

    /// Replace only the mode strategy and renderer. Preserve the latest raw OCR
    /// input because identical captured frames may never trigger another OCR pass.
    func switchMode(_ mode: TranslationMode) {
        guard currentHandler != nil else { return }
        let items = latestRawItems
        start(mode: mode, target: target)
        submit(items)
    }

    func submit(_ items: [RecognizedText]) {
        guard let handler = currentHandler else { return }
        latestRawItems = items
        coordinator.update(handler.input.prepare(items))
    }

    func setTargetLanguage(_ language: TranslationTarget) {
        guard target != language else { return }
        target = language
        if currentHandler != nil { coordinator.targetLanguageDidChange() }
    }

    func toggle() { currentHandler?.renderer.toggle() }

    func stop() {
        latestRawItems.removeAll()
        guard let oldHandler = currentHandler else { return }
        // Invalidate rendering before clearing the coordinator.
        currentHandler = nil
        coordinator.update([])
        oldHandler.input.reset()
        oldHandler.renderer.reset()
    }
}
