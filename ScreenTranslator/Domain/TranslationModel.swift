import Foundation
import Combine

/// A locally installed, text-generating model discovered through a catalog.
nonisolated struct TranslationModel: Equatable, Hashable, Sendable {
    let name: String
    let digest: String
    let sizeBytes: Int64
    let parameterSize: String?
    let quantizationLevel: String?
    let supportsThinking: Bool

    /// A changed tag digest must not reuse an earlier model's translation cache.
    var cacheIdentity: String { "\(name):\(digest)" }
}

nonisolated struct ModelCatalogResult: Equatable, Sendable {
    let models: [TranslationModel]
    let unverifiedCount: Int
}

@MainActor
protocol ModelCatalogService {
    func listModels() async throws -> ModelCatalogResult
}

@MainActor
protocol ModelSelectionPreferences {
    func loadModelName() -> String?
    func saveModelName(_ name: String)
}

nonisolated enum ModelCatalogPhase: Equatable, Sendable {
    case notLoaded, loading, ready, failed
}

nonisolated struct ModelSelectionState: Equatable, Sendable {
    var phase: ModelCatalogPhase = .notLoaded
    var models: [TranslationModel] = []
    var selectedModel: TranslationModel?
    var unverifiedCount = 0
}

/// Reports actual inference progress, not just the selection of a model.
nonisolated enum ModelTranslationActivity: Equatable, Sendable {
    case idle, waitingForText, translating, ready, failed
}

@MainActor
protocol ModelSelecting: AnyObject {
    var state: ModelSelectionState { get }
    var statePublisher: AnyPublisher<ModelSelectionState, Never> { get }
    func refresh() async
    func selectModel(named name: String)
}

nonisolated enum ModelSelectionError: LocalizedError {
    case loading, unavailable, noCompatibleModels, selectionRequired

    var errorDescription: String? {
        switch self {
        case .loading:
            return String(localized: "Loading local models…")
        case .unavailable:
            return String(localized: "Unable to load local models. Check that Ollama is running and refresh the model list.")
        case .noCompatibleModels:
            return String(localized: "No compatible local models found. Install a text-generation model in Ollama and refresh the model list.")
        case .selectionRequired:
            return String(localized: "Choose a translation model from the menu before starting.")
        }
    }
}
