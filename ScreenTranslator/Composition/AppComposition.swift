import AppKit
import Combine

/// Composition root: choose concrete implementations here, not in UI or application logic.
@MainActor
final class AppComposition {
    let session: any TranslationSessionControlling
    private let menu: MenuBarController
    private let toolbar: TranslationToolbarController
    private let shortcut: GlobalShortcutManager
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
        // Change the model/provider here; all presentation layers remain unchanged.
        let output = TranslationOutputPipeline(
            handlers: [
                .general: TranslationModeHandler(input: GeneralInputPreparer(), renderer: TransparentOverlayRenderer()),
                .subtitle: TranslationModeHandler(input: SubtitleInputAssembler(), renderer: SubtitleWindowRenderer())
            ],
            provider: OllamaTranslationProvider(model: "gemma4:latest"),
            cacheVersion: "ollama-gemma4-1",
            metrics: metrics
        )
        let session = TranslationSessionController(
            capture: ScreenCaptureService(),
            frames: frames,
            output: output,
            regionSelector: RegionSelectionController(),
            border: RegionBorderController(),
            permission: permission,
            preferences: UserDefaultsSessionPreferences()
        )
        let toolbar = TranslationToolbarController(session: session)
        let preview = CapturePreviewController(session: session, stream: frames)
        let shortcut = GlobalShortcutManager()
        self.session = session
        self.toolbar = toolbar
        self.shortcut = shortcut
        menu = MenuBarController(session: session, metrics: metrics, permission: permission,
                                 preview: preview, shortcutLabel: GlobalShortcutManager.displayShortcut,
                                 openToolbar: { [weak toolbar] in toolbar?.toggle() })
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
        menu.install()
        shortcut.register { [weak toolbar] in toolbar?.toggle() }
    }

    func unregisterShortcut() { shortcut.unregister() }

    func shutdown() async {
        unregisterShortcut()
        toolbar.hide()
        await session.stop()
    }
}
