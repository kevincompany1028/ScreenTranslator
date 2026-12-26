import Cocoa
import CoreGraphics

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var composition: AppComposition?
    private var terminating = false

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
        // Close only the storyboard-created startup windows, not future feature windows.
        let startupWindows = NSApp.windows
        let composition = AppComposition()
        self.composition = composition
        composition.install()
        DispatchQueue.main.async { startupWindows.forEach { $0.close() } }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let composition, composition.session.state.phase != .idle else { return .terminateNow }
        guard !terminating else { return .terminateLater }
        terminating = true
        Task { @MainActor in
            await composition.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        composition?.unregisterShortcut()
    }
}
