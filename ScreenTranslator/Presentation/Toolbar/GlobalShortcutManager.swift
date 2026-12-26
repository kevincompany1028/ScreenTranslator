import Carbon

/// Registers a single system-wide hotkey without an Accessibility event tap.
/// Default: Command + Shift + Y, preserving the uploaded project setting.
@MainActor
final class GlobalShortcutManager {
    static let displayShortcut = "⌘⇧Y"

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var onPress: (() -> Void)?


    @discardableResult
    func register(onPress: @escaping () -> Void) -> Bool {
        unregister()
        self.onPress = onPress

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyReleased)
        )

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                let readStatus = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &id
                )
                guard readStatus == noErr,
                      id.signature == OSType(0x53545254),
                      id.id == 1 else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<GlobalShortcutManager>.fromOpaque(context).takeUnretainedValue()
                Task { @MainActor in manager.invoke() }
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandlerRef
        )

        guard status == noErr else {
            print("Toolbar hotkey handler registration failed:", status)
            unregister()
            return false
        }

        let id = EventHotKeyID(signature: OSType(0x53545254), id: 1) // "STRT"
        let flags = UInt32(cmdKey) | UInt32(shiftKey)

        let registration = RegisterEventHotKey(
            UInt32(kVK_ANSI_Y),
            flags,
            id,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard registration == noErr else {
            print("Toolbar hotkey registration failed:", registration)
            unregister()
            return false
        }
        return true
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
        hotKeyRef = nil
        eventHandlerRef = nil
        onPress = nil
    }

    private func invoke() {
        onPress?()
    }
}
