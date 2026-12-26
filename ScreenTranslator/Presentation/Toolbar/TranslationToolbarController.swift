import AppKit
import CoreGraphics
import Combine

@MainActor
private final class TranslationToolbarPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

/// UI adapter: uses only the session interface and watches shared state.
@MainActor
final class TranslationToolbarController {
    private let session: any TranslationSessionControlling
    private var panel: TranslationToolbarPanel?
    private var toolbarView: TranslationToolbarView?
    private var observation: AnyCancellable?
    private var requestInProgress = false
    private var startRequestInProgress = false

    init(session: any TranslationSessionControlling) {
        self.session = session
        observation = session.statePublisher.sink { [weak self] state in
            self?.refreshIfVisible(state)
        }
    }

    func toggle() {
        if panel?.isVisible == true { hide() } else { show() }
    }

    func show() {
        guard !requestInProgress, !session.state.isSelectingRegion else { return }
        if panel == nil { createPanel() }
        guard let panel, let toolbarView else { return }
        toolbarView.reload(state: session.state)
        positionPanel(panel, view: toolbarView)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    func hide() { panel?.orderOut(nil) }

    private func refreshIfVisible(_ state: TranslationSessionState) {
        guard let panel, panel.isVisible, let toolbarView else { return }
        toolbarView.reload(state: state)
        positionPanel(panel, view: toolbarView)
    }

    private func createPanel() {
        let view = TranslationToolbarView(frame: .zero)
        view.reload(state: session.state)
        let panel = TranslationToolbarPanel(
            contentRect: NSRect(origin: .zero, size: view.preferredSize),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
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
        view.onPrimaryAction = { [weak self] in self?.performPrimaryAction() }
        view.onScopeChange = { [weak self] scope in self?.selectScope(scope) }
        view.onModeChange = { [weak self] mode in self?.selectMode(mode) }
        view.onLanguageChange = { [weak self] language in self?.session.setTargetLanguage(language) }
        self.panel = panel
        toolbarView = view
    }

    private func positionPanel(_ panel: NSPanel, view: TranslationToolbarView) {
        guard let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == CGMainDisplayID()
        }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = view.preferredSize
        panel.setContentSize(size)
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 28))
    }

    private func selectScope(_ scope: TranslationConfiguration.CaptureScope) {
        guard !requestInProgress, session.state.canChangeCaptureOptions else {
            refreshIfVisible(session.state)
            return
        }
        requestInProgress = true
        let selecting = scope == .selectedRegion
        if selecting { hide() }
        Task { @MainActor [weak self] in
            guard let self else { return }
            if selecting {
                _ = await session.selectRegion()
            } else {
                await session.useFullScreen()
            }
            requestInProgress = false
            if selecting { show() } else { refreshIfVisible(session.state) }
        }
    }

    private func selectMode(_ mode: TranslationMode) {
        guard !requestInProgress, session.state.canChangeTranslationMode else {
            refreshIfVisible(session.state)
            return
        }
        requestInProgress = true
        let wasRunning = session.state.phase == .running
        let needsSelection = mode.requiresRegion && !session.state.hasSelectedRegion
        if needsSelection { hide() }
        Task { @MainActor [weak self] in
            guard let self else { return }
            await session.setMode(mode)
            // In a running session, the session itself owns selection/reconfiguration.
            // Only an idle mode change needs this toolbar-triggered selection step.
            if !wasRunning && needsSelection && session.state.needsRegion && session.state.canStart {
                _ = await session.selectRegion()
            }
            requestInProgress = false
            if needsSelection { show() } else { refreshIfVisible(session.state) }
        }
    }

    private func performPrimaryAction() {
        guard !requestInProgress else { return }
        if session.state.isActive {
            requestInProgress = true
            hide()
            Task { @MainActor [weak self] in
                guard let self else { return }
                await session.stop()
                requestInProgress = false
            }
            return
        }
        guard !startRequestInProgress, session.state.canStart else { return }
        if session.state.needsRegion {
            // Selecting a region must not implicitly start translation.
            selectScope(.selectedRegion)
            return
        }
        // Keep startup separate from region/stop requests so the hotkey can
        // reopen the toolbar and offer Stop even while capture is starting.
        startRequestInProgress = true
        hide()
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { startRequestInProgress = false }
            do {
                try await session.start()
            } catch is CancellationError {
                // An explicit Stop/quit must not reopen the toolbar.
            } catch TranslationSessionError.busy {
                // Another control surface won the start request.
            } catch {
                // Unexpected errors are presented once via session.errorPublisher.
                if session.state.phase == .idle { show() }
            }
        }
    }
}
