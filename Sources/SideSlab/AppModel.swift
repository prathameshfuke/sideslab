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
    private var tick: Timer?
    private var beat = 0

    func start() {
        let drawer = Drawer { NotchView(drawer: $0, model: self) }
        self.drawer = drawer
        drawer.onChange = { [weak self] isOpen, tab in if isOpen { self?.refresh(tab) } }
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
        case .claude: Task { await claude.refresh(includingTokens: true) }
        case .github: Task { await github.refresh(olderThan: 20) }; Task { await local.refresh() }
        case .day: calendar.refresh()
        case .music: Task { await music.refresh() }
        case .clipboard: break
        }
    }

    private func poll() {
        beat += 1
        let prefs = Prefs.shared
        let visible = drawer?.isOpen == true ? drawer?.tab : nil
        if visible == .claude || (prefs.alertAgents && !prefs.isHidden(.claude) && beat % 6 == 0) {
            Task { await claude.refresh(includingTokens: visible == .claude && beat % 12 == 0) }
        }
        if visible == .github || (prefs.alertBuilds && !prefs.isHidden(.github)) {
            Task { await github.refresh(olderThan: visible == .github ? 30 : 120) }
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
            settings = window
        }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }
}
