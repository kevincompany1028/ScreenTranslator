import AppKit
import CoreGraphics

/// Creates the initial region immediately. The session's RegionBorderDisplaying
/// adapter owns the interactive frame, so no full-screen selector is needed.
@MainActor
final class RegionSelectionController: RegionSelecting {
    func select() async -> CaptureRegion? {
        let displayID = CGMainDisplayID()
        guard let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }) else { return nil }

        return CaptureRegion.centered(displayID: displayID,
                                      screenFrame: screen.frame,
                                      visibleFrame: screen.visibleFrame)
    }

    // The default selection has no pending window or continuation to cancel.
    func cancel() {}
}
