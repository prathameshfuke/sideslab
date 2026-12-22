import Contacts
import CoreServices
import SwiftUI

/// One thing Find can do.
struct Command: Identifiable {
    enum Icon { case symbol(String), file(String), text(String), image(Data) }

    struct Act {
        var name: String
        var symbol = "arrow.right"
        /// True when the notch should stay open.
        var stays = false
        var run: @MainActor () -> Void
    }

    var id: String
    var title: String
    var detail = ""
    var icon: Icon
    /// Extra words it answers to.
    var words = ""
    /// What Return does.
    var verb = "Open"
    var stays = false
    /// The first one is also Command-Return.
    var more: [Act] = []
    var run: @MainActor () -> Void

    /// False for rows that are different each time, which can't have an alias, a shortcut or a pin.
    var isLasting: Bool { !["clip ", "answer", "quit ", "act ", "item ", "ask", "search ", "url", "define", "agent ", "port ", "remind"].contains(where: id.hasPrefix) }
}

@MainActor
final class FindStore: ObservableObject {
    struct Reading: Equatable { var title: String; var text: String; var isLoading = false }

    @Published var query = "" { didSet { if query != oldValue, naming == nil { search() } } }
    @Published private(set) var results: [Command] = []
    @Published var selected = 0
    /// Goes up each time the tab opens, so the field takes the keyboard again.
    @Published private(set) var opened = 0
    @Published private(set) var mode = Mode.root
    /// Its actions are on show.
    @Published private(set) var acting: Command?
    /// It's getting an alias, typed in the search field.
    @Published private(set) var naming: Command?
    /// It's getting a shortcut.
    @Published private(set) var recording: Command?
    @Published private(set) var reading: Reading?
    @Published private(set) var isLoading = false
    @Published private(set) var hint: String?

    weak var model: AppModel?
    private var apps: [String] = []
    private var files: [Command] = []
    private var items: [Command] = []
    private var shortcuts: [String] = []
    private var scripts: [Script] = []
    private var looking: Task<Void, Never>?
    private var loading: Task<Void, Never>?
    private var before: (query: String, selected: Int) = ("", 0)
    /// How often each command was picked, to put favourites first.
    private var picks = UserDefaults.standard.dictionary(forKey: "picks") as? [String: Int] ?? [:]
    private var rates = UserDefaults.standard.dictionary(forKey: "rates") as? [String: Double] ?? [:]
    private var prefs: Prefs { .shared }

    // MARK: Opening and moving around

    func open() {
        leave()
        opened += 1
        search()
        Task {
            await loadApps()
            reload()
            shortcuts = ((try? await Shell.run("/usr/bin/shortcuts", ["list"])) ?? "").split(separator: "\n").map(String.init)
            scripts = await Task.detached { Script.all() }.value
            await model?.local.refreshPorts()
            await model?.local.refresh()
            reload()
        }
    }

    private func loadApps() async { apps = await Task.detached(priority: .userInitiated) { Self.installed() }.value }

    /// Back to the start, letting go of anything big.
    func leave() {
        looking?.cancel()
        loading?.cancel()
        mode = .root
        acting = nil
        naming = nil
        // Shortcuts are paused while recording one.
        if recording != nil { recording = nil; model?.drawer?.applyShortcut() }
        reading = nil
        hint = nil
        isLoading = false
        items = []
        files = []
        query = ""
    }

    /// Steps out of whatever is on top. False when there's nothing left to step out of.
    func back() -> Bool {
        hint = nil
        if recording != nil { recording = nil; model?.drawer?.applyShortcut(); return true }
        if naming != nil { naming = nil; restore(); return true }
        if reading != nil { looking?.cancel(); reading = nil; return true }
        if acting != nil { acting = nil; restore(); return true }
        guard mode != .root else { return false }
        loading?.cancel()
        mode = .root
        items = []
        isLoading = false
        query = ""
        search()
        return true
    }

    private func restore() {
        query = before.query
        search()
        if results.indices.contains(before.selected) { selected = before.selected }
    }

    func enter(_ new: Mode) {
        acting = nil
        mode = new
        items = []
        query = ""
        load()
    }

    private func load() {
        loading?.cancel()
        isLoading = true
        let mode = mode
        loading = Task {
            let found = await list(mode)
            guard !Task.isCancelled, self.mode == mode else { return }
            items = found
            isLoading = false
            if acting == nil, naming == nil { search(keeping: true) }
        }
        search()
    }

    /// Adds what has just loaded without moving the selection.
    private func reload() { if mode == .root, acting == nil, naming == nil, reading == nil { search(keeping: true) } }

    func move(_ step: Int) {
        guard !results.isEmpty else { return }
        selected = (selected + step + results.count) % results.count
    }

    /// Keys the search field shouldn't get. True when the key was used.
    func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if let command = recording {
            guard let shortcut = Shortcut(event: event) else { hint = "Include Control, Option or Command."; return true }
            var keys = prefs.commandKeys
            if let other = keys.first(where: { $0.value == shortcut.rawValue && $0.key != command.id }) { keys[other.key] = nil }
            keys[command.id] = shortcut.rawValue
            prefs.commandKeys = keys
            recording = nil
            model?.drawer?.applyShortcut()
            hint = model?.drawer?.failedKeys.contains(command.id) == true ? "Another app is using \(shortcut.display)." : "\(shortcut.display) now runs \(command.title)."
            return true
        }
        switch (event.keyCode, flags) {
        case (126, []), (35, .control): move(-1)
        case (125, []), (45, .control): move(1)
        case (36, []), (76, []): submit()
        case (36, .command), (76, .command): submit(other: true)
        case (40, .command): toggleActions()
        case (47, .command): if let command = current { pin(command) }
        case (8, .command) where reading != nil: copyReading()
        case (51, []) where query.isEmpty: _ = back()
        default: return false
        }
        return true
    }

    private var current: Command? { acting ?? (results.indices.contains(selected) ? results[selected] : nil) }

    private func submit(other: Bool = false) {
        if let command = naming { return saveAlias(command) }
        if reading != nil { return copyReading() }
        guard results.indices.contains(selected) else { return }
        run(results[selected], other: other)
    }

    func run(_ command: Command, other: Bool = false) {
        if command.isLasting, acting == nil {
            picks[command.id, default: 0] += 1
            // Keeps the list from growing forever with files opened once.
            if picks.count > 300 { picks = picks.filter { $0.value > 1 } }
            UserDefaults.standard.set(picks, forKey: "picks")
        }
        let act = other ? command.more.first : nil
        let work = act?.run ?? command.run
        if act?.stays ?? command.stays { return work() }
        if let drawer = model?.drawer { drawer.close(then: work) } else { work() }
    }

    /// Runs a command from its own shortcut.
    func run(id: String) {
        Task {
            if apps.isEmpty { await loadApps() }
            if shortcuts.isEmpty, id.hasPrefix("shortcut ") { shortcuts = [String(id.dropFirst(9))] }
            if id.hasPrefix("script ") { scripts = await Task.detached { Script.all() }.value }
            guard let command = everything().first(where: { $0.id == id }) else { return NSSound.beep() }
            if command.stays {
                model?.drawer?.select(.find)
                model?.drawer?.show(focus: true)
                command.run()
            } else { run(command) }
        }
    }

    // MARK: Actions, aliases, shortcuts and pins

    func toggleActions() {
        if acting != nil { _ = back(); return }
        guard naming == nil, reading == nil, let command = current else { return }
        before = (query, selected)
        acting = command
        query = ""
        search()
    }

    func showActions(of command: Command) {
        if let i = results.firstIndex(where: { $0.id == command.id }) { selected = i }
        toggleActions()
    }

    private func actions(of command: Command) -> [Command] {
        var all = [Command(id: "act run", title: command.verb, detail: "↩", icon: .symbol("return"), stays: command.stays, run: command.run)]
        all += command.more.enumerated().map { i, act in
            Command(id: "act \(i)", title: act.name, detail: i == 0 ? "⌘↩" : "", icon: .symbol(act.symbol), stays: act.stays, run: act.run)
        }
        guard command.isLasting else { return all }
        let isPinned = prefs.favorites.contains(command.id), alias = prefs.aliases[command.id], key = prefs.commandKeys[command.id].flatMap(Shortcut.init(rawValue:))
        all.append(Command(id: "act pin", title: isPinned ? "Unpin" : "Pin to the top", detail: "⌘.", icon: .symbol(isPinned ? "pin.slash" : "pin"), stays: true) { [weak self] in self?.pin(command) })
        all.append(Command(id: "act alias", title: alias == nil ? "Add alias" : "Change alias", detail: alias ?? "", icon: .symbol("character.cursor.ibeam"), stays: true) { [weak self] in
            self?.naming = command
            self?.query = alias ?? ""
        })
        all.append(Command(id: "act key", title: key == nil ? "Add shortcut" : "Change shortcut", detail: key?.display ?? "", icon: .symbol("keyboard"), stays: true) { [weak self] in
            self?.model?.drawer?.pauseShortcut()
            self?.recording = command
        })
        if key != nil {
            all.append(Command(id: "act nokey", title: "Remove shortcut", icon: .symbol("keyboard.badge.ellipsis"), stays: true) { [weak self] in
                self?.prefs.commandKeys[command.id] = nil
                self?.model?.drawer?.applyShortcut()
                _ = self?.back()
            })
        }
        if picks[command.id] != nil {
            all.append(Command(id: "act forget", title: "Reset ranking", icon: .symbol("arrow.counterclockwise"), stays: true) { [weak self] in
                self?.picks[command.id] = nil
                UserDefaults.standard.set(self?.picks, forKey: "picks")
                _ = self?.back()
            })
        }
        return all
    }

    private func pin(_ command: Command) {
        if command.id.hasPrefix("clip "), let clip = model?.clipboard.items.first(where: { "clip \($0.id)" == command.id }) { model?.clipboard.togglePin(clip) } else {
            guard command.isLasting else { return NSSound.beep() }
            if prefs.favorites.contains(command.id) { prefs.favorites.removeAll { $0 == command.id } } else { prefs.favorites.append(command.id) }
        }
        if acting != nil { _ = back() } else { search(keeping: true) }
    }

    private func saveAlias(_ command: Command) {
        let alias = query.trimmingCharacters(in: .whitespaces).lowercased()
        var all = prefs.aliases.filter { $0.value != alias }
        all[command.id] = alias.isEmpty ? nil : alias
        prefs.aliases = all
        naming = nil
        acting = nil
        query = ""
        search()
    }

    private func read(_ title: String, _ work: @escaping () async -> String) {
        reading = Reading(title: title, text: "", isLoading: true)
        looking?.cancel()
        looking = Task {
            let text = await work()
            guard !Task.isCancelled, reading?.title == title else { return }
            reading = Reading(title: title, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func copyReading(paste: Bool = false) {
        guard let reading, !reading.isLoading, !reading.text.isEmpty else { return }
        let work = { [weak self] in paste ? self?.deliver(reading.text) : self?.copy(reading.text) }
        model?.drawer?.close { _ = work() }
    }

    // MARK: Search

    private func search(keeping: Bool = false) {
        guard naming == nil else { return }
        let text = query.trimmingCharacters(in: .whitespaces), kept = keeping && selected > 0 && results.indices.contains(selected) ? results[selected].id : nil
        defer {
            // Things that arrive late shouldn't move the selection.
            selected = kept.flatMap { id in results.firstIndex { $0.id == id } } ?? 0
        }
        if let acting {
            results = text.isEmpty ? actions(of: acting) : Self.ranked(actions(of: acting), for: text)
            return
        }
        if mode != .root {
            let all = mode == .clipboard ? clips() : items
            results = text.isEmpty ? Array(all.prefix(150)) : Self.ranked(all, for: text, limit: 80)
            if mode == .files, !keeping { findFiles(text, contents: true) }
            return
        }
        if !keeping { looking?.cancel() }
        guard !text.isEmpty else {
            files = []
            let all = everything(), pinned = prefs.favorites.compactMap { id in all.first { $0.id == id } }
            let often = all.filter { picks[$0.id] != nil && !prefs.favorites.contains($0.id) }.sorted { (picks[$0.id] ?? 0) > (picks[$1.id] ?? 0) }
            results = pinned + often.prefix(12)
            if results.count < 6 { results += starters(all).filter { new in !results.contains { $0.id == new.id } } }
            return
        }
        if !keeping, reading == nil { findFiles(text, contents: false) }
        var all: [Command] = []
        if let answer = Calculator.answer(text, rates: rates) {
            all.append(Command(id: "answer", title: answer, detail: "Copy", icon: .symbol("equal"), verb: "Copy answer",
                               more: [.init(name: "Paste answer", symbol: "doc.on.clipboard") { [weak self] in self?.deliver(answer) }]) { [weak self] in self?.copy(answer) })
        } else if Calculator.amount(text) != nil { loadRates() }
        if let url = Self.address(text) {
            all.append(Command(id: "url", title: text, detail: "Open link", icon: .symbol("globe")) { NSWorkspace.shared.open(url) })
        }
        all += special(text)
        all += Self.ranked(everything() + quitting(text), for: text, picks: picks, aliases: prefs.aliases)
        all += searches(text)
        let known = Set(all.map(\.id))
        all += files.filter { !known.contains($0.id) && !known.contains("code \($0.id)") }
        results = Array(all.prefix(50))
    }

    private func findFiles(_ text: String, contents: Bool) {
        guard text.count >= 2 else { files = []; if contents { items = [] }; return }
        looking?.cancel()
        looking = Task {
            // Waits for a pause in typing.
            guard (try? await Task.sleep(for: .milliseconds(120))) != nil else { return }
            let found = await Task.detached(priority: .userInitiated) { Self.spotlight(text, contents: contents) }.value
            guard !Task.isCancelled else { return }
            if contents {
                guard mode == .files, acting == nil else { return }
                items = found.map(file)
                results = items
            } else {
                files = found.map(file)
                reload()
            }
        }
    }

    /// Asks for today's rates only once you've typed an amount of money.
    private func loadRates() {
        let last = UserDefaults.standard.double(forKey: "ratesRead")
        guard rates.isEmpty || Date.now.timeIntervalSince1970 - last > 43200, !isLoading else { return }
        isLoading = true
        Task {
            struct Reply: Decodable { var rates: [String: Double] }
            defer { isLoading = false }
            guard let (data, _) = try? await Net.session.data(from: URL(string: "https://api.frankfurter.dev/v1/latest?base=EUR")!),
                  let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return }
            rates = reply.rates.merging(["EUR": 1]) { a, _ in a }
            UserDefaults.standard.set(rates, forKey: "rates")
            UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: "ratesRead")
            reload()
        }
    }

    static func ranked(_ all: [Command], for text: String, picks: [String: Int] = [:], aliases: [String: String] = [:], limit: Int = 24) -> [Command] {
        let query = Fuzzy.Query(text), typed = text.lowercased()
        return all.compactMap { command -> (Command, Double)? in
            if let alias = aliases[command.id] {
                if alias == typed { return (command, 1000) }
                if alias.hasPrefix(typed) { return (command, 200) }
            }
            let title = query.score(command.title), words = command.words.isEmpty ? nil : query.score(command.words).map { $0 * 0.8 }
            guard let best = [title, words].compactMap({ $0 }).max() else { return nil }
            return (command, best + min(15, Double(picks[command.id] ?? 0) * 3))
        }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    /// Something that looks like a web address, such as github.com/apple.
    nonisolated static func address(_ text: String) -> URL? {
        if text.wholeMatch(of: #/https?:\/\/\S+/#) != nil { return URL(string: text) }
        if text.wholeMatch(of: #/localhost(?::\d+)?(?:\/\S*)?/#) != nil { return URL(string: "http://" + text) }
        guard let match = text.wholeMatch(of: #/(?:[a-zA-Z0-9-]+\.)+([a-zA-Z]{2,})(?:\/\S*)?/#) else { return nil }
        let endings: Set = ["com", "org", "net", "dev", "io", "ai", "app", "co", "in", "uk", "de", "eu", "us", "me", "sh", "gg", "tv", "xyz", "edu", "gov", "fr", "so", "tech", "cloud", "page", "site"]
        return endings.contains(match.1.lowercased()) ? URL(string: "https://" + text) : nil
    }

    // MARK: What it knows

    private func everything() -> [Command] {
        guard let model else { return [] }
        var all = apps.map(app)
        all += modes
        all += prefs.saved.filter { !$0.takesQuery }.map(saved)
        all += model.claude.agents.map { agent in
            Command(id: "agent \(agent.id)", title: agent.title, detail: agent.detail, icon: .symbol("sparkles"), words: "agent claude") { ClaudeStore.open(agent) }
        }
        all += (model.github.pulls ?? []).flatMap { group in
            group.items.map { pull in
                Command(id: "pull \(pull.id)", title: pull.title, detail: "#\(pull.number), \(group.status.rawValue)", icon: .symbol("arrow.triangle.pull"),
                        words: "pr \(pull.number) \(pull.repo)", more: [.init(name: "Copy link", symbol: "link") { [weak self] in self?.copy(pull.html_url) }]) { Links.github(pull.html_url) }
            }
        }
        all += (model.github.repos ?? []).map { repo in
            let page = "https://github.com/\(repo.name)"
            return Command(id: "repo \(repo.name)", title: repo.short, detail: "GitHub", icon: .symbol("arrow.triangle.branch"), words: "repo \(repo.name)", more: [
                .init(name: "Open Actions", symbol: "bolt") { Links.github(page + "/actions") },
                .init(name: "Open pull requests", symbol: "arrow.triangle.pull") { Links.github(page + "/pulls") },
                .init(name: "Copy link", symbol: "link") { [weak self] in self?.copy(page) },
            ]) { Links.github(page) }
        }
        let editor = Self.editor
        all += model.local.paths.map { path in
            Command(id: "code \(path)", title: (path as NSString).lastPathComponent, detail: editor?.name ?? "Folder", icon: .file(path), words: "code project", more: fileActions(path)) {
                guard let editor else { NSWorkspace.shared.open(URL(fileURLWithPath: path)); return }
                NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: editor.app, configuration: NSWorkspace.OpenConfiguration())
            }
        }
        all += model.local.ports.map { port in
            Command(id: "port \(port.number)", title: "localhost:\(port.number)", detail: port.process, icon: .symbol("network"), words: "server",
                    more: port.count == 1 && port.pid != nil ? [.init(name: "Stop server", symbol: "stop") { Task { await model.local.stop(port) } }] : []) {
                NSWorkspace.shared.open(URL(string: "http://localhost:\(port.number)")!)
            }
        }
        all += Place.allCases.map { place in
            Command(id: place.rawValue, title: place.rawValue, detail: "Window", icon: .symbol(place.symbol), words: "window move resize", verb: "Move window") { Desk.move(place) }
        }
        all += shortcuts.map { name in
            Command(id: "shortcut \(name)", title: name, detail: "Shortcut", icon: .symbol("square.stack.3d.up"), words: "shortcut", verb: "Run") {
                Task {
                    do { _ = try await Shell.run("/usr/bin/shortcuts", ["run", "--", name], timeout: 300) } catch { Notifier.explain("\(name) didn't finish", "Run it in the Shortcuts app to see why.") }
                }
            }
        }
        all += scripts.map { script in
            Command(id: "script \(script.file.path)", title: script.title, detail: "Script", icon: .symbol("terminal"), words: "script", verb: "Run", stays: !script.isQuiet,
                    more: [.init(name: "Show in Finder", symbol: "folder") { Self.reveal(script.file.path) }]) { [weak self] in
                let run = { () async -> String in
                    do { return try await Shell.run(script.file.path, [], timeout: 120) } catch let error as Shell.Failure { return "The script stopped with error \(error.status)." } catch { return "The script couldn't start. \(error.localizedDescription)" }
                }
                if script.isQuiet { Task { _ = await run() } } else {
                    self?.read(script.title) { let text = await run(); return text.isEmpty ? "Done" : text }
                }
            }
        }
        all += Mac.panes.map { name, id, words in
            Command(id: "pane \(id)", title: name, detail: "Settings", icon: .symbol("gearshape.2"), words: "settings " + words) {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:\(id)")!)
            }
        }
        return all + system(model)
    }

    private var modes: [Command] {
        func open(_ mode: Mode, _ title: String, _ symbol: String, _ words: String) -> Command {
            Command(id: "mode \(title)", title: title, detail: "SideSlab", icon: .symbol(symbol), words: words, stays: true) { [weak self] in self?.enter(mode) }
        }
        return [
            open(.clipboard, "Clipboard history", "doc.on.clipboard", "copied paste"), open(.emoji, "Emoji & symbols", "face.smiling", "picker character"),
            open(.windows, "Switch windows", "macwindow.on.rectangle", "open windows"), open(.menus, "Search menu items", "filemenu.and.selection", "menu bar"),
            open(.files, "Search files", "doc.text.magnifyingglass", "find contents"), open(.schedule, "My schedule", "calendar", "calendar meetings events"),
            open(.processes, "Stop a process", "xmark.octagon", "kill force quit"), open(.contacts, "Search contacts", "person.crop.circle", "people phone email"),
            open(.notes, "Search notes", "note.text", "notes"),
        ]
    }

    private func system(_ model: AppModel) -> [Command] {
        func does(_ id: String, _ title: String, _ symbol: String, _ words: String = "", _ detail: String = "System", _ run: @escaping @MainActor () -> Void) -> Command {
            Command(id: id, title: title, detail: detail, icon: .symbol(symbol), words: words, verb: title, run: run)
        }
        var all = [
            does("lock", "Lock screen", "lock") { Desk.lock() },
            does("sleep", "Sleep display", "moon") { Desk.sleepDisplay() },
            does("sleepmac", "Sleep", "moon.zzz", "suspend") { Mac.sleep() },
            does("saver", "Start screen saver", "sparkles.tv") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")) },
            does("restart", "Restart", "arrow.clockwise", "reboot") { Mac.end("restart") },
            does("shutdown", "Shut down", "power", "power off") { Mac.end("shut down") },
            does("logout", "Log out", "rectangle.portrait.and.arrow.right") { Mac.end("log out") },
            does("dark", "Switch light or dark mode", "circle.lefthalf.filled", "appearance theme") {
                Desk.script("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
            },
            does("trash", "Empty Trash", "trash") { Self.emptyTrash() },
            does("opentrash", "Open Trash", "trash.square") { Desk.script("tell application \"Finder\"\nopen trash\nactivate\nend tell") },
            does("eject", "Eject all disks", "eject") { Mac.ejectAll() },
            does("hidden", "Show or hide hidden files", "eye", "finder dotfiles") { Mac.toggleHiddenFiles() },
            does("stage", "Turn Stage Manager on or off", "squares.leading.rectangle") { Mac.toggleStageManager() },
            does("wifi", "Turn Wi-Fi on or off", "wifi", "wireless network") { Mac.toggleWiFi() },
            does("mute", "Mute or unmute", "speaker.slash", "sound volume") { Mac.mute() },
            does("louder", "Volume up", "speaker.wave.3", "sound louder") { Mac.volume(10) },
            does("quieter", "Volume down", "speaker.wave.1", "sound quieter") { Mac.volume(-10) },
            does("hideothers", "Hide other apps", "eye.slash") { Mac.hideOthers() },
            does("showall", "Show all apps", "eye", "unhide") { Mac.showAll() },
            does("quitothers", "Quit other apps", "xmark.circle", "close all") { Mac.quitOthers() },
            does("fullscreen", "Full screen", "arrow.up.left.and.arrow.down.right", "window toggle", "Window") { Desk.toggleFullScreen() },
            does("minimize", "Minimize window", "minus.circle", "", "Window") { Desk.minimize() },
            does("play", "Play or pause music", "playpause", "spotify song", "Music") { model.music.send(.playPause) },
            does("next", "Next song", "forward.end", "spotify music skip", "Music") { model.music.send(.next) },
            does("previous", "Previous song", "backward.end", "spotify music", "Music") { model.music.send(.previous) },
            does("color", "Pick a color", "eyedropper", "colour hex", "SideSlab") { [weak self] in
                NSColorSampler().show { color in
                    guard let c = color?.usingColorSpace(.sRGB) else { return }
                    let hex = String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
                    Task { @MainActor in self?.copy(hex); Notifier.post("Color copied", hex) }
                }
            },
            does("shot", "Copy part of the screen", "camera.viewfinder", "screenshot capture", "SideSlab") { [weak self] in
                Task { if let image = await Mac.screenshot(), let picture = NSBitmapImageRep(data: image) { self?.model?.clipboard.copy(Clip(kind: .image, text: "\(picture.pixelsWide) × \(picture.pixelsHigh)", image: image)) } }
            },
            does("ocr", "Copy text from the screen", "text.viewfinder", "ocr screenshot recognize", "SideSlab") { [weak self] in
                Task {
                    guard let image = await Mac.screenshot() else { return }
                    let text = await Reader.text(in: image)
                    if text.isEmpty { Notifier.post("No text found", "Try selecting a larger area.") } else { self?.copy(text); Notifier.post("Text copied", String(text.prefix(120))) }
                }
            },
            does("newnote", "New note", "square.and.pencil", "floating write", "SideSlab") { Notes.create() },
            does("scripts", "Open Scripts folder", "folder", "script commands", "SideSlab") {
                try? FileManager.default.createDirectory(at: Script.folder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(Script.folder)
            },
            does("awake", model.awake.isOn ? "Let this Mac sleep" : "Keep this Mac awake", "cup.and.saucer", "caffeinate", "SideSlab") { model.awake.isOn.toggle() },
            does("focus", model.timer.ends != nil ? "Pause focus timer" : "Start focus timer", "timer", "pomodoro", "SideSlab") { model.timer.toggle() },
            does("settings", "SideSlab settings", "gearshape", "preferences", "SideSlab") { model.openSettings() },
        ]
        all += [0, 25, 50, 75, 100].map { level in does("volume \(level)", "Set volume to \(level)%", "speaker.wave.2", "sound") { Mac.setVolume(level) } }
        if let meeting = model.calendar.next, let link = meeting.link {
            all.append(does("join", "Join \(meeting.title)", "video", "meeting call zoom teams", "Meeting") { NSWorkspace.shared.open(link) })
        }
        all += prefs.tabs.filter { $0 != .find }.map { tab in
            does("tab \(tab.key)", "Show \(tab.title)", tab.symbol, "tab", "SideSlab") {
                model.drawer?.select(tab)
                model.drawer?.show(focus: true)
            }
        }
        return all
    }

    private func starters(_ all: [Command]) -> [Command] {
        ["mode Clipboard history", "mode Emoji & symbols", "mode Switch windows", Place.left.rawValue, Place.right.rawValue, "focus", "color", "lock"].compactMap { id in all.first { $0.id == id } }
    }

    /// Only after typing "quit", so it can't be picked by accident.
    private func quitting(_ text: String) -> [Command] {
        guard text.lowercased().hasPrefix("quit") else { return [] }
        return NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != .current }.compactMap { app in
            guard let name = app.localizedName else { return nil }
            return Command(id: "quit \(name)", title: "Quit \(name)", detail: "Running", icon: app.bundleURL.map { .file($0.path) } ?? .symbol("xmark"), verb: "Quit",
                           more: [.init(name: "Force quit", symbol: "xmark.octagon") {
                               if Mac.confirm("Force quit \(name)?", "Unsaved work in it is lost.", "Force quit") { app.forceTerminate() }
                           }]) { app.terminate() }
        }
    }

    /// Commands that take the rest of what you type: "define word", "ask why is the sky blue", "remind me to call mum at 5pm".
    private func special(_ text: String) -> [Command] {
        var all: [Command] = []
        let lower = text.lowercased()
        if lower.hasPrefix("define "), text.count > 7 {
            let word = String(text.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            all.append(Command(id: "define", title: "Define \(word)", detail: "Dictionary", icon: .symbol("character.book.closed"), stays: true) { [weak self] in
                self?.read(word) { await Task.detached { Mac.define(word) }.value ?? "No definition found." }
            })
        }
        if let match = lower.firstMatch(of: #/^(?:remind me to |remind me |remind |reminder )/#) {
            let what = String(text.dropFirst(match.0.count)), (title, date) = Mac.split(what)
            if !what.isEmpty {
                all.append(Command(id: "remind", title: "Remind me: \(title)", detail: date?.formatted(date: .abbreviated, time: .shortened) ?? "No time", icon: .symbol("checklist"), verb: "Add reminder") {
                    Task { await Mac.remind(what) }
                })
            }
        }
        if lower.hasPrefix("ask "), text.count > 4 { all.append(ask(String(text.dropFirst(4)))) }
        // A saved item with its name typed first gets the rest: "greeting Sam".
        for item in prefs.saved where item.takesQuery && !item.isLink && lower.hasPrefix(item.name.lowercased() + " ") {
            let words = String(text.dropFirst(item.name.count + 1))
            all.append(Command(id: "search \(item.id)", title: "\(item.name): \(words)", detail: "Snippet", icon: .symbol("text.quote"), verb: "Paste") { [weak self] in
                self?.deliver(item.filled(clipboard: NSPasteboard.general.string(forType: .string) ?? "", query: words))
            })
        }
        return all
    }

    /// Uses the Claude Code login you already have. It can only answer: every tool is switched off.
    private func ask(_ question: String) -> Command {
        Command(id: "ask", title: "Ask Claude: \(question)", detail: "Claude", icon: .symbol("sparkles"), verb: "Ask", stays: true) { [weak self] in
            self?.read(question) {
                guard let claude = Shell.find("claude") else { return "Install Claude Code and sign in to use this." }
                do {
                    return try await Shell.run(claude, ["-p", "Question:\n" + question, "--model", "sonnet", "--tools", "", "--safe-mode", "--strict-mcp-config", "--no-session-persistence",
                                                       "--system-prompt", "Answer in plain text without Markdown, as briefly as the question allows."], timeout: 120)
                } catch { return "Claude didn't answer. Check that claude works in Terminal." }
            }
        }
    }

    /// Links that take what you type: "google swift actors" uses that link, anything else offers them all at the end.
    private func searches(_ text: String) -> [Command] {
        let links = prefs.saved.filter { $0.takesQuery && $0.isLink }.map { link in
            let named = text.lowercased().hasPrefix(link.name.lowercased() + " ")
            let words = named ? String(text.dropFirst(link.name.count + 1)) : text
            return (named, Command(id: "search \(link.id)", title: "\(link.name): \(words)", detail: "Web", icon: .symbol("magnifyingglass")) {
                if let url = link.link(for: words) { NSWorkspace.shared.open(url) }
            })
        }.sorted { $0.0 && !$1.0 }.map(\.1)
        return links + (text.count > 2 && !text.lowercased().hasPrefix("ask ") ? [ask(text)] : [])
    }

    private func saved(_ item: Saved) -> Command {
        if item.isPath {
            let path = (item.text as NSString).expandingTildeInPath
            return Command(id: "saved \(item.id)", title: item.name, detail: "Saved", icon: .file(path), more: fileActions(path)) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        }
        let fill = { item.filled(clipboard: NSPasteboard.general.string(forType: .string) ?? "") }
        if item.isLink, let url = URL(string: item.text) {
            return Command(id: "saved \(item.id)", title: item.name, detail: "Link", icon: .symbol("link"), more: [.init(name: "Copy link", symbol: "link") { [weak self] in self?.copy(item.text) }]) { NSWorkspace.shared.open(url) }
        }
        return Command(id: "saved \(item.id)", title: item.name, detail: item.keyword ?? "Snippet", icon: .symbol("text.quote"), words: item.keyword ?? "", verb: "Paste",
                       more: [.init(name: "Copy", symbol: "doc.on.doc") { [weak self] in self?.copy(Expander.cursor(fill()).0) }]) { [weak self] in self?.deliver(Expander.cursor(fill()).0) }
    }

    private func app(_ path: String) -> Command {
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var more: [Command.Act] = [
            .init(name: "Show in Finder", symbol: "folder") { Self.reveal(path) },
            .init(name: "Copy path", symbol: "doc.on.doc") { [weak self] in self?.copy(path) },
            .init(name: "Quit", symbol: "xmark") {
                let running = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == path }
                if running.isEmpty { NSSound.beep() } else { running.forEach { $0.terminate() } }
            },
        ]
        if path.hasPrefix("/Applications/") {
            more.append(.init(name: "Move to Trash", symbol: "trash") {
                guard Mac.confirm("Move \(name) to the Trash?", "You can put it back from the Trash.", "Move to Trash") else { return }
                NSWorkspace.shared.recycle([URL(fileURLWithPath: path)]) { _, error in
                    if let error { Task { @MainActor in Notifier.explain("Couldn't move \(name)", error.localizedDescription) } }
                }
            })
        }
        return Command(id: path, title: name, detail: "App", icon: .file(path), more: more) { Self.launch(path) }
    }

    private func file(_ path: String) -> Command {
        Command(id: path, title: (path as NSString).lastPathComponent, detail: ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent, icon: .file(path),
                more: fileActions(path)) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
    }

    private func fileActions(_ path: String) -> [Command.Act] {
        var folder: ObjCBool = false
        let isFolder = FileManager.default.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue
        let place = isFolder ? path : (path as NSString).deletingLastPathComponent
        return [
            .init(name: "Show in Finder", symbol: "folder") { Self.reveal(path) },
            .init(name: "Quick Look", symbol: "eye") { Task { _ = try? await Shell.run("/usr/bin/qlmanage", ["-p", path], timeout: 3600) } },
            .init(name: "Copy path", symbol: "doc.on.doc") { [weak self] in self?.copy(path) },
            .init(name: "Copy file", symbol: "doc") { [weak self] in self?.model?.clipboard.copy(Clip(kind: .files, files: [path])) },
            .init(name: "Open in Terminal", symbol: "terminal") {
                NSWorkspace.shared.open([URL(fileURLWithPath: place)], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"), configuration: NSWorkspace.OpenConfiguration())
            },
            .init(name: "Add to Shelf", symbol: "tray") { [weak self] in self?.model?.shelf.add([URL(fileURLWithPath: path)]) },
        ]
    }

    // MARK: Lists

    private func clips() -> [Command] {
        guard let store = model?.clipboard else { return [] }
        return store.items.map { clip in
            var more: [Command.Act] = [.init(name: "Copy", symbol: "doc.on.doc") { store.copy(clip) }]
            if clip.kind == .link { more.append(.init(name: "Open link", symbol: "globe") { if let url = URL(string: clip.text) { NSWorkspace.shared.open(url) } }) }
            if let image = clip.image {
                more.append(.init(name: "Copy text from image", symbol: "text.viewfinder", stays: true) { [weak self] in
                    self?.read("Text in image") { let text = await Reader.text(in: image); return text.isEmpty ? "No text found." : text }
                })
            }
            if clip.kind == .files, let first = clip.files.first { more.append(.init(name: "Show in Finder", symbol: "folder") { Self.reveal(first) }) }
            if clip.image == nil, clip.files.isEmpty {
                more.append(.init(name: "Save as snippet", symbol: "text.quote", stays: true) { [weak self] in
                    self?.prefs.saved.append(Saved(name: String(clip.title.prefix(40)), text: clip.text))
                    self?.hint = "Saved. Rename it in Settings > Find."
                    _ = self?.back()
                })
            }
            more.append(.init(name: clip.isPinned ? "Unpin" : "Pin", symbol: "pin", stays: true) { [weak self] in store.togglePin(clip); _ = self?.back() })
            more.append(.init(name: "Delete", symbol: "trash", stays: true) { [weak self] in store.remove(clip); _ = self?.back() })
            more.append(.init(name: "Clear everything not pinned", symbol: "trash.slash", stays: true) { [weak self] in store.clear(); _ = self?.back() })
            return Command(id: "clip \(clip.id)", title: clip.title, detail: clip.isPinned ? "Pinned" : clip.app ?? clip.kind.rawValue,
                           icon: clip.image.map { .image($0) } ?? .symbol(clip.symbol), words: clip.kind.rawValue + " " + String(clip.text.prefix(400)), verb: "Paste", more: more) {
                store.copy(clip)
                Desk.paste()
            }
        }
    }

    private func list(_ mode: Mode) async -> [Command] {
        switch mode {
        case .root, .clipboard, .files: return []
        case .emoji:
            let all = await Task.detached(priority: .userInitiated) { Emoji.all() }.value
            return all.map { item in
                Command(id: "emoji \(item.text)", title: item.name, icon: .text(item.text), words: item.words, verb: "Paste",
                        more: [.init(name: "Copy", symbol: "doc.on.doc") { [weak self] in self?.copy(item.text) }]
                            + zip(["light", "medium light", "medium", "medium dark", "dark"], item.tones).map { tone, text in
                                .init(name: "Paste \(text) \(tone)", symbol: "hand.raised") { [weak self] in self?.deliver(text) }
                            }) { [weak self] in self?.deliver(item.text) }
            }
        case .windows:
            guard Desk.isAllowed else { Desk.ask(); return [] }
            let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != .current }
            let names = apps.map { (pid: $0.processIdentifier, name: $0.localizedName ?? "App") }, icons = Dictionary(uniqueKeysWithValues: apps.map { ($0.processIdentifier, $0.bundleURL?.path ?? "") })
            let all = await Task.detached(priority: .userInitiated) { Desk.windows(of: names) }.value
            return all.enumerated().map { i, window in
                Command(id: "item \(i)", title: window.title, detail: window.path, icon: .file(icons[window.pid] ?? ""), words: window.path, verb: "Switch to window",
                        more: [.init(name: "Close window", symbol: "xmark") { Desk.close(window) }]) { Desk.focus(window) }
            }
        case .menus:
            guard Desk.isAllowed else { Desk.ask(); return [] }
            guard let app = NSWorkspace.shared.frontmostApplication, app != .current else { return [] }
            let pid = app.processIdentifier
            let all = await Task.detached(priority: .userInitiated) { Desk.menuItems(of: pid) }.value
            return all.enumerated().map { i, item in
                Command(id: "item \(i)", title: item.title, detail: item.path, icon: .symbol("filemenu.and.selection"), words: item.path, verb: "Choose") { Desk.press(item) }
            }
        case .processes:
            let all = RunningProcess.parse((try? await Shell.run("/bin/ps", ["-xceo", "pid=,pcpu=,rss=,comm="])) ?? "")
            return all.map { process in
                Command(id: "item \(process.pid)", title: process.name, detail: "\(Int(process.cpu))%, \(Int64(process.memory * 1024).formatted(.byteCount(style: .memory)))", icon: .symbol("gearshape"),
                        words: "\(process.pid)", verb: "Ask it to quit", stays: true, more: [.init(name: "Force quit", symbol: "xmark.octagon") {
                            if Mac.confirm("Force quit \(process.name)?", "Unsaved work in it is lost.", "Force quit") { Task { await process.stop(force: true) } }
                        }]) { [weak self] in
                    Task { await process.stop(force: false); try? await Task.sleep(for: .milliseconds(400)); if self?.mode == .processes { self?.load() } }
                }
            }
        case .schedule:
            return (model?.calendar.upcoming() ?? []).enumerated().map { i, meeting in
                let day = Calendar.current.isDateInToday(meeting.start) ? "" : meeting.start.formatted(.dateTime.weekday(.abbreviated)) + " "
                return Command(id: "item \(i)", title: meeting.title, detail: day + meeting.start.formatted(date: .omitted, time: .shortened), icon: .symbol(meeting.link == nil ? "calendar" : "video"),
                               verb: meeting.link == nil ? "Open Calendar" : "Join") {
                    if let link = meeting.link { NSWorkspace.shared.open(link) } else { Self.launch("/System/Applications/Calendar.app") }
                }
            }
        case .contacts:
            return await Mac.contacts().map { person in
                let name = [person.givenName, person.familyName].filter { !$0.isEmpty }.joined(separator: " "), emails = person.emailAddresses.map { $0.value as String }, phones = person.phoneNumbers.map(\.value.stringValue)
                let first = emails.first ?? phones.first ?? ""
                return Command(id: "item \(person.identifier)", title: name.isEmpty ? person.organizationName : name, detail: first, icon: .symbol("person.crop.circle"), words: (emails + phones + [person.organizationName]).joined(separator: " "),
                               verb: "Copy \(first)", more: (phones + emails).filter { $0 != first }.map { value in .init(name: "Copy \(value)", symbol: "doc.on.doc") { [weak self] in self?.copy(value) } }
                                   + emails.map { value in .init(name: "Email \(value)", symbol: "envelope") { if let url = URL(string: "mailto:\(value)") { NSWorkspace.shared.open(url) } } }) { [weak self] in self?.copy(first) }
            }
        case .notes:
            return Notes.all().map { note in
                Command(id: "item \(note.file.path)", title: note.title, icon: .symbol("note.text"), words: String(note.text.prefix(2000)), more: [
                    .init(name: "Copy", symbol: "doc.on.doc") { [weak self] in self?.copy(note.text) },
                    .init(name: "Show in Finder", symbol: "folder") { Self.reveal(note.file.path) },
                    .init(name: "Move to Trash", symbol: "trash", stays: true) { [weak self] in
                        NSWorkspace.shared.recycle([note.file]) { _, _ in Task { @MainActor in _ = self?.back(); self?.load() } }
                    },
                ]) { Notes.open(note.file) }
            } + [Command(id: "newnote", title: "New note", icon: .symbol("square.and.pencil")) { Notes.create() }]
        }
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
        if Mac.confirm("Empty the Trash?", "Everything in it is deleted for good.", "Empty Trash") { Desk.script("tell application \"Finder\" to empty trash") }
    }

    /// The first of these that's installed. Looked up once, because this is asked for on every key press.
    private static let editor: (name: String, app: URL)? = {
        [("Cursor", "com.todesktop.230313mzl4w4u92"), ("VS Code", "com.microsoft.VSCode"), ("Zed", "dev.zed.Zed")].lazy.compactMap { name, id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { (name, $0) }
        }.first
    }()

    private nonisolated static func installed() -> [String] {
        let files = FileManager.default
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                       NSHomeDirectory() + "/Applications", "/System/Library/CoreServices/Applications"]
        return folders.flatMap { folder in
            ((try? files.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.map { folder + "/" + $0 }
        } + ["/System/Library/CoreServices/Finder.app"]
    }

    /// Asks Spotlight's index about your home folder, most recently used first.
    nonisolated static func spotlight(_ text: String, contents: Bool = false) -> [String] {
        let safe = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "*", with: "\\*")
        let name = "kMDItemFSName == \"*\(safe)*\"cd"
        guard let query = MDQueryCreate(kCFAllocatorDefault, (contents ? "\(name) || kMDItemTextContent == \"\(safe)*\"cd" : name) as CFString, nil, nil) else { return [] }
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
        }.sorted { $0.1 > $1.1 }.prefix(contents ? 60 : 8).map(\.0)
    }
}

struct FindPage: View {
    @ObservedObject var store: FindStore
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if store.mode == .root, store.acting == nil, store.reading == nil {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.soft).frame(width: 18)
                } else {
                    Button { _ = store.back() } label: { Image(systemName: "chevron.left").fontWeight(.semibold).frame(width: 18, height: 22).contentShape(Rectangle()) }
                        .buttonStyle(Press()).accessibilityLabel("Back")
                }
                TextField("", text: $store.query, prompt: Text(prompt).foregroundStyle(Color(white: 0.5)))
                    .textFieldStyle(.plain).font(.system(size: 16)).focused($isTyping).autocorrectionDisabled()
                    .accessibilityLabel("Search")
                if store.isLoading { ProgressView().controlSize(.small) }
            }
            .padding(.bottom, 2)
            if let reading = store.reading { ReadingView(store: store, reading: reading) } else if let command = store.recording {
                Prompt(title: "Type a shortcut for \(command.title)", text: store.hint ?? "Include Control, Option or Command. Press Esc to cancel.")
            } else if store.naming != nil {
                Text("Type a short name and press Return. Leave it empty to remove the alias.").font(.system(size: 12)).foregroundStyle(Color.soft)
            } else {
                if let hint = store.hint { Text(hint).font(.system(size: 12)).foregroundStyle(Color.soft) }
                if store.results.isEmpty, !store.isLoading { Text(store.mode.empty).font(.system(size: 12)).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true) }
                list
            }
        }
        .task(id: store.opened) { isTyping = true }
    }

    private var prompt: String {
        if let command = store.naming { return "Alias for \(command.title)" }
        if store.reading != nil { return "" }
        if let command = store.acting { return "Actions for \(command.title)" }
        return store.mode.prompt
    }

    private var list: some View {
        ScrollViewReader { scroll in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(store.results.enumerated()), id: \.element.id) { i, command in
                        Button { store.run(command) } label: { FindRow(command: command, isSelected: i == store.selected) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                ForEach(Array(command.more.enumerated()), id: \.offset) { _, act in
                                    Button(act.name) { store.run(Command(id: "act", title: act.name, icon: .symbol(act.symbol), stays: act.stays, run: act.run)) }
                                }
                                if store.acting == nil { Button("All actions…") { store.showActions(of: command) } }
                            }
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
}

private struct ReadingView: View {
    let store: FindStore
    let reading: FindStore.Reading

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(reading.title).fontWeight(.semibold).lineLimit(1)
            if reading.isLoading { ProgressView().controlSize(.small) } else {
                ScrollView(.vertical) { Text(reading.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.scrollIndicators(.never)
                HStack {
                    Button("Copy") { store.copyReading() }.buttonStyle(Pill())
                    Button("Paste") { store.copyReading(paste: true) }.buttonStyle(Pill(quiet: true))
                }
            }
        }
    }
}

private struct FindRow: View {
    let command: Command
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 9) {
            icon.frame(width: 20, height: 20)
            Text(command.title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text(command.detail.count > 22 ? command.detail.prefix(21) + "…" : command.detail).font(.system(size: 11)).foregroundStyle(isSelected ? Color(white: 0.35) : Color.soft).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .foregroundStyle(isSelected ? .black : .white)
        .background(isSelected ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        switch command.icon {
        case let .symbol(name): Image(systemName: name).font(.system(size: 13, weight: .medium))
        case let .text(text): Text(text).font(.system(size: 16))
        case let .file(path): Image(nsImage: Icons.file(path)).resizable()
        case let .image(data): if let image = Icons.picture(data) { Image(nsImage: image).resizable().scaledToFill().clipShape(RoundedRectangle(cornerRadius: 4)) }
        }
    }
}

/// Icons are slow to fetch and asked for on every key press, so recent ones are kept.
@MainActor
enum Icons {
    private static let kept: NSCache<NSObject, NSImage> = { let cache = NSCache<NSObject, NSImage>(); cache.countLimit = 120; return cache }()

    static func file(_ path: String) -> NSImage {
        if let icon = kept.object(forKey: path as NSString) { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 20, height: 20)
        kept.setObject(icon, forKey: path as NSString)
        return icon
    }

    static func picture(_ data: Data) -> NSImage? {
        if let icon = kept.object(forKey: data as NSData) { return icon }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 80] as CFDictionary) else { return nil }
        let icon = NSImage(cgImage: small, size: NSSize(width: 40, height: 40))
        kept.setObject(icon, forKey: data as NSData)
        return icon
    }
}
