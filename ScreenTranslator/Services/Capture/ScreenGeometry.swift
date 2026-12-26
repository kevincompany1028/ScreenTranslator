import AppKit

@MainActor
enum ScreenGeometry {
    static func screenFrame(for displayID: CGDirectDisplayID) -> CGRect? {
        NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
        }?.frame
    }

    nonisolated static func screenBounds(_ box: CGRect, in screen: CGRect) -> CGRect {
        CGRect(x: screen.minX + box.minX * screen.width,
               y: screen.minY + box.minY * screen.height,
               width: box.width * screen.width,
               height: box.height * screen.height)
    }

}
