import SwiftUI

struct ClaudePage: View {
    @ObservedObject var store: ClaudeStore
    @ObservedObject var approvals: Approvals
    let close: () -> Void
    @State private var showsOlder = false

    var body: some View {
        if let ask = approvals.waiting.first {
            let agent = store.agents.first { $0.sessionId == ask.session }
            ApprovalCard(ask: ask, title: agent?.title ?? ask.folder, count: approvals.waiting.count) {
                approvals.answer(ask, allow: $0)
            } later: {
                approvals.drop(ask)
                close()
                if let agent { ClaudeStore.open(agent) }
            }
            .id(ask.id)
        } else { overview }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.accounts.count == 1 { UsageCard(account: store.accounts[0]) } else {
                VStack(spacing: 8) { ForEach(store.accounts) { UsageRow(account: $0) } }
            }
            HStack {
                let waiting = store.agents.filter { $0.need == .you }.count
                Text(waiting > 0 ? "\(waiting) waiting for you" : "Agents").fontWeight(.semibold)
                Spacer()
                if let tokens = store.tokens {
                    Text(tokens.formatted(.number.notation(.compactName).precision(.significantDigits(1...3))) + " tokens today")
                        .foregroundStyle(Color.soft).help("Every Claude Code session on this Mac")
                }
            }
            .font(.system(size: 11))
            if let problem = store.problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(Color.soft)
            } else {
                Rows {
                    if store.agents.isEmpty {
                        Text(store.agentsDate == nil ? "Loading…" : "No active agents").foregroundStyle(Color.soft).frame(height: 26)
                    }
                    ForEach(store.agents + (showsOlder ? store.older : [])) { agent in
                        AgentRow(agent: agent) { close(); ClaudeStore.open(agent) }
                    }
                    if !store.older.isEmpty {
                        Button { withAnimation(.snappy(duration: 0.25)) { showsOlder.toggle() } } label: {
                            Text(showsOlder ? "Hide older" : "Show \(store.older.count) older").font(.system(size: 12))
                                .foregroundStyle(Color.soft).frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPress())
                    }
                }
            }
        }
    }
}

/// One request at a time, with everything it would do.
private struct ApprovalCard: View {
    let ask: Approval
    let title: String
    let count: Int
    let answer: (Bool) -> Void
    let later: () -> Void
    /// Off for a moment, so a click meant for something else can't approve a card that just slid in.
    @State private var isReady = false

    var body: some View {
        // About 34 characters fit on a line, and 7 lines fit in the box.
        let isLong = ask.text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { $0 + max(1, ($1.count + 33) / 34) } > 7
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Allow \(ask.tool)?").font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if count > 1 { Text("1 of \(count)").font(.system(size: 12)).foregroundStyle(Color.soft).fixedSize() }
            }
            Text(title == ask.folder ? title : "\(title) in \(ask.folder)").font(.system(size: 12)).foregroundStyle(Color.soft).lineLimit(1)
            ScrollView(.vertical) {
                Text(ask.text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading).padding(10)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            if isLong { Text("Long request. Scroll to read all of it.").font(.system(size: 11)).foregroundStyle(Color.soft) }
            HStack(spacing: 8) {
                Button("Answer in Claude", action: later).buttonStyle(Pill(quiet: true))
                Spacer()
                Group {
                    Button("Deny") { answer(false) }.buttonStyle(Pill(quiet: true))
                    Button("Allow") { answer(true) }.buttonStyle(Pill())
                }
                .disabled(!isReady).opacity(isReady ? 1 : 0.4)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(0.8))
            withAnimation(.easeOut(duration: 0.15)) { isReady = true }
        }
    }
}

/// One account, shown large.
private struct UsageCard: View {
    let account: Account

    var body: some View {
        let session = account.usage?.session
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .lastTextBaseline) {
                Text(session.map { "\(Int($0.percent))%" } ?? "–")
                    .font(.system(size: 30, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                Text("of 5-hour limit").font(.system(size: 12))
                Spacer()
                Text(account.sessionNote).font(.system(size: 12)).foregroundStyle(Color.soft)
            }
            Meter(value: (session?.percent ?? 0) / 100, height: 14)
            HStack {
                Text(account.email ?? "").foregroundStyle(Color.soft).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let week = account.usage?.week { Text("Week \(Int(week.percent))%").help("Resets \(week.resets)") }
            }
            .font(.system(size: 11))
            if let pace = account.pace { Text(pace).font(.system(size: 11, weight: .semibold)) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Several accounts, one compact row each.
private struct UsageRow: View {
    let account: Account

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                Text(account.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if let usage = account.usage {
                    Text("\(usage.session.map { "\(Int($0.percent))%" } ?? "–")").font(.system(size: 13, weight: .semibold))
                        .contentTransition(.numericText())
                    Text("Week \(usage.week.map { "\(Int($0.percent))%" } ?? "–")").foregroundStyle(Color.soft)
                } else { Text(account.sessionNote).foregroundStyle(Color.soft) }
            }
            .font(.system(size: 12)).monospacedDigit()
            Meter(value: (account.usage?.session?.percent ?? 0) / 100)
            if let pace = account.pace {
                Text(pace).font(.system(size: 11, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .help(account.usage == nil ? "" : "5-hour limit. \(account.sessionNote)")
        .accessibilityElement(children: .combine)
    }
}

private extension Account {
    /// Only speaks up when you'd run out before the reset.
    var pace: String? {
        guard let usage else { return nil }
        if usage.session.map({ $0.percent >= 100 }) == true { return "5-hour limit reached" }
        if usage.week.map({ $0.percent >= 100 }) == true { return "Weekly limit reached" }
        if let date = usage.session?.runsOut { return "At this pace, you'll run out around \(date.formatted(date: .omitted, time: .shortened))" }
        if let date = usage.week?.runsOut { return "At this pace, your week runs out \(date.formatted(.dateTime.weekday(.wide).hour()))" }
        return nil
    }

    var sessionNote: String {
        if !checked { return "Checking…" }
        if email == nil { return "Not signed in" }
        guard let usage else { return "Usage unavailable" }
        // "Dec 22 at 8:20pm" becomes "8:20pm", since it's always within 5 hours.
        guard let time = usage.session?.resets.components(separatedBy: " at ").last, !time.isEmpty else { return "" }
        return "Resets \(time)"
    }
}

private struct AgentRow: View {
    let agent: Agent
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(agent.title).fontWeight(agent.need == .you ? .semibold : .regular).lineLimit(1)
                    if agent.need == .you { Text(agent.detail).font(.system(size: 11)).foregroundStyle(Color.soft).lineLimit(1) }
                }
                .foregroundStyle(agent.need == .idle ? Color.soft : .white)
                Spacer(minLength: 4)
                if agent.need == .you {
                    Text("Open").font(.system(size: 12, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 12).padding(.vertical, 5).background(.white, in: Capsule())
                } else {
                    Text(agent.need == .idle ? idle : agent.detail).font(.system(size: 12)).foregroundStyle(Color.soft)
                }
            }
            .frame(minHeight: agent.need == .you ? 38 : 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .help(agent.question ?? agent.cwd ?? "")
    }

    private var idle: String {
        guard let since = agent.lastActive else { return "Idle" }
        let time = Duration.seconds(max(60, Date.now.timeIntervalSince(since)))
        return "Idle " + time.formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1))
    }
}

struct GitHubPage: View {
    enum Section: String, CaseIterable { case builds = "Builds", pulls = "PRs", news = "News", local = "Local" }

    @ObservedObject var store: GitHubStore
    @ObservedObject var local: LocalStore
    let openSettings: () -> Void
    @AppStorage("githubSection") private var section = Section.builds

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let log = store.log { logView(log.title, log.text) } else if let push = store.opened { PushDetail(store: store, push: push) } else {
                HStack(spacing: 11) {
                    ForEach(Section.allCases, id: \.self) { item in
                        Button { withAnimation(.snappy(duration: 0.25)) { section = item } } label: {
                            HStack(spacing: 4) {
                                Text(item.rawValue)
                                if count(item) > 0 { Text("\(count(item))").monospacedDigit().opacity(0.6) }
                            }
                            .font(.system(size: 12, weight: .semibold)).fixedSize()
                            .foregroundStyle(section == item ? Color.white : Color(white: 0.5))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(Press())
                        .accessibilityAddTraits(section == item ? .isSelected : [])
                    }
                }
                list.id(section).transition(.opacity)
            }
        }
    }

    private func count(_ section: Section) -> Int {
        switch section {
        case .builds: return store.repos?.filter { $0.runs.first?.outcome == .failed }.count ?? 0
        case .pulls: return (store.pulls ?? []).filter(\.status.needsYou).map(\.items.count).reduce(0, +)
        case .news: return store.news?.filter(\.unread).count ?? 0
        case .local: return local.repos.count
        }
    }

    @ViewBuilder private var list: some View {
        switch section {
        case .builds:
            if let repos = store.repos {
                if repos.isEmpty {
                    Prompt(title: "No recent builds", text: "None of your recently updated repos have GitHub Actions runs.",
                           button: "Choose repos", action: openSettings)
                } else {
                    Rows {
                        if let push = store.latest {
                            PushCard(push: push, usual: store.usual(for: push)) { store.open(push) }.padding(.bottom, 6)
                        }
                        ForEach(repos) { repo in BuildRow(repo: repo) { store.open(repo.pushes.first) } }
                    }
                }
            } else { missing }
        case .pulls:
            if let pulls = store.pulls {
                if pulls.isEmpty { Text("No open pull requests").foregroundStyle(Color.soft) } else {
                    Rows { ForEach(pulls) { group in
                        HStack(spacing: 5) {
                            Text(group.status.rawValue).fontWeight(.semibold)
                            Text("\(group.items.count)").foregroundStyle(Color.soft).monospacedDigit()
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(group.status.needsYou ? Color.white : Color.soft)
                        .padding(.top, group.id == pulls.first?.id ? 0 : 8)
                        .accessibilityAddTraits(.isHeader)
                        ForEach(group.items) { pull in
                            StoryRow(number: pull.number, title: pull.title, isNew: group.status.needsYou,
                                     detail: [pull.hasConflicts && group.status != .conflicts ? "Conflicts" : "", pull.repo, ago(pull.updated_at),
                                              group.status == .review ? pull.size : comments(pull.comments ?? 0)]) { Links.github(pull.html_url) }
                                .contextMenu {
                                    Button("Copy link") { copy(pull.html_url) }
                                    if let branch = pull.details?.head?.ref { Button("Copy branch name") { copy(branch) } }
                                }
                        }
                    } }
                }
            } else { missing }
        case .news:
            if let news = store.news {
                if news.isEmpty { Text("Nothing new").foregroundStyle(Color.soft) } else {
                    Rows { ForEach(news) { item in
                        StoryRow(number: item.number, title: item.subject.title, isNew: item.unread,
                                 detail: [item.what, item.repository.name, ago(item.updated_at)]) { Links.github(item.link) }
                    } }
                }
            } else { missing }
        case .local:
            if local.repos.isEmpty {
                Prompt(title: "Everything's committed and pushed", text: "SideSlab checks the code folders you pick in Settings.",
                       button: "Choose folders", action: openSettings)
            } else {
                Rows { ForEach(local.repos) { repo in
                    LinkRow(title: repo.name, detail: repo.detail) { NSWorkspace.shared.open(URL(fileURLWithPath: repo.path)) }
                } }
            }
        }
    }

    /// Shown until a section has something to show.
    @ViewBuilder private var missing: some View {
        if let problem = store.problem {
            Prompt(title: store.needsSetup ? "Connect GitHub" : "GitHub didn't answer", text: problem, button: "Try again") {
                Task { await store.refresh(olderThan: 0) }
            }
        } else { Text("Loading…").foregroundStyle(Color.soft) }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func comments(_ count: Int) -> String { count == 0 ? "" : count == 1 ? "1 comment" : "\(count) comments" }

    private func ago(_ date: String?) -> String {
        guard let date = date?.date else { return "" }
        return date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow))
    }

    private func logView(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { store.closeLog() } label: { Label(title, systemImage: "chevron.left").fontWeight(.semibold) }
                    .buttonStyle(Press())
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                .buttonStyle(Pill(quiet: true))
            }
            ScrollView(.vertical) {
                Text(text).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
        }
    }
}

private struct BuildRow: View {
    let repo: RepoRuns
    let open: () -> Void

    var body: some View {
        let latest = repo.runs[0]
        Button(action: open) { HStack(spacing: 8) {
            Text(repo.short).fontWeight(latest.outcome == .failed ? .semibold : .regular).lineLimit(1)
            Spacer(minLength: 4)
            if latest.outcome == .failed { Text("Failed").font(.system(size: 12)).foregroundStyle(Color.soft) }
            // Oldest to newest, so the latest run sits at the end.
            HStack(spacing: 4) { ForEach(repo.runs.prefix(5).reversed()) { RunMark(outcome: $0.outcome) } }
        }
        .frame(height: 29)
        .contentShape(Rectangle()) }
        .buttonStyle(RowPress())
        .help(latest.display_title ?? "")
        .accessibilityLabel("\(repo.short), latest build \(String(describing: latest.outcome))")
    }
}

/// Told apart by shape as well as brightness: × failed, ring running, dot passed.
struct RunMark: View {
    let outcome: Run.Outcome

    var body: some View {
        Group {
            switch outcome {
            case .failed: Image(systemName: "xmark").font(.system(size: 9, weight: .black))
            case .running: Image(systemName: "circle").font(.system(size: 8, weight: .heavy)).symbolEffect(.pulse)
            case .passed: Circle().fill(Color(white: 0.45)).frame(width: 7, height: 7)
            case .skipped: Circle().fill(Color(white: 0.23)).frame(width: 7, height: 7)
            }
        }
        .frame(width: 11, height: 11)
    }
}

/// A pull request or notification: its number and title, with the details underneath.
private struct StoryRow: View {
    let number: Int?
    let title: String
    let isNew: Bool
    let detail: [String]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if let number { Text("#\(String(number))").foregroundStyle(Color.soft).monospacedDigit() }
                    Text(title).fontWeight(isNew ? .semibold : .regular)
                }
                .lineLimit(1)
                Text(detail.filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(.system(size: 11)).foregroundStyle(Color.soft).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
        .help(title)
    }
}

private struct LinkRow: View {
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                Text(detail).font(.system(size: 12)).foregroundStyle(Color.soft).lineLimit(1).layoutPriority(1)
            }
            .frame(height: 27)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
    }
}

struct DayPage: View {
    @ObservedObject var calendar: CalendarStore
    @ObservedObject var timer: FocusTimer
    @ObservedObject var awake: KeepAwake
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            meeting
            TimelineView(.periodic(from: .now, by: 1)) { time in
                let left = timer.left(at: time.date)
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Text(clock(left)).font(.system(size: 30, weight: .semibold)).monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                            .animation(.snappy, value: Int(left))
                        Text(timer.phase == .focus ? "Focus" : "Break").foregroundStyle(Color.soft)
                        Spacer()
                        if !timer.isIdle { Button("Reset") { timer.reset() }.buttonStyle(Pill(quiet: true)) }
                        Button(timer.ends != nil ? "Pause" : timer.paused != nil ? "Resume" : "Start") { timer.toggle() }
                            .buttonStyle(Pill())
                    }
                    Meter(value: timer.isIdle ? 0 : 1 - left / timer.length)
                }
            }
            HStack(spacing: 10) {
                TextField("Quick note", text: $prefs.note, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(2...2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button { awake.isOn.toggle() } label: {
                    Image(systemName: awake.isOn ? "cup.and.saucer.fill" : "cup.and.saucer")
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(awake.isOn ? Color.black : .white)
                        .frame(width: 44, height: 44)
                        .background(awake.isOn ? Color.white : Color.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(Press())
                .help(awake.isOn ? "Keep awake is on" : "Keep your Mac awake")
                .accessibilityLabel("Keep awake")
                .accessibilityValue(awake.isOn ? "On" : "Off")
            }
        }
    }

    @ViewBuilder private var meeting: some View {
        if let next = calendar.next {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(next.title).fontWeight(.semibold).lineLimit(1)
                    TimelineView(.periodic(from: .now, by: 30)) { time in
                        Text(when(next, time.date)).font(.system(size: 12)).foregroundStyle(Color.soft)
                    }
                }
                Spacer()
                if let link = next.link { Button("Join") { NSWorkspace.shared.open(link) }.buttonStyle(Pill()) }
            }
            .frame(height: 34)
        } else if calendar.access == .notDetermined {
            HStack {
                Text("See your next meeting here").font(.system(size: 13, weight: .medium))
                Spacer()
                Button("Connect") { Task { await calendar.connect() } }.buttonStyle(Pill())
            }
            .frame(height: 34)
        } else {
            Text(calendar.access == .fullAccess ? "No more meetings today or tomorrow" : "Calendar access is off in System Settings")
                .foregroundStyle(Color.soft).frame(height: 34)
        }
    }

    private func when(_ meeting: CalendarStore.Meeting, _ now: Date) -> String {
        if meeting.start <= now { return "Now, until " + meeting.end.formatted(date: .omitted, time: .shortened) }
        let time = meeting.start.formatted(date: .omitted, time: .shortened)
        if !Calendar.current.isDate(meeting.start, inSameDayAs: now) { return "Tomorrow, " + time }
        let left = Duration.seconds(max(60, meeting.start.timeIntervalSince(now)))
        return "\(time), in " + left.formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct MusicPage: View {
    @ObservedObject var store: MusicStore

    var body: some View {
        switch store.status {
        case .closed:
            if MusicStore.isInstalled(MusicStore.spotify) {
                Prompt(title: "Nothing playing", text: "Play something in Spotify or Apple Music to control it here.", button: "Open Spotify") {
                    store.open(MusicStore.spotify)
                }
            } else {
                Prompt(title: "Nothing playing", text: "Spotify needs its Mac app, because the web player can't be controlled. Apple Music works too.",
                       button: "Get Spotify") { NSWorkspace.shared.open(URL(string: "https://www.spotify.com/download/mac/")!) }
            }
        case .blocked:
            Prompt(title: "SideSlab can't see your player", text: "Allow it under Automation in Privacy & Security.",
                   button: "Open System Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
        case .stopped:
            HStack {
                Text("Nothing playing").foregroundStyle(Color.soft)
                Spacer()
                control("play.fill", "Play") { store.send(.playPause) }
            }
        case let .playing(track):
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    cover(track)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.system(size: 14, weight: .semibold))
                        Text(track.artist)
                        Text(track.album).font(.system(size: 11)).foregroundStyle(Color.soft)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                TimelineView(.periodic(from: .now, by: 1)) { time in
                    let part = track.progress(at: time.date)
                    HStack(spacing: 8) {
                        Text(clock(track.length * part))
                        GeometryReader { space in
                            Meter(value: part).frame(maxHeight: .infinity).contentShape(Rectangle())
                                .onTapGesture { place in store.seek(to: track.length * place.x / space.size.width) }
                        }
                        .frame(height: 16)
                        Text(clock(track.length))
                    }
                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(Color.soft)
                }
                HStack {
                    control("shuffle", "Shuffle", isOn: track.shuffles, small: true) { store.toggleShuffle() }
                    Spacer()
                    control("backward.fill", "Previous song") { store.send(.previous) }
                    control(track.isPlaying ? "pause.fill" : "play.fill", track.isPlaying ? "Pause" : "Play", big: true) { store.send(.playPause) }
                    control("forward.fill", "Next song") { store.send(.next) }
                    Spacer()
                    control("repeat", "Repeat", isOn: track.repeats, small: true) { store.toggleRepeat() }
                }
            }
        }
    }

    private func cover(_ track: MusicStore.Track) -> some View {
        ZStack {
            Color.raised
            if let art = store.cover { Image(nsImage: art).resizable().scaledToFill() } else {
                Image(systemName: "music.note").font(.system(size: 20)).foregroundStyle(Color.soft)
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }

    private func clock(_ seconds: TimeInterval) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }

    private func control(_ symbol: String, _ label: String, isOn: Bool? = nil, small: Bool = false, big: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: small ? 13 : big ? 22 : 16, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isOn == false ? Color(white: 0.4) : .white)
                .frame(width: 38, height: 34).contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityLabel(label)
        .accessibilityValue(isOn.map { $0 ? "On" : "Off" } ?? "")
    }
}

struct ClipboardPage: View {
    @ObservedObject var store: ClipboardStore
    @ObservedObject private var prefs = Prefs.shared
    let close: () -> Void

    var body: some View {
        if !prefs.clipboardOn {
            Prompt(title: "Keep what you copy", text: "Text, images and files stay in memory until you quit. Passwords from password managers are skipped.",
                   button: "Turn on") {
                prefs.clipboardOn = true
                store.apply()
            }
        } else if store.items.isEmpty {
            Text("What you copy shows up here").foregroundStyle(Color.soft)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Click to copy").foregroundStyle(Color.soft)
                    Spacer()
                    Button("Clear") { withAnimation(.snappy) { store.clear() } }.buttonStyle(Pill(quiet: true))
                }
                Rows {
                    ForEach(store.items) { item in
                        Button { store.copy(item); close() } label: {
                            HStack(spacing: 8) {
                                Group {
                                    if let image = item.image, let small = Icons.picture(image) { Image(nsImage: small).resizable().scaledToFill().clipShape(RoundedRectangle(cornerRadius: 4)) } else {
                                        Image(systemName: item.symbol).font(.system(size: 11)).foregroundStyle(Color.soft)
                                    }
                                }
                                .frame(width: 18, height: 18)
                                Text(item.title).lineLimit(1).truncationMode(.tail)
                                Spacer(minLength: 0)
                                if item.isPinned { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(Color.soft).accessibilityLabel("Pinned") }
                            }
                            .frame(maxWidth: .infinity, minHeight: 27, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPress())
                        .contextMenu {
                            Button(item.isPinned ? "Unpin" : "Pin") { store.togglePin(item) }
                            Button("Delete") { store.remove(item) }
                        }
                    }
                }
            }
        }
    }
}
