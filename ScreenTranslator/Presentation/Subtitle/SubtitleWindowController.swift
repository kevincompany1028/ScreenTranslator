import AppKit

/// A movable, resizable floating subtitle panel, independent of OCR bounds.
@MainActor
final class SubtitleWindowController: NSWindowController, NSWindowDelegate {
    private static let frameName = "ScreenTranslatorSubtitleWindow"
    private let subtitleView = SubtitleView(frame: NSRect(x: 0, y: 0, width: 720, height: 160))

    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 160),
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.title = String(localized: "Subtitle Translation")
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = NSSize(width: 260, height: 96)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .black
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.center()
        panel.setFrameUsingName(Self.frameName)
        panel.setFrameAutosaveName(Self.frameName)

        super.init(window: panel)
        panel.contentView = subtitleView
        panel.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("SubtitleWindowController must be initialized programmatically")
    }

    func showSubtitleWindow() {
        window?.orderFrontRegardless()
    }

    func updateSubtitle(_ text: String) {
        subtitleView.updateSubtitle(text)
    }

    func hideSubtitleWindow() {
        window?.saveFrame(usingName: Self.frameName)
        window?.orderOut(nil)
    }

    /// Closing the result window hides it. Capture continues until Stop Capture.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        hideSubtitleWindow()
        return false
    }
}
