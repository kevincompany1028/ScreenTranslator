import Foundation
import Combine

/// Model selection is independent of the capture session and its persisted settings.
/// Only verified models in the current catalog can be selected.
@MainActor
final class ModelSelectionStore: ModelSelecting {
    private let catalog: any ModelCatalogService
    private let preferences: any ModelSelectionPreferences
    private let onSelectionChanged: (TranslationModel?) -> Void
    private let states = CurrentValueSubject<ModelSelectionState, Never>(ModelSelectionState())

    var state: ModelSelectionState { states.value }
    var statePublisher: AnyPublisher<ModelSelectionState, Never> {
        states.removeDuplicates().eraseToAnyPublisher()
    }

    init(catalog: any ModelCatalogService, preferences: any ModelSelectionPreferences,
         onSelectionChanged: @escaping (TranslationModel?) -> Void) {
        self.catalog = catalog
        self.preferences = preferences
        self.onSelectionChanged = onSelectionChanged
    }

    func refresh() async {
        guard state.phase != .loading else { return }
        var loading = state
        loading.phase = .loading
        states.send(loading)

        do {
            let result = try await catalog.listModels()
            try Task.checkCancellation()
            let rememberedName = preferences.loadModelName()
            let selected: TranslationModel?
            if let rememberedName {
                // Never silently replace a removed or temporarily unverified model.
                selected = result.models.first { $0.name == rememberedName }
            } else {
                // Preserve the original default when installed. If there is a single
                // verified candidate, use it; otherwise let the user choose.
                selected = result.models.first { $0.name == "gemma4:latest" }
                    ?? (result.models.count == 1 ? result.models.first : nil)
            }
            publish(ModelSelectionState(phase: .ready, models: result.models,
                                        selectedModel: selected, unverifiedCount: result.unverifiedCount),
                    reapplySelection: true)
        } catch {
            // Fail closed; an active screen capture can keep running, but the
            // translation provider is suspended until a successful refresh.
            publish(ModelSelectionState(phase: .failed))
        }
    }

    func selectModel(named name: String) {
        guard state.phase == .ready, let selected = state.models.first(where: { $0.name == name }) else { return }
        var next = state
        next.selectedModel = selected
        publish(next)
    }

    func validateSelection() throws {
        switch state.phase {
        case .notLoaded, .loading: throw ModelSelectionError.loading
        case .failed: throw ModelSelectionError.unavailable
        case .ready:
            guard !state.models.isEmpty else { throw ModelSelectionError.noCompatibleModels }
            guard state.selectedModel != nil else { throw ModelSelectionError.selectionRequired }
        }
    }

    private func publish(_ next: ModelSelectionState, reapplySelection: Bool = false) {
        let previous = state.selectedModel
        if let selected = next.selectedModel { preferences.saveModelName(selected.name) }
        // Apply the provider before publishing a ready selection to UI observers.
        // Explicit refresh also retries the selected model on a static screen,
        // including a transient failure that would otherwise remain cached as failed.
        if previous != next.selectedModel || (reapplySelection && next.selectedModel != nil) {
            onSelectionChanged(next.selectedModel)
        }
        states.send(next)
    }
}
