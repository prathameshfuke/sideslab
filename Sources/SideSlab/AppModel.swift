import AppKit
import SwiftUI

/// Creates everything and decides when each tab refreshes.
@MainActor
final class AppModel {
    let claude = ClaudeStore()
    let github = GitHubStore()
    let local = LocalStore()
    let calendar = CalendarStore()
    let timer = FocusTimer()
    let awake = KeepAwake()
    let music = MusicStore()
    let clipboard = ClipboardStore()
    private(set) var drawer: Drawer?

    private var settings: NSWindow?
    private var closing: NSObjectProtocol?
    private var tick: Timer?
    private var beat = 0

    func start() {
        let drawer = Drawer { NotchView(drawer: $0, model: self) }
        self.drawer = drawer
        drawer.onChange = { [weak self] isOpen, tab in
            if isOpen { self?.refresh(tab) } else { self?.tidy() }
        }
        claude.onNeed = { [weak self] in if Prefs.shared.popAgents { self?.drawer?.peek(.claude) } }
        clipboard.apply()

        let tick = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        tick.tolerance = 1
        RunLoop.main.add(tick, forMode: .common)
        self.tick = tick

        // Open once at launch so it's obvious the app is running.
        drawer.show()
        if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            openSettings()
        }
    }

    private func refresh(_ tab: Tab) {
        switch tab {
        case .claude: Task { await claude.refreshAgents() }; Task { await claude.refreshUsage() }
        case .github: Task { await github.refresh(olderThan: 20) }; Task { await local.refresh() }
        case .day: calendar.refresh()
        case .music: Task { await music.refresh() }
        case .clipboard: break
        }
    }

    /// Hands freed memory back to macOS once the notch has closed.
    private func tidy() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if self?.drawer?.isOpen == false { malloc_zone_pressure_relief(nil, 0) }
        }
    }

    private func poll() {
        beat += 1
        let prefs = Prefs.shared
        let visible = drawer?.isOpen == true ? drawer?.tab : nil
        if visible == .claude {
            Task { await claude.refreshAgents() }
            Task { await claude.refreshUsage() }
        } else if prefs.alertAgents || prefs.popAgents, !prefs.isHidden(.claude) {
            Task { await claude.watchAgents() }
        }
        if visible == .github || (prefs.alertBuilds && !prefs.isHidden(.github)) {
            Task { await github.refresh(olderThan: visible == .github ? 60 : 120) }
        }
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
