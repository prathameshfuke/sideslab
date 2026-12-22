import Foundation

/// Read-only client for GitHub's hosted MCP server.
struct GitHubMCP {
    enum Problem: Error { case refused, failed }

    let token: String

    func call<T: Decodable>(_ tool: String, _ arguments: [String: Any], as type: T.Type) async throws -> T {
        try JSONDecoder().decode(T.self, from: Data(await text(tool, arguments).utf8))
    }

    func text(_ tool: String, _ arguments: [String: Any]) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.githubcopilot.com/mcp/")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("true", forHTTPHeaderField: "X-MCP-Readonly")
        request.setValue("actions,repos,pull_requests", forHTTPHeaderField: "X-MCP-Toolsets")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": ["name": tool, "arguments": arguments],
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw Problem.refused }
        guard status == 200 else { throw Problem.failed }
        return try Self.unwrap(data)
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

    var id: Int
    var status: String?
    var conclusion: String?
    var display_title: String?
    var html_url: String?

    var outcome: Outcome {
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

struct Review: Decodable, Identifiable {
    var id: Int
    var number: Int
    var title: String
    var html_url: String
    var repository_url: String?
    var repo: String { repository_url?.split(separator: "/").last.map(String.init) ?? "" }
}

@MainActor
final class GitHubStore: ObservableObject {
    @Published private(set) var repos: [RepoRuns] = []
    @Published private(set) var reviews: [Review] = []
    @Published private(set) var choices: [String] = []
    @Published private(set) var problem: String?
    @Published private(set) var loaded = false
    @Published private(set) var log: (title: String, text: String)?

    private var token: (account: String, value: String)?
    private var alerted: Set<Int>?
    private var refreshed = Date.distantPast
    private var loading = false

    private struct Page<T: Decodable>: Decodable { var items: [T] }
    private struct RunPage: Decodable { var workflow_runs: [Run] }
    private struct Repo: Decodable { var full_name: String }

    func refresh(olderThan age: TimeInterval) async {
        guard !loading, Date.now.timeIntervalSince(refreshed) > age else { return }
        loading = true
        defer { loading = false }
        do {
            let github = try await client()
            let names = try await watched(github)
            async let waiting = github.call(
                "search_pull_requests", ["query": "is:open review-requested:@me", "perPage": 20], as: Page<Review>.self)
            let found = await withTaskGroup(of: RepoRuns?.self) { group in
                for name in names { group.addTask { await Self.runs(github, name) } }
                var all: [String: RepoRuns] = [:]
                for await repo in group { if let repo { all[repo.name] = repo } }
                return names.compactMap { all[$0] }
            }
            reviews = try await waiting.items
            repos = found
            loaded = true
            problem = nil
            refreshed = .now
            alert()
        } catch GitHubMCP.Problem.refused {
            token = nil
            problem = "GitHub refused the login. Run gh auth refresh in Terminal."
        } catch let setup as Setup {
            problem = setup.message
        } catch {
            problem = "Couldn't reach GitHub. It'll try again shortly."
        }
    }

    func forget() {
        token = nil
        refreshed = .distantPast
        alerted = nil
        repos = []
        reviews = []
        choices = []
        loaded = false
    }

    func loadChoices() async {
        guard choices.isEmpty, let github = try? await client(),
              let page = try? await github.call("search_repositories", [
                "query": "user:\(token?.account ?? "")", "sort": "updated", "order": "desc", "perPage": 50,
              ], as: Page<Repo>.self) else { return }
        choices = page.items.map(\.full_name)
    }

    func showLog(_ repo: RepoRuns, _ run: Run) async {
        log = (repo.short, "Loading…")
        let parts = repo.name.split(separator: "/").map(String.init)
        do {
            let text = try await client().text("get_job_logs", [
                "owner": parts[0], "repo": parts[1], "run_id": run.id,
                "failed_only": true, "return_content": true, "tail_lines": 80,
            ])
            guard log != nil else { return }
            log = (repo.short, Self.logText(text))
        } catch {
            log = (repo.short, "Couldn't load the log. Open the run on GitHub instead.")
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
        let accounts = await Self.accounts()
        let chosen = Prefs.shared.githubAccount
        guard let account = accounts.contains(chosen) ? chosen : accounts.first,
              let value = try? await Shell.run(gh, ["auth", "token", "-u", account]) else {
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
        return try await github.call("search_repositories", [
            "query": "user:\(token?.account ?? "") pushed:>=\(since)", "sort": "updated", "order": "desc", "perPage": 8,
        ], as: Page<Repo>.self).items.map(\.full_name)
    }

    private nonisolated static func runs(_ github: GitHubMCP, _ name: String) async -> RepoRuns? {
        let parts = name.split(separator: "/").map(String.init)
        guard parts.count == 2, let page = try? await github.call("actions_list", [
            "method": "list_workflow_runs", "owner": parts[0], "repo": parts[1], "perPage": 5,
        ], as: RunPage.self), !page.workflow_runs.isEmpty else { return nil }
        return RepoRuns(name: name, runs: Array(page.workflow_runs.prefix(5)))
    }

    private func alert() {
        let failed = repos.compactMap { repo in repo.runs.first.flatMap { $0.outcome == .failed ? (repo, $0) : nil } }
        if let alerted, Prefs.shared.alertBuilds {
            for (repo, run) in failed where !alerted.contains(run.id) {
                Notifier.post("\(repo.short) failed", run.display_title ?? "Build failed", link: run.html_url)
            }
        }
        alerted = (alerted ?? []).union(failed.map(\.1.id))
    }
}
