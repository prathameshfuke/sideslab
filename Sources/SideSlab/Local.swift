import AppKit

struct LocalRepo: Identifiable, Equatable {
    var path: String
    var changed = 0
    var ahead = 0
    var conflicts = 0
    var hasUpstream = false

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var needsWork: Bool { changed > 0 || ahead > 0 }

    var detail: String {
        [conflicts > 0 ? (conflicts == 1 ? "1 conflict" : "\(conflicts) conflicts") : nil, ahead > 0 ? "\(ahead) to push" : nil, changed > 0 ? "\(changed) changed" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// Reads `git status --porcelain=v2 --branch`.
    init(path: String, status: String) {
        self.path = path
        for line in status.split(separator: "\n") {
            if line.hasPrefix("# branch.ab +") {
                hasUpstream = true
                ahead = Int(line.dropFirst(13).prefix { $0.isNumber }) ?? 0
            } else if !line.hasPrefix("#") {
                changed += 1
                if line.hasPrefix("u ") { conflicts += 1 }
            }
        }
    }
}

struct Port: Identifiable, Equatable {
    var number: Int
    var process: String
    var count = 1
    var pid: Int32?
    var id: Int { number }

    /// Folds a program with many ports into one row, so it can't bury the rest.
    static func grouped(_ ports: [Port]) -> [Port] {
        var seen = Set<String>()
        let sizes = Dictionary(grouping: ports, by: \.process).mapValues(\.count)
        return ports.compactMap { port in
            guard let size = sizes[port.process], size > 4 else { return port }
            guard seen.insert(port.process).inserted else { return nil }
            var row = port
            row.count = size
            return row
        }
    }

    private static let system: Set<String> = ["ControlCe", "ControlCenter", "rapportd", "sharingd", "identityservicesd"]

    /// Reads `lsof -F pcn`, where p lines give its number, c lines name the process and n lines its addresses.
    static func parse(_ text: String) -> [Port] {
        var process = "", pid: Int32?, found: [Int: Port] = [:]
        for line in text.split(separator: "\n") {
            if line.hasPrefix("p") { pid = Int32(line.dropFirst()) }
            if line.hasPrefix("c") { process = String(line.dropFirst()) }
            guard line.hasPrefix("n"), let number = line.split(separator: ":").last.flatMap({ Int($0) }),
                  number >= 1024, number < 49152, !system.contains(process) else { continue }
            found[number] = Port(number: number, process: process, pid: pid)
        }
        return found.values.sorted { $0.number < $1.number }
    }
}

@MainActor
final class LocalStore: ObservableObject {
    @Published private(set) var repos: [LocalRepo] = []
    @Published private(set) var ports: [Port] = []
    /// Every repo in your code folders, changed or not.
    private(set) var paths: [String] = []
    private var loading = false

    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let folders = Prefs.shared.folders
        let paths = await Task.detached(priority: .utility) { Self.find(in: folders) }.value
        self.paths = paths
        let found = await withTaskGroup(of: LocalRepo?.self) { group in
            // ponytail: capped at 60 repos, raise it if someone keeps more under one folder.
            var waiting = paths.prefix(60).makeIterator()
            for _ in 0..<6 { if let path = waiting.next() { group.addTask { await Self.status(path) } } }
            var all: [LocalRepo] = []
            for await repo in group {
                if let repo { all.append(repo) }
                if let path = waiting.next() { group.addTask { await Self.status(path) } }
            }
            return all
        }
        repos = found.filter(\.needsWork).sorted { ($1.conflicts, $1.ahead, $0.name) < ($0.conflicts, $0.ahead, $1.name) }
    }

    func refreshPorts() async {
        guard let text = try? await Shell.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"]) else { return }
        ports = Port.grouped(Port.parse(text))
    }

    /// Asks the program to quit, the way Control-C does, once it's clear the same one still has the port.
    func stop(_ port: Port) async {
        guard let pid = port.pid, pid > 1 else { return }
        let owner = try? await Shell.run("/usr/sbin/lsof", ["-nP", "-a", "-p", "\(pid)", "-iTCP:\(port.number)", "-sTCP:LISTEN", "-t"])
        if owner?.trimmingCharacters(in: .whitespacesAndNewlines) == "\(pid)" { kill(pid, SIGTERM) } else { NSSound.beep() }
        try? await Task.sleep(for: .seconds(1))
        await refreshPorts()
    }

    /// The folder itself, its children and their children.
    private nonisolated static func find(in folders: [String]) -> [String] {
        let files = FileManager.default
        func children(_ path: String) -> [String] {
            ((try? files.contentsOfDirectory(atPath: path)) ?? [])
                .filter { !$0.hasPrefix(".") && $0 != "node_modules" }.map { path + "/" + $0 }
        }
        func isRepo(_ path: String) -> Bool { files.fileExists(atPath: path + "/.git") }
        return folders.flatMap { folder -> [String] in
            if isRepo(folder) { return [folder] }
            return children(folder).flatMap { isRepo($0) ? [$0] : children($0).filter(isRepo) }
        }
    }

    private nonisolated static func status(_ path: String) async -> LocalRepo? {
        // A repo's own config can name a program to run here, so switch that off.
        guard let git = Shell.find("git"), let text = try? await Shell.run(
            git, ["-c", "core.fsmonitor=false", "-C", path, "status", "--porcelain=v2", "--branch"]) else { return nil }
        return LocalRepo(path: path, status: text)
    }
}
