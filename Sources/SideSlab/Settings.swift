import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        TabView {
            GeneralSettings(model: model).tabItem { Label("General", systemImage: "gearshape") }
            TabSettings(model: model).tabItem { Label("Tabs", systemImage: "square.grid.2x2") }
            ClaudeSettings(store: model.claude, approvals: model.approvals).tabItem { Label("Claude", systemImage: "gauge.with.dots.needle.50percent") }
            FindSettings(model: model).tabItem { Label("Find", systemImage: "magnifyingglass") }
            GitHubSettings(model: model, store: model.github).tabItem { Label("GitHub", systemImage: "arrow.triangle.branch") }
            AlertSettings().tabItem { Label("Alerts", systemImage: "bell") }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 460)
    }
}

private struct GeneralSettings: View {
    let model: AppModel
    @ObservedObject private var prefs = Prefs.shared
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @ObservedObject private var updates = Updates.shared

    var body: some View {
        Form {
            Section("Open SideSlab") {
                if let drawer = model.drawer { ShortcutRow(drawer: drawer, title: "Keyboard shortcut", shortcut: $prefs.shortcut, standard: .standard, works: \.shortcutWorks) }
                Picker("Screen side", selection: $prefs.side) {
                    ForEach(Side.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                .onChange(of: prefs.side) { model.drawer?.applySide() }
                LabeledContent("Swipe") {
                    Text("Move to the \(prefs.side.rawValue) edge, then swipe in with two fingers")
                }
                Slider(value: $prefs.sensitivity, in: 0.5...2) { Text("Swipe sensitivity") } minimumValueLabel: { Text("Low") } maximumValueLabel: { Text("High") }
                Toggle("Tap feedback while swiping", isOn: $prefs.haptics)
            }
            Section("Animation") {
                Picker("Style", selection: $prefs.motion) {
                    ForEach(MotionStyle.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                .pickerStyle(.segmented)
                Button("Preview") { model.drawer?.toggle() }
            }
            Section {
                Toggle("Open at login", isOn: $opensAtLogin)
                    .onChange(of: opensAtLogin) { _, on in
                        guard on != (SMAppService.mainApp.status == .enabled) else { return }
                        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch {
                            opensAtLogin = !on
                            Notifier.explain("Couldn't change this", "Move SideSlab to your Applications folder, then try again.")
                        }
                    }
                Button("Quit SideSlab") { NSApp.terminate(nil) }
            }
            Section("Updates") {
                Toggle(isOn: $prefs.autoUpdate) {
                    Text("Install updates automatically")
                    Text("Waits until you've been away for 5 minutes, then restarts SideSlab. Only pinned clipboard items are kept.")
                }
                LabeledContent {
                    switch updates.state {
                    case .idle, .current: Button("Check for updates") { Task { await updates.check() } }
                    case .checking, .installing: ProgressView().controlSize(.small)
                    case .found: Button("Install and restart") { Task { await updates.install() } }
                    case .failed:
                        Button("Try again") { Task { await updates.check() } }
                        Button("Download") { NSWorkspace.shared.open(Updates.page) }
                    }
                } label: {
                    Text("Version \(Updates.current)")
                    switch updates.state {
                    case .idle: EmptyView()
                    case .checking: Text("Checking…")
                    case .current: Text("You're up to date.")
                    case .installing: Text("Installing…")
                    case .found(let version): Text("Version \(version) is available.")
                    case .failed(let text): Text(text)
                    }
                }
            }
        }
    }
}

private struct ShortcutRow: View {
    @ObservedObject var drawer: Drawer
    let title: String
    @Binding var shortcut: Shortcut
    let standard: Shortcut
    let works: KeyPath<Drawer, Bool>
    @State private var monitor: Any?
    @State private var hint: String?

    var body: some View {
        LabeledContent {
            HStack {
                Button(monitor == nil ? shortcut.display : "Type a shortcut…") { monitor == nil ? record() : stop() }
                    .frame(minWidth: 120)
                    .accessibilityLabel("\(title), \(shortcut.display)")
                if shortcut != .none, monitor == nil {
                    Button { save(.none) } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Remove shortcut")
                }
                if shortcut != standard, monitor == nil { Button("Reset") { save(standard) } }
            }
        } label: {
            Text(title)
            if let hint { Text(hint) } else if !drawer[keyPath: works] {
                Text("Another app is using this shortcut. Pick a different one.")
            }
        }
        .onDisappear(perform: stop)
    }

    private func record() {
        hint = "Press Esc to cancel."
        drawer.pauseShortcut()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop() } else if let typed = Shortcut(event: event) {
                save(typed)
            } else {
                hint = "Include Control, Option or Command."
            }
            return nil
        }
    }

    private func save(_ new: Shortcut) {
        shortcut = new
        stop()
        drawer.applyShortcut()
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        hint = nil
        drawer.applyShortcut()
    }
}

private struct TabSettings: View {
    let model: AppModel
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        Form {
            Section("Show these tabs") {
                ForEach(Tab.allCases) { tab in
                    Toggle(isOn: Binding(get: { !prefs.isHidden(tab) }, set: { prefs.set(tab, hidden: !$0); model.drawer?.applyTabs() })) {
                        Label(tab.title, systemImage: tab.symbol)
                    }
                    .disabled(prefs.tabs == [tab])
                }
            }
            Section("Focus timer") {
                Stepper("Focus for \(prefs.focusMinutes) minutes", value: $prefs.focusMinutes, in: 5...120, step: 5)
                Stepper("Break for \(prefs.breakMinutes) minutes", value: $prefs.breakMinutes, in: 1...60)
                ForEach(prefs.blocked, id: \.self) { id in
                    LabeledContent(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? id) {
                        Button("Remove") { prefs.blocked.removeAll { $0 == id } }
                    }
                }
                LabeledContent {
                    Button("Choose…", action: block)
                } label: {
                    Text("Hide apps while focusing")
                    Text("They're hidden, not quit, when you switch to them.")
                }
            }
            Section("Clipboard") {
                Toggle("Keep what I copy", isOn: $prefs.clipboardOn).onChange(of: prefs.clipboardOn) { model.clipboard.apply() }
                Stepper("Remember \(prefs.clipboardLimit) items", value: $prefs.clipboardLimit, in: 5...100, step: 5)
                    .onChange(of: prefs.clipboardLimit) { model.clipboard.apply() }
            }
        }
    }
}

extension TabSettings {
    private func block() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        prefs.blocked += panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }.filter { !prefs.blocked.contains($0) }
    }
}

private struct FindSettings: View {
    let model: AppModel
    @ObservedObject private var prefs = Prefs.shared
    @State private var name = ""
    @State private var text = ""
    @State private var keyword = ""
    @State private var allowed = Desk.isAllowed

    var body: some View {
        Form {
            Section {
                if let drawer = model.drawer { ShortcutRow(drawer: drawer, title: "Open Find", shortcut: $prefs.findShortcut, standard: .find, works: \.findShortcutWorks) }
                Toggle(isOn: $prefs.windowKeys) {
                    Text("Move windows with ⌃⌥ and the arrow keys")
                    Text("Add Return to fill the screen.")
                }
                .onChange(of: prefs.windowKeys) { _, on in
                    model.drawer?.applyShortcut()
                    if on, !Desk.isAllowed { Desk.ask() }
                }
                Stepper("Gap between windows: \(prefs.windowGap)", value: $prefs.windowGap, in: 0...40, step: 4)
                LabeledContent {
                    if allowed { Text("Allowed") } else { Button("Allow…") { Desk.ask() } }
                } label: {
                    Text("Accessibility access")
                    Text("Needed to move windows and paste for you. Without it, text is only copied.")
                }
            }
            Section {
                ForEach(prefs.saved) { item in
                    LabeledContent {
                        Button("Remove") { prefs.saved.removeAll { $0.id == item.id } }
                    } label: {
                        Text(item.name)
                        Text((item.keyword.map { $0 + "  " } ?? "") + item.text).lineLimit(1)
                    }
                }
                TextField("Name", text: $name)
                TextField("Link, file path or text", text: $text, axis: .vertical).lineLimit(1...4)
                TextField("Keyword", text: $keyword, prompt: Text("Optional, such as ;sig"))
                Button("Add") {
                    prefs.saved.append(Saved(name: name.trimmingCharacters(in: .whitespaces), text: text, keyword: keyword.filter { !$0.isWhitespace }.isEmpty ? nil : keyword.filter { !$0.isWhitespace }))
                    keyword = ""
                    name = ""
                    text = ""
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || text.isEmpty)
                Button("Import from Raycast…", action: load)
                Toggle(isOn: $prefs.expands) {
                    Text("Expand keywords as I type")
                    Text("Works in any app. Needs Accessibility access. Only the last few letters are held, in memory.")
                }
                .onChange(of: prefs.expands) { _, on in
                    if on, !Desk.isAllowed { Desk.ask() }
                    model.expander.apply()
                }
            } header: { Text("Links and snippets") } footer: {
                Text("Put {query} in a link to search with it. Snippets can use {date}, {time}, {clipboard}, {cursor} and {uuid}, such as {date offset=\"+2d\" format=\"yyyy-MM-dd\"}. They're saved as plain text, so don't keep passwords here.")
                    .foregroundStyle(.secondary)
            }
            Section {
                ForEach((Array(prefs.aliases) + Array(prefs.commandKeys).map { ($0.key, Shortcut(rawValue: $0.value)?.display ?? "") }).sorted { $0.0 < $1.0 }, id: \.0) { id, name in
                    LabeledContent(id.split(separator: "/").last.map(String.init) ?? id, value: name)
                }
                Button("Remove all aliases and shortcuts") {
                    prefs.aliases = [:]
                    prefs.commandKeys = [:]
                    model.drawer?.applyShortcut()
                }
                .disabled(prefs.aliases.isEmpty && prefs.commandKeys.isEmpty)
            } header: { Text("Your commands") } footer: {
                Text("In Find, press ⌘K on anything to pin it, name it or give it a shortcut.").foregroundStyle(.secondary)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            allowed = Desk.isAllowed
            // Access is often given while the switch is already on.
            model.expander.apply()
        }
    }

    private func load() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let new = Saved.imported(data).filter { item in !prefs.saved.contains { $0.name == item.name && $0.text == item.text } }
        prefs.saved += new
        Notifier.explain(new.isEmpty ? "Nothing new to import" : "Imported \(new.count)", "Export snippets or quicklinks from Raycast as JSON to bring them here.")
    }
}

private struct ClaudeSettings: View {
    @ObservedObject var store: ClaudeStore
    let approvals: Approvals
    @State private var approves = Approvals.isOn

    var body: some View {
        Form {
            Section {
                Toggle("Allow or deny from SideSlab", isOn: $approves)
                    .onChange(of: approves) { _, on in
                        guard on != Approvals.isOn else { return }
                        do { try approvals.set(on) } catch {
                            approves = !on
                            Notifier.explain("Couldn't change this", error.localizedDescription)
                        }
                    }
            } header: { Text("Approvals") } footer: {
                Text("Shows the exact command before you decide. Claude still asks in its own window too, and whichever you answer first counts. This adds a hook to ~/.claude/settings.json and keeps a backup of the file beside it.")
                    .foregroundStyle(.secondary)
            }
            Section {
                ForEach(store.accounts) { account in
                    LabeledContent {
                        if account.checked, account.email == nil { Button("Sign in") { store.signIn(account) } }
                        if account.folder != nil { Button("Remove") { Task { await store.remove(account) } } }
                    } label: {
                        Text(account.name)
                        Text(account.folder == nil ? "What claude uses in Terminal" : account.email != nil ? "Only used to show usage"
                             : account.checked ? "Not signed in" : "Checking…")
                    }
                }
                HStack {
                    Button("Add account…") { store.addAccount() }
                    Button("Check again") { Task { await store.refreshUsage(force: true) } }
                }
            } header: { Text("Accounts") } footer: {
                Text("Use a different account in the Claude app? Add it here to see both. Claude Code's sign-in opens in Terminal, and your Terminal account stays signed in.")
                    .foregroundStyle(.secondary)
            }
        }
        .task { await store.refreshUsage() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Coming back from signing in.
            if store.accounts.contains(where: { $0.email == nil }) { Task { await store.refreshUsage(force: true) } }
        }
    }
}

private struct GitHubSettings: View {
    let model: AppModel
    @ObservedObject var store: GitHubStore
    @ObservedObject private var prefs = Prefs.shared
    @State private var accounts: [String] = []
    @State private var newRepo = ""

    var body: some View {
        Form {
            Section("Account") {
                if accounts.isEmpty, !prefs.githubAccount.isEmpty {
                    LabeledContent("Signed in as", value: prefs.githubAccount)
                } else if accounts.isEmpty {
                    Text("Install GitHub's gh tool and run gh auth login in Terminal. SideSlab uses that login and never saves your token.")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Signed in as", selection: Binding(
                        get: { accounts.contains(prefs.githubAccount) ? prefs.githubAccount : accounts[0] },
                        set: { prefs.githubAccount = $0; reload() })) {
                        ForEach(accounts, id: \.self) { Text($0).tag($0) }
                    }
                }
            }
            Section("Builds") {
                Toggle("Watch my recently updated repos", isOn: $prefs.autoRepos).onChange(of: prefs.autoRepos) { reload() }
                if !prefs.autoRepos {
                    ForEach(Array(Set(store.choices + prefs.repos)).sorted(), id: \.self) { repo in
                        Toggle(repo, isOn: Binding(get: { prefs.repos.contains(repo) }, set: { on in
                            prefs.repos = on ? prefs.repos + [repo] : prefs.repos.filter { $0 != repo }
                            refresh()
                        }))
                    }
                    HStack {
                        TextField("Add a repo", text: $newRepo, prompt: Text("owner/name")).onSubmit(add)
                        Button("Add", action: add).disabled(!isRepoName)
                    }
                }
            }
            Section("Code folders") {
                ForEach(prefs.folders, id: \.self) { folder in
                    LabeledContent((folder as NSString).abbreviatingWithTildeInPath) {
                        Button("Remove") { prefs.folders.removeAll { $0 == folder } }
                    }
                }
                Button("Add folder…", action: addFolder)
            }
        }
        .task {
            accounts = await GitHubStore.accounts()
            await store.loadChoices()
        }
    }

    private var isRepoName: Bool { newRepo.wholeMatch(of: #/[\w.-]+/[\w.-]+/#) != nil }

    private func add() {
        guard isRepoName else { return }
        if !prefs.repos.contains(newRepo) { prefs.repos.append(newRepo) }
        newRepo = ""
        refresh()
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        prefs.folders += panel.urls.map(\.path).filter { !prefs.folders.contains($0) }
        Task { await model.local.refresh() }
    }

    private func reload() {
        store.forget()
        refresh()
        Task { await store.loadChoices() }
    }

    private func refresh() { Task { await store.refresh(olderThan: 0) } }
}

private struct AlertSettings: View {
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        Form {
            Section("Notify me when") {
                Toggle("A build fails", isOn: $prefs.alertBuilds)
                Toggle("My push passes its checks", isOn: $prefs.alertPassed)
                Toggle(isOn: $prefs.alertPulls) {
                    Text("A pull request changes")
                    Text("Merge conflicts, review requests, changes requested, approved and ready to merge.")
                }
                Toggle("An agent needs me", isOn: $prefs.alertAgents)
                Toggle("An agent finishes after a minute or more", isOn: $prefs.alertFinished)
                Toggle("Less than 10 GB of disk space is left", isOn: $prefs.alertDisk)
                Toggle("A focus session or break ends", isOn: $prefs.alertTimer)
            }
            Section("Slide out when") {
                Toggle(isOn: $prefs.popAgents) {
                    Text("An agent needs me")
                    Text("Closes after a few seconds and never takes the keyboard.")
                }
            }
            Section {
                Toggle(isOn: $prefs.quietFullScreen) {
                    Text("An app is in full screen")
                    Text("Apps running your agents don't count.")
                }
                Toggle(isOn: $prefs.quietOnCalls) {
                    Text("The microphone is in use")
                    Text("Covers calls and meetings.")
                }
            } header: { Text("Stay quiet while") } footer: {
                Text("Alerts go to Notification Center without a sound, and SideSlab slides out afterwards if something still needs you.").foregroundStyle(.secondary)
            }
            Section {
                Text("Builds are checked every minute, faster while one is running. Pull requests are checked every 2 minutes. Agents are checked every few seconds.").foregroundStyle(.secondary)
            }
        }
    }
}
