import AppKit
import ScriptingBridge

@MainActor
final class MusicStore: ObservableObject {
    struct Track: Equatable, Sendable {
        var title: String
        var artist: String
        var isPlaying: Bool
        var position: TimeInterval
        var length: TimeInterval
        var read: Date
        var album = ""
        var shuffles = false
        var repeats = false
        var art: URL?

        func progress(at now: Date) -> Double {
            guard length > 0 else { return 0 }
            return min(1, max(0, (position + (isPlaying ? now.timeIntervalSince(read) : 0)) / length))
        }

        /// The same track after pressing play or pause, so the button answers before the player does.
        func toggled(at now: Date) -> Track {
            var next = self
            next.position = progress(at: now) * length
            next.read = now
            next.isPlaying.toggle()
            return next
        }
    }

    enum Status: Equatable, Sendable { case closed, blocked, stopped, playing(Track) }
    enum Action { case playPause, next, previous, seek(TimeInterval), shuffle(Bool), repeats(Bool) }

    nonisolated static let spotify = "com.spotify.client", appleMusic = "com.apple.Music"

    @Published private(set) var status = Status.closed
    @Published private(set) var cover: NSImage?
    private var coverURL: URL?
    private var player: String?
    /// Goes up with every click, so an answer from before it can't undo what you just did.
    private var clicks = 0
    private var reading = false
    private let remote = Remote()

    init() {
        for name in ["com.spotify.client.PlaybackStateChanged", "com.apple.Music.playerInfo"] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                // Wait to be opened once before asking for permission to read the player.
                Task { @MainActor in if self?.player != nil { await self?.refresh() } }
            }
        }
    }

    static func isInstalled(_ id: String) -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil }

    func open(_ id: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    func refresh() async {
        guard !reading else { return }
        reading = true
        defer { reading = false }
        // Only talk to a player that's already open, because asking would launch it.
        let running = [Self.spotify, Self.appleMusic].filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        guard !running.isEmpty else { player = nil; status = .closed; return }
        let before = clicks
        var best: (id: String, status: Status)?
        for id in running {
            let found = await remote.read(id)
            if case let .playing(track) = found, track.isPlaying { best = (id, found); break }
            if best == nil || best?.status == .stopped { best = (id, found) }
        }
        guard before == clicks else { return }
        player = best?.id
        if status != best?.status { status = best?.status ?? .closed }
        await loadCover()
    }

    /// Holds one small cover at a time.
    private func loadCover() async {
        var url: URL?
        if case let .playing(track) = status { url = track.art }
        guard url != coverURL else { return }
        coverURL = url
        cover = nil
        guard let url, let (data, _) = try? await Net.session.data(from: url), url == coverURL,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 104,
              ] as CFDictionary) else { return }
        cover = NSImage(cgImage: small, size: NSSize(width: 52, height: 52))
    }

    func seek(to seconds: TimeInterval) {
        guard seconds.isFinite else { return }
        send(.seek(max(0, seconds)))
    }

    func toggleShuffle() { if case let .playing(track) = status { send(.shuffle(!track.shuffles)) } }
    func toggleRepeat() { if case let .playing(track) = status { send(.repeats(!track.repeats)) } }

    /// Shows the change at once, tells the player, then checks what it really did.
    func send(_ action: Action) {
        clicks += 1
        let click = clicks
        if case var .playing(track) = status {
            switch action {
            case .playPause: track = track.toggled(at: .now)
            case let .seek(place): track.position = place; track.read = .now
            case let .shuffle(on): track.shuffles = on
            case let .repeats(on): track.repeats = on
            case .next, .previous: break
            }
            status = .playing(track)
        }
        Task {
            if player == nil { await refresh() }
            guard let player else { return }
            await remote.send(action, to: player)
            try? await Task.sleep(for: .milliseconds(300))
            if click == clicks { await refresh() }
        }
    }
}

/// Talks to the players directly, away from the main thread, because one that's busy can take seconds to answer.
private final class Remote: @unchecked Sendable {
    private let queue = DispatchQueue(label: "music", qos: .userInitiated)
    private var apps: [String: SBApplication] = [:] // only touched on the queue

    private func app(_ id: String) -> SBApplication? {
        if let app = apps[id] { return app }
        let app = SBApplication(bundleIdentifier: id)
        app?.timeout = 60 * 60 // in sixtieths of a second. Long enough to answer the first permission prompt.
        apps[id] = app
        return app
    }

    private func code(_ value: Any?) -> UInt32 { (value as? NSNumber)?.uint32Value ?? 0 }
    private static func code(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    func read(_ id: String) async -> MusicStore.Status {
        await withCheckedContinuation { done in queue.async { done.resume(returning: self.look(id)) } }
    }

    private func look(_ id: String) -> MusicStore.Status {
        guard let app = app(id) else { return .closed }
        let isSpotify = id == MusicStore.spotify, state = code(app.value(forKey: "playerState"))
        guard state != 0 else { return .blocked }
        guard state != Self.code("kPSS"), let song = app.value(forKey: "currentTrack") as? NSObject else { return .stopped }
        func text(_ key: String) -> String { song.value(forKey: key) as? String ?? "" }
        func number(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? 0 }
        let title = text("name")
        guard !title.isEmpty else { return .stopped }
        return .playing(.init(
            title: title, artist: text("artist"), isPlaying: state == Self.code("kPSP"),
            position: number(app.value(forKey: "playerPosition")),
            length: number(song.value(forKey: "duration")) / (isSpotify ? 1000 : 1), // Spotify counts in milliseconds
            read: .now, album: text("album"),
            shuffles: number(app.value(forKey: isSpotify ? "shuffling" : "shuffleEnabled")) != 0,
            repeats: isSpotify ? number(app.value(forKey: "repeating")) != 0 : ![0, Self.code("kRpO")].contains(code(app.value(forKey: "songRepeat"))),
            art: isSpotify ? URL(string: text("artworkUrl")).flatMap { $0.scheme == "https" ? $0 : nil } : nil))
    }

    func send(_ action: MusicStore.Action, to id: String) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                defer { done.resume() }
                guard let app = self.app(id) else { return }
                let isSpotify = id == MusicStore.spotify
                func press(_ name: String) { if app.responds(to: Selector((name))) { app.perform(Selector((name))) } }
                switch action {
                case .playPause: press("playpause")
                case .next: press("nextTrack")
                case .previous: press("previousTrack")
                case let .seek(place): app.setValue(place, forKey: "playerPosition")
                case let .shuffle(on): app.setValue(on, forKey: isSpotify ? "shuffling" : "shuffleEnabled")
                case let .repeats(on):
                    if isSpotify { app.setValue(on, forKey: "repeating") } else { app.setValue(NSNumber(value: Self.code(on ? "kAll" : "kRpO")), forKey: "songRepeat") }
                }
            }
        }
    }
}
