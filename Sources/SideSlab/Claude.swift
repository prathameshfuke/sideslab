import AppKit

struct Agent: Decodable, Identifiable, Equatable {
    enum Need: Int { case you, working, idle }

    var sessionId: String?
    var jobId: String?
    var name: String?
    var cwd: String?
    var status: String?
    var state: String?
    var waitingFor: String?
    var pid: Int32?

    enum CodingKeys: String, CodingKey {
        case sessionId, name, cwd, status, state, waitingFor, pid
        case jobId = "id"
    }

    var id: String { sessionId ?? jobId ?? "\(pid ?? 0)" }
    var title: String { name ?? cwd.map { ($0 as NSString).lastPathComponent } ?? "Session" }

    var need: Need {
        if status == "waiting" || state == "blocked" { return .you }
        if status == "busy" || state == "working" { return .working }
        return .idle
    }

    var detail: String {
        switch need {
        case .you:
            switch waitingFor {
            case "permission prompt": return "Needs your approval"
            case "input needed": return "Has a question"
            default: return "Waiting for you"
            }
        case .working: return "Working"
        case .idle: return "Idle"
        }
    }

    static func parse(_ json: String) throws -> [Agent] {
        try JSONDecoder().decode([Agent].self, from: Data(json.utf8))
            .sorted { ($0.need.rawValue, $0.title) < ($1.need.rawValue, $1.title) }
    }
}

struct Limits: Decodable {
    struct Window: Decodable {
        var used_percentage: Double?
        var resets_at: Double?

        /// Nil once the window has reset, because the saved number no longer applies.
        func percent(now: Date) -> Double? {
            if let resets_at, resets_at <= now.timeIntervalSince1970 { return nil }
            return used_percentage
        }
    }
    struct Rates: Decodable { var five_hour: Window?; var seven_day: Window? }
    var rate_limits: Rates?
}

/// Claude Code hands its usage limits to a status line command. This installs one that saves them.
enum StatusLine {
    enum Problem: Error { case alreadySet, unreadable }

    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("SideSlab")
    static var script: URL { folder.appendingPathComponent("statusline.sh") }
    static var saved: URL { folder.appendingPathComponent("claude.json") }
    private static var settings: URL {
        URL(fileURLWithPath: NSHomeDirectory() + "/.claude/settings.json").resolvingSymlinksInPath()
    }

    static var isOn: Bool {
        guard let text = try? String(contentsOf: settings, encoding: .utf8) else { return false }
        return command(in: text)?.contains("SideSlab/statusline.sh") == true
    }

    static func turnOn() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try """
        #!/bin/sh
        # Saves Claude Code's usage limits for SideSlab. Prints nothing.
        umask 077
        input=$(cat)
        case "$input" in *'"rate_limits"'*)
          printf '%s' "$input" > "$0.$$" && mv -f "$0.$$" "$(dirname "$0")/claude.json" ;;
        esac

        """.write(to: script, atomically: true, encoding: .utf8)
        try rewrite { try inserting("/bin/sh '\(script.path)'", into: $0) }
    }

    static func turnOff() throws { try rewrite(removing) }

    private static func rewrite(_ change: (String) throws -> String) throws {
        let files = FileManager.default
        let exists = files.fileExists(atPath: settings.path)
        let old = exists ? try String(contentsOf: settings, encoding: .utf8) : "{}"
        let new = try change(old)
        let mode = (try? files.attributesOfItem(atPath: settings.path))?[.posixPermissions] ?? 0o600
        if exists {
            let backup = settings.appendingPathExtension("sideslab-backup")
            try? files.removeItem(at: backup)
            try files.copyItem(at: settings, to: backup)
        } else {
            try files.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try new.write(to: settings, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: mode], ofItemAtPath: settings.path)
    }

    private static func root(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    private static func command(in text: String) -> String? {
        (root(text)?["statusLine"] as? [String: Any])?["command"] as? String
    }

    // Edits the text instead of re-encoding it, so the rest of the file keeps its order and spacing.
    static func inserting(_ command: String, into text: String) throws -> String {
        guard let object = root(text), let brace = text.firstIndex(of: "{") else { throw Problem.unreadable }
        guard object["statusLine"] == nil else { throw Problem.alreadySet }
        let quoted = String(decoding: try JSONEncoder().encode(command), as: UTF8.self)
        var result = text
        result.insert(contentsOf: "\n  \"statusLine\": {\"type\": \"command\", \"command\": \(quoted)}"
            + (object.isEmpty ? "\n" : ","), at: text.index(after: brace))
        guard Self.command(in: result) == command else { throw Problem.unreadable }
        return result
    }

    static func removing(_ text: String) throws -> String {
        guard let command = command(in: text), command.contains("SideSlab/statusline.sh") else { return text }
        let quoted = String(decoding: try JSONEncoder().encode(command), as: UTF8.self)
        let entry = "\n  \"statusLine\": {\"type\": \"command\", \"command\": \(quoted)}"
        for candidate in [entry + ",", entry + "\n", entry] where text.contains(candidate) {
            let result = text.replacingOccurrences(of: candidate, with: "")
            if let object = root(result), object["statusLine"] == nil { return result }
        }
        throw Problem.unreadable
    }
}

/// Adds up today's tokens from Claude Code's local logs, reading only what was appended since last time.
actor TokenCounter {
    private var day = Date.distantPast
    private var offsets: [String: Int] = [:]
    private var totals: [String: Int] = [:]

    private struct Line: Decodable {
        struct Message: Decodable { var id: String?; var usage: Usage? }
        struct Usage: Decodable { var input_tokens: Int?; var output_tokens: Int?; var cache_creation_input_tokens: Int? }
        var timestamp: String?
        var message: Message?
    }

    func today(in root: URL = URL(fileURLWithPath: NSHomeDirectory() + "/.claude/projects")) -> Int {
        let start = Calendar.current.startOfDay(for: .now)
        if start != day { day = start; offsets = [:]; totals = [:] }
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys))
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "jsonl", let info = try? url.resourceValues(forKeys: keys),
                  let changed = info.contentModificationDate, changed >= start,
                  (info.fileSize ?? 0) > offsets[url.path, default: 0] else { continue }
            autoreleasepool { read(url, since: start) }
        }
        return totals.values.reduce(0, +)
    }

    private func read(_ url: URL, since start: Date) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return }
        offsets[url.path] = add(data, from: offsets[url.path, default: 0], since: start)
    }

    /// Returns the offset after the last complete line.
    func add(_ data: Data, from offset: Int, since start: Date) -> Int {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let earliest = format.string(from: start)
        let decoder = JSONDecoder()
        var position = offset
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let base = bytes.baseAddress else { return }
            while position < bytes.count, let end = memchr(base + position, 10, bytes.count - position) {
                let line = base + position, length = end - UnsafeMutableRawPointer(mutating: line)
                position += length + 1
                guard memmem(line, length, "\"output_tokens\"", 15) != nil,
                      let entry = try? decoder.decode(Line.self, from: Data(bytes: line, count: length)),
                      let time = entry.timestamp, time >= earliest,
                      let id = entry.message?.id, let usage = entry.message?.usage else { continue }
                // One reply spans several lines that repeat its usage, so keep the largest.
                let sum = (usage.input_tokens ?? 0) + (usage.output_tokens ?? 0) + (usage.cache_creation_input_tokens ?? 0)
                totals[id] = max(totals[id] ?? 0, sum)
            }
        }
        return position
    }

    var total: Int { totals.values.reduce(0, +) }
}

@MainActor
final class ClaudeStore: ObservableObject {
    @Published private(set) var agents: [Agent] = []
    @Published private(set) var limits: Limits.Rates?
    @Published private(set) var limitsDate: Date?
    @Published private(set) var limitsOn = StatusLine.isOn
    @Published private(set) var tokens: Int?
    @Published private(set) var problem: String?

    private let counter = TokenCounter()
    private var alerted: Set<String>?
    private var loading = false

    func refresh(includingTokens: Bool) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        readLimits()
        await readAgents()
        if includingTokens { tokens = await counter.today() }
    }

    func readLimits() {
        limitsOn = StatusLine.isOn
        guard limitsOn, let data = try? Data(contentsOf: StatusLine.saved) else { limits = nil; limitsDate = nil; return }
        limits = try? JSONDecoder().decode(Limits.self, from: data).rate_limits
        limitsDate = try? StatusLine.saved.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    func setLimits(on: Bool) {
        do {
            on ? try StatusLine.turnOn() : try StatusLine.turnOff()
        } catch StatusLine.Problem.alreadySet {
            Notifier.explain("You already have a status line", "Claude Code allows one status line, and SideSlab won't replace yours. Remove it from ~/.claude/settings.json to show limits here.")
        } catch {
            Notifier.explain("Couldn't change Claude Code's settings", "Check that ~/.claude/settings.json is valid JSON, then try again.")
        }
        readLimits()
    }

    private func readAgents() async {
        guard let claude = Shell.find("claude") else { problem = "Claude Code isn't installed."; return }
        do {
            agents = try Agent.parse(await Shell.run(claude, ["agents", "--json"]))
            problem = nil
        } catch {
            problem = "Couldn't read agents. Update Claude Code, then reopen this tab."
            return
        }
        let waiting = agents.filter { $0.need == .you }
        // Stay quiet about agents that were already waiting when the app started.
        if let alerted, Prefs.shared.alertAgents {
            for agent in waiting where !alerted.contains(agent.id) { Notifier.post(agent.title, agent.detail) }
        }
        alerted = Set(waiting.map(\.id))
    }

    /// The app an agent runs in: its terminal, editor or the Claude app.
    static func app(for agent: Agent) -> NSRunningApplication? {
        var pid = agent.pid ?? 0
        for _ in 0..<12 where pid > 1 {
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular { return app }
            var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
            var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
            guard sysctl(&query, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
            pid = info.kp_eproc.e_ppid
        }
        return nil
    }
}
