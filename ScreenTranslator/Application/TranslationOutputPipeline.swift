import Foundation
import Combine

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
    private var cache: TranslationCache?
    private var cacheVersion: String
    private let metrics: LatencyMetrics
    private var currentHandler: TranslationModeHandler?
    private var latestRawItems: [RecognizedText] = []
    private var target: TranslationTarget = .traditionalChinese
    private var coordinator: TranslationCoordinator?
    private var outputGeneration = 0
    private let activities = CurrentValueSubject<ModelTranslationActivity, Never>(.idle)

    var modelActivityPublisher: AnyPublisher<ModelTranslationActivity, Never> {
        activities.removeDuplicates().eraseToAnyPublisher()
    }

    init(handlers: [TranslationMode: TranslationModeHandler], provider: (any TranslationProvider)? = nil,
         cacheVersion: String = "unselected", metrics: LatencyMetrics) {
        precondition(TranslationMode.allCases.allSatisfy { handlers[$0] != nil }, "Register a handler for every translation mode")
        self.handlers = handlers
        self.cache = provider.map { TranslationCache(provider: $0) }
        self.cacheVersion = cacheVersion
        self.metrics = metrics
    }

    /// Switch immutable providers without stopping capture or OCR. New caches are
    /// scoped to this model's identity; a retired model can never render again.
    func replaceProvider(_ provider: (any TranslationProvider)?, cacheVersion: String) {
        retireCoordinator()
        cache = provider.map { TranslationCache(provider: $0) }
        self.cacheVersion = cacheVersion

        if let handler = currentHandler {
            handler.renderer.render([])
            activities.send(cache == nil ? .idle : .waitingForText)
            if cache != nil { submit(latestRawItems) }
        } else {
            activities.send(.idle)
        }
    }

    func start(mode: TranslationMode, target: TranslationTarget) {
        stop()
        self.target = target
        currentHandler = handlers[mode]
        currentHandler?.input.reset()
        currentHandler?.renderer.start()
        activities.send(cache == nil ? .idle : .waitingForText)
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
        // Keep raw OCR results even if no provider is selected yet.
        latestRawItems = items
        guard let coordinator = ensureCoordinator() else { return }
        coordinator.update(handler.input.prepare(items))
    }

    func setTargetLanguage(_ language: TranslationTarget) {
        guard target != language else { return }
        target = language
        if currentHandler != nil { coordinator?.targetLanguageDidChange() }
    }

    func toggle() { currentHandler?.renderer.toggle() }

    func stop() {
        latestRawItems.removeAll()
        let oldHandler = currentHandler
        currentHandler = nil
        retireCoordinator()
        oldHandler?.input.reset()
        oldHandler?.renderer.reset()
        activities.send(.idle)
    }

    private func ensureCoordinator() -> TranslationCoordinator? {
        if let coordinator { return coordinator }
        guard let cache else { return nil }
        let generation = outputGeneration
        let next = TranslationCoordinator(
            cache: cache,
            version: cacheVersion,
            metrics: metrics,
            targetLanguage: { [weak self] in self?.target ?? .traditionalChinese },
            activity: { [weak self] activity in
                guard let self, self.outputGeneration == generation, self.currentHandler != nil else { return }
                self.activities.send(activity)
            }
        ) { [weak self] items in
            guard let self, self.outputGeneration == generation else { return }
            self.currentHandler?.renderer.render(items)
        }
        coordinator = next
        return next
    }

    private func retireCoordinator() {
        outputGeneration += 1
        coordinator?.invalidate()
        coordinator = nil
        cache?.cancelPending()
    }
}
