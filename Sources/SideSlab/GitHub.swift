import Foundation

enum Net {
    /// Keeps nothing in memory or on disk between requests.
    static let session: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.urlCache = nil
        return URLSession(configuration: setup)
    }()
}

/// Client for GitHub's hosted MCP server. Read-only unless a call asks to write.
struct GitHubMCP {
    enum Problem: Error { case refused, failed }

    let token: String

    func call<T: Decodable>(_ tool: String, _ arguments: [String: Any], as type: T.Type) async throws -> T {
        try JSONDecoder().decode(T.self, from: Data(await text(tool, arguments).utf8))
    }

    func text(_ tool: String, _ arguments: [String: Any], writes: Bool = false) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.githubcopilot.com/mcp/")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if !writes { request.setValue("true", forHTTPHeaderField: "X-MCP-Readonly") }
        request.setValue("actions,repos,pull_requests,issues", forHTTPHeaderField: "X-MCP-Toolsets")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": ["name": tool, "arguments": arguments],
        ])
        let (data, response) = try await Net.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw Problem.refused }
        guard status == 200 else { throw Problem.failed }
        return try Self.unwrap(data)
    }

    /// Your notifications. These come from GitHub's regular API, because its MCP server asks for an extra permission to read them.
    func news() async throws -> [News] {
        var request = URLRequest(url: URL(string: "https://api.github.com/notifications?all=true&per_page=30")!, timeoutInterval: 20)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await Net.session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem.failed }
        return try JSONDecoder().decode([News].self, from: data)
    }

    /// The reply is JSON, either bare or inside a server-sent event.
    static func unwrap(_ data: Data) throws -> String {
        struct Reply: Decodable {
            struct Result: Decodable { var content: [Content]?; var isError: Bool? }
            struct Content: Decodable { var text: String? }
            var result: Result?
        }
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let body = line.hasPrefix("data:") ? line.dropFirst(5) : line
            guard let result = try? JSONDecoder().decode(Reply.self, from: Data(body.utf8)).result else { continue }
            guard result.isError != true, let text = result.content?.compactMap(\.text).first else { throw Problem.failed }
            return text
        }
        throw Problem.failed
    }
}

struct Run: Decodable, Identifiable, Equatable {
    enum Outcome { case passed, failed, running, skipped }

    struct Actor: Decodable, Equatable { var login: String }

    var id: Int
    var status: String?
    var conclusion: String?
    var display_title: String?
    var html_url: String?
    var name: String?
    var event: String?
    var head_branch: String?
    var head_sha: String?
    var run_attempt: Int?
    var run_started_at: String?
    var updated_at: String?
    var actor: Actor?

    var outcome: Outcome { Self.outcome(status, conclusion) }
    var duration: TimeInterval? {
        guard let start = run_started_at?.date, let end = updated_at?.date else { return nil }
        return end.timeIntervalSince(start)
    }

    static func outcome(_ status: String?, _ conclusion: String?) -> Outcome {
        guard status == "completed" else { return .running }
        switch conclusion {
        case "success": return .passed
        case "failure", "timed_out", "startup_failure": return .failed
        default: return .skipped
        }
    }
}

struct RepoRuns: Identifiable, Equatable {
    var name: String
    var runs: [Run] // newest first
    var id: String { name }
    var short: String { name.split(separator: "/").last.map(String.init) ?? name }
}

struct News: Decodable, Identifiable {
    struct Subject: Decodable { var title: String; var type: String; var url: String? }
    struct Repo: Decodable { var name: String; var html_url: String }

    var id: String
    var reason: String
    var unread: Bool
    var updated_at: String?
    var subject: Subject
    var repository: Repo

    var number: Int? {
        guard ["PullRequest", "Issue"].contains(subject.type) else { return nil }
        return subject.url?.split(separator: "/").last.flatMap { Int($0) }
    }

    /// The API gives an address for programs, so build the one for people.
    var link: String {
        switch subject.type {
        case "PullRequest": return number.map { "\(repository.html_url)/pull/\($0)" } ?? repository.html_url
        case "Issue": return number.map { "\(repository.html_url)/issues/\($0)" } ?? repository.html_url
        case "Release": return repository.html_url + "/releases"
        case "CheckSuite": return repository.html_url + "/actions"
        default: return repository.html_url
        }
    }

    var what: String {
        if subject.type == "Release" { return "New release" }
        switch reason {
        case "mention", "team_mention": return "Mentioned you"
        case "review_requested": return "Wants your review"
        case "assign": return "Assigned to you"
        case "comment": return "New reply"
        case "ci_activity": return subject.title.contains("failed") ? "Build failed" : "Build finished"
        case "state_change": return "Status changed"
        case "security_alert": return "Security alert"
        case "author": return "Activity on yours"
        default: return "Activity"
        }
    }
}

struct PullRequest: Decodable, Identifiable {
    var id: Int
    var number: Int
    var title: String
    var html_url: String
    var repository_url: String?
    var draft: Bool?
    var comments: Int?
    var updated_at: String?
    /// Filled in from a second request, because search leaves these out.
    var details: Details?

    struct Details: Decodable {
        struct Head: Decodable { var ref: String }
        /// GitHub's word for it: dirty means conflicts, clean means nothing stops a merge, unknown means it's still working it out.
        var mergeable_state: String?
        var additions: Int?
        var deletions: Int?
        var head: Head?
    }

    var hasConflicts: Bool { details?.mergeable_state == "dirty" }
    var size: String {
        guard let more = details?.additions, let less = details?.deletions else { return "" }
        return "+\(more) −\(less)"
    }
    var repo: String { fullName?.split(separator: "/").last.map(String.init) ?? "" }
    var fullName: String? { repository_url?.components(separatedBy: "/repos/").last }

    enum Status: String, CaseIterable {
        case review = "Needs your review", conflicts = "Merge conflicts", failing = "Checks failing", changes = "Changes requested"
        case ready = "Ready to merge", approved = "Approved", waiting = "Waiting for review", draft = "Drafts", issues = "Issues assigned to you"
        var needsYou: Bool { [.review, .conflicts, .failing, .changes, .ready].contains(self) }

        /// What to say when a pull request gets here. Failing checks already have their own build alert.
        var alert: String? {
            switch self {
            case .review: return "Your review is requested"
            case .conflicts: return "Merge conflicts"
            case .changes: return "Changes requested"
            case .ready: return "Ready to merge"
            case .approved: return "Approved"
            case .failing, .waiting, .draft, .issues: return nil
            }
        }
    }

    struct Group: Identifiable {
        var status: Status
        var items: [PullRequest]
        var id: Status { status }
    }

    /// Puts each pull request in one group: the first that applies, starting with what needs you.
    static func grouped(review: [PullRequest], mine: [PullRequest], failing: Set<Int>, changes: Set<Int>, approved: Set<Int>,
                        issues: [PullRequest] = []) -> [Group] {
        var groups = Dictionary(grouping: mine) { pull -> Status in
            if pull.draft == true { return .draft }
            if pull.hasConflicts { return .conflicts }
            if failing.contains(pull.id) { return .failing }
            if changes.contains(pull.id) { return .changes }
            guard approved.contains(pull.id) else { return .waiting }
            return pull.details?.mergeable_state == "clean" ? .ready : .approved
        }
        groups[.review] = review.isEmpty ? nil : review
        groups[.issues] = issues.isEmpty ? nil : issues
        return Status.allCases.compactMap { status in groups[status].map { Group(status: status, items: $0) } }
    }

    /// Pull requests that moved to a group worth hearing about.
    static func moved(from old: [Int: Status], to groups: [Group]) -> [(pull: PullRequest, status: Status)] {
        groups.flatMap { group in
            // Ready is a step on from approved, so losing it for a moment isn't news.
            group.items.filter { old[$0.id] != group.status && !(group.status == .approved && old[$0.id] == .ready) }
                .map { ($0, group.status) }
        }.filter { $0.1.alert != nil }
    }
}

@MainActor
final class GitHubStore: ObservableObject {
    @Published private(set) var repos: [RepoRuns]?
    @Published private(set) var pulls: [PullRequest.Group]?
    @Published private(set) var news: [News]?
    @Published private(set) var choices: [String] = []
    @Published private(set) var problem: String?
    /// True when you have to do something, false when GitHub just didn't answer.
    @Published private(set) var needsSetup = false
    @Published private(set) var log: (title: String, text: String)?

    private var token: (account: String, value: String)?
    /// Your newest push from the last day.
    @Published private(set) var latest: Push?
    /// The push you clicked.
    @Published private(set) var opened: Push?
    @Published private(set) var notice: String?
    /// Jobs only load while someone is looking.
    var isVisible = false

    private var known: [String: Run.Outcome]?
    private var jobs: [String: [CIJob]] = [:]
    private var names: (list: [String], read: Date)?
    private var buildsRefreshed = Date.distantPast
    private var pullStatus: [Int: PullRequest.Status]?
    private var details: [Int: PullRequest.Details] = [:]
    private var refreshed = Date.distantPast
    private var loading = false

    // GitHub leaves the list out when it's empty.
    struct Page<T: Decodable>: Decodable { var items: [T]? }
    private struct RunPage: Decodable { var workflow_runs: [Run]? }
    private struct JobPage: Decodable {
        struct Jobs: Decodable { var jobs: [CIJob]? }
        var jobs: Jobs
    }
    private struct Repo: Decodable { var full_name: String }

    /// Builds, pull requests and news load on their own, so one failing never hides the others.
    func refresh(olderThan age: TimeInterval) async {
        guard !loading, Date.now.timeIntervalSince(refreshed) > age else { return }
        loading = true
        defer { loading = false; refreshed = .now }
        if age == 0 { names = nil }
        let github: GitHubMCP
        do { github = try await client() } catch {
            needsSetup = true
            problem = (error as? Setup)?.message ?? "Run gh auth login in Terminal to connect GitHub."
            return
        }
        async let builds = attempt { try await self.loadBuilds(github) }
        async let pulls = attempt { try await self.loadPulls(github) }
        async let latest = attempt { self.news = try await github.news() }
        let failures = await [builds, pulls, latest].compactMap { $0 }
        needsSetup = failures.contains { if case GitHubMCP.Problem.refused = $0 { return true } else { return false } }
        if needsSetup {
            token = nil
            problem = "GitHub refused the login. Run gh auth refresh in Terminal."
        } else {
            problem = failures.isEmpty ? nil : "It'll try again in a minute."
        }
    }

    var isRunning: Bool { repos?.contains { $0.runs.contains { $0.outcome == .running } } == true }

    /// Between full refreshes, so a push shows up quickly.
    func refreshBuilds(olderThan age: TimeInterval) async {
        guard !loading, repos != nil, Date.now.timeIntervalSince(buildsRefreshed) > age, let github = try? await client(), !loading else { return }
        loading = true
        defer { loading = false }
        _ = await attempt { try await self.loadBuilds(github) }
    }

    private func attempt(_ work: @MainActor () async throws -> Void) async -> Error? {
        do { try await work(); return nil } catch { return error }
    }

    private func loadBuilds(_ github: GitHubMCP) async throws {
        defer { buildsRefreshed = .now }
        if names.map({ Date.now.timeIntervalSince($0.read) > 600 }) ?? true { names = (try await watched(github), .now) }
        let names = names?.list ?? [], me = token?.account ?? ""
        let found = await withTaskGroup(of: (String, RepoRuns?, Bool).self) { group in
            for name in names {
                group.addTask {
                    // Kept out of the tuple: building it from inside the `do` crashed optimised builds, with a garbled name.
                    let runs: RepoRuns?
                    do { runs = try await Self.runs(github, name, me: me) } catch { return (name, nil, false) }
                    return (name, runs, true)
                }
            }
            var all: [String: (runs: RepoRuns?, worked: Bool)] = [:]
            for await (name, runs, worked) in group { all[name] = (runs, worked) }
            return all
        }
        if !names.isEmpty, !found.values.contains(where: \.worked) { throw GitHubMCP.Problem.failed }
        // Keep what's known about a repo that didn't answer this time.
        repos = names.compactMap { name in
            found[name]?.worked == true ? found[name]?.runs : repos?.first { $0.name == name }
        }
        alert()
        latest = (repos ?? []).flatMap(\.pushes).filter {
            ["push", "pull_request"].contains($0.runs[0].event) && $0.isMine(me) && ($0.started ?? .distantPast) > .now.addingTimeInterval(-86400)
        }.max { ($0.started ?? .distantPast) < ($1.started ?? .distantPast) }.map(withJobs)
        if let opened { self.opened = withJobs(find(opened) ?? opened) }
        if isVisible { await loadJobs() }
    }

    // MARK: Pushes

    private func find(_ push: Push) -> Push? { repos?.first { $0.name == push.repo }?.pushes.first { $0.id == push.id } }
    private func key(_ run: Run) -> String { "\(run.id) \(run.run_attempt ?? 1)" }

    private func withJobs(_ push: Push) -> Push {
        var push = push
        push.jobs = push.runs.flatMap { jobs[key($0)] ?? [] }
        return push
    }

    func usual(for push: Push) -> TimeInterval? { push.usual(in: repos?.first { $0.name == push.repo }?.runs ?? []) }

    func open(_ push: Push?) {
        notice = nil
        opened = push.map(withJobs)
        if push != nil { Task { await loadJobs() } }
    }

    /// Jobs of the pushes on show. Finished runs don't change, so those load once.
    func loadJobs() async {
        guard let github = try? await client() else { return }
        let wanted = [latest, opened].compactMap { $0 }
        var found = jobs.filter { entry in wanted.contains { $0.runs.contains { key($0) == entry.key } } }
        for push in wanted {
            let parts = push.repo.split(separator: "/").map(String.init)
            guard parts.count == 2 else { continue }
            for run in push.runs.prefix(6) where found[key(run)] == nil || found[key(run)]?.contains(where: { $0.outcome == .running }) == true {
                if let page = try? await github.call("actions_list", [
                    "method": "list_workflow_jobs", "owner": parts[0], "repo": parts[1], "resource_id": String(run.id), "perPage": 50,
                ], as: JobPage.self) { found[key(run)] = page.jobs.jobs ?? [] }
            }
        }
        jobs = found
        latest = latest.map(withJobs)
        opened = opened.map(withJobs)
    }

    /// Runs again or cancels. Only ever called from a button.
    func act(on push: Push, _ method: String, where outcome: Run.Outcome) async {
        let parts = push.repo.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return }
        notice = "Asking GitHub…"
        do {
            for run in push.runs where run.outcome == outcome {
                _ = try await client().text("actions_run_trigger", ["method": method, "owner": parts[0], "repo": parts[1], "run_id": run.id], writes: true)
            }
            notice = method == "cancel_workflow_run" ? "Cancelling" : "Starting again"
            // GitHub takes a moment to show the change.
            try? await Task.sleep(for: .seconds(4))
            await refreshBuilds(olderThan: 0)
            notice = nil
        } catch { notice = "GitHub didn't allow that. You may need write access." }
    }

    private func loadPulls(_ github: GitHubMCP) async throws {
        async let review = Self.pulls(github, "review-requested:@me")
        async let mine = Self.pulls(github, "author:@me")
        async let failing = Self.pulls(github, "author:@me status:failure")
        async let changes = Self.pulls(github, "author:@me review:changes_requested")
        async let approved = Self.pulls(github, "author:@me review:approved")
        // Extras. The list still shows without them.
        async let issues = try? github.call("search_issues", [
            "query": "is:open is:issue archived:false assignee:@me", "sort": "updated", "order": "desc", "perPage": 20,
        ], as: Page<PullRequest>.self).items
        let (asked, own) = try await (review, mine)
        await loadDetails(github, own + asked)
        func detailed(_ list: [PullRequest]) -> [PullRequest] {
            list.map { var pull = $0; pull.details = details[pull.id]; return pull }
        }
        let groups = try await PullRequest.grouped(
            review: detailed(asked), mine: detailed(own), failing: Set(failing.map(\.id)),
            changes: Set(changes.map(\.id)), approved: Set(approved.map(\.id)), issues: issues ?? [])
        pulls = groups
        if let pullStatus, Prefs.shared.alertPulls {
            for (pull, status) in PullRequest.moved(from: pullStatus, to: groups) {
                Notifier.post(status.alert ?? "", "\(pull.repo) #\(pull.number): \(pull.title)", link: pull.html_url)
            }
        }
        pullStatus = Dictionary(groups.flatMap { group in group.items.map { ($0.id, group.status) } }, uniquingKeysWith: { a, _ in a })
    }

    // ponytail: one request per pull request, for the first 30. GitHub's MCP server has no way to ask for several at once.
    private func loadDetails(_ github: GitHubMCP, _ pulls: [PullRequest]) async {
        let found = await withTaskGroup(of: (Int, PullRequest.Details?).self) { group in
            for pull in pulls.prefix(30) {
                guard let parts = pull.fullName?.split(separator: "/").map(String.init), parts.count == 2 else { continue }
                group.addTask {
                    (pull.id, try? await github.call("pull_request_read", [
                        "method": "get", "owner": parts[0], "repo": parts[1], "pullNumber": pull.number,
                    ], as: PullRequest.Details.self))
                }
            }
            var all: [Int: PullRequest.Details] = [:]
            for await (id, details) in group { all[id] = details }
            return all
        }
        let open = Set(pulls.map(\.id))
        details = details.filter { open.contains($0.key) }.merging(found) { old, new in
            // GitHub works conflicts out again after every push. Until then, go by what it last said.
            var new = new
            if new.mergeable_state == "unknown" { new.mergeable_state = old.mergeable_state }
            return new
        }
    }

    func forget() {
        token = nil
        refreshed = .distantPast
        known = nil
        latest = nil
        opened = nil
        jobs = [:]
        names = nil
        pullStatus = nil
        details = [:]
        repos = nil
        pulls = nil
        news = nil
        choices = []
        problem = nil
        refreshed = .distantPast
    }

    func loadChoices() async {
        guard choices.isEmpty, let github = try? await client(),
              let page = try? await github.call("search_repositories", [
                "query": "user:\(token?.account ?? "")", "sort": "updated", "order": "desc", "perPage": 50,
              ], as: Page<Repo>.self) else { return }
        let since = Date.now.addingTimeInterval(-90 * 86400).formatted(.iso8601.year().month().day())
        let shared = (try? await contributed(github, since: since)) ?? []
        choices = Self.mixed((page.items ?? []).map(\.full_name), shared, limit: 100)
    }

    func showLog(_ repo: String, _ run: Run) async {
        let parts = repo.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return }
        log = (parts[1], "Loading…")
        do {
            let text = try await client().text("get_job_logs", [
                "owner": parts[0], "repo": parts[1], "run_id": run.id,
                "failed_only": true, "return_content": true, "tail_lines": 80,
            ])
            guard log != nil else { return }
            log = (parts[1], Self.logText(text))
        } catch {
            log = (parts[1], "Couldn't load the log. Open the run on GitHub instead.")
        }
    }

    func closeLog() { log = nil }

    /// Pulls the log text out of the reply, wherever it's nested.
    nonisolated static func logText(_ reply: String) -> String {
        guard let json = try? JSONSerialization.jsonObject(with: Data(reply.utf8)) else { return reply }
        var found: [String] = []
        func walk(_ value: Any) {
            if let list = value as? [Any] { list.forEach(walk) }
            if let object = value as? [String: Any] {
                if let text = (object["logs_content"] ?? object["content"]) as? String { found.append(text) }
                object.values.forEach(walk)
            }
        }
        walk(json)
        guard !found.isEmpty else { return reply }
        // Each line starts with a long timestamp that leaves no room for the message.
        return found.joined(separator: "\n\n").replacingOccurrences(
            of: #"(?m)^\d{4}-\d\d-\d\dT[\d:.]+Z ?"#, with: "", options: .regularExpression)
    }

    // MARK: Account

    private struct Setup: Error { let message: String }

    static func accounts() async -> [String] {
        struct Status: Decodable {
            struct Account: Decodable { var login: String; var active: Bool? }
            var hosts: [String: [Account]]
        }
        guard let gh = Shell.find("gh"), let text = try? await Shell.run(gh, ["auth", "status", "--json", "hosts"]),
              let status = try? JSONDecoder().decode(Status.self, from: Data(text.utf8)) else { return [] }
        return (status.hosts["github.com"] ?? []).sorted { $0.active == true && $1.active != true }.map(\.login)
    }

    private func client() async throws -> GitHubMCP {
        if let token { return GitHubMCP(token: token.value) }
        guard let gh = Shell.find("gh") else {
            throw Setup(message: "Install GitHub's gh tool from cli.github.com, then run gh auth login.")
        }
        // Reading the token works offline. Listing accounts doesn't, so only do that when none is chosen.
        var account = Prefs.shared.githubAccount
        var value = account.isEmpty ? nil : try? await Shell.run(gh, ["auth", "token", "-u", account])
        if value == nil, let first = await Self.accounts().first {
            account = first
            value = try? await Shell.run(gh, ["auth", "token", "-u", first])
        }
        guard let value else {
            throw Setup(message: "Run gh auth login in Terminal to connect GitHub.")
        }
        // Held in memory only.
        token = (account, value.trimmingCharacters(in: .whitespacesAndNewlines))
        return GitHubMCP(token: token!.value)
    }

    private func watched(_ github: GitHubMCP) async throws -> [String] {
        let prefs = Prefs.shared
        if !prefs.autoRepos { return Array(prefs.repos.prefix(12)) }
        let since = Date.now.addingTimeInterval(-30 * 86400).formatted(.iso8601.year().month().day())
        async let own = github.call("search_repositories", [
            "query": "user:\(token?.account ?? "") pushed:>=\(since)", "sort": "updated", "order": "desc", "perPage": 8,
        ], as: Page<Repo>.self)
        async let shared = contributed(github, since: since)
        return try await Self.mixed(shared, own.items?.map(\.full_name) ?? [], limit: 10)
    }

    /// Repos you've opened pull requests in lately, which is how work in an organisation shows up.
    private func contributed(_ github: GitHubMCP, since: String) async throws -> [String] {
        try await github.call("search_pull_requests", [
            "query": "author:@me updated:>=\(since)", "sort": "updated", "order": "desc", "perPage": 50,
        ], as: Page<PullRequest>.self).items?.compactMap(\.fullName) ?? []
    }

    /// Takes turns between the lists, so neither crowds out the other, and skips repeats.
    nonisolated static func mixed(_ a: [String], _ b: [String], limit: Int) -> [String] {
        var seen = Set<String>()
        let lists = [a, b].map { list in list.filter { seen.insert($0).inserted } }
        let longest = lists.map(\.count).max() ?? 0
        return Array((0..<longest).flatMap { i in lists.compactMap { i < $0.count ? $0[i] : nil } }.prefix(limit))
    }

    private nonisolated static func pulls(_ github: GitHubMCP, _ filter: String) async throws -> [PullRequest] {
        try await github.call("search_pull_requests", ["query": "is:open archived:false " + filter, "perPage": 50],
                              as: Page<PullRequest>.self).items ?? []
    }

    private nonisolated static func runs(_ github: GitHubMCP, _ name: String, me: String) async throws -> RepoRuns? {
        let parts = name.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return nil }
        var query: [String: Any] = ["method": "list_workflow_runs", "owner": parts[0], "repo": parts[1], "perPage": 10]
        // In someone else's repo, only your own runs matter.
        if parts[0].lowercased() != me.lowercased() { query["workflow_runs_filter"] = ["actor": me] }
        let page = try await github.call("actions_list", query, as: RunPage.self)
        guard let runs = page.workflow_runs, !runs.isEmpty else { return nil }
        return RepoRuns(name: name, runs: runs)
    }

    private func alert() {
        let pushes = (repos ?? []).flatMap(\.pushes), prefs = Prefs.shared, me = token?.account ?? ""
        // The first look only learns what's already there.
        if let known {
            for push in Push.finished(pushes, known: known, since: buildsRefreshed.addingTimeInterval(-120)) {
                if push.outcome == .failed, prefs.alertBuilds {
                    Notifier.post("\(push.short) failed", push.title, link: push.runs.first { $0.outcome == .failed }?.html_url)
                } else if push.outcome == .passed, prefs.alertPassed, push.isMine(me) {
                    let time = (push.ended ?? .now).timeIntervalSince(push.started ?? .now).short
                    Notifier.post("\(push.short) passed in \(time)", push.title, link: push.runs[0].html_url)
                }
            }
        }
        known = Dictionary(pushes.map { ($0.id, $0.outcome) }, uniquingKeysWith: { a, _ in a })
    }
}
