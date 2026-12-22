import Carbon.HIToolbox

/// System-wide shortcut. Carbon is still the only API for this that needs no permission.
@MainActor
final class HotKey {
    enum Key: UInt32 {
        case toggle = 1 // Control-Option-S
        case escape = 2 // Escape, held only while the notch is open
    }

    private static var actions: [UInt32: () -> Void] = [:]
    private static var handlerInstalled = false

    // Read in deinit, which is not isolated to the main actor.
    private nonisolated(unsafe) var ref: EventHotKeyRef?

    init(_ key: Key, action: @escaping () -> Void) {
        Self.installHandler()
        Self.actions[key.rawValue] = action
        let code = key == .toggle ? kVK_ANSI_S : kVK_Escape
        let modifiers = key == .toggle ? controlKey | optionKey : 0
        let status = RegisterEventHotKey(
            UInt32(code), UInt32(modifiers), EventHotKeyID(signature: 0x5353_4C42, id: key.rawValue),
            GetApplicationEventTarget(), 0, &ref)
        if status != noErr { NSLog("SideSlab: shortcut %d unavailable (%d)", key.rawValue, status) }
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
    }

    private static func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let key = id.id
            MainActor.assumeIsolated { HotKey.actions[key]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
