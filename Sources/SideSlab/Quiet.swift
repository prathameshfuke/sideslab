import AppKit
import CoreAudio

/// Whether this is a bad moment to slide out or make a sound.
@MainActor
enum Quiet {
    /// Kept up to date by ClaudeStore. A full-screen terminal that runs your agents is where you want to hear from them.
    static var agents: [Agent] = []

    static var isMicInUse: Bool {
        Prefs.shared.quietOnCalls && list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
            .contains { list($0, kAudioProcessPropertyIsRunningInput).first == 1 }
    }

    static var isOn: Bool { isMicInUse || (Prefs.shared.quietFullScreen && isFullScreen) }

    private static var isFullScreen: Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]]
        else { return false }
        let frames = windows.filter { $0[kCGWindowOwnerPID] as? Int32 == app.processIdentifier && $0[kCGWindowLayer] as? Int == 0 }
            .compactMap { ($0[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
        let fills = NSScreen.screens.contains { screen in
            // Window positions count down from the top of the first display.
            let area = CGRect(x: screen.frame.minX, y: primary.frame.maxY - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
            let bar = max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY)
            return frames.contains { covers($0, area, below: bar) }
        }
        return fills && !agents.contains { ClaudeStore.app(for: $0) == app }
    }

    nonisolated static func covers(_ window: CGRect, _ screen: CGRect, below bar: CGFloat) -> Bool {
        window.minX <= screen.minX && window.maxX >= screen.maxX && window.maxY >= screen.maxY && window.minY <= screen.minY + bar + 1
    }

    /// Both properties used here are lists of 32-bit numbers.
    private static func list(_ object: AudioObjectID, _ property: AudioObjectPropertySelector) -> [UInt32] {
        var address = AudioObjectPropertyAddress(mSelector: property, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == 0, size >= 4 else { return [] }
        var values = [UInt32](repeating: 0, count: Int(size) / 4)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &values) == 0 else { return [] }
        return Array(values.prefix(Int(size) / 4))
    }
}
