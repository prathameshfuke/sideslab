import AppKit
import ApplicationServices

/// Where a window can go. Sizes are for a screen measured from its top left corner, the way macOS places windows.
enum Place: String, CaseIterable {
    case left = "Left half", right = "Right half", top = "Top half", bottom = "Bottom half"
    case topLeft = "Top left quarter", topRight = "Top right quarter", bottomLeft = "Bottom left quarter", bottomRight = "Bottom right quarter"
    case firstThird = "First third", middleThird = "Middle third", lastThird = "Last third"
    case maximize = "Maximize window", center = "Center window", nextScreen = "Move to next display"

    var symbol: String {
        switch self {
        case .left, .firstThird: return "rectangle.lefthalf.filled"
        case .right, .lastThird: return "rectangle.righthalf.filled"
        case .top: return "rectangle.tophalf.filled"
        case .bottom: return "rectangle.bottomhalf.filled"
        case .topLeft: return "rectangle.inset.topleft.filled"
        case .topRight: return "rectangle.inset.topright.filled"
        case .bottomLeft: return "rectangle.inset.bottomleft.filled"
        case .bottomRight: return "rectangle.inset.bottomright.filled"
        case .middleThird, .center: return "rectangle.center.inset.filled"
        case .maximize: return "rectangle.fill"
        case .nextScreen: return "display.2"
        }
    }

    /// Control-Option with the arrows or Return, when switched on in settings.
    static let keys: [(Shortcut, Place)] = [(123, .left), (124, .right), (126, .top), (125, .bottom), (36, .maximize)].map { code, place in
        (Shortcut(keyCode: code, modifiers: Shortcut.standard.modifiers, label: ""), place)
    }

    /// `next` is the display after this one, or the same one when there's no other.
    func frame(_ window: CGRect, in s: CGRect, next: CGRect) -> CGRect {
        func part(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: s.minX + s.width * x, y: s.minY + s.height * y, width: s.width * w, height: s.height * h).integral
        }
        switch self {
        case .left: return part(0, 0, 0.5, 1)
        case .right: return part(0.5, 0, 0.5, 1)
        case .top: return part(0, 0, 1, 0.5)
        case .bottom: return part(0, 0.5, 1, 0.5)
        case .topLeft: return part(0, 0, 0.5, 0.5)
        case .topRight: return part(0.5, 0, 0.5, 0.5)
        case .bottomLeft: return part(0, 0.5, 0.5, 0.5)
        case .bottomRight: return part(0.5, 0.5, 0.5, 0.5)
        case .firstThird: return part(0, 0, 1 / 3, 1)
        case .middleThird: return part(1 / 3, 0, 1 / 3, 1)
        case .lastThird: return part(2 / 3, 0, 1 / 3, 1)
        case .maximize: return s
        case .center: return fit(window.size, in: s)
        case .nextScreen: return fit(window.size, in: next)
        }
    }

    private func fit(_ size: CGSize, in s: CGRect) -> CGRect {
        let w = min(size.width, s.width), h = min(size.height, s.height)
        return CGRect(x: s.midX - w / 2, y: s.midY - h / 2, width: w, height: h).integral
    }
}

/// Things that need the Accessibility permission: moving other apps' windows and pasting into them.
@MainActor
enum Desk {
    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// Shows macOS's own prompt, which leads to the right place in System Settings.
    static func ask() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func move(_ place: Place) {
        guard isAllowed else { return ask() }
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current else { return NSSound.beep() }
        let target = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(target, 1) // an app that hangs shouldn't hang this one
        var found: CFTypeRef?
        guard AXUIElementCopyAttributeValue(target, kAXFocusedWindowAttribute as CFString, &found) == .success, let found,
              CFGetTypeID(found) == AXUIElementGetTypeID() else { return NSSound.beep() }
        let window = found as! AXUIElement
        AXUIElementSetMessagingTimeout(window, 1)
        guard let frame = frame(of: window), let primary = NSScreen.screens.first else { return NSSound.beep() }
        let screens = NSScreen.screens.map { screen in
            let v = screen.visibleFrame
            return CGRect(x: v.minX, y: primary.frame.maxY - v.maxY, width: v.width, height: v.height)
        }
        func shared(_ s: CGRect) -> CGFloat { let both = s.intersection(frame); return both.isNull ? 0 : both.width * both.height }
        let here = screens.indices.max { shared(screens[$0]) < shared(screens[$1]) } ?? 0
        let goal = place.frame(frame, in: screens[here], next: screens[(here + 1) % screens.count])
        var origin = goal.origin, size = goal.size
        guard let position = AXValueCreate(.cgPoint, &origin), let extent = AXValueCreate(.cgSize, &size) else { return }
        // Size, place, size: a window near an edge refuses to grow until it has moved.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
        let moved = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
        if moved != .success { NSSound.beep() } // full screen windows can't move
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, extent: CFTypeRef?, origin = CGPoint.zero, size = CGSize.zero
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &extent) == .success,
              let position, let extent, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Presses Command-V in the app you were using.
    static func paste() {
        guard isAllowed else { return }
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    /// The same call the Apple menu's Lock Screen uses. Without it, sleeping the display is the closest thing.
    static func lock() {
        typealias Lock = @convention(c) () -> Int32
        if let library = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_NOW),
           let call = dlsym(library, "SACLockScreenImmediate"), unsafeBitCast(call, to: Lock.self)() == 0 { return }
        sleepDisplay()
    }

    static func sleepDisplay() { Task { _ = try? await Shell.run("/usr/bin/pmset", ["displaysleepnow"]) } }

    static func script(_ source: String) {
        Task {
            do { _ = try await Shell.run("/usr/bin/osascript", ["-e", source], timeout: 60) } catch {
                Notifier.explain("That didn't work", "If macOS asked for permission, allow SideSlab under System Settings > Privacy & Security > Automation.")
            }
        }
    }
}
