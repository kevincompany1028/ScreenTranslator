import AppKit
import CoreGraphics

/// AppKit adapter. Each selection continuation is resumed exactly once.
@MainActor
final class RegionSelectionController: RegionSelecting {
    private var window: RegionSelectionWindow?
    private var continuation: CheckedContinuation<CaptureRegion?, Never>?

    func select() async -> CaptureRegion? {
        guard continuation == nil,
              let screen = NSScreen.screens.first(where: {
                  ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == CGMainDisplayID()
              }) else { return nil }
        let screenFrame = screen.frame
        let displayID = CGMainDisplayID()

        return await withCheckedContinuation { result in
            continuation = result
            let panel = RegionSelectionWindow(contentRect: screenFrame, styleMask: .borderless,
                                              backing: .buffered, defer: false, screen: screen)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            let view = RegionSelectionView(frame: NSRect(origin: .zero, size: screenFrame.size))
            view.onFinish = { [weak self] rect in
                let region = rect.map {
                    CaptureRegion(displayID: displayID,
                                  rect: $0.offsetBy(dx: screenFrame.minX, dy: screenFrame.minY),
                                  screenFrame: screenFrame)
                }
                self?.finish(region)
            }
            panel.contentView = view
            window = panel
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(view)
        }
    }

    func cancel() { finish(nil) }

    private func finish(_ region: CaptureRegion?) {
        let pending = continuation
        continuation = nil
        window?.orderOut(nil)
        window = nil
        pending?.resume(returning: region)
    }
}
