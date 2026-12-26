import Cocoa
import CoreGraphics

struct CapturedFrame {
    let image: CGImage
    let displayID: CGDirectDisplayID
    var captureRect: CGRect? = nil
}

struct RecognizedText {
    var id = UUID()
    let text: String
    let bounds: CGRect
    let confidence: Float
    var translation: String? = nil
    var sourceLineCount: Int = 1
}

protocol CaptureService {
    func start(onFrame: @escaping (CapturedFrame) -> Void) async throws
    func stop()
}
protocol OCRService {
    func recognize(_ frame: CapturedFrame) async throws -> [RecognizedText]
}
protocol OverlayRenderer {
    func render(_ items: [RecognizedText])
    func hide()
}
protocol TextTracker {
    func update(_ items: [RecognizedText]) -> [RecognizedText]
}
protocol TranslationProvider {
    func translate(_ text: String, targetLanguage: String) async throws -> String
}

@MainActor final class LatencyMetrics {
    static let shared = LatencyMetrics()
    var startedAt: TimeInterval?
    var firstTranslation: TimeInterval?
    var lines: [(String, TimeInterval)] = []
    var totalTranslation: TimeInterval?
    var changed: (() -> Void)?
    func begin(at start: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        startedAt = start
        firstTranslation = nil
        lines.removeAll()
        totalTranslation = nil
        changed?()
    }
    func finishOCR() { lines.removeAll(); totalTranslation = nil; if let start = startedAt { firstTranslation = ProcessInfo.processInfo.systemUptime - start; startedAt = nil }; changed?() }
    func record(text: String, duration: TimeInterval) {
        lines.append((text, duration))
        changed?()
    }
    func finishAll() { totalTranslation = lines.reduce(0) { $0 + $1.1 }; changed?() }
    func noTranslation() {
        startedAt = nil
        changed?()
    }
}

@main
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var permissionItem: NSMenuItem!
    private let firstLatencyItem = NSMenuItem(
        title: String(localized: "Screen change to OCR: N/A"),
        action: nil,
        keyEquivalent: ""
    )

    private let lineLatencyItem = NSMenuItem(
        title: String(localized: "Translation latency"),
        action: nil,
        keyEquivalent: ""
    )

    private let totalLatencyItem = NSMenuItem(
        title: String(localized: "Total translation time: Pending"),
        action: nil,
        keyEquivalent: ""
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        print("Bundle ID:", Bundle.main.bundleIdentifier ?? "nil")
        print("Bundle path:", Bundle.main.bundlePath)
        print("Executable:", Bundle.main.executablePath ?? "nil")
        print("PID:", ProcessInfo.processInfo.processIdentifier)
        print("macOS:", ProcessInfo.processInfo.operatingSystemVersionString)
        print("CGPreflight:", CGPreflightScreenCaptureAccess())
        #endif
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "譯"
        let menu = NSMenu()
        addItem(
            String(localized: "Open Translation Toolbar…") + GlobalShortcutManager.displayShortcut,
            action: #selector(openTranslationToolbar),
            to: menu
        )

        menu.addItem(.separator())
        menu.addItem(firstLatencyItem)
        menu.addItem(lineLatencyItem)
// TODO: OCR 結果變化會重設計時，逐行耗時加總持續跳動而無法取得最終結果；修正並驗證後恢復顯示。
        //        menu.addItem(totalLatencyItem)
        menu.addItem(.separator())
        LatencyMetrics.shared.changed = { [weak self] in self?.refreshLatencies() }
        refreshLatencies()
        permissionItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        menu.addItem(permissionItem)
        menu.addItem(.separator())
        
        addItem(
            String(localized: "Select Translation Region…"),
            action: #selector(selectCaptureRegion),
            to: menu
        )

        addItem(
            String(localized: "Use Full Screen"),
            action: #selector(clearCaptureRegion),
            to: menu
        )

        addItem(
            String(localized: "Start Capture"),
            action: #selector(startCapture),
            to: menu
        )

        addItem(
            String(localized: "Stop Capture"),
            action: #selector(stopCapture),
            to: menu
        )

        addTargetLanguageMenu(to: menu)
        addTranslationModeMenu(to: menu)
        addItem(
            String(localized: "Toggle Translation Overlay"),
            action: #selector(toggleOverlay),
            to: menu
        )

        addItem(
            String(localized: "Recheck Permissions"),
            action: #selector(checkPermission),
            to: menu
        )

        addItem(
            String(localized: "Open Screen Recording Settings"),
            action: #selector(openSettings),
            to: menu
        )

        menu.addItem(.separator())

        addItem(
            String(localized: "Quit ScreenTranslator"),
            action: #selector(quit),
            to: menu
        )

        statusItem.menu = menu
        refreshPermission()
        
        TranslationToolbarController.shared.configure {
            [weak self] configuration, completion in

            guard let self,
                  self.ensureScreenCapturePermission()
            else {
                completion(false)
                return
            }

            CapturePreviewController.shared.startFromToolbar(
                configuration: configuration,
                completion: completion
            )
        }

        GlobalShortcutManager.shared.register {
            TranslationToolbarController.shared.toggle()
        }

        DispatchQueue.main.async { NSApp.windows.forEach { $0.close() } }
    }
    
    func applicationWillTerminate(_ notification: Notification) {
        GlobalShortcutManager.shared.unregister()
    }

    @objc private func openTranslationToolbar() {
        TranslationToolbarController.shared.toggle()
    }

    private func refreshLatencies() {
        let metrics = LatencyMetrics.shared

        firstLatencyItem.title = metrics.firstTranslation.map {
            String(
                format: String(localized: "Screen change to OCR: %.2f seconds"),
                $0
            )
        } ?? (
            metrics.startedAt == nil
            ? String(localized: "Screen change to OCR: N/A")
            : String(localized: "Screen change to OCR: Measuring")
        )

        lineLatencyItem.title = metrics.lines.last.map {
            String(
                format: String(localized: "Translation latency: %.2f seconds"),
                $0.1
            )
        } ?? String(localized: "Translation latency: N/A")

        totalLatencyItem.title = metrics.totalTranslation.map {
            String(
                format: String(localized: "Total translation time: %.2f seconds"),
                $0
            )
        } ?? String(localized: "Total translation time: Pending")
    }

    private func addTargetLanguageMenu(to menu: NSMenu) {
        let title = String(localized: "Target Language")

        let root = NSMenuItem(
            title: title,
            action: nil,
            keyEquivalent: ""
        )

        let submenu = NSMenu(title: title)

        for language in TranslationTarget.allCases {
            let item = NSMenuItem(
                title: language.displayName,
                action: #selector(selectTargetLanguage(_:)),
                keyEquivalent: ""
            )

            item.target = self
            item.representedObject = language.rawValue
            item.state = language == TranslationTarget.selected
                ? .on : .off

            submenu.addItem(item)
        }

        root.submenu = submenu
        menu.addItem(root)
        submenu.delegate = self
    }

    @objc private func selectTargetLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let language = TranslationTarget(rawValue: raw) else { return }
        guard language != TranslationTarget.selected else { return }
        TranslationTarget.selected = language
        sender.menu?.items.forEach { $0.state = ($0 === sender ? .on : .off) }
        CapturePreviewController.shared.targetLanguageDidChange()
    }

    private func addItem(_ title: String, action: Selector, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    private func refreshPermission() {
        permissionItem.title = CGPreflightScreenCaptureAccess()
            ? String(localized: "Screen recording: Authorized")
            : String(localized: "Screen recording: Not authorized")
    }
    
    private func addTranslationModeMenu(to menu: NSMenu) {
        let title = String(localized: "Translation Mode")

        let root = NSMenuItem(
            title: title,
            action: nil,
            keyEquivalent: ""
        )

        let submenu = NSMenu(title: title)

        for mode in TranslationMode.allCases {
            let item = NSMenuItem(
                title: mode.displayName,
                action: #selector(selectTranslationMode(_:)),
                keyEquivalent: ""
            )

            item.target = self
            item.representedObject = mode.rawValue
            item.state = mode == TranslationMode.selected
                ? .on : .off

            submenu.addItem(item)
        }

        root.submenu = submenu
        menu.addItem(root)
        submenu.delegate = self
    }

    func menuWillOpen(_ menu: NSMenu) {
        for item in menu.items {

            guard let rawValue =
                item.representedObject as? String
            else {
                continue
            }

            if item.action ==
                #selector(selectTargetLanguage(_:)) {

                item.state =
                    rawValue == TranslationTarget.selected.rawValue
                    ? .on : .off

            } else if item.action ==
                #selector(selectTranslationMode(_:)) {

                item.state =
                    rawValue == TranslationMode.selected.rawValue
                    ? .on : .off
            }
        }
    }

    @objc private func selectTranslationMode(
        _ sender: NSMenuItem
    ) {
        guard let rawValue = sender.representedObject as? String,
              let mode = TranslationMode(rawValue: rawValue),
              mode != TranslationMode.selected
        else {
            return
        }

        CapturePreviewController.shared.stop()

        TranslationMode.selected = mode

        sender.menu?.items.forEach {
            $0.state = ($0 === sender) ? .on : .off
        }
    }


    @objc private func selectCaptureRegion() { CapturePreviewController.shared.selectRegion() }
    @objc private func clearCaptureRegion() { CapturePreviewController.shared.clearRegion() }


    @objc private func startCapture() {
        guard ensureScreenCapturePermission() else {
            return
        }

        CapturePreviewController.shared.start()
    }

    private func ensureScreenCapturePermission() -> Bool {
        refreshPermission()

        if CGPreflightScreenCaptureAccess() {
            return true
        }

        let alert = NSAlert()

        alert.messageText = String(
            localized: "Screen recording permission required"
        )

        alert.informativeText = String(localized:
            "Screen capture requires this permission. Choose whether to allow access when prompted by the system. If no prompt appears, use “Recheck Permissions” to open Settings."
        )

        alert.addButton(
            withTitle: String(localized: "Request Permission")
        )

        alert.addButton(
            withTitle: String(localized: "Later")
        )

        NSApp.activate()

        guard alert.runModal() == .alertFirstButtonReturn else {
            return false
        }

        let granted = CGRequestScreenCaptureAccess()

        refreshPermission()

        return granted
    }

    @objc private func stopCapture() { CapturePreviewController.shared.stop() }
    @objc private func toggleOverlay() {
        CapturePreviewController.shared
            .toggleTranslationDisplay()
    }
    @objc private func checkPermission() {
        refreshPermission()
        if CGPreflightScreenCaptureAccess() { showReady() } else { showDenied() }
    }
    
    private func showReady() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Screen recording permission granted")
        alert.informativeText = String(localized: "Select “Start Capture” from the menu to open the test preview.")
        alert.addButton(withTitle: String(localized: "OK"))
        NSApp.activate()
        alert.runModal()
    }
    
    private func showDenied() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Screen recording permission not granted")
        alert.informativeText = String(localized: "Allow ScreenTranslator to record your screen under “Privacy & Security” in System Settings, then restart the app and recheck permissions.")
        alert.addButton(withTitle: String(localized: "Open Settings"))
        alert.addButton(withTitle: String(localized: "Later"))
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { openSettings() }
    }
    
    @objc private func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }
    
    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
