import AppKit

/// Reuses the existing OverlayRenderer interface, but owns an independent window.
@MainActor
final class SubtitleWindowRenderer: OverlayRenderer {
    static let shared = SubtitleWindowRenderer()
    private var controller: SubtitleWindowController?

    private init() {}

    func start() {
        if controller == nil {
            controller = SubtitleWindowController()
        }
        controller?.updateSubtitle("")
        controller?.showSubtitleWindow()
    }

    func render(_ items: [RecognizedText]) {
        // Do not create or reopen a window from an asynchronous translation result.
        // An empty result clears obsolete subtitles while keeping geometry unchanged.
        let subtitle = items.compactMap(\.translation).joined(separator: "\n")
        controller?.updateSubtitle(subtitle)
    }

    func hide() {
        controller?.hideSubtitleWindow()
    }

    func toggle() {
        guard let controller else { return }
        if controller.window?.isVisible == true {
            controller.hideSubtitleWindow()
        } else {
            controller.showSubtitleWindow()
        }
    }

    func reset() {
        controller?.updateSubtitle("")
        controller?.hideSubtitleWindow()
        controller = nil
    }
}
