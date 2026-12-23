import AppKit
import SwiftUI

/// Creates everything and decides when each tab refreshes.
@MainActor
final class AppModel {
    let claude = ClaudeStore()
    let approvals = Approvals()
    let github = GitHubStore()
    let local = LocalStore()
    let calendar = CalendarStore()
    let timer = FocusTimer()
    let awake = KeepAwake()
    let music = MusicStore()
    let clipboard = ClipboardStore()
    let shelf = ShelfStore()
    let mac = MacStore()
    let find = FindStore()
    private(set) lazy var expander = Expander(clipboard)
    private(set) var drawer: Drawer?

    private var settings: NSWindow?
    private var closing: NSObjectProtocol?
    private var tick: Timer?
    private var beat = 0
    /// Something needed you during a call or full screen, so slide out afterwards.
    private var held = false

    func start() {
        let drawer = Drawer { NotchView(drawer: $0, model: self) }
        self.drawer = drawer
        drawer.onChange = { [weak self] isOpen, tab in
            self?.github.isVisible = isOpen && tab == .github
            if isOpen { self?.refresh(tab) } else { self?.tidy() }
        }
        drawer.onDrop = { [weak self] in self?.shelf.add($0) ?? false }
        find.model = self
        drawer.onFind = { [weak self] in self?.find.handle($0) ?? false }
        drawer.onBack = { [weak self] in self?.find.back() ?? false }
        drawer.onCommand = { [weak self] in self?.find.run(id: $0) }
        claude.onNeed = { [weak self] in self?.slideOut() }
        claude.asking = { [weak self] in Set(self?.approvals.waiting.map(\.session) ?? []) }
        approvals.onAsk = { [weak self] ask in
            if Prefs.shared.alertAgents { Notifier.post("Allow \(ask.tool)?", "An agent in \(ask.folder) is asking. Open SideSlab to see exactly what it wants to do.") }
            self?.slideOut()
        }
        if Approvals.isOn { approvals.start() }
        clipboard.apply()
        expander.apply()

        let tick = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        tick.tolerance = 1
        RunLoop.main.add(tick, forMode: .common)
        self.tick = tick

        warmUp()

        // Open once at launch so it's obvious the app is running.
        if CommandLine.arguments.contains(Updates.quietly) {
            Notifier.post("SideSlab updated", "You now have version \(Updates.current).", link: Updates.page.absoluteString, quiet: true)
        } else { drawer.show() }
        if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            openSettings()
        }
    }

    /// The first text field in an app makes macOS load a lot, which would freeze Find halfway through its first opening.
    /// Drawing it once in a window nobody sees gets that over with at launch.
    private func warmUp() {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 320, height: 240), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let page = NSHostingView(rootView: FindPage(store: find))
        window.contentView = page
        page.layoutSubtreeIfNeeded()
        func field(in view: NSView) -> NSTextField? { view as? NSTextField ?? view.subviews.lazy.compactMap(field).first }
        window.makeFirstResponder(field(in: page))
        _ = NSTextInputContext.current
        window.makeFirstResponder(nil)
        window.contentView = nil
    }

    private func slideOut() {
        guard Prefs.shared.popAgents else { return }
        held = Quiet.isOn
        if !held { drawer?.peek(.claude) }
    }

    private func refresh(_ tab: Tab) {
        switch tab {
        case .claude: Task { await claude.refreshAgents() }; Task { await claude.refreshUsage() }
        case .github: Task { await github.refresh(olderThan: 20); await github.loadJobs() }; Task { await local.refresh() }
        case .day: calendar.refresh()
        case .music: Task { await music.refresh() }
        case .clipboard: break
        case .shelf: shelf.refresh()
        case .mac: Task { await local.refreshPorts() }
        case .find: find.open()
        }
    }

    /// Hands freed memory back to macOS once the notch has closed.
    private func tidy() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard self?.drawer?.isOpen == false else { return }
            self?.find.leave()
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    /// Whether a restart would go unnoticed: you're away, and nothing here is open, running or waiting.
    private var isFree: Bool {
        let any = CGEventType(rawValue: ~0)!
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any) > 300
            && drawer?.isOpen == false && approvals.waiting.isEmpty && !awake.isOn && timer.ends == nil && timer.paused == nil
            && !Quiet.isMicInUse && !NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
    }

    private func poll() {
        beat += 1
        let prefs = Prefs.shared
        if held, !Quiet.isOn {
            held = false
            if !approvals.waiting.isEmpty || claude.agents.contains(where: { $0.need == .you }) { slideOut() }
        }
        let visible = drawer?.isOpen == true ? drawer?.tab : nil
        if visible == .claude {
            Task { await claude.refreshAgents() }
            Task { await claude.refreshUsage() }
        } else if prefs.alertAgents || prefs.alertFinished || prefs.popAgents, !prefs.isHidden(.claude) {
            Task { await claude.watchAgents() }
        }
        if visible == .github || ((prefs.alertBuilds || prefs.alertPassed || prefs.alertPulls) && !prefs.isHidden(.github)) {
            Task {
                await github.refresh(olderThan: 120)
                await github.refreshBuilds(olderThan: github.isRunning ? (visible == .github ? 8 : 20) : (visible == .github ? 25 : 60))
            }
        }
        if visible == .mac, beat % 2 == 0 { Task { await local.refreshPorts() } }
        if beat % 60 == 1 { mac.checkDisk() }
        Updates.shared.tick { isFree }
        if visible == .github, beat % 3 == 0 { Task { await local.refresh() } }
        if visible == .music { Task { await music.refresh() } }
        if visible == .day, beat % 12 == 0 { calendar.refresh() }
    }

    func openSettings() {
        if settings == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: self)))
            window.title = "SideSlab Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            // Let the window go when it closes instead of keeping it around.
            closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let closing = self?.closing { NotificationCenter.default.removeObserver(closing) }
                    self?.closing = nil
                    self?.settings = nil
                    self?.tidy()
                }
            }
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }
}
