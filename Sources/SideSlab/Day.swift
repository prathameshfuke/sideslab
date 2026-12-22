import AppKit
import EventKit

@MainActor
final class CalendarStore: ObservableObject {
    struct Meeting: Equatable { var title: String; var start: Date; var end: Date; var link: URL? }

    @Published private(set) var next: Meeting?
    @Published private(set) var access = EKEventStore.authorizationStatus(for: .event)
    private let store = EKEventStore()

    init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func connect() async {
        NSApp.activate()
        _ = try? await store.requestFullAccessToEvents()
        refresh()
    }

    /// The next seven days, all-day events left out.
    func upcoming() -> [Meeting] {
        guard access == .fullAccess else { return [] }
        let now = Date.now
        return store.events(matching: store.predicateForEvents(withStart: now, end: now.addingTimeInterval(7 * 86400), calendars: nil))
            .filter { !$0.isAllDay && $0.endDate > now && $0.status != .canceled }.sorted { $0.startDate < $1.startDate }.map(Self.meeting)
    }

    private static func meeting(_ event: EKEvent) -> Meeting {
        let text = [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }.joined(separator: "\n")
        return Meeting(title: event.title ?? "Meeting", start: event.startDate, end: event.endDate, link: callLink(in: text))
    }

    func refresh() {
        access = EKEventStore.authorizationStatus(for: .event)
        guard access == .fullAccess else { next = nil; return }
        let now = Date.now
        let until = Calendar.current.date(byAdding: .day, value: 2, to: Calendar.current.startOfDay(for: now))!
        let events = store.events(matching: store.predicateForEvents(withStart: now, end: until, calendars: nil))
        next = events.filter { !$0.isAllDay && $0.endDate > now && $0.status != .canceled }
            .min { $0.startDate < $1.startDate }
            .map(Self.meeting)
    }

    /// The first video call link. Only known hosts, since invite text comes from other people.
    nonisolated static func callLink(in text: String) -> URL? {
        let hosts = ["teams.microsoft.com", "teams.live.com", "zoom.us", "meet.google.com", "webex.com", "whereby.com"]
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        return detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url).first { url in
            guard url.scheme == "https", let host = url.host()?.lowercased() else { return false }
            return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
    }
}

@MainActor
final class FocusTimer: ObservableObject {
    enum Phase { case focus, rest }

    @Published private(set) var phase = Phase.focus
    @Published private(set) var ends: Date?
    /// Seconds left while paused.
    @Published private(set) var paused: TimeInterval?
    private var timer: Timer?

    /// Hides the apps you chose while a focus session runs. They keep running, so nothing is lost.
    init() {
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.block(app) }
        }
    }

    private func block(_ app: NSRunningApplication?) {
        guard phase == .focus, ends != nil, let app, let id = app.bundleIdentifier, Prefs.shared.blocked.contains(id) else { return }
        app.hide()
    }

    var length: TimeInterval {
        let prefs = Prefs.shared
        return TimeInterval(60 * max(1, phase == .focus ? prefs.focusMinutes : prefs.breakMinutes))
    }

    var isIdle: Bool { ends == nil && paused == nil }

    func left(at now: Date) -> TimeInterval { max(0, ends?.timeIntervalSince(now) ?? paused ?? length) }

    func toggle() {
        if let ends {
            paused = max(1, ends.timeIntervalSinceNow)
            self.ends = nil
            timer?.invalidate()
        } else {
            start(paused ?? length)
        }
    }

    func reset() {
        timer?.invalidate()
        ends = nil
        paused = nil
        phase = .focus
    }

    private func start(_ seconds: TimeInterval) {
        let end = Date.now.addingTimeInterval(seconds)
        ends = end
        paused = nil
        // Tied to the clock, so sleep doesn't stretch the session.
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        NSWorkspace.shared.runningApplications.forEach(block)
    }

    private func finish() {
        ends = nil
        let wasFocus = phase == .focus
        phase = wasFocus ? .rest : .focus
        if Prefs.shared.alertTimer {
            Notifier.post(wasFocus ? "Time for a break" : "Break's over", wasFocus ? "Nice work. Step away for a bit." : "Start the next focus session when you're ready.",
                          quiet: Quiet.isMicInUse) // you asked for this one, so full screen doesn't silence it
        }
        if wasFocus { start(length) }
    }
}

@MainActor
final class KeepAwake: ObservableObject {
    @Published var isOn = false {
        didSet {
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = isOn ? ProcessInfo.processInfo.beginActivity(
                options: .idleSystemSleepDisabled, reason: "Keep awake is on in SideSlab") : nil
        }
    }
    private var activity: NSObjectProtocol?
}
