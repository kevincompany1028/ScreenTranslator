import AppKit
import Combine

/// Independent menu feature; depends on the model-selection interface rather
/// than the Ollama adapter or the screen capture session.
@MainActor
final class ModelMenuController: NSObject {
    let menuItem: NSMenuItem
    private let submenu: NSMenu
    private let store: any ModelSelecting
    private var subscriptions = Set<AnyCancellable>()
    private var activity: ModelTranslationActivity = .idle
    private var activityItem: NSMenuItem?

    init(store: any ModelSelecting, activityPublisher: AnyPublisher<ModelTranslationActivity, Never>) {
        let title = String(localized: "Translation Model")
        self.menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        self.submenu = NSMenu(title: title)
        self.store = store
        super.init()
        submenu.autoenablesItems = false
        menuItem.submenu = submenu
        store.statePublisher.sink { [weak self] state in
            self?.rebuild(state)
        }.store(in: &subscriptions)
        activityPublisher.sink { [weak self] activity in
            self?.activity = activity
            self?.updateActivity()
        }.store(in: &subscriptions)
    }

    private func rebuild(_ state: ModelSelectionState) {
        submenu.removeAllItems()
        activityItem = nil

        switch state.phase {
        case .notLoaded, .loading:
            addStatus(String(localized: "Loading local models…"))
        case .failed:
            addStatus(String(localized: "Ollama unavailable"),
                      detail: ModelSelectionError.unavailable.errorDescription)
        case .ready:
            if state.models.isEmpty {
                addStatus(String(localized: "No compatible local models"),
                          detail: ModelSelectionError.noCompatibleModels.errorDescription)
            } else if state.selectedModel == nil {
                addStatus(String(localized: "No model selected"),
                          detail: ModelSelectionError.selectionRequired.errorDescription)
            }
            if state.unverifiedCount > 0 {
                addStatus(String(localized: "Some models could not be inspected."))
            }
        }

        for model in state.models {
            let item = NSMenuItem(title: model.name, action: #selector(selectModel(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = model.name
            item.state = state.selectedModel?.name == model.name ? .on : .off
            item.isEnabled = state.phase == .ready
            var details: [String] = []
            if let size = model.parameterSize, !size.isEmpty { details.append(size) }
            if let quantization = model.quantizationLevel, !quantization.isEmpty { details.append(quantization) }
            if model.sizeBytes > 0 {
                details.append(ByteCountFormatter.string(fromByteCount: model.sizeBytes, countStyle: .file))
            }
            if !details.isEmpty { item.toolTip = details.joined(separator: " • ") }
            submenu.addItem(item)
        }

        if state.selectedModel != nil {
            let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            item.isEnabled = false
            submenu.addItem(item)
            activityItem = item
            updateActivity()
        }

        submenu.addItem(.separator())
        let refresh = NSMenuItem(title: String(localized: "Refresh Models"), action: #selector(refreshModels), keyEquivalent: "")
        refresh.target = self
        refresh.isEnabled = state.phase != .loading
        submenu.addItem(refresh)
    }

    private func addStatus(_ title: String, detail: String? = nil) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.toolTip = detail
        item.isEnabled = false
        submenu.addItem(item)
    }

    private func updateActivity() {
        guard let item = activityItem else { return }
        item.isHidden = activity == .idle
        item.toolTip = nil
        switch activity {
        case .idle: item.title = ""
        case .waitingForText: item.title = String(localized: "Waiting for text…")
        case .translating: item.title = String(localized: "Loading or translating with the model…")
        case .ready: item.title = String(localized: "Model ready")
        case .failed:
            item.title = String(localized: "Translation failed")
            item.toolTip = String(localized: "Translation failed. Try another model or refresh the model list.")
        }
    }

    @objc private func selectModel(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        store.selectModel(named: name)
    }

    @objc private func refreshModels() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await store.refresh()
        }
    }
}
