import AppKit
import CoreGraphics

/// Localized AppKit permission UI behind the session's authorization interface.
@MainActor
final class ScreenRecordingPermissionController: ScreenCaptureAuthorizing {
    var isAuthorized: Bool { CGPreflightScreenCaptureAccess() }

    func authorizeCapture() -> Bool {
        if isAuthorized { return true }
        let alert = NSAlert()
        alert.messageText = String(localized: "Screen recording permission required")
        alert.informativeText = String(localized: "Screen capture requires this permission. Choose whether to allow access when prompted by the system. If no prompt appears, use “Recheck Permissions” to open Settings.")
        alert.addButton(withTitle: String(localized: "Request Permission"))
        alert.addButton(withTitle: String(localized: "Later"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        return CGRequestScreenCaptureAccess()
    }

    func showStatus() {
        let alert = NSAlert()
        if isAuthorized {
            alert.messageText = String(localized: "Screen recording permission granted")
            alert.informativeText = String(localized: "Select “Start Capture” from the menu to open the test preview.")
            alert.addButton(withTitle: String(localized: "OK"))
            NSApp.activate()
            alert.runModal()
        } else {
            alert.messageText = String(localized: "Screen recording permission not granted")
            alert.informativeText = String(localized: "Allow ScreenTranslator to record your screen under “Privacy & Security” in System Settings, then restart the app and recheck permissions.")
            alert.addButton(withTitle: String(localized: "Open Settings"))
            alert.addButton(withTitle: String(localized: "Later"))
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn { openSettings() }
        }
    }

    func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }
}
