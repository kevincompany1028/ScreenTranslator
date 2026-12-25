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
class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var permissionItem: NSMenuItem!
    private let firstLatencyItem = NSMenuItem(title: "畫面變動→OCR完成：尚無資料", action: nil, keyEquivalent: "")
    private let lineLatencyItem = NSMenuItem(title: "逐行翻譯耗時", action: nil, keyEquivalent: "")
    private let totalLatencyItem = NSMenuItem(title: "畫面逐行耗時加總：尚未完成", action: nil, keyEquivalent: "")
    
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
        addItem("指定翻譯區域…", action: #selector(selectCaptureRegion), to: menu)
        addItem("使用全畫面", action: #selector(clearCaptureRegion), to: menu)
        addItem("開始擷取", action: #selector(startCapture), to: menu)
        addItem("停止擷取", action: #selector(stopCapture), to: menu)
        addTargetLanguageMenu(to: menu)
        addItem("顯示／隱藏模擬譯文", action: #selector(toggleOverlay), to: menu)
        addItem("重新檢查權限", action: #selector(checkPermission), to: menu)
        addItem("開啟螢幕錄製設定", action: #selector(openSettings), to: menu)
        menu.addItem(.separator())
        addItem("結束 ScreenTranslator", action: #selector(quit), to: menu)
        statusItem.menu = menu
        refreshPermission()
        DispatchQueue.main.async { NSApp.windows.forEach { $0.close() } }
    }
    
    private func refreshLatencies() {
        let metrics = LatencyMetrics.shared
        firstLatencyItem.title = metrics.firstTranslation.map { String(format: "畫面變動→OCR完成：約 %.2f 秒", $0) } ?? (metrics.startedAt == nil ? "畫面變動→OCR完成：尚無資料" : "畫面變動→OCR完成：計時中")
        lineLatencyItem.title = metrics.lines.last.map { String(format: "逐行翻譯耗時：%.2f 秒", $0.1) } ?? "逐行翻譯耗時：尚無資料"
        totalLatencyItem.title = metrics.totalTranslation.map { String(format: "畫面逐行耗時加總：%.2f 秒", $0) } ?? "畫面逐行耗時加總：尚未完成"
    }
    private func addTargetLanguageMenu(to menu: NSMenu) {
        let root = NSMenuItem(title: "目標翻譯語言", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "目標翻譯語言")
        for language in TranslationTarget.allCases {
            let item = NSMenuItem(title: language.displayName, action: #selector(selectTargetLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = language.rawValue
            item.state = language == TranslationTarget.selected ? .on : .off
            submenu.addItem(item)
        }
        root.submenu = submenu
        menu.addItem(root)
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
        permissionItem.title = CGPreflightScreenCaptureAccess() ? "螢幕錄製：已授權" : "螢幕錄製：未授權"
    }
    @objc private func selectCaptureRegion() { CapturePreviewController.shared.selectRegion() }
    @objc private func clearCaptureRegion() { CapturePreviewController.shared.clearRegion() }

    @objc private func startCapture() {
        refreshPermission()
        guard CGPreflightScreenCaptureAccess() else {
            let alert = NSAlert()
            alert.messageText = "需要螢幕錄製權限"
            alert.informativeText = "畫面擷取需要此權限。請在系統提示中決定是否允許；若未出現提示，請使用「重新檢查權限」開啟設定。"
            alert.addButton(withTitle: "請求權限")
            alert.addButton(withTitle: "稍後")
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn {
                let granted = CGRequestScreenCaptureAccess()
                refreshPermission()
                if granted { CapturePreviewController.shared.start() }
            }
            return
        }
        CapturePreviewController.shared.start()
    }
    @objc private func stopCapture() { CapturePreviewController.shared.stop() }
    @objc private func toggleOverlay() { TransparentOverlayRenderer.shared.toggle() }
    
    @objc private func checkPermission() {
        refreshPermission()
        if CGPreflightScreenCaptureAccess() { showReady() } else { showDenied() }
    }
    
    private func showReady() {
        let alert = NSAlert()
        alert.messageText = "螢幕錄製權限已授權"
        alert.informativeText = "可在選單選擇「開始擷取」開啟測試預覽。"
        alert.addButton(withTitle: "好")
        NSApp.activate()
        alert.runModal()
    }
    
    private func showDenied() {
        let alert = NSAlert()
        alert.messageText = "尚未取得螢幕錄製權限"
        alert.informativeText = "請在系統設定的「隱私權與安全性」中允許 ScreenTranslator 錄製螢幕，然後重新啟動 App 並檢查權限。"
        alert.addButton(withTitle: "開啟設定")
        alert.addButton(withTitle: "稍後")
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
