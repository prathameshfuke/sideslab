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
    var startedAt: Double? // milliseconds
    /// When its status last changed, or when a background agent asked its question. Filled in from Claude Code's files.
    var lastActive: Date?
    /// What a background agent is asking.
    var question: String?

    enum CodingKeys: String, CodingKey {
        case sessionId, name, cwd, status, state, waitingFor, pid, startedAt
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
            if let question, !question.isEmpty { return question }
            switch waitingFor {
            case "permission prompt": return "Needs your approval"
            case "input needed": return "Has a question"
            default: return "Waiting for you"
            }
        case .working: return "Working"
        case .idle: return "Idle"
        }
    }

    /// Waiting for you first, then working, each with the latest on top.
    static func parse(_ json: String, active: [Int32: Date] = [:], jobs: [String: Job] = [:]) throws -> [Agent] {
        try JSONDecoder().decode([Agent].self, from: Data(json.utf8)).map { agent in
            var agent = agent
            // Reopening a job restarts its process, so for jobs only the time of the last real step counts.
            let job = agent.jobId.flatMap { jobs[$0] }
            agent.question = job?.question
            agent.lastActive = job?.lastStep ?? agent.pid.flatMap { active[$0] } ?? agent.startedAt.map { Date(timeIntervalSince1970: $0 / 1000) }
            return agent
        }.sorted { a, b in
            a.need != b.need ? a.need.rawValue < b.need.rawValue : (a.lastActive ?? .distantPast) > (b.lastActive ?? .distantPast)
        }
    }

    /// False for jobs whose process is gone and sessions nobody has touched for hours. Claude Code keeps listing both.
    func isCurrent(at now: Date = .now) -> Bool {
        guard pid != nil else { return false }
        // A question can wait a day. After that the work has usually moved on without it.
        let hours: Double = need == .you ? 24 : 3
        return need == .working || now.timeIntervalSince(lastActive ?? .distantPast) < hours * 3600
    }
}

/// What Claude Code has on disk about a background agent.
struct Job: Equatable {
    var question: String?
    var lastStep: Date?

    init(question: String? = nil, lastStep: Date? = nil) { self.question = question; self.lastStep = lastStep }

    init(state: Data, timeline: Data) {
        struct State: Decodable { var needs: String? }
        struct Step: Decodable { var at: String }
        question = (try? JSONDecoder().decode(State.self, from: state))?.needs
        lastStep = timeline.split(separator: 10).last
            .flatMap { try? JSONDecoder().decode(Step.self, from: Data($0)) }
            .flatMap { try? Date($0.at, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
    }

    static func read(_ id: String) -> Job? {
        guard id.wholeMatch(of: #/[\w-]+/#) != nil else { return nil }
        let folder = URL(fileURLWithPath: NSHomeDirectory() + "/.claude/jobs/\(id)")
        guard let state = try? Data(contentsOf: folder.appendingPathComponent("state.json")) else { return nil }
        let timeline = try? Data(contentsOf: folder.appendingPathComponent("timeline.jsonl"), options: .alwaysMapped)
        return Job(state: state, timeline: timeline ?? Data())
    }
}

/// Plan limits, as Claude Code's own /usage command reports them.
struct Usage: Equatable {
    struct Window: Equatable {
        var percent: Double
        var resets: String
        /// When you'd hit the limit at your average speed so far. Nil when it lasts until the reset, or it's too early to say.
        var runsOut: Date?
    }
    var session: Window?
    var week: Window?

    init(_ text: String, now: Date = .now) {
        for line in text.split(separator: "\n") {
            guard let match = line.firstMatch(of: #/^Current (session|week \(all models\)): ([\d.]+)% used(?:.*resets (.+?))?(?: \(.*\))?$/#),
                  let percent = Double(match.2) else { continue }
            var window = Window(percent: percent, resets: match.3.map(String.init) ?? "")
            let length: TimeInterval = match.1 == "session" ? 5 * 3600 : 7 * 86400
            window.runsOut = Self.date(window.resets, near: now).flatMap { Self.runsOut(percent: percent, resets: $0, length: length, now: now) }
            if match.1 == "session" { session = window } else { week = window }
        }
    }

    /// Reads "Dec 22 at 8:20pm", which leaves out the year.
    static func date(_ text: String, near now: Date) -> Date? {
        let year = Calendar.current.component(.year, from: now)
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy MMM d 'at' h:mma", "yyyy MMM d 'at' ha"] {
            reader.dateFormat = format
            // On New Year's Eve the reset can fall in the next year.
            if let date = [year, year + 1].lazy.compactMap({ reader.date(from: "\($0) \(text)") }).first(where: { $0 > now.addingTimeInterval(-86400) }) { return date }
        }
        return nil
    }

    // ponytail: average since the window began, so a sudden burst shows up late. Keep recent readings if that matters.
    static func runsOut(percent: Double, resets: Date, length: TimeInterval, now: Date) -> Date? {
        if percent >= 100 { return now }
        let elapsed = length - resets.timeIntervalSince(now)
        // The first tenth says too little about the rest.
        guard percent > 0, elapsed >= length / 10, elapsed < length else { return nil }
        let date = now.addingTimeInterval(elapsed * (100 - percent) / percent)
        return date < resets ? date : nil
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

/// A Claude login. The first is the one `claude` uses in Terminal. Others live in their own folder,
/// so signing in to one never signs you out of another.
struct Account: Identifiable, Equatable {
    var folder: String? // nil for the Terminal login
    var email: String?
    var usage: Usage?
    var checked = false

    var id: String { folder ?? "" }
    var name: String { email ?? (folder == nil ? "Terminal account" : "Added account") }
    var environment: [String: String] { folder.map { ["CLAUDE_CONFIG_DIR": $0] } ?? [:] }
}

@MainActor
final class ClaudeStore: ObservableObject {
    @Published private(set) var agents: [Agent] = []
    @Published private(set) var older: [Agent] = []
    @Published private(set) var accounts = [Account()] + Prefs.shared.accountFolders.map { Account(folder: $0) }
    @Published private(set) var tokens: Int?
    @Published private(set) var problem: String?

    /// Called when an agent starts waiting for you.
    var onNeed: (() -> Void)?

    private let counter = TokenCounter()
    private var alerted: Set<String>?
    private var busySince: [String: Date] = [:]
    /// Sessions whose request is already on show in the notch, so they don't alert twice.
    var asking: () -> Set<String> = { [] }
    private var loadingAgents = false
    private var loadingUsage = false
    private var usageDate = Date.distantPast
    @Published private(set) var agentsDate: Date?
    private var lastHint = ""

    // MARK: Agents

    /// Asks Claude Code only when a session's status changed, or after 30 seconds, to stay light in the background.
    func watchAgents() async {
        let hint = await Task.detached(priority: .utility) { Self.sessions().hint }.value
        guard hint != lastHint || Date.now.timeIntervalSince(agentsDate ?? .distantPast) >= 30 else { return }
        lastHint = hint
        await refreshAgents()
    }

    /// Claude Code's own notes on each session: when its status last changed, and a summary to spot changes by.
    nonisolated static func sessions() -> (active: [Int32: Date], waiting: Set<String>, hint: String) {
        struct Session: Decodable { var pid: Int32; var sessionId: String?; var status: String?; var waitingFor: String?; var statusUpdatedAt: Double? }
        let folder = URL(fileURLWithPath: NSHomeDirectory() + "/.claude/sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let all = files.filter { $0.pathExtension == "json" }.compactMap {
            (try? Data(contentsOf: $0)).flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
        }
        var active: [Int32: Date] = [:]
        for session in all { active[session.pid] = session.statusUpdatedAt.map { Date(timeIntervalSince1970: $0 / 1000) } }
        return (active, Set(all.filter { $0.status == "waiting" }.compactMap(\.sessionId)), all.map { "\($0.pid) \($0.status ?? "") \($0.waitingFor ?? "")" }.sorted().joined(separator: "\n"))
    }

    func refreshAgents() async {
        guard !loadingAgents else { return }
        loadingAgents = true
        defer { loadingAgents = false }
        guard let claude = Shell.find("claude") else { problem = "Claude Code isn't installed."; return }
        defer { agentsDate = .now }
        do {
            let reply = try await Shell.run(claude, ["agents", "--json"])
            let ids = try Agent.parse(reply).compactMap(\.jobId)
            let (active, jobs) = await Task.detached(priority: .utility) {
                (Self.sessions().active, Dictionary(ids.map { ($0, Job.read($0)) }, uniquingKeysWith: { a, _ in a }).compactMapValues { $0 })
            }.value
            let all = try Agent.parse(reply, active: active, jobs: jobs)
            agents = all.filter { $0.isCurrent() }
            older = all.filter { !$0.isCurrent() }
            Quiet.agents = agents
            problem = nil
            let done = Self.finished(all, busySince: &busySince)
            if Prefs.shared.alertFinished { for agent in done { Notifier.post("\(agent.title) finished", "It worked for \(agent.worked).") } }
        } catch {
            problem = "Couldn't read agents. Update Claude Code, then reopen this tab."
            return
        }
        let waiting = agents.filter { $0.need == .you }
        // Stay quiet about agents that were already waiting when the app started.
        if let alerted {
            let shown = asking()
            let new = waiting.filter { !alerted.contains($0.id) && !shown.contains($0.id) }
            if Prefs.shared.alertAgents { for agent in new { Notifier.post(agent.title, agent.detail) } }
            if !new.isEmpty { onNeed?() }
        }
        alerted = Set(waiting.map(\.id))
    }

    /// Agents that just stopped after at least a minute of work. Shorter turns are ones you were probably watching.
    nonisolated static func finished(_ agents: [Agent], busySince: inout [String: Date], now: Date = .now) -> [(title: String, worked: String)] {
        var done: [(title: String, worked: String)] = [], next: [String: Date] = [:]
        for agent in agents {
            let start = busySince[agent.id]
            switch agent.need {
            case .working: next[agent.id] = start ?? now
            case .you: next[agent.id] = start // paused, not finished
            case .idle:
                guard let start, now.timeIntervalSince(start) >= 60 else { continue }
                let time = Duration.seconds(now.timeIntervalSince(start))
                done.append((agent.title, time.formatted(.units(allowed: [.hours, .minutes], width: .wide))))
            }
        }
        busySince = next
        return done
    }

    // MARK: Usage

    /// Takes a few seconds, so it runs at most every two minutes unless forced.
    func refreshUsage(force: Bool = false) async {
        guard !loadingUsage, force || Date.now.timeIntervalSince(usageDate) > 120, let claude = Shell.find("claude") else { return }
        loadingUsage = true
        defer { loadingUsage = false }
        async let counted = counter.today()
        await withTaskGroup(of: Account.self) { group in
            for account in accounts { group.addTask { await Self.read(account, with: claude) } }
            for await account in group {
                if let i = accounts.firstIndex(where: { $0.id == account.id }) { accounts[i] = account }
            }
        }
        tokens = await counted
        usageDate = .now
    }

    private nonisolated static func read(_ old: Account, with claude: String) async -> Account {
        struct Login: Decodable { var loggedIn: Bool?; var email: String? }
        var account = old
        account.checked = true
        // Signed out makes this command fail, so no answer also means signed out.
        let login = (try? await Shell.run(claude, ["auth", "status", "--json"], extra: old.environment))
            .flatMap { try? JSONDecoder().decode(Login.self, from: Data($0.utf8)) }
        guard login?.loggedIn == true else { return Account(folder: old.folder, checked: true) }
        if account.email != login?.email { account.usage = nil }
        account.email = login?.email
        // Runs outside any project and skips hooks, plugins and logs. The command itself uses no tokens.
        if let text = try? await Shell.run(claude, [
            "-p", "/usage", "--no-session-persistence", "--setting-sources", "", "--strict-mcp-config",
        ], timeout: 30, extra: old.environment) {
            let found = Usage(text)
            if found.session != nil || found.week != nil { account.usage = found }
        }
        return account
    }

    // MARK: Accounts

    func addAccount() {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SideSlab/accounts/\(UUID().uuidString.prefix(8))").path
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch { return Notifier.explain("Couldn't add an account", error.localizedDescription) }
        let account = Account(folder: folder)
        Prefs.shared.accountFolders.append(folder)
        accounts.append(account)
        signIn(account)
    }

    /// Claude Code's own sign-in, in Terminal. SideSlab never sees the password or the login.
    func signIn(_ account: Account) {
        guard let claude = Shell.find("claude") else { return }
        let place = account.folder.map { "export CLAUDE_CONFIG_DIR=\(Self.quoted($0))\n" } ?? ""
        Self.runInTerminal(place + "\(Self.quoted(claude)) auth login --claudeai && echo 'Signed in. You can close this window.'")
    }

    func remove(_ account: Account) async {
        guard let folder = account.folder, Prefs.shared.accountFolders.contains(folder) else { return }
        accounts.removeAll { $0.id == account.id }
        Prefs.shared.accountFolders.removeAll { $0 == folder }
        if let claude = Shell.find("claude") { _ = try? await Shell.run(claude, ["auth", "logout"], extra: account.environment) }
        try? FileManager.default.trashItem(at: URL(fileURLWithPath: folder), resultingItemURL: nil)
    }

    // MARK: Opening

    static func open(_ agent: Agent) {
        if let url = app(for: agent)?.bundleURL {
            // activate() is ignored when another app is in front. This isn't.
            let how = NSWorkspace.OpenConfiguration()
            how.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: how)
        } else if let id = agent.jobId, id.wholeMatch(of: #/[\w-]+/#) != nil, let claude = Shell.find("claude") {
            // Background agents have no window, so attach to them in a new one.
            runInTerminal("exec \(quoted(claude)) attach \(id)")
        } else { NSSound.beep() }
    }

    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Opening a .command file needs no permission, unlike scripting Terminal.
    private static func runInTerminal(_ script: String) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("SideSlab-\(UUID().uuidString.prefix(8)).command")
        do {
            try "#!/bin/sh\nrm -f \"$0\"\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            NSWorkspace.shared.open(file)
        } catch { NSSound.beep() }
    }

    /// The app an agent runs in: its terminal, editor or the Claude app.
    static func app(for agent: Agent) -> NSRunningApplication? {
        guard let pid = agent.pid, pid > 1 else { return nil }
        let all = processes()
        let line = ancestors(of: pid, in: all)
        if let app = line.lazy.compactMap(window).first { return app }
        // tmux, herdr and similar keep sessions in a background process. Its window belongs to another copy of the same program.
        guard agent.jobId == nil, let host = line.last, let name = all[host]?.name else { return nil }
        for (other, info) in all where info.name == name && other != host {
            if let app = ancestors(of: other, in: all).lazy.compactMap(window).first { return app }
        }
        return nil
    }

    private static func window(_ pid: Int32) -> NSRunningApplication? {
        NSRunningApplication(processIdentifier: pid).flatMap { $0.activationPolicy == .regular ? $0 : nil }
    }

    /// From the process itself up to the one launchd started.
    nonisolated static func ancestors(of pid: Int32, in all: [Int32: (parent: Int32, name: String)]) -> [Int32] {
        var line: [Int32] = [], next = pid
        while next > 1, let info = all[next], !line.contains(next) {
            line.append(next)
            next = info.parent
        }
        return line
    }

    private static func processes() -> [Int32: (parent: Int32, name: String)] {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_ALL], size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0 else { return [:] }
        let stride = MemoryLayout<kinfo_proc>.stride
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 32) // room for new ones
        size = list.count * stride
        guard sysctl(&query, 3, &list, &size, nil, 0) == 0 else { return [:] }
        var all: [Int32: (parent: Int32, name: String)] = [:]
        for info in list.prefix(size / stride) {
            let name = withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            all[info.kp_proc.p_pid] = (info.kp_eproc.e_ppid, name)
        }
        return all
    }
}
