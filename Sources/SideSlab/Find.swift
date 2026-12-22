import CoreServices
import SwiftUI

/// One thing the Find tab can do.
struct Command: Identifiable {
    enum Icon { case symbol(String), file(String) }

    var id: String
    var title: String
    var detail = ""
    var icon: Icon
    /// Extra words it answers to.
    var words = ""
    var other: (name: String, run: @MainActor () -> Void)?
    var run: @MainActor () -> Void
}

@MainActor
final class FindStore: ObservableObject {
    @Published var query = "" { didSet { if query != oldValue { search() } } }
    @Published private(set) var results: [Command] = []
    @Published var selected = 0
    /// Goes up each time the tab opens, so the field takes the keyboard again.
    @Published private(set) var opened = 0

    weak var model: AppModel?
    private var apps: [String] = []
    private var files: [Command] = []
    private var looking: Task<Void, Never>?
    /// How often each command was picked, to put favourites first.
    private var picks = UserDefaults.standard.dictionary(forKey: "picks") as? [String: Int] ?? [:]

    func open() {
        query = ""
        files = []
        opened += 1
        search()
        Task {
            apps = await Task.detached(priority: .userInitiated) { Self.installed() }.value
            reload()
            await model?.local.refreshPorts()
            await model?.local.refresh()
            reload()
        }
    }

    /// Adds what has just loaded without moving the selection.
    private func reload() {
        let text = query.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty { show(text) } else if selected == 0 { search() }
    }

    func move(_ step: Int) {
        guard !results.isEmpty else { return }
        selected = (selected + step + results.count) % results.count
    }

    func run(other: Bool = false) {
        guard results.indices.contains(selected) else { return }
        run(results[selected], other: other)
    }

    func run(_ command: Command, other: Bool = false) {
        // Clipboard rows and answers are different each time, so there's nothing to learn from them.
        if !["clip ", "answer", "quit "].contains(where: command.id.hasPrefix) { picks[command.id, default: 0] += 1 }
        // Keeps the list from growing forever with files opened once.
        if picks.count > 300 { picks = picks.filter { $0.value > 1 } }
        UserDefaults.standard.set(picks, forKey: "picks")
        // Runs once the notch is gone, so the app underneath has the keyboard back.
        model?.drawer?.close { other ? (command.other?.run ?? command.run)() : command.run() }
    }

    // MARK: Search

    private func search() {
        let text = query.trimmingCharacters(in: .whitespaces)
        selected = 0
        looking?.cancel()
        guard !text.isEmpty else {
            files = []
            results = Array(everything().filter { picks[$0.id] != nil }.sorted { (picks[$0.id] ?? 0) > (picks[$1.id] ?? 0) }.prefix(12))
            if results.isEmpty { results = starters() }
            return
        }
        show(text)
        guard text.count >= 2 else { files = []; return }
        looking = Task {
            // Waits for a pause in typing.
            guard (try? await Task.sleep(for: .milliseconds(150))) != nil else { return }
            let found = await Task.detached(priority: .userInitiated) { Self.spotlight(text) }.value
            guard !Task.isCancelled else { return }
            files = found.map(file)
            show(text)
        }
    }

    private func show(_ text: String) {
        let kept = results.indices.contains(selected) ? results[selected].id : nil, hadMoved = selected > 0
        var all: [Command] = []
        if let answer = Calculator.answer(text) {
            all.append(Command(id: "answer", title: answer, detail: "Copy", icon: .symbol("equal")) { [weak self] in self?.copy(answer) })
        }
        all += Self.ranked(everything() + quitting(text), for: text, picks: picks)
        all += searches(text)
        let known = Set(all.map(\.id))
        all += files.filter { !known.contains($0.id) && !known.contains("code \($0.id)") }
        results = Array(all.prefix(40))
        // Files arrive late and shouldn't move the selection.
        if hadMoved, let kept, let i = results.firstIndex(where: { $0.id == kept }) { selected = i }
    }

    static func ranked(_ all: [Command], for text: String, picks: [String: Int]) -> [Command] {
        all.compactMap { command -> (Command, Double)? in
            let title = Fuzzy.score(text, command.title), words = Fuzzy.score(text, command.words).map { $0 * 0.8 }
            guard let best = [title, words].compactMap({ $0 }).max() else { return nil }
            return (command, best + min(15, Double(picks[command.id] ?? 0) * 3))
        }.sorted { $0.1 > $1.1 }.prefix(20).map(\.0)
    }

    // MARK: What it knows

    private func everything() -> [Command] {
        guard let model else { return [] }
        var all = apps.map { path in
            Command(id: path, title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension, detail: "App", icon: .file(path),
                    other: ("Show in Finder", { Self.reveal(path) })) { Self.launch(path) }
        }
        all += Prefs.shared.saved.filter { !$0.takesQuery }.map(saved)
        all += model.clipboard.items.enumerated().map { i, text in
            Command(id: "clip \(i)", title: String(text.prefix(120)).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces),
                    detail: "Clipboard", icon: .symbol("doc.on.clipboard"), words: String(text.prefix(400))) { [weak self] in self?.deliver(text) }
        }
        all += (model.claude.agents).map { agent in
            Command(id: "agent \(agent.id)", title: agent.title, detail: agent.detail, icon: .symbol("sparkles"), words: "agent claude") { ClaudeStore.open(agent) }
        }
        all += (model.github.pulls ?? []).flatMap { group in
            group.items.map { pull in
                Command(id: "pull \(pull.id)", title: pull.title, detail: "#\(pull.number), \(group.status.rawValue)", icon: .symbol("arrow.triangle.pull"),
                        words: "pr \(pull.number) \(pull.repo)", other: ("Copy link", { [weak self] in self?.copy(pull.html_url) })) { Links.github(pull.html_url) }
            }
        }
        all += (model.github.repos ?? []).map { repo in
            Command(id: "repo \(repo.name)", title: repo.short, detail: "GitHub", icon: .symbol("arrow.triangle.branch"), words: "repo \(repo.name)",
                    other: ("Open Actions", { Links.github("https://github.com/\(repo.name)/actions") })) { Links.github("https://github.com/\(repo.name)") }
        }
        let editor = Self.editor
        all += model.local.paths.map { path in
            Command(id: "code \(path)", title: (path as NSString).lastPathComponent, detail: editor?.name ?? "Folder", icon: .file(path), words: "code project",
                    other: ("Show in Finder", { Self.reveal(path) })) {
                guard let editor else { NSWorkspace.shared.open(URL(fileURLWithPath: path)); return }
                NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: editor.app, configuration: NSWorkspace.OpenConfiguration())
            }
        }
        all += model.local.ports.map { port in
            Command(id: "port \(port.number)", title: "localhost:\(port.number)", detail: port.process, icon: .symbol("network"), words: "server") {
                NSWorkspace.shared.open(URL(string: "http://localhost:\(port.number)")!)
            }
        }
        all += Place.allCases.map { place in
            Command(id: place.rawValue, title: place.rawValue, detail: "Window", icon: .symbol(place.symbol), words: "window move resize") { Desk.move(place) }
        }
        return all + system(model)
    }

    private func system(_ model: AppModel) -> [Command] {
        var all = [
            Command(id: "lock", title: "Lock screen", detail: "System", icon: .symbol("lock")) { Desk.lock() },
            Command(id: "sleep", title: "Sleep display", detail: "System", icon: .symbol("moon")) { Desk.sleepDisplay() },
            Command(id: "dark", title: "Switch light or dark mode", detail: "System", icon: .symbol("circle.lefthalf.filled"), words: "appearance theme") {
                Desk.script("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
            },
            Command(id: "trash", title: "Empty Trash", detail: "System", icon: .symbol("trash")) { Self.emptyTrash() },
            Command(id: "awake", title: model.awake.isOn ? "Let this Mac sleep" : "Keep this Mac awake", detail: "SideSlab", icon: .symbol("cup.and.saucer"), words: "caffeinate") {
                model.awake.isOn.toggle()
            },
            Command(id: "focus", title: model.timer.ends != nil ? "Pause focus timer" : "Start focus timer", detail: "SideSlab", icon: .symbol("timer"), words: "pomodoro") { model.timer.toggle() },
            Command(id: "settings", title: "SideSlab settings", detail: "SideSlab", icon: .symbol("gearshape"), words: "preferences") { model.openSettings() },
        ]
        all += Prefs.shared.tabs.filter { $0 != .find }.map { tab in
            Command(id: "tab \(tab.key)", title: "Show \(tab.title)", detail: "SideSlab", icon: .symbol(tab.symbol), words: "tab") {
                model.drawer?.select(tab)
                model.drawer?.show(focus: true)
            }
        }
        return all
    }

    private func starters() -> [Command] {
        let ids = [Place.left.rawValue, Place.right.rawValue, "focus", "awake", "lock"]
        let all = everything()
        return ids.compactMap { id in all.first { $0.id == id } }
    }

    /// Only after typing "quit", so it can't be picked by accident.
    private func quitting(_ text: String) -> [Command] {
        guard text.lowercased().hasPrefix("quit") else { return [] }
        return NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != .current }.compactMap { app in
            guard let name = app.localizedName else { return nil }
            return Command(id: "quit \(name)", title: "Quit \(name)", detail: "Running", icon: app.bundleURL.map { .file($0.path) } ?? .symbol("xmark")) { app.terminate() }
        }
    }

    /// Links that take what you type: "google swift actors" uses that link, anything else offers them all at the end.
    private func searches(_ text: String) -> [Command] {
        Prefs.shared.saved.filter(\.takesQuery).map { link in
            let named = text.lowercased().hasPrefix(link.name.lowercased() + " ")
            let words = named ? String(text.dropFirst(link.name.count + 1)) : text
            return (named, Command(id: "search \(link.id)", title: "\(link.name): \(words)", detail: "Web", icon: .symbol("magnifyingglass")) {
                if let url = link.link(for: words) { NSWorkspace.shared.open(url) }
            })
        }.sorted { $0.0 && !$1.0 }.map(\.1)
    }

    private func saved(_ item: Saved) -> Command {
        Command(id: "saved \(item.id)", title: item.name, detail: item.isLink ? "Link" : "Snippet", icon: .symbol(item.isLink ? "link" : "text.quote")) { [weak self] in
            if item.isLink, let url = URL(string: item.text) { NSWorkspace.shared.open(url) } else {
                self?.deliver(item.filled(clipboard: NSPasteboard.general.string(forType: .string) ?? ""))
            }
        }
    }

    private func file(_ path: String) -> Command {
        Command(id: path, title: (path as NSString).lastPathComponent, detail: ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent, icon: .file(path),
                other: ("Show in Finder", { Self.reveal(path) })) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
    }

    // MARK: Doing things

    private func copy(_ text: String) { model?.clipboard.copy(text) }

    /// Copies, then pastes into the app you were using if macOS allows it.
    private func deliver(_ text: String) {
        copy(text)
        Desk.paste()
    }

    private static func launch(_ path: String) {
        let how = NSWorkspace.OpenConfiguration()
        how.activates = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: how)
    }

    private static func reveal(_ path: String) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }

    private static func emptyTrash() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Empty the Trash?"
        alert.informativeText = "Everything in it is deleted for good."
        alert.addButton(withTitle: "Empty Trash").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        if alert.runModal() == .alertFirstButtonReturn { Desk.script("tell application \"Finder\" to empty trash") }
    }

    /// The first of these that's installed.
    private static var editor: (name: String, app: URL)? {
        [("Cursor", "com.todesktop.230313mzl4w4u92"), ("VS Code", "com.microsoft.VSCode"), ("Zed", "dev.zed.Zed")].lazy.compactMap { name, id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { (name, $0) }
        }.first
    }

    private nonisolated static func installed() -> [String] {
        let files = FileManager.default
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                       NSHomeDirectory() + "/Applications", "/System/Library/CoreServices/Applications"]
        return folders.flatMap { folder in
            ((try? files.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.map { folder + "/" + $0 }
        } + ["/System/Library/CoreServices/Finder.app"]
    }

    /// Asks Spotlight's index for names in your home folder, most recently used first.
    nonisolated static func spotlight(_ text: String) -> [String] {
        let safe = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "*", with: "\\*")
        guard let query = MDQueryCreate(kCFAllocatorDefault, "kMDItemFSName == \"*\(safe)*\"cd" as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(query, [NSHomeDirectory()] as CFArray, 0)
        MDQuerySetMaxCount(query, 300)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        let library = NSHomeDirectory() + "/Library/"
        return (0..<MDQueryGetResultCount(query)).compactMap { i -> (String, Date)? in
            guard let raw = MDQueryGetResultAtIndex(query, i) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String, !path.hasPrefix(library),
                  !path.contains("/node_modules/"), !path.contains("/__pycache__"), !path.contains("/.") else { return nil }
            return (path, MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date ?? .distantPast)
        }.sorted { $0.1 > $1.1 }.prefix(8).map(\.0)
    }
}

struct FindPage: View {
    @ObservedObject var store: FindStore
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.soft)
                TextField("", text: $store.query, prompt: Text("Apps, files, commands, 12*7").foregroundStyle(Color(white: 0.5)))
                    .textFieldStyle(.plain).font(.system(size: 16)).focused($isTyping).autocorrectionDisabled()
                    .accessibilityLabel("Search")
            }
            .padding(.bottom, 2)
            ScrollViewReader { scroll in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(store.results.enumerated()), id: \.element.id) { i, command in
                            Button { store.run(command) } label: { FindRow(command: command, isSelected: i == store.selected) }
                                .buttonStyle(.plain)
                                .contextMenu { if let other = command.other { Button(other.name) { store.run(command, other: true) } } }
                                .accessibilityAddTraits(i == store.selected ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: store.selected) { _, i in
                    if store.results.indices.contains(i) { scroll.scrollTo(store.results[i].id) }
                }
            }
        }
        .task(id: store.opened) { isTyping = true }
    }
}

private struct FindRow: View {
    let command: Command
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 9) {
            Group {
                switch command.icon {
                case let .symbol(name): Image(systemName: name).font(.system(size: 13, weight: .medium))
                case let .file(path): Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
                }
            }
            .frame(width: 20, height: 20)
            Text(command.title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text(command.detail.count > 22 ? command.detail.prefix(21) + "…" : command.detail).font(.system(size: 11)).foregroundStyle(isSelected ? Color(white: 0.35) : Color.soft).fixedSize()
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .foregroundStyle(isSelected ? .black : .white)
        .background(isSelected ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
