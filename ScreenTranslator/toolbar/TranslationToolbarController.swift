import AppKit
import CoreGraphics

@MainActor
private final class TranslationToolbarPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

/// Manages the visible toolbar and delegates capture startup to AppDelegate,
/// which is responsible for screen recording permission.
@MainActor
final class TranslationToolbarController {
    static let shared = TranslationToolbarController()

    typealias StartHandler = (
        TranslationToolbarConfiguration,
        @escaping (Bool) -> Void
    ) -> Void

    private var panel: TranslationToolbarPanel?
    private var toolbarView: TranslationToolbarView?
    private var startHandler: StartHandler?
    private var requestInProgress = false

    private init() {}

    func configure(startHandler: @escaping StartHandler) {
        self.startHandler = startHandler
    }

    func toggle() {
        if panel?.isVisible == true {
            hide()
        } else {
            show()
        }
    }

    func show() {
        let capture = CapturePreviewController.shared
        // Do not put the toolbar over an unfinished region selection.
        guard !requestInProgress, !capture.isSelectingRegion else { return }

        if panel == nil {
            createPanel()
        }

        guard let panel, let toolbarView else { return }
        toolbarView.reload(configuration: currentConfiguration(), isCapturing: capture.isCaptureActive)
        positionPanel(panel, view: toolbarView)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    /// Call after the existing capture controller starts or stops.
    func refreshIfVisible() {
        guard let panel, panel.isVisible, let toolbarView else { return }
        let capture = CapturePreviewController.shared
        let configuration: TranslationToolbarConfiguration
        if capture.isCaptureActive {
            configuration = currentConfiguration()
        } else {
            var draft = toolbarView.configuration
            draft.selectLanguage(TranslationTarget.selected)
            configuration = draft
        }
        toolbarView.reload(configuration: configuration, isCapturing: capture.isCaptureActive)
        positionPanel(panel, view: toolbarView)
    }

    private func currentConfiguration() -> TranslationToolbarConfiguration {
        let capture = CapturePreviewController.shared
        if capture.isCaptureActive {
            return TranslationToolbarConfiguration(
                scope: capture.usesSelectedRegion ? .selectedRegion : .fullScreen,
                mode: capture.currentCaptureMode,
                targetLanguage: TranslationTarget.selected
            )
        }
        return TranslationToolbarConfiguration.load()
    }

    private func createPanel() {
        let view = TranslationToolbarView(frame: .zero)
        let panel = TranslationToolbarPanel(
            contentRect: NSRect(origin: .zero, size: view.preferredSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = view
        panel.onEscape = { [weak self] in self?.hide() }

        view.onClose = { [weak self] in self?.hide() }
        view.onPrimaryAction = { [weak self] configuration in
            self?.performPrimaryAction(configuration)
        }
        view.onScopeChange = { [weak self] configuration in
            self?.applyCaptureOptions(
                configuration,
                reselectRegion: true
            )
        }

        view.onModeChange = { [weak self] configuration in
            self?.applyCaptureOptions(
                configuration,
                reselectRegion: false
            )
        }
        view.onLanguageChange = { language in
            guard language != TranslationTarget.selected else { return }
            TranslationTarget.selected = language
            CapturePreviewController.shared.targetLanguageDidChange()
        }

        self.panel = panel
        toolbarView = view
    }

    private func applyCaptureOptions(
        _ configuration: TranslationToolbarConfiguration,
        reselectRegion: Bool
    ) {
        let capture = CapturePreviewController.shared

        guard !requestInProgress,
              !capture.isCaptureActive,
              !capture.isSelectingRegion else {
            return
        }

        configuration.saveScope()
        TranslationMode.selected = configuration.mode

        switch configuration.scope {
        case .fullScreen:
            if capture.usesSelectedRegion {
                capture.clearRegion()
            }

        case .selectedRegion:
            guard reselectRegion || !capture.usesSelectedRegion else {
                return
            }

            requestInProgress = true

            hide()

            capture.selectRegion { [weak self] _ in
                guard let self else { return }

                self.requestInProgress = false

                // 完成框選或取消框選後，重新顯示 Toolbar。
                self.show()
            }
        }
    }

    private func positionPanel(_ panel: NSPanel, view: TranslationToolbarView) {
        // The existing capture/region-selection code targets the main display.
        guard let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                == CGMainDisplayID()
        }) ?? NSScreen.main else { return }

        let visible = screen.visibleFrame
        let size = view.preferredSize
        panel.setContentSize(size)
        panel.setFrameOrigin(NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.minY + 28
        ))
    }

    private func performPrimaryAction(
        _ configuration: TranslationToolbarConfiguration
    ) {
        let capture = CapturePreviewController.shared

        if capture.isCaptureActive {
            capture.stop()
            hide()
            return
        }

        guard !requestInProgress, let startHandler else {
            return
        }

        // 防止使用者尚未選取區域便開始翻譯。
        if configuration.scope == .selectedRegion,
           !capture.usesSelectedRegion {

            applyCaptureOptions(
                configuration,
                reselectRegion: true
            )
            return
        }

        configuration.saveScope()

        requestInProgress = true
        hide()

        startHandler(configuration) { [weak self] accepted in
            guard let self else { return }

            self.requestInProgress = false

            if !accepted {
                self.show()
            }
        }
    }
}
