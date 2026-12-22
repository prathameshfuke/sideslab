import AppKit
import JavaScriptCore

/// Something an agent wants to do, exactly as Claude Code described it.
struct Approval: Identifiable, Equatable {
    let id = UUID()
    let session: String
    let folder: String
    let tool: String
    let text: String
    fileprivate(set) var connection: Int32 = -1

    init?(_ data: Data) {
        guard let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let session = all["session_id"] as? String, let tool = all["tool_name"] as? String,
              // These need a choice or typed text, so they stay in Claude.
              tool != "AskUserQuestion", tool != "ExitPlanMode",
              var input = all["tool_input"] as? [String: Any] else { return nil }
        var parts: [String] = []
        if let command = input["command"] as? String {
            parts.append(command)
            input["command"] = nil
            // Claude's own summary could say something other than what the command does.
            if tool == "Bash" { input["description"] = nil }
        }
        for (key, value) in input.sorted(by: { $0.key < $1.key }) {
            let shown = value as? String ?? (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]))
                .map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
            parts.append("\(key): \(shown)")
        }
        self.session = session
        self.tool = Self.visible(tool)
        folder = Self.visible(((all["cwd"] as? String ?? "") as NSString).lastPathComponent)
        text = parts.isEmpty ? "No details given" : Self.visible(parts.joined(separator: "\n"))
    }

    /// Spells out invisible characters, which could otherwise hide or reorder part of a command.
    static func visible(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for c in text.unicodeScalars {
            switch c.properties.generalCategory {
            case .control where c != "\n" && c != "\t", .format, .lineSeparator, .paragraphSeparator:
                out.append(contentsOf: "\\u{\(String(c.value, radix: 16))}".unicodeScalars)
            default: out.append(c)
            }
        }
        return String(out)
    }

    static func reply(allow: Bool) -> String {
        let decision = allow ? #"{"behavior":"allow"}"# : #"{"behavior":"deny","message":"The user denied this in SideSlab."}"#
        return #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":\#(decision)}}"# + "\n"
    }
}

/// Holds permission requests from Claude Code until you answer here or in Claude, whichever comes first.
/// Claude shows its own prompt the whole time, so closing SideSlab never blocks or approves anything.
@MainActor
final class Approvals: ObservableObject {
    @Published private(set) var waiting: [Approval] = []
    var onAsk: ((Approval) -> Void)?

    private var listener: DispatchSourceRead?
    private var watcher: Task<Void, Never>?

    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SideSlab")
    private static let socketPath = folder.appendingPathComponent("approve.sock").path

    // MARK: Answering

    func answer(_ approval: Approval, allow: Bool) {
        guard waiting.contains(approval) else { return }
        let reply = Array(Approval.reply(allow: allow).utf8)
        if write(approval.connection, reply, reply.count) != reply.count { NSSound.beep() }
        drop(approval)
    }

    /// Hanging up without an answer leaves the decision to Claude's own prompt.
    func drop(_ approval: Approval) {
        guard let i = waiting.firstIndex(of: approval) else { return }
        close(waiting.remove(at: i).connection)
    }

    // MARK: Listening

    /// Listens on a socket only this user can reach.
    func start() {
        guard listener == nil else { return }
        let path = Self.socketPath
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }

        let files = FileManager.default
        try? files.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: Self.folder.path)
        unlink(path)
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        guard server >= 0 else { return }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(server, 16) == 0 else { close(server); return }

        let source = DispatchSource.makeReadSource(fileDescriptor: server, queue: .main)
        source.setEventHandler { [weak self] in
            let connection = accept(server, nil, nil)
            guard connection >= 0 else { return }
            Task { [weak self] in
                let approval = await Task.detached { Self.read(connection) }.value
                guard let self, self.listener != nil, let approval else { close(connection); return }
                self.waiting.append(approval)
                self.watch()
                self.onAsk?(approval)
            }
        }
        source.setCancelHandler { close(server) }
        source.resume()
        listener = source
    }

    func stop() {
        listener?.cancel()
        listener = nil
        unlink(Self.socketPath)
        waiting.forEach(drop)
    }

    private nonisolated static func read(_ connection: Int32) -> Approval? {
        var user = uid_t(), group = gid_t()
        guard getpeereid(connection, &user, &group) == 0, user == getuid() else { return nil }
        var on: Int32 = 1, patience = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = Darwin.read(connection, &buffer, buffer.count)
            if count == 0 { break }
            guard count > 0, data.count < 4_000_000 else { return nil }
            data.append(contentsOf: buffer.prefix(count))
        }
        var approval = Approval(data)
        approval?.connection = connection
        return approval
    }

    /// Claude Code doesn't say when you answered in the terminal, so watch for the session moving on.
    private func watch() {
        guard watcher == nil else { return }
        watcher = Task { [weak self] in
            var seen: Set<String> = []
            while let self, !self.waiting.isEmpty {
                let asking = await Task.detached(priority: .utility) { ClaudeStore.sessions().waiting }.value
                for approval in self.waiting where Self.isGone(approval.connection) || (seen.contains(approval.session) && !asking.contains(approval.session)) {
                    self.drop(approval)
                }
                seen.formUnion(asking)
                try? await Task.sleep(for: .seconds(1))
            }
            self?.watcher = nil
        }
    }

    private static func isGone(_ connection: Int32) -> Bool {
        var address = sockaddr_un(), size = socklen_t(MemoryLayout<sockaddr_un>.size)
        return withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(connection, $0, &size) }
        } != 0
    }

    // MARK: Claude Code's settings

    /// Does nothing when SideSlab is closed, and skips scripted runs, which nobody is there to approve.
    static let command = #"case "$CLAUDE_CODE_ENTRYPOINT" in sdk*) ;; *) /usr/bin/nc -U "$HOME/Library/Application Support/SideSlab/approve.sock" 2>/dev/null;; esac; true"#

    private static var settings: URL {
        URL(fileURLWithPath: NSHomeDirectory() + "/.claude/settings.json").resolvingSymlinksInPath()
    }

    static var isOn: Bool { (try? String(contentsOf: settings, encoding: .utf8))?.contains("SideSlab/approve.sock") == true }

    func set(_ on: Bool) throws {
        let files = FileManager.default, url = Self.settings
        let exists = files.fileExists(atPath: url.path)
        let old = exists ? try String(contentsOf: url, encoding: .utf8) : ""
        let new = try Self.edit(old, on: on)
        if exists {
            let backup = url.appendingPathExtension("sideslab-backup")
            try? files.removeItem(at: backup)
            try files.copyItem(at: url, to: backup)
        } else {
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let mode = exists ? try files.attributesOfItem(atPath: url.path)[.posixPermissions] : 0o600
        try new.write(to: url, atomically: true, encoding: .utf8)
        if let mode { try files.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path) }
        on ? start() : stop()
    }

    struct Unreadable: LocalizedError { var errorDescription: String? { "Claude Code's settings file isn't valid JSON, so SideSlab left it alone." } }

    /// JavaScript keeps the file's own key order, which Foundation's JSON doesn't.
    static func edit(_ text: String, on: Bool) throws -> String {
        let script = """
        (function (text, command, on) {
          const all = text.trim() ? JSON.parse(text) : {};
          if (typeof all !== "object" || all === null || Array.isArray(all)) throw new Error("not an object");
          const hooks = all.hooks ?? {};
          const ours = h => String(h.command ?? "").includes("SideSlab/approve.sock");
          const groups = (hooks.PermissionRequest ?? []).flatMap(g => {
            if (!(g.hooks ?? []).some(ours)) return [g];
            const rest = g.hooks.filter(h => !ours(h));
            return rest.length ? [{ ...g, hooks: rest }] : [];
          });
          if (on) groups.push({ matcher: "", hooks: [{ type: "command", command, timeout: 600 }] });
          if (groups.length) hooks.PermissionRequest = groups; else delete hooks.PermissionRequest;
          if (Object.keys(hooks).length) all.hooks = hooks; else delete all.hooks;
          return JSON.stringify(all, null, 2) + "\\n";
        })
        """
        guard let context = JSContext(), let result = context.evaluateScript(script)?.call(withArguments: [text, command, on]),
              context.exception == nil, result.isString else { throw Unreadable() }
        return result.toString()
    }
}
