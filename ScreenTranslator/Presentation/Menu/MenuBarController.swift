import AppKit
import Combine

/// The menu is another client of the same session, not the owner of capture.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let session: any TranslationSessionControlling
    private let metrics: LatencyMetrics
    private let permission: ScreenRecordingPermissionController
    private let preview: CapturePreviewController
    private let openToolbar: () -> Void
    private let shortcutLabel: String
    private var statusItem: NSStatusItem?
    private var observations = Set<AnyCancellable>()
    private let permissionItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let firstLatencyItem = NSMenuItem(title: String(localized: "Screen change to OCR: N/A"), action: nil, keyEquivalent: "")
    private let lineLatencyItem = NSMenuItem(title: String(localized: "Translation latency"), action: nil, keyEquivalent: "")
    private var languageItems: [NSMenuItem] = []
    private var modeItems: [NSMenuItem] = []

    init(session: any TranslationSessionControlling, metrics: LatencyMetrics,
         permission: ScreenRecordingPermissionController, preview: CapturePreviewController,
         shortcutLabel: String, openToolbar: @escaping () -> Void) {
        self.session = session
        self.metrics = metrics
        self.permission = permission
        self.preview = preview
        self.shortcutLabel = shortcutLabel
        self.openToolbar = openToolbar
        super.init()
    }

    func install(additionalMenuItems: [NSMenuItem] = []) {
        guard statusItem == nil else { return }
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "譯"
        let menu = NSMenu()
        menu.delegate = self
        addItem(String(localized: "Open Translation Toolbar…") + " " + shortcutLabel, action: #selector(toggleToolbar), to: menu)
        menu.addItem(.separator())
        menu.addItem(firstLatencyItem)
        menu.addItem(lineLatencyItem)
        // Aggregate latency remains intentionally disabled, as in the original project.
        menu.addItem(.separator())
        menu.addItem(permissionItem)
        menu.addItem(.separator())
        addItem(String(localized: "Select Translation Region…"), action: #selector(selectCaptureRegion), to: menu)
        addItem(String(localized: "Use Full Screen"), action: #selector(clearCaptureRegion), to: menu)
        addItem(String(localized: "Start Capture"), action: #selector(startCapture), to: menu)
        addItem(String(localized: "Stop Capture"), action: #selector(stopCapture), to: menu)
        addTargetLanguageMenu(to: menu)
        addTranslationModeMenu(to: menu)
        // Optional features provide their own menu items; the menu bar does not
        // need to know their services, state, or implementation.
        for item in additionalMenuItems { menu.addItem(item) }
        addItem(String(localized: "Toggle Translation Overlay"), action: #selector(toggleOverlay), to: menu)
        addItem(String(localized: "Recheck Permissions"), action: #selector(checkPermission), to: menu)
        addItem(String(localized: "Open Screen Recording Settings"), action: #selector(openSettings), to: menu)
        menu.addItem(.separator())
        addItem(String(localized: "Quit ScreenTranslator"), action: #selector(quit), to: menu)
        statusItem.menu = menu
        self.statusItem = statusItem
        metrics.publisher.sink { [weak self] _ in self?.refreshLatencies() }.store(in: &observations)
        session.statePublisher.sink { [weak self] state in self?.refresh(state) }.store(in: &observations)
        refreshLatencies()
        refresh(session.state)
    }

    private func addItem(_ title: String, action: Selector, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    private func addTargetLanguageMenu(to menu: NSMenu) {
        let title = String(localized: "Target Language")
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: title)
        submenu.delegate = self
        for language in TranslationTarget.allCases {
            let item = NSMenuItem(title: language.displayName, action: #selector(selectTargetLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = language.rawValue
            submenu.addItem(item)
            languageItems.append(item)
        }
        root.submenu = submenu
        menu.addItem(root)
    }

    private func addTranslationModeMenu(to menu: NSMenu) {
        let title = String(localized: "Translation Mode")
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: title)
        submenu.delegate = self
        for mode in TranslationMode.allCases {
            let item = NSMenuItem(title: mode.displayName, action: #selector(selectTranslationMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            submenu.addItem(item)
            modeItems.append(item)
        }
        root.submenu = submenu
        menu.addItem(root)
    }

    func menuWillOpen(_ menu: NSMenu) { refresh(session.state) }

    private func refresh(_ state: TranslationSessionState) {
        permissionItem.title = permission.isAuthorized
            ? String(localized: "Screen recording: Authorized")
            : String(localized: "Screen recording: Not authorized")
        for item in languageItems {
            item.state = (item.representedObject as? String) == state.configuration.targetLanguage.rawValue ? .on : .off
        }
        for item in modeItems {
            item.state = (item.representedObject as? String) == state.configuration.mode.rawValue ? .on : .off
        }
    }

    private func refreshLatencies() {
        firstLatencyItem.title = metrics.firstTranslation.map {
            String(format: String(localized: "Screen change to OCR: %.2f seconds"), $0)
        } ?? (metrics.startedAt == nil
              ? String(localized: "Screen change to OCR: N/A")
              : String(localized: "Screen change to OCR: Measuring"))
        lineLatencyItem.title = metrics.lines.last.map {
            String(format: String(localized: "Translation latency: %.2f seconds"), $0.1)
        } ?? String(localized: "Translation latency: N/A")
    }

    @objc private func toggleToolbar() { openToolbar() }

    @objc private func selectTargetLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let language = TranslationTarget(rawValue: raw) else { return }
        session.setTargetLanguage(language)
    }

    @objc private func selectTranslationMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = TranslationMode(rawValue: raw) else { return }
        Task { @MainActor [session] in await session.setMode(mode) }
    }

    @objc private func selectCaptureRegion() {
        Task { @MainActor [session] in _ = await session.selectRegion() }
    }

    @objc private func clearCaptureRegion() {
        Task { @MainActor [session] in await session.useFullScreen() }
    }

    @objc private func startCapture() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if session.state.phase == .running || session.state.phase == .reconfiguring {
                preview.show()
                return
            }
            guard session.state.canStart else { return }
            if session.state.needsRegion {
                _ = await session.selectRegion()
                return
            }
            do {
                try await session.start()
                preview.show()
            } catch {
                // Session publishes unexpected capture errors centrally.
                refresh(session.state)
            }
        }
    }

    @objc private func stopCapture() {
        Task { @MainActor [session] in await session.stop() }
    }

    @objc private func toggleOverlay() { session.toggleTranslationDisplay() }
    @objc private func checkPermission() { permission.showStatus(); refresh(session.state) }
    @objc private func openSettings() { permission.openSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
}
