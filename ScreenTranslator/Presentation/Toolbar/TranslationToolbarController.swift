import AppKit
import CoreGraphics
import Combine

@MainActor
private final class TranslationToolbarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // Only the toolbar's X button dismisses it during normal operation.
    override func cancelOperation(_ sender: Any?) {}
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

    /// Open or bring the toolbar to the front. Never hide it on a second request.
    func show() {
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
        panel.isFloatingPanel = true
        // Translation results use the floating level. Keep the controls above them.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = view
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
        Task { @MainActor [weak self] in
            guard let self else { return }
            if selecting {
                _ = await session.selectRegion()
            } else {
                await session.useFullScreen()
            }
            requestInProgress = false
            // The region appears immediately; keep the toolbar visible.
            refreshIfVisible(session.state)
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
        Task { @MainActor [weak self] in
            guard let self else { return }
            await session.setMode(mode)
            // In a running session, the session itself owns selection/reconfiguration.
            // Only an idle mode change needs this toolbar-triggered selection step.
            if !wasRunning && needsSelection && session.state.needsRegion && session.state.canStart {
                _ = await session.selectRegion()
            }
            requestInProgress = false
            refreshIfVisible(session.state)
        }
    }

    private func performPrimaryAction() {
        guard !requestInProgress else { return }
        if session.state.isActive {
            requestInProgress = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer {
                    requestInProgress = false
                    refreshIfVisible(session.state)
                }
                await session.stop()
            }
            return
        }
        guard !startRequestInProgress, session.state.canStart else { return }
        if session.state.needsRegion {
            // Selecting a region must not implicitly start translation.
            selectScope(.selectedRegion)
            return
        }
        // Keep startup separate so Stop is available while capture is starting.
        // The session publisher updates the visible toolbar automatically.
        startRequestInProgress = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                startRequestInProgress = false
                refreshIfVisible(session.state)
            }
            do {
                try await session.start()
            } catch is CancellationError {
                // An explicit Stop/quit must not reopen the toolbar.
            } catch TranslationSessionError.busy {
                // Another control surface won the start request.
            } catch {
                // Unexpected errors are presented via session.errorPublisher.
                // Never reopen a toolbar the user explicitly closed.
            }
        }
    }
}
