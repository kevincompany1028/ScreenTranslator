import AppKit
import Combine

/// Composition root: choose concrete implementations here, not in UI or application logic.
@MainActor
final class AppComposition {
    let session: any TranslationSessionControlling
    private let menu: MenuBarController
    private let toolbar: TranslationToolbarController
    private let shortcut: GlobalShortcutManager
    private let models: ModelSelectionStore
    private let modelMenu: ModelMenuController
    private var errorObservation: AnyCancellable?

    init() {
        let metrics = LatencyMetrics()
        let permission = ScreenRecordingPermissionController()
        let frames = OCRFrameProcessor(
            ocr: AutomaticOCRService(),
            tracker: NearestTextTracker(),
            metrics: metrics,
            displayFrame: { ScreenGeometry.screenFrame(for: $0) }
        )
        // A verified model is injected when catalog discovery or selection completes.
        let output = TranslationOutputPipeline(
            handlers: [
                .general: TranslationModeHandler(input: GeneralInputPreparer(), renderer: TransparentOverlayRenderer()),
                .subtitle: TranslationModeHandler(input: SubtitleInputAssembler(), renderer: SubtitleWindowRenderer())
            ],
            metrics: metrics
        )
        let models = ModelSelectionStore(
            catalog: OllamaModelCatalogService(),
            preferences: UserDefaultsModelSelectionPreferences()
        ) { [weak output] model in
            guard let output else { return }
            if let model {
                // An immutable provider captures the selected model for every request.
                // Only send think=false to models advertising thinking support.
                let provider = OllamaTranslationProvider(
                    model: model.name,
                    think: model.supportsThinking ? false : nil
                )
                output.replaceProvider(provider, cacheVersion: "ollama-translation-v2:\(model.cacheIdentity)")
            } else {
                output.replaceProvider(nil, cacheVersion: "unselected")
            }
        }
        let modelMenu = ModelMenuController(store: models, activityPublisher: output.modelActivityPublisher)
        let session = TranslationSessionController(
            capture: ScreenCaptureService(),
            frames: frames,
            output: output,
            regionSelector: RegionSelectionController(),
            border: RegionBorderController(),
            permission: permission,
            preferences: UserDefaultsSessionPreferences(),
            validateStart: { try models.validateSelection() }
        )
        let toolbar = TranslationToolbarController(session: session)
        let preview = CapturePreviewController(session: session, stream: frames)
        let shortcut = GlobalShortcutManager()
        self.session = session
        self.toolbar = toolbar
        self.shortcut = shortcut
        self.models = models
        self.modelMenu = modelMenu
        menu = MenuBarController(session: session, metrics: metrics, permission: permission,
                                 preview: preview, shortcutLabel: GlobalShortcutManager.displayShortcut,
                                 openToolbar: { [weak toolbar] in toolbar?.show() })
        errorObservation = session.errorPublisher.sink { error in
            // Present after the current state transition / UI action has returned.
            Task { @MainActor in
                let alert = NSAlert(error: error)
                NSApp.activate()
                alert.runModal()
            }
        }
    }

    func install() {
        menu.install(additionalMenuItems: [modelMenu.menuItem])
        Task { @MainActor [models] in await models.refresh() }
        shortcut.register { [weak toolbar] in toolbar?.show() }
    }

    func unregisterShortcut() { shortcut.unregister() }

    func shutdown() async {
        unregisterShortcut()
        toolbar.hide()
        await session.stop()
    }
}
