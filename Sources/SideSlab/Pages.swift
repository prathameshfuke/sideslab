import SwiftUI

struct ClaudePage: View {
    @ObservedObject var store: ClaudeStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.limitsOn { limits } else {
                HStack {
                    Text("See your usage limits here").font(.system(size: 13, weight: .medium))
                    Spacer()
                    Button("Turn on") { store.setLimits(on: true) }.buttonStyle(Pill())
                        .help("Adds a status line to Claude Code. Your settings file is backed up first.")
                }
            }
            if let problem = store.problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(Color.soft)
            } else if store.agents.isEmpty {
                Text("No agents running").foregroundStyle(Color.soft)
            } else {
                Rows { ForEach(store.agents) { AgentRow(agent: $0) } }
            }
        }
    }

    private var limits: some View {
        TimelineView(.periodic(from: .now, by: 30)) { time in
            let five = store.limits?.five_hour?.percent(now: time.date)
            let week = store.limits?.seven_day?.percent(now: time.date)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .bottom) {
                    Text(five.map { "\(Int($0.rounded()))%" } ?? "–")
                        .font(.system(size: 32, weight: .semibold)).monospacedDigit()
                        .contentTransition(.numericText())
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("5-hour limit")
                        Text(resetText(time.date)).foregroundStyle(Color.soft)
                    }
                    .font(.system(size: 12))
                }
                Meter(value: (five ?? 0) / 100)
                HStack {
                    Text(week.map { "Week \(Int($0.rounded()))%" } ?? "Week –")
                    Spacer()
                    Text(footnote(time.date)).foregroundStyle(Color.soft)
                }
                .font(.system(size: 11))
            }
            .help("Limits update when Claude Code replies in a terminal session.")
        }
    }

    private func resetText(_ now: Date) -> String {
        guard let at = store.limits?.five_hour?.resets_at, at > now.timeIntervalSince1970 else {
            return "Use Claude Code in Terminal to update"
        }
        return "Resets in " + short(at - now.timeIntervalSince1970)
    }

    private func footnote(_ now: Date) -> String {
        var parts: [String] = []
        if let tokens = store.tokens {
            parts.append(tokens.formatted(.number.notation(.compactName).precision(.significantDigits(1...3))) + " tokens today")
        }
        if let date = store.limitsDate {
            let age = now.timeIntervalSince(date)
            parts.append(age < 60 ? "just now" : short(age) + " ago")
        }
        return parts.joined(separator: ", ")
    }

    private func short(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
    }
}

private struct AgentRow: View {
    let agent: Agent

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(agent.title).fontWeight(agent.need == .you ? .semibold : .regular).lineLimit(1)
                if agent.need == .you { Text(agent.detail).font(.system(size: 11)).foregroundStyle(Color.soft) }
            }
            .foregroundStyle(agent.need == .idle ? Color.soft : .white)
            Spacer(minLength: 4)
            if agent.need == .you {
                Button("Open") { ClaudeStore.app(for: agent)?.activate() }.buttonStyle(Pill())
            } else {
                Text(agent.detail).font(.system(size: 12)).foregroundStyle(Color.soft)
            }
        }
        .frame(minHeight: agent.need == .you ? 38 : 26)
        .contentShape(Rectangle())
        .onTapGesture { ClaudeStore.app(for: agent)?.activate() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .help(agent.cwd ?? "")
    }
}

struct GitHubPage: View {
    enum Section: String, CaseIterable { case builds = "Builds", reviews = "Reviews", local = "Local", ports = "Ports" }

    @ObservedObject var store: GitHubStore
    @ObservedObject var local: LocalStore
    let openSettings: () -> Void
    @AppStorage("githubSection") private var section = Section.builds

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let log = store.log { logView(log.title, log.text) } else {
                HStack(spacing: 14) {
                    ForEach(Section.allCases, id: \.self) { item in
                        Button { withAnimation(.snappy(duration: 0.25)) { section = item } } label: {
                            HStack(spacing: 4) {
                                Text(item.rawValue)
                                if count(item) > 0 { Text("\(count(item))").monospacedDigit().opacity(0.6) }
                            }
                            .font(.system(size: 13, weight: .semibold))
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
        case .builds: return store.repos.filter { $0.runs.first?.outcome == .failed }.count
        case .reviews: return store.reviews.count
        case .local: return local.repos.count
        case .ports: return local.ports.count
        }
    }

    @ViewBuilder private var list: some View {
        switch section {
        case .builds, .reviews:
            if let problem = store.problem, !store.loaded {
                Prompt(title: "GitHub isn't connected", text: problem)
            } else if !store.loaded {
                Text("Loading…").foregroundStyle(Color.soft)
            } else if section == .builds {
                if store.repos.isEmpty {
                    Prompt(title: "No recent builds", text: "None of your recently updated repos have GitHub Actions runs.",
                           button: "Choose repos", action: openSettings)
                } else {
                    Rows { ForEach(store.repos) { repo in BuildRow(repo: repo) { run in Task { await store.showLog(repo, run) } } } }
                }
            } else if store.reviews.isEmpty {
                Text("No reviews waiting for you").foregroundStyle(Color.soft)
            } else {
                Rows { ForEach(store.reviews) { review in
                    LinkRow(title: review.title, detail: "\(review.repo) #\(review.number)") { Links.github(review.html_url) }
                } }
            }
        case .local:
            if local.repos.isEmpty {
                Prompt(title: "Everything's committed and pushed", text: "SideSlab checks the code folders you pick in Settings.",
                       button: "Choose folders", action: openSettings)
            } else {
                Rows { ForEach(local.repos) { repo in
                    LinkRow(title: repo.name, detail: repo.detail) { NSWorkspace.shared.open(URL(fileURLWithPath: repo.path)) }
                } }
            }
        case .ports:
            if local.ports.isEmpty { Text("No dev servers running").foregroundStyle(Color.soft) } else {
                Rows { ForEach(local.ports) { port in
                    LinkRow(title: "localhost:\(String(port.number))", detail: port.process) {
                        NSWorkspace.shared.open(URL(string: "http://localhost:\(port.number)")!)
                    }
                } }
            }
        }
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
    let showLog: (Run) -> Void

    var body: some View {
        let latest = repo.runs[0]
        HStack(spacing: 8) {
            Text(repo.short).fontWeight(latest.outcome == .failed ? .semibold : .regular).lineLimit(1)
            Spacer(minLength: 4)
            if latest.outcome == .failed {
                Button("Log") { showLog(latest) }.buttonStyle(Pill(quiet: true))
            }
            // Oldest to newest, so the latest run sits at the end.
            HStack(spacing: 4) { ForEach(repo.runs.reversed()) { RunMark(outcome: $0.outcome) } }
        }
        .frame(height: 29)
        .contentShape(Rectangle())
        .onTapGesture { Links.github(latest.html_url) }
        .help(latest.display_title ?? "")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(repo.short), latest build \(String(describing: latest.outcome))")
    }
}

/// Told apart by shape as well as brightness: × failed, ring running, dot passed.
private struct RunMark: View {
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
        .buttonStyle(Press())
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
                    Meter(value: timer.isIdle ? 0 : 1 - left / timer.length, height: 4)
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
            let hasSpotify = MusicStore.isInstalled(MusicStore.spotify)
            Prompt(title: "Nothing playing", text: "Controls Spotify's Mac app and Apple Music.",
                   button: hasSpotify ? "Open Spotify" : "Open Apple Music") {
                store.open(hasSpotify ? MusicStore.spotify : MusicStore.appleMusic)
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
                control("play.fill", "Play", "play")
            }
        case let .playing(track):
            VStack(spacing: 14) {
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(track.artist).foregroundStyle(Color.soft).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    control("backward.fill", "Previous song", "previous track")
                    control(track.isPlaying ? "pause.fill" : "play.fill", track.isPlaying ? "Pause" : "Play", "playpause")
                    control("forward.fill", "Next song", "next track")
                }
                TimelineView(.periodic(from: .now, by: 1)) { Meter(value: track.progress(at: $0.date), height: 4) }
            }
        }
    }

    private func control(_ symbol: String, _ label: String, _ command: String) -> some View {
        Button { Task { await store.send(command) } } label: {
            Image(systemName: symbol).font(.system(size: 16)).contentTransition(.symbolEffect(.replace))
                .frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityLabel(label)
    }
}

struct ClipboardPage: View {
    @ObservedObject var store: ClipboardStore
    @ObservedObject private var prefs = Prefs.shared
    let close: () -> Void

    var body: some View {
        if !prefs.clipboardOn {
            Prompt(title: "Keep what you copy", text: "Recent text stays in memory until you quit. Passwords from password managers are skipped.",
                   button: "Turn on") {
                prefs.clipboardOn = true
                store.apply()
            }
        } else if store.items.isEmpty {
            Text("Text you copy shows up here").foregroundStyle(Color.soft)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Click to copy").foregroundStyle(Color.soft)
                    Spacer()
                    Button("Clear") { withAnimation(.snappy) { store.clear() } }.buttonStyle(Pill(quiet: true))
                }
                Rows {
                    ForEach(store.items, id: \.self) { item in
                        Button { store.copy(item); close() } label: {
                            Text(item.prefix(200).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces))
                                .lineLimit(1).truncationMode(.tail)
                                .frame(maxWidth: .infinity, minHeight: 27, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(Press())
                    }
                }
            }
        }
    }
}
