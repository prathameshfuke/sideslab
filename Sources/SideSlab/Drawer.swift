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

/// Owns the windows, the swipe and the spring. The views only read from it.
@MainActor
final class Drawer: NSObject, ObservableObject {
    @Published private(set) var progress: CGFloat = 0
    @Published private(set) var height: CGFloat = Tab.claude.height
    @Published private(set) var tab: Tab = .claude
    @Published private(set) var side: Side
    @Published private(set) var topInset: CGFloat = 0

    private let panel = EdgePanel()
    /// Invisible sliver on the screen edge. It receives the opening swipe, so no permission is needed.
    private let strip = EdgePanel()

    private var open = Spring(0)
    private var tall = Spring(Tab.claude.height)
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var nextSide: Side?
    private var monitors: [Any] = []
    private var toggleKey: HotKey?
    private var escapeKey: HotKey?

    private enum Gesture { case none, undecided(CGFloat, CGFloat), tracking, rejected }
    private var gesture = Gesture.none
    private var swallowMomentum = false
    private var swipeVelocity: CGFloat = 0
    private var lastSwipe: TimeInterval = 0

    override init() {
        side = Side(rawValue: UserDefaults.standard.string(forKey: "side") ?? "") ?? .left
        super.init()

        let host = NSHostingView(rootView: NotchView(drawer: self))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host
        // Setting this explicitly makes a fully clear window receive events.
        strip.ignoresMouseEvents = false

        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            return MainActor.assumeIsolated { self.handle(event) } ? nil : event
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        } as Any)
        NotificationCenter.default.addObserver(
            self, selector: #selector(place), name: NSApplication.didChangeScreenParametersNotification, object: nil)

        toggleKey = HotKey(.toggle) { [weak self] in self?.toggle() }
        place()
        strip.orderFrontRegardless()
    }

    // MARK: Actions

    func show(focus: Bool = false) {
        nextSide = nil
        settle(1)
        if focus { panel.makeKeyAndOrderFront(nil) }
    }

    func close() {
        guard open.target != 0 || progress > 0 else { return }
        settle(0)
    }

    func toggle() { open.target == 1 ? close() : show(focus: true) }

    func select(_ tab: Tab) {
        self.tab = tab
        tall.target = tab.height
        animate()
    }

    func move(to side: Side) {
        guard side != self.side else { return }
        nextSide = side
        settle(0)
    }

    // MARK: Layout

    @objc private func place() {
        // ponytail: primary display only, one strip per NSScreen when multi-monitor matters.
        guard let screen = NSScreen.screens.first else { return }
        let f = screen.frame
        topInset = side == .top ? screen.safeAreaInsets.top : 0
        let spare: CGFloat = 24 // room for spring overshoot
        let ears = NotchShape.ear * 2 + 4
        let w = NotchView.width, h = Tab.maxHeight + topInset

        switch side {
        case .left, .right:
            let size = CGSize(width: w + spare, height: h + ears)
            let x = side == .left ? f.minX : f.maxX - size.width
            panel.setFrame(CGRect(origin: CGPoint(x: x, y: f.midY - size.height / 2), size: size), display: true)
            let reach = f.height * 0.6
            strip.setFrame(CGRect(x: side == .left ? f.minX : f.maxX - 3, y: f.midY - reach / 2, width: 3, height: reach), display: true)
        case .top, .bottom:
            let size = CGSize(width: w + ears, height: h + spare)
            let y = side == .top ? f.maxY - size.height : screen.visibleFrame.minY
            panel.setFrame(CGRect(origin: CGPoint(x: f.midX - size.width / 2, y: y), size: size), display: true)
            strip.setFrame(CGRect(x: f.midX - w / 2, y: side == .top ? f.maxY - 3 : f.minY, width: w, height: 3), display: true)
        }
    }

    // MARK: Animation

    private func settle(_ target: CGFloat) {
        open.target = target
        escapeKey = target == 1 ? (escapeKey ?? HotKey(.escape) { [weak self] in self?.close() }) : nil
        animate()
    }

    private func animate() {
        if open.target == 1 { panel.orderFrontRegardless() }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            open.snap(to: open.target)
            tall.snap(to: tall.target)
            publish()
            finish()
            return
        }
        guard link == nil else { return }
        guard progress > 0 || open.target > 0 else {
            tall.snap(to: tall.target)
            publish()
            finish()
            return
        }
        lastFrame = 0
        link = panel.contentView?.displayLink(target: self, selector: #selector(frame(_:)))
        link?.add(to: .main, forMode: .common)
    }

    @objc private func frame(_ link: CADisplayLink) {
        let dt = lastFrame == 0 ? 1.0 / 120 : link.timestamp - lastFrame
        lastFrame = link.timestamp
        var openDone = true
        if case .tracking = gesture {} else { openDone = open.step(dt, tolerance: 0.001) }
        let tallDone = tall.step(dt, tolerance: 0.1)
        publish()
        if openDone && tallDone { finish() }
    }

    private func publish() {
        progress = open.value
        height = tall.value
    }

    private func finish() {
        link?.invalidate()
        link = nil
        guard case .tracking = gesture else {
            guard open.target == 0 else { return }
            panel.orderOut(nil)
            if let side = nextSide {
                nextSide = nil
                self.side = side
                UserDefaults.standard.set(side.rawValue, forKey: "side")
                place()
                settle(1)
            }
            return
        }
    }

    // MARK: Swipe

    /// Returns true when the event belongs to the notch and nothing else should see it.
    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === strip || event.window === panel, event.hasPreciseScrollingDeltas else { return false }
        if !event.momentumPhase.isEmpty { return swallowMomentum }

        // Undo natural scrolling so the numbers describe the fingers, not the content.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let dx = event.scrollingDeltaX * sign, dy = event.scrollingDeltaY * sign

        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            gesture = .undecided(0, 0)
            swallowMomentum = false
        }
        if event.phase.contains(.began) || event.phase.contains(.changed) { track(dx, dy, at: event.timestamp) }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            let wasTracking: Bool
            if case .tracking = gesture { wasTracking = true } else { wasTracking = false }
            gesture = .none
            if wasTracking {
                // Fingers that rested before lifting carry no speed.
                open.velocity = event.timestamp - lastSwipe > 0.1 ? 0 : swipeVelocity
                settle(Swipe.target(progress: open.value, velocity: open.velocity))
            }
            return wasTracking
        }
        if case .tracking = gesture { return true }
        return false
    }

    private func track(_ dx: CGFloat, _ dy: CGFloat, at time: TimeInterval) {
        switch gesture {
        case .none, .rejected:
            return
        case let .undecided(x, y):
            let x = x + dx, y = y + dy
            let along = side.isVertical ? abs(x) : abs(y), across = side.isVertical ? abs(y) : abs(x)
            guard max(along, across) > 3 else { gesture = .undecided(x, y); return }
            guard along > across else { gesture = .rejected; return }
            gesture = .tracking
            swallowMomentum = true
            nextSide = nil
            open.velocity = 0
            swipeVelocity = 0
            lastSwipe = time
            panel.orderFrontRegardless()
            drag(by: Swipe.opening(side, dx: x, dy: y))
        case .tracking:
            let moved = Swipe.opening(side, dx: dx, dy: dy)
            let dt = max(time - lastSwipe, 1.0 / 240)
            swipeVelocity = 0.4 * swipeVelocity + 0.6 * (moved / travel) / dt
            lastSwipe = time
            drag(by: moved)
        }
    }

    /// Finger distance for a full open.
    private var travel: CGFloat { (side.isVertical ? NotchView.width : height + topInset) * 0.7 }

    private func drag(by distance: CGFloat) {
        open.value = Swipe.drag(open.value, by: distance / travel)
        publish()
    }
}
