import AppKit
import Carbon.HIToolbox

/// A key combination, saved as "keyCode,carbonModifiers,label".
struct Shortcut: RawRepresentable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var label: String

    static let standard = Shortcut(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(controlKey | optionKey), label: "S")
    static let find = Shortcut(keyCode: UInt32(kVK_ANSI_F), modifiers: UInt32(controlKey | optionKey), label: "F")
    static let none = Shortcut(keyCode: .max, modifiers: 0, label: "")

    init(keyCode: UInt32, modifiers: UInt32, label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }

    init?(rawValue: String) {
        let parts = rawValue.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let code = UInt32(parts[0]), let mods = UInt32(parts[1]) else { return nil }
        self.init(keyCode: code, modifiers: mods, label: String(parts[2]))
    }

    var rawValue: String { "\(keyCode),\(modifiers),\(label)" }

    /// Nil unless the combination is safe to take over system-wide.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        let named = Self.names[Int(event.keyCode)]
        let isFunctionKey = named?.hasPrefix("F") == true
        guard isFunctionKey || !flags.isDisjoint(with: [.control, .option, .command]) else { return nil }
        guard let label = named ?? event.characters(byApplyingModifiers: [])?.uppercased(), !label.isEmpty else { return nil }
        var mods = 0
        if flags.contains(.control) { mods |= controlKey }
        if flags.contains(.option) { mods |= optionKey }
        if flags.contains(.shift) { mods |= shiftKey }
        if flags.contains(.command) { mods |= cmdKey }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(mods), label: label)
    }

    var display: String {
        guard self != .none else { return "None" }
        let m = Int(modifiers)
        return (m & controlKey != 0 ? "⌃" : "") + (m & optionKey != 0 ? "⌥" : "")
            + (m & shiftKey != 0 ? "⇧" : "") + (m & cmdKey != 0 ? "⌘" : "") + label
    }

    private static let names: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
    ]
}

/// System-wide shortcut. Carbon is still the only API for this that needs no permission.
@MainActor
final class HotKey {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var handlerInstalled = false
    private static var nextID: UInt32 = 1

    private let id: UInt32
    // Read in deinit, which is not isolated to the main actor.
    private nonisolated(unsafe) var ref: EventHotKeyRef?

    static func escape(_ action: @escaping () -> Void) -> HotKey? {
        HotKey(Shortcut(keyCode: UInt32(kVK_Escape), modifiers: 0, label: "Esc"), action: action)
    }

    /// Nil when macOS or another app already owns the combination.
    init?(_ shortcut: Shortcut, action: @escaping () -> Void) {
        Self.installHandler()
        id = Self.nextID
        Self.nextID += 1
        let status = RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers, EventHotKeyID(signature: 0x5353_4C42, id: id),
            GetApplicationEventTarget(), 0, &ref)
        guard status == noErr else { return nil }
        Self.actions[id] = action
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        let id = id
        Task { @MainActor in HotKey.actions[id] = nil }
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
