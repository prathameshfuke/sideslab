import AppKit

@MainActor
final class MusicStore: ObservableObject {
    struct Track: Equatable {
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

        /// One per line: state, title, artist, position in seconds, length, then album, shuffle, repeat and cover if known.
        init?(_ text: String, lengthInMilliseconds: Bool, read: Date = .now) {
            let lines = text.components(separatedBy: "\n")
            guard lines.count >= 5 else { return nil }
            // AppleScript writes decimals with the user's own separator.
            func number(_ s: String) -> Double { Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) ?? 0 }
            isPlaying = lines[0] == "playing"
            title = lines[1]
            artist = lines[2]
            position = number(lines[3])
            length = number(lines[4]) / (lengthInMilliseconds ? 1000 : 1)
            self.read = read
            guard lines.count >= 9 else { return }
            album = lines[5]
            shuffles = lines[6] == "true"
            repeats = lines[7] == "true"
            art = URL(string: lines[8]).flatMap { $0.scheme == "https" ? $0 : nil }
        }
    }

    enum Status: Equatable { case closed, blocked, stopped, playing(Track) }

    static let spotify = "com.spotify.client", appleMusic = "com.apple.Music"

    @Published private(set) var status = Status.closed
    @Published private(set) var cover: NSImage?
    private var coverURL: URL?
    private var player: String?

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
        // Only talk to a player that's already open, because a script would launch it.
        let running = [Self.spotify, Self.appleMusic].filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
        guard !running.isEmpty else { player = nil; status = .closed; return }
        var best: (id: String, status: Status)?
        for id in running {
            let found = await read(id)
            if case let .playing(track) = found, track.isPlaying { best = (id, found); break }
            if best == nil || best?.status == .stopped { best = (id, found) }
        }
        player = best?.id
        status = best?.status ?? .closed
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

    func seek(to seconds: TimeInterval) async {
        guard seconds.isFinite else { return }
        await send("set player position to \(Int(max(0, seconds)))")
    }

    func toggleShuffle() async {
        await send(player == Self.spotify ? "set shuffling to not shuffling" : "set shuffle enabled to not shuffle enabled")
    }

    func toggleRepeat() async {
        guard case let .playing(track) = status else { return }
        await send(player == Self.spotify ? "set repeating to not repeating" : "set song repeat to \(track.repeats ? "off" : "all")")
    }

    func send(_ command: String) async {
        guard let player else { return }
        _ = try? await script("tell application id \"\(player)\" to \(command)")
        try? await Task.sleep(for: .milliseconds(250))
        await refresh()
    }

    private func read(_ id: String) async -> Status {
        do {
            let extra = id == Self.spotify
                ? "(shuffling as text) & linefeed & (repeating as text) & linefeed & (artwork url of current track)"
                : "(shuffle enabled as text) & linefeed & ((song repeat is not off) as text) & linefeed"
            let text = try await script("""
            tell application id "\(id)"
              if player state is stopped then return "stopped"
              return (player state as text) & linefeed & (name of current track) & linefeed & (artist of current track) & linefeed & (player position) & linefeed & (duration of current track) & linefeed & (album of current track) & linefeed & \(extra)
            end tell
            """)
            return Track(text, lengthInMilliseconds: id == Self.spotify).map(Status.playing) ?? .stopped
        } catch { return .blocked }
    }

    private func script(_ source: String) async throws -> String {
        // Long enough to answer the first permission prompt.
        try await Shell.run("/usr/bin/osascript", ["-e", source], timeout: 60)
    }
}

@MainActor
final class ClipboardStore: ObservableObject {
    /// Newest first. Kept in memory only.
    @Published private(set) var items: [String] = []
    private var seen = NSPasteboard.general.changeCount
    private var timer: Timer?

    // Markers password managers put on what they copy. See nspasteboard.org.
    private static let secret: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword",
    ]

    func apply() {
        timer?.invalidate()
        timer = nil
        guard Prefs.shared.clipboardOn else { items = []; return }
        items = Array(items.prefix(Prefs.shared.clipboardLimit))
        seen = NSPasteboard.general.changeCount
        let timer = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        seen = NSPasteboard.general.changeCount
        if Prefs.shared.clipboardOn { add(text) }
    }

    func clear() { items = [] }

    private func check() {
        let board = NSPasteboard.general
        guard board.changeCount != seen else { return }
        seen = board.changeCount
        let types = Set((board.types ?? []).map(\.rawValue))
        guard types.isDisjoint(with: Self.secret), let text = board.string(forType: .string) else { return }
        add(text)
    }

    func add(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 100_000 else { return }
        items.removeAll { $0 == text }
        items.insert(text, at: 0)
        items = Array(items.prefix(Prefs.shared.clipboardLimit))
    }
}
