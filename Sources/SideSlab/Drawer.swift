import AppKit
import SwiftUI

final class EdgePanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }

    // Let the panel sit over the menu bar when it opens from the top.
    override func constrainFrameRect(_ rect: NSRect, to screen: NSScreen?) -> NSRect { rect }
}

/// Reacts to the first click. By default macOS spends it on activating the window.
private final class ClickThroughView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the windows, the swipe and the springs. The views only read from it.
@MainActor
final class Drawer: NSObject, ObservableObject {
    /// Everything that moves, published together so each frame redraws once.
    struct Pose: Equatable { var progress: CGFloat = 0; var spread: CGFloat = 0; var height: CGFloat }
    @Published private(set) var pose: Pose
    @Published private(set) var tab: Tab
    /// 1 when the last tab change went right, -1 when it went left.
    @Published private(set) var direction: CGFloat = 1
    @Published private(set) var side: Side
    @Published private(set) var topInset: CGFloat = 0
    /// False when another app owns the chosen shortcut.
    @Published private(set) var shortcutWorks = true
    @Published private(set) var findShortcutWorks = true

    /// Called when the notch opens, closes or changes tab.
    var onChange: ((_ isOpen: Bool, _ tab: Tab) -> Void)?
    /// Files dropped on the screen edge itself.
    var onDrop: ([URL]) -> Bool = { _ in false }
    /// Keys pressed while searching. True when Find used them.
    var onFind: (NSEvent) -> Bool = { _ in false }
    /// Esc inside Find steps back first. True when there was somewhere to go.
    var onBack: () -> Bool = { false }
    /// A command's own shortcut.
    var onCommand: (String) -> Void = { _ in }
    /// Commands whose shortcut belongs to another app.
    private(set) var failedKeys: Set<String> = []
    var isOpen: Bool { open.target == 1 }

    private var progress: CGFloat { pose.progress }
    private let prefs = Prefs.shared
    private var panel = EdgePanel()
    /// Invisible slivers on the screen edges. They receive the opening swipe, so no permission is needed.
    private var strips: [EdgePanel] = []
    private var screen: NSScreen?

    private var open = Spring(0)
    private var wide = Spring(0)
    private var tall: Spring
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var nextSide: Side?
    /// Open on its own accord. It leaves by itself and doesn't take the Esc key from the app you're in.
    private var peeking = false
    private var monitors: [Any] = []
    private var toggleKey: HotKey?
    private var findKey: HotKey?
    private var windowKeys: [HotKey] = []
    private var commandKeys: [HotKey] = []
    private var escapeKey: HotKey?

    private enum Gesture { case none, undecided(CGFloat, CGFloat), tracking, rejected }
    private var gesture = Gesture.none
    private var swallowMomentum = false
    private var swipeVelocity: CGFloat = 0
    private var lastSwipe: TimeInterval = 0
    private var wasPastHalf = false

    private var isTracking: Bool {
        if case .tracking = gesture { return true }
        return false
    }

    init(content: (Drawer) -> some View) {
        let shown = Prefs.shared.tabs
        let first = shown.contains(Prefs.shared.lastTab) ? Prefs.shared.lastTab : shown.first ?? .claude
        tab = first
        pose = Pose(height: first.height)
        tall = Spring(first.height)
        side = Prefs.shared.side
        super.init()

        let host = ClickThroughView(rootView: content(self))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host

        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            return MainActor.assumeIsolated { self.handle(event) } ? nil : event
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return MainActor.assumeIsolated { self.handleKey(event) } ? nil : event
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        } as Any)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)

        applyShortcut()
        screensChanged()
    }

    // MARK: Actions

    /// Slides out without taking the keyboard, then leaves after a few seconds unless the pointer is on it.
    func peek(_ tab: Tab) {
        guard !isOpen, !isTracking, !prefs.isHidden(tab) else { return }
        select(tab)
        show()
        peeking = true
        escapeKey = nil
        Task { [weak self] in
            repeat { try? await Task.sleep(for: .seconds(8)) } while self?.isHovered == true
            if self?.peeking == true { self?.close() }
        }
    }

    private var isHovered: Bool { peeking && NSMouseInRect(NSEvent.mouseLocation, panel.frame, false) }

    func show(focus: Bool = false) {
        peeking = false
        nextSide = nil
        if progress == 0 { place(on: Self.pointerScreen) }
        settle(1)
        if focus { panel.makeKeyAndOrderFront(nil) }
    }

    func close() {
        guard isOpen || progress > 0 else { return }
        peeking = false
        settle(0)
    }

    func close(then action: @escaping () -> Void) {
        guard isOpen || progress > 0 else { return action() }
        close()
        // The keyboard is already back with the app underneath, so there's no need to wait for the animation.
        Task {
            try? await Task.sleep(for: .milliseconds(30))
            action()
        }
    }

    private func escape() { if tab != .find || !onBack() { close() } }

    func toggle() { isOpen ? close() : show(focus: true) }

    private func toggleFind() {
        if isOpen, tab == .find { return close() }
        select(.find)
        show(focus: true)
    }

    func select(_ tab: Tab) {
        guard tab != self.tab else { return }
        direction = tab.rawValue > self.tab.rawValue ? 1 : -1
        withAnimation(Self.reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.26, bounce: 0.15)) {
            self.tab = tab
        }
        // Not Find, which would take the keyboard as the app launches.
        if tab != .find { prefs.lastTab = tab }
        tall.target = tab.height
        animate()
        if isOpen, tab == .find { panel.makeKeyAndOrderFront(nil) }
        onChange?(isOpen, tab)
    }

    /// Moves to the side in settings, closing on the old one first.
    func applySide() {
        guard prefs.side != side else { return }
        nextSide = prefs.side
        settle(0)
    }

    func applyShortcut() {
        // Release the old one first, or re-registering the same keys fails.
        pauseShortcut()
        if prefs.shortcut != .none { toggleKey = HotKey(prefs.shortcut) { [weak self] in self?.toggle() } }
        shortcutWorks = toggleKey != nil || prefs.shortcut == .none
        let finds = prefs.findShortcut != .none && !prefs.isHidden(.find)
        if finds { findKey = HotKey(prefs.findShortcut) { [weak self] in self?.toggleFind() } }
        findShortcutWorks = findKey != nil || !finds
        failedKeys = []
        for (id, text) in prefs.commandKeys {
            guard let shortcut = Shortcut(rawValue: text) else { continue }
            if let key = HotKey(shortcut, action: { [weak self] in self?.onCommand(id) }) { commandKeys.append(key) } else { failedKeys.insert(id) }
        }
        if prefs.windowKeys { windowKeys = Place.keys.compactMap { shortcut, place in HotKey(shortcut) { Desk.move(place) } } }
    }

    /// Lets the recorder see the current shortcut instead of triggering it.
    func pauseShortcut() {
        toggleKey = nil
        findKey = nil
        windowKeys = []
        commandKeys = []
    }

    func applyTabs() {
        if !prefs.tabs.contains(tab), let first = prefs.tabs.first { select(first) }
        applyShortcut()
    }

    // MARK: Layout

    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private static var pointerScreen: NSScreen? {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.screens.first
    }

    @objc private func screensChanged() {
        strips.forEach { $0.orderOut(nil) }
        strips = NSScreen.screens.compactMap { screen in
            // An edge shared with another display would trap clicks between the two.
            let outside = Self.stripFrame(side, screen.frame).offsetBy(
                dx: side == .left ? -4 : side == .right ? 4 : 0, dy: side == .top ? 4 : side == .bottom ? -4 : 0)
            guard !NSScreen.screens.contains(where: { $0 !== screen && $0.frame.intersects(outside) }) else { return nil }
            let strip = EdgePanel()
            // Setting this explicitly makes a fully clear window receive events.
            strip.ignoresMouseEvents = false
            let edge = EdgeView(frame: .zero)
            edge.onDrag = { [weak self] in
                guard let self, !self.prefs.isHidden(.shelf) else { return false }
                self.select(.shelf)
                self.show()
                return true
            }
            edge.onDrop = { [weak self] in self?.onDrop($0) ?? false }
            strip.contentView = edge
            strip.setFrame(Self.stripFrame(side, screen.frame), display: false)
            strip.orderFrontRegardless()
            return strip
        }
        place(on: screen.flatMap { NSScreen.screens.contains($0) ? $0 : nil } ?? NSScreen.screens.first)
    }

    private static func stripFrame(_ side: Side, _ f: CGRect) -> CGRect {
        let reach = side.isVertical ? f.height * 0.6 : NotchView.width
        switch side {
        case .left: return CGRect(x: f.minX, y: f.midY - reach / 2, width: 3, height: reach)
        case .right: return CGRect(x: f.maxX - 3, y: f.midY - reach / 2, width: 3, height: reach)
        case .top: return CGRect(x: f.midX - reach / 2, y: f.maxY - 3, width: reach, height: 3)
        case .bottom: return CGRect(x: f.midX - reach / 2, y: f.minY, width: reach, height: 3)
        }
    }

    private func place(on screen: NSScreen?) {
        guard let screen else { return }
        self.screen = screen
        let f = screen.frame
        topInset = side == .top ? screen.safeAreaInsets.top : 0
        let spare: CGFloat = 70 // room for the bounciest overshoot
        let w = NotchView.width, h = Tab.maxHeight + topInset
        switch side {
        case .left, .right:
            let size = CGSize(width: w + spare, height: h + spare)
            let x = side == .left ? f.minX : f.maxX - size.width
            panel.setFrame(CGRect(origin: CGPoint(x: x, y: f.midY - size.height / 2), size: size), display: true)
        case .top, .bottom:
            let size = CGSize(width: w + spare, height: h + spare)
            let y = side == .top ? f.maxY - size.height : screen.visibleFrame.minY
            panel.setFrame(CGRect(origin: CGPoint(x: f.midX - size.width / 2, y: y), size: size), display: true)
        }
    }

    // MARK: Animation

    private func settle(_ target: CGFloat) {
        let changed = open.target != target
        open.target = target
        wide.target = target
        if target == 0, panel.isKeyWindow {
            // Leaving and returning in the same frame hands the keyboard back at once, while the notch still slides away.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        let style = prefs.motion
        style.tune(open: &open, wide: &wide, closing: target == 0)
        tall.tune(stiffness: style.stiffness, ratio: max(0.7, style.dampingRatio))
        escapeKey = target == 1 ? (escapeKey ?? HotKey.escape { [weak self] in self?.escape() }) : nil
        animate()
        if changed, target == 1, tab == .find { panel.makeKeyAndOrderFront(nil) }
        if changed { onChange?(target == 1, tab) }
    }

    private func animate() {
        if isOpen || isTracking { panel.orderFrontRegardless() }
        if Self.reduceMotion, !isTracking {
            open.snap(to: open.target)
            wide.snap(to: wide.target)
            tall.snap(to: tall.target)
            publish()
            finish()
            return
        }
        guard link == nil else { return }
        guard progress > 0 || isOpen || isTracking else {
            tall.snap(to: tall.target)
            publish()
            finish()
            return
        }
        lastFrame = 0
        link = panel.contentView?.displayLink(target: self, selector: #selector(frame(_:)))
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link?.add(to: .main, forMode: .common)
    }

    @objc private func frame(_ link: CADisplayLink) {
        let dt = lastFrame == 0 ? 1.0 / 120 : link.timestamp - lastFrame
        lastFrame = link.timestamp
        var done = true
        if isTracking {
            wide.target = min(1, open.value)
            done = false
        } else {
            done = open.step(dt, tolerance: 0.001)
            if open.target == 0, open.value <= 0.002 {
                open.snap(to: 0)
                wide.snap(to: 0)
                done = true
            }
        }
        let wideDone = wide.step(dt, tolerance: 0.001)
        let tallDone = tall.step(dt, tolerance: 0.1)
        publish()
        if done && wideDone && tallDone { finish() }
    }

    private func publish() {
        let next = Pose(progress: open.value, spread: wide.value, height: tall.value)
        if next != pose { pose = next }
    }

    private func finish() {
        link?.invalidate()
        link = nil
        guard !isTracking, open.target == 0 else { return }
        if panel.isVisible { renewPanel() }
        if let side = nextSide {
            nextSide = nil
            self.side = side
            screensChanged()
            settle(1)
        }
    }

    /// Hides the notch and gets a new window ready for the next opening.
    /// If any full-screen app closes while a window is hidden, macOS drops that window from every full-screen space
    /// for good. A window that has never been shown joins them all when it opens.
    private func renewPanel() {
        let old = panel, content = old.contentView
        old.orderOut(nil)
        old.contentView = nil
        panel = EdgePanel()
        panel.setFrame(old.frame, display: false)
        panel.contentView = content
        old.close()
    }

    // MARK: Keyboard

    /// Number keys and arrows change tabs, unless someone is typing in the notch.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard event.window === panel else { return false }
        let tabs = prefs.tabs, typing = panel.firstResponder as? NSTextView
        // Command and a number works everywhere, even while typing.
        if event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           let n = Int(event.charactersIgnoringModifiers ?? ""), tabs.indices.contains(n - 1) {
            select(tabs[n - 1])
            return true
        }
        // Return and arrows belong to the input method while it's composing a character.
        if tab == .find, typing?.hasMarkedText() != true, onFind(event) { return true }
        guard typing == nil, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        if let n = Int(event.charactersIgnoringModifiers ?? ""), tabs.indices.contains(n - 1) {
            select(tabs[n - 1])
            return true
        }
        guard event.keyCode == 123 || event.keyCode == 124, let i = tabs.firstIndex(of: tab) else { return false }
        let next = i + (event.keyCode == 124 ? 1 : -1)
        if tabs.indices.contains(next) { select(tabs[next]) }
        return true
    }

    // MARK: Swipe

    /// Returns true when the event belongs to the notch and nothing else should see it.
    private func handle(_ event: NSEvent) -> Bool {
        let strip = strips.first { $0 === event.window }
        guard strip != nil || event.window === panel, event.hasPreciseScrollingDeltas else { return false }
        if !event.momentumPhase.isEmpty { return swallowMomentum }

        // Undo natural scrolling so the numbers describe the fingers, not the content.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let dx = event.scrollingDeltaX * sign, dy = event.scrollingDeltaY * sign

        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            gesture = .undecided(0, 0)
            swallowMomentum = false
            if strip != nil, progress == 0 { place(on: Self.pointerScreen) }
        }
        if event.phase.contains(.began) || event.phase.contains(.changed) { track(dx, dy, at: event.timestamp) }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            let wasTracking = isTracking
            gesture = .none
            if wasTracking {
                // Fingers that rested before lifting carry no speed.
                open.velocity = event.timestamp - lastSwipe > 0.1 ? 0 : swipeVelocity
                settle(Swipe.target(progress: open.value, velocity: open.velocity))
            }
            return wasTracking
        }
        return isTracking
    }

    private func track(_ dx: CGFloat, _ dy: CGFloat, at time: TimeInterval) {
        switch gesture {
        case .none, .rejected:
            return
        case let .undecided(x, y):
            let x = x + dx, y = y + dy
            let along = side.isVertical ? abs(x) : abs(y), across = side.isVertical ? abs(y) : abs(x)
            guard max(along, across) > 3 else { gesture = .undecided(x, y); return }
            // From the top or bottom, an open notch is closed by Escape or a click outside, so lists can still scroll.
            guard along > across, side.isVertical || !isOpen || Swipe.opening(side, dx: x, dy: y) < 0 && !tab.scrolls
            else { gesture = .rejected; return }
            gesture = .tracking
            swallowMomentum = true
            nextSide = nil
            peeking = false
            open.velocity = 0
            swipeVelocity = 0
            lastSwipe = time
            wasPastHalf = open.value > 0.5
            drag(by: Swipe.opening(side, dx: x, dy: y))
            animate()
        case .tracking:
            let moved = Swipe.opening(side, dx: dx, dy: dy)
            let dt = max(time - lastSwipe, 1.0 / 240)
            swipeVelocity = 0.4 * swipeVelocity + 0.6 * (moved / travel) / dt
            lastSwipe = time
            drag(by: moved)
        }
    }

    /// Finger distance for a full open.
    private var travel: CGFloat {
        (side.isVertical ? NotchView.width : pose.height + topInset) * 0.7 / min(2, max(0.5, prefs.sensitivity))
    }

    private func drag(by distance: CGFloat) {
        open.value = Swipe.drag(open.value, by: distance / travel)
        let pastHalf = open.value > 0.5
        if pastHalf != wasPastHalf {
            wasPastHalf = pastHalf
            if prefs.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }
    }
}
