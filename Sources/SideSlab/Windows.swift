import AppKit
import ApplicationServices

/// Where a window can go. Sizes are for a screen measured from its top left corner, the way macOS places windows.
enum Place: String, CaseIterable {
    case left = "Left half", right = "Right half", top = "Top half", bottom = "Bottom half"
    case topLeft = "Top left quarter", topRight = "Top right quarter", bottomLeft = "Bottom left quarter", bottomRight = "Bottom right quarter"
    case firstThird = "First third", middleThird = "Middle third", lastThird = "Last third", firstTwoThirds = "First two thirds", lastTwoThirds = "Last two thirds"
    case firstFourth = "First fourth", secondFourth = "Second fourth", thirdFourth = "Third fourth", lastFourth = "Last fourth"
    case topLeftSixth = "Top left sixth", topMiddleSixth = "Top middle sixth", topRightSixth = "Top right sixth"
    case bottomLeftSixth = "Bottom left sixth", bottomMiddleSixth = "Bottom middle sixth", bottomRightSixth = "Bottom right sixth"
    case maximize = "Maximize window", tall = "Maximize height", wide = "Maximize width", almost = "Almost maximize", reasonable = "Reasonable size", center = "Center window"
    case larger = "Make window larger", smaller = "Make window smaller"
    case up = "Move window up", down = "Move window down", moveLeft = "Move window left", moveRight = "Move window right"
    case nextScreen = "Move to next display", previousScreen = "Move to previous display", restore = "Restore window"

    var symbol: String {
        switch self {
        case .left, .firstThird, .firstTwoThirds, .firstFourth: return "rectangle.lefthalf.filled"
        case .right, .lastThird, .lastTwoThirds, .lastFourth: return "rectangle.righthalf.filled"
        case .top: return "rectangle.tophalf.filled"
        case .bottom: return "rectangle.bottomhalf.filled"
        case .topLeft, .topLeftSixth, .topMiddleSixth: return "rectangle.inset.topleft.filled"
        case .topRight, .topRightSixth: return "rectangle.inset.topright.filled"
        case .bottomLeft, .bottomLeftSixth, .bottomMiddleSixth: return "rectangle.inset.bottomleft.filled"
        case .bottomRight, .bottomRightSixth: return "rectangle.inset.bottomright.filled"
        case .middleThird, .secondFourth, .thirdFourth, .center, .almost, .reasonable: return "rectangle.center.inset.filled"
        case .maximize: return "rectangle.fill"
        case .tall: return "arrow.up.and.down.square"
        case .wide: return "arrow.left.and.right.square"
        case .larger: return "plus.rectangle"
        case .smaller: return "minus.rectangle"
        case .up: return "arrow.up"
        case .down: return "arrow.down"
        case .moveLeft: return "arrow.left"
        case .moveRight: return "arrow.right"
        case .nextScreen, .previousScreen: return "display.2"
        case .restore: return "arrow.uturn.backward"
        }
    }

    /// Control-Option with the arrows or Return, when switched on in settings.
    static let keys: [(Shortcut, Place)] = [(123, .left), (124, .right), (126, .top), (125, .bottom), (36, .maximize)].map { code, place in
        (Shortcut(keyCode: code, modifiers: Shortcut.standard.modifiers, label: ""), place)
    }

    /// Places that line up with the edges, which is where a gap makes sense.
    var tiles: Bool {
        switch self {
        case .tall, .wide, .almost, .reasonable, .center, .larger, .smaller, .up, .down, .moveLeft, .moveRight, .nextScreen, .previousScreen, .restore: return false
        default: return true
        }
    }

    /// `next` is the display to move to, or the same one when there's no other.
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
        case .firstTwoThirds: return part(0, 0, 2 / 3, 1)
        case .lastTwoThirds: return part(1 / 3, 0, 2 / 3, 1)
        case .firstFourth: return part(0, 0, 0.25, 1)
        case .secondFourth: return part(0.25, 0, 0.25, 1)
        case .thirdFourth: return part(0.5, 0, 0.25, 1)
        case .lastFourth: return part(0.75, 0, 0.25, 1)
        case .topLeftSixth: return part(0, 0, 1 / 3, 0.5)
        case .topMiddleSixth: return part(1 / 3, 0, 1 / 3, 0.5)
        case .topRightSixth: return part(2 / 3, 0, 1 / 3, 0.5)
        case .bottomLeftSixth: return part(0, 0.5, 1 / 3, 0.5)
        case .bottomMiddleSixth: return part(1 / 3, 0.5, 1 / 3, 0.5)
        case .bottomRightSixth: return part(2 / 3, 0.5, 1 / 3, 0.5)
        case .maximize: return s
        case .tall: return CGRect(x: window.minX, y: s.minY, width: window.width, height: s.height)
        case .wide: return CGRect(x: s.minX, y: window.minY, width: s.width, height: window.height)
        case .almost: return part(0.05, 0.05, 0.9, 0.9)
        case .reasonable: return fit(CGSize(width: min(1025, s.width * 0.6), height: min(900, s.height * 0.6)), in: s)
        case .larger, .smaller:
            let by: CGFloat = self == .larger ? 60 : -60
            let new = window.insetBy(dx: -by / 2, dy: -by / 2)
            return new.width < 200 || new.height < 150 ? window : new.intersection(s).isNull ? window : new.intersection(s)
        case .up, .down, .moveLeft, .moveRight:
            let moved = window.offsetBy(dx: self == .moveLeft ? -60 : self == .moveRight ? 60 : 0, dy: self == .up ? -60 : self == .down ? 60 : 0)
            // Stops at the edges.
            return CGRect(x: max(s.minX, min(moved.minX, s.maxX - moved.width)), y: max(s.minY, min(moved.minY, s.maxY - moved.height)), width: moved.width, height: moved.height)
        case .restore: return window
        case .center: return fit(window.size, in: s)
        case .nextScreen, .previousScreen: return fit(window.size, in: next)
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
        guard let window = focusedWindow(), let frame = frame(of: window), let primary = NSScreen.screens.first else { return NSSound.beep() }
        let screens = NSScreen.screens.map { screen in
            let v = screen.visibleFrame
            return CGRect(x: v.minX, y: primary.frame.maxY - v.maxY, width: v.width, height: v.height)
        }
        func shared(_ s: CGRect) -> CGFloat { let both = s.intersection(frame); return both.isNull ? 0 : both.width * both.height }
        let here = screens.indices.max { shared(screens[$0]) < shared(screens[$1]) } ?? 0
        let next = screens[(here + (place == .previousScreen ? screens.count - 1 : 1)) % screens.count]
        let gap = place.tiles ? CGFloat(Prefs.shared.windowGap) : 0
        // Some windows settle late or a few points off, which doesn't mean you moved them.
        func close(_ a: CGRect, _ b: CGRect) -> Bool { max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.maxX - b.maxX), abs(a.maxY - b.maxY)) < 25 }
        var goal = place.frame(frame, in: screens[here].insetBy(dx: gap / 2, dy: gap / 2), next: next).insetBy(dx: gap / 2, dy: gap / 2)
        if place == .restore {
            guard let before, CFEqual(before.window, window) else { return NSSound.beep() }
            goal = before.frame
        } else if let last = before, CFEqual(last.window, window), close(frame, last.goal) || close(frame, last.after) {
            before?.goal = goal
        } else { before = (window, frame, goal, goal) }
        var origin = goal.origin, size = goal.size
        guard let position = AXValueCreate(.cgPoint, &origin), let extent = AXValueCreate(.cgSize, &size) else { return }
        // Size, place, size: a window near an edge refuses to grow until it has moved.
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
        let moved = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
        if moved != .success { NSSound.beep() } // full screen windows can't move
        // Apps can settle for a slightly different size, so remember where it really ended up.
        before?.after = Self.frame(of: window) ?? goal
    }

    /// Where the last window was before you started moving it.
    private static var before: (window: AXUIElement, frame: CGRect, goal: CGRect, after: CGRect)?

    private static func focusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current else { return nil }
        let target = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(target, 1) // an app that hangs shouldn't hang this one
        var found: CFTypeRef?
        guard AXUIElementCopyAttributeValue(target, kAXFocusedWindowAttribute as CFString, &found) == .success, let found,
              CFGetTypeID(found) == AXUIElementGetTypeID() else { return nil }
        let window = found as! AXUIElement
        AXUIElementSetMessagingTimeout(window, 1)
        return window
    }

    static func toggleFullScreen() {
        guard isAllowed else { return ask() }
        guard let window = focusedWindow() else { return NSSound.beep() }
        let isFull = value(window, "AXFullScreen") as? Bool == true
        AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, !isFull as CFBoolean)
    }

    static func minimize() {
        guard isAllowed else { return ask() }
        guard let window = focusedWindow() else { return NSSound.beep() }
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
    }

    // MARK: Windows and menus of other apps

    /// Something in another app: a window or a menu item.
    struct Element: @unchecked Sendable {
        let raw: AXUIElement
        var pid: pid_t
        var title: String
        var path: String
    }

    private nonisolated static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var found: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &found) == .success ? found : nil
    }

    /// Every open window, app by app.
    nonisolated static func windows(of apps: [(pid: pid_t, name: String)]) -> [Element] {
        apps.flatMap { app -> [Element] in
            let target = AXUIElementCreateApplication(app.pid)
            AXUIElementSetMessagingTimeout(target, 0.3)
            return ((value(target, kAXWindowsAttribute) as? [AXUIElement]) ?? []).compactMap { window in
                guard value(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole else { return nil }
                let title = value(window, kAXTitleAttribute) as? String ?? ""
                return Element(raw: window, pid: app.pid, title: title.isEmpty ? app.name : title, path: app.name)
            }
        }
    }

    static func focus(_ window: Element) {
        if value(window.raw, kAXMinimizedAttribute) as? Bool == true { AXUIElementSetAttributeValue(window.raw, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        AXUIElementSetAttributeValue(window.raw, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(window.raw, kAXRaiseAction as CFString)
        NSRunningApplication(processIdentifier: window.pid)?.activate()
    }

    static func close(_ window: Element) {
        guard let button = value(window.raw, kAXCloseButtonAttribute), CFGetTypeID(button) == AXUIElementGetTypeID() else { return NSSound.beep() }
        AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
    }

    /// Menu items you can choose right now, with the menus that lead to them.
    nonisolated static func menuItems(of pid: pid_t) -> [Element] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard let bar = value(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        var all: [Element] = []
        let end = Date.now.addingTimeInterval(4) // some apps have thousands
        func walk(_ element: AXUIElement, _ path: [String], _ depth: Int) {
            guard depth < 6, all.count < 1500, Date.now < end else { return }
            for item in (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                let title = value(item, kAXTitleAttribute) as? String ?? ""
                let inside = (value(item, kAXChildrenAttribute) as? [AXUIElement]) ?? []
                if !inside.isEmpty { inside.forEach { walk($0, title.isEmpty ? path : path + [title], depth + 1) } }
                else if !title.isEmpty, value(item, kAXEnabledAttribute) as? Bool == true { all.append(Element(raw: item, pid: pid, title: title, path: path.joined(separator: " > "))) }
            }
        }
        // The first menu is the Apple menu, the same in every app.
        for menu in ((value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement]) ?? []).dropFirst() {
            let title = value(menu, kAXTitleAttribute) as? String ?? ""
            ((value(menu, kAXChildrenAttribute) as? [AXUIElement]) ?? []).forEach { walk($0, [title], 1) }
        }
        return all
    }

    static func press(_ item: Element) { if AXUIElementPerformAction(item.raw, kAXPressAction as CFString) != .success { NSSound.beep() } }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, extent: CFTypeRef?, origin = CGPoint.zero, size = CGSize.zero
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &extent) == .success,
              let position, let extent, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Presses Command-V in the app you were using.
    static func paste() { press(9, .maskCommand) }

    static func press(_ key: CGKeyCode, _ flags: CGEventFlags = [], times: Int = 1) {
        guard isAllowed, times > 0 else { return }
        let source = CGEventSource(stateID: .combinedSessionState)
        for _ in 0..<times {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
                event?.flags = flags
                event?.post(tap: .cghidEventTap)
            }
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
