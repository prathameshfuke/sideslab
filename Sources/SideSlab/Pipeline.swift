import SwiftUI

struct CIJob: Decodable, Identifiable, Equatable {
    struct Step: Decodable, Equatable { var name: String; var status: String?; var conclusion: String? }

    var id: Int
    var name: String
    var status: String?
    var conclusion: String?
    var started_at: String?
    var completed_at: String?
    var steps: [Step]?

    var outcome: Run.Outcome { Run.outcome(status, conclusion) }

    /// The step it's on, the step that broke, or how long it took.
    func note(at now: Date) -> String {
        switch outcome {
        case .running:
            guard status == "in_progress" else { return "Waiting" }
            return steps?.first { $0.status == "in_progress" }?.name ?? "Starting"
        case .failed: return steps?.first { Run.outcome($0.status, $0.conclusion) == .failed }?.name ?? "Failed"
        case .skipped: return conclusion == "cancelled" ? "Cancelled" : "Skipped"
        case .passed:
            guard let start = started_at?.date, let end = completed_at?.date else { return "" }
            return end.timeIntervalSince(start).short
        }
    }
}

/// Everything GitHub Actions ran for one commit.
struct Push: Identifiable, Equatable {
    var repo: String
    var runs: [Run]
    var jobs: [CIJob] = []

    var id: String { "\(repo) \(runs[0].head_sha ?? String(runs[0].id))" }
    var short: String { repo.split(separator: "/").last.map(String.init) ?? repo }
    var title: String { runs[0].display_title ?? runs[0].name ?? "Build" }
    var branch: String { runs[0].head_branch ?? "" }
    var started: Date? { runs.compactMap { $0.run_started_at?.date }.min() }
    var ended: Date? { runs.compactMap { $0.updated_at?.date }.max() }

    var outcome: Run.Outcome {
        let all = runs.map(\.outcome)
        return [.running, .failed, .passed].first(where: all.contains) ?? .skipped
    }

    func isMine(_ account: String) -> Bool { runs[0].actor?.login.lowercased() == account.lowercased() }

    /// How long this usually takes, from earlier runs of the same workflows that passed.
    func usual(in all: [Run]) -> TimeInterval? {
        let names = Set(runs.map(\.name)), mine = Set(runs.map(\.id))
        let times = Dictionary(grouping: all.filter { names.contains($0.name) && !mine.contains($0.id) && $0.outcome == .passed }, by: \.name)
            .compactMap { _, runs in
                let times = runs.compactMap(\.duration).sorted()
                return times.isEmpty ? nil : times[times.count / 2]
            }
        return times.max() // workflows run side by side, so the slowest decides
    }

    /// Commits whose checks ended since the last look.
    static func finished(_ pushes: [Push], known: [String: Run.Outcome], since: Date) -> [Push] {
        pushes.filter { push in
            [.passed, .failed].contains(push.outcome) && known[push.id] != push.outcome && (push.ended ?? .distantPast) >= since
        }
    }
}

extension RepoRuns {
    /// Newest first, one for each commit.
    var pushes: [Push] {
        var order: [String] = [], groups: [String: [Run]] = [:]
        for run in runs {
            let key = run.head_sha ?? String(run.id)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(run)
        }
        return order.map { Push(repo: name, runs: groups[$0]!) }
    }
}

extension String {
    var date: Date? { try? Date(self, strategy: .iso8601) }
}

extension TimeInterval {
    /// "45s", "3m 20s" or "1h 5m"
    var short: String {
        Duration.seconds(Int(Swift.max(0, self))).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
    }
}

/// Your latest push, updating while its checks run.
struct PushCard: View {
    let push: Push
    let usual: TimeInterval?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    RunMark(outcome: push.outcome)
                    Text(push.title).fontWeight(.semibold).lineLimit(1)
                    Spacer(minLength: 4)
                    PushTime(push: push, usual: usual)
                }
                if push.outcome == .running {
                    TimelineView(.periodic(from: .now, by: 1)) { now in
                        Meter(value: progress(at: now.date), height: 6)
                    }
                }
                HStack(spacing: 4) {
                    Text("\(push.short), \(push.branch)").lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(summary).lineLimit(1).layoutPriority(1)
                }
                .font(.system(size: 11)).foregroundStyle(Color.soft)
            }
            .padding(10)
            .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(Press())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Latest push, \(push.title), \(String(describing: push.outcome))")
    }

    private func progress(at now: Date) -> Double {
        guard let start = push.started else { return 0 }
        // Never shows full while something is still running.
        if let usual, usual > 0 { return min(0.96, now.timeIntervalSince(start) / usual) }
        return push.jobs.isEmpty ? 0 : Double(push.jobs.filter { $0.outcome != .running }.count) / Double(push.jobs.count)
    }

    private var summary: String {
        if let failed = push.jobs.first(where: { $0.outcome == .failed }) { return "\(failed.name) failed" }
        guard !push.jobs.isEmpty else { return "" }
        let done = push.jobs.filter { $0.outcome != .running }.count
        return push.outcome == .running ? "\(done) of \(push.jobs.count) jobs done" : push.jobs.count == 1 ? "1 job" : "\(push.jobs.count) jobs"
    }
}

private struct PushTime: View {
    let push: Push
    let usual: TimeInterval?

    var body: some View {
        Group {
            if push.outcome == .running, let start = push.started {
                TimelineView(.periodic(from: .now, by: 1)) { now in
                    let elapsed = now.date.timeIntervalSince(start)
                    Text(usual.map { $0 > elapsed ? "\(($0 - elapsed).short) left" : elapsed.short } ?? elapsed.short)
                }
            } else if let end = push.ended {
                Text(end.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))
            }
        }
        .font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.soft).fixedSize()
    }
}

/// Every job for one push, with what you can do about it.
struct PushDetail: View {
    @ObservedObject var store: GitHubStore
    let push: Push

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { store.open(nil) } label: { Label(push.short, systemImage: "chevron.left").fontWeight(.semibold).lineLimit(1) }
                    .buttonStyle(Press())
                Spacer(minLength: 4)
                PushTime(push: push, usual: store.usual(for: push))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(push.title).lineLimit(1).help(push.title)
                Text(store.notice ?? push.branch).font(.system(size: 11)).foregroundStyle(Color.soft).lineLimit(1)
            }
            Rows {
                if push.jobs.isEmpty { Text("Loading…").foregroundStyle(Color.soft).frame(height: 26) }
                ForEach(push.jobs) { job in
                    HStack(spacing: 8) {
                        RunMark(outcome: job.outcome)
                        Text(job.name).fontWeight(job.outcome == .failed ? .semibold : .regular).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(job.note(at: .now)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.soft)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    .frame(height: 26).help("\(job.name): \(job.note(at: .now))")
                    .accessibilityElement(children: .combine)
                }
            }
            HStack(spacing: 8) {
                Button("GitHub") { Links.github(push.runs.first { $0.outcome == .failed }?.html_url ?? push.runs[0].html_url) }.buttonStyle(Pill(quiet: true))
                if let failed = push.runs.first(where: { $0.outcome == .failed }) {
                    Button("Log") { Task { await store.showLog(push.repo, failed) } }.buttonStyle(Pill(quiet: true))
                }
                Spacer()
                if push.outcome == .running {
                    ConfirmButton(title: "Cancel", confirm: "Cancel it?") { Task { await store.act(on: push, "cancel_workflow_run", where: .running) } }
                } else if push.outcome == .failed {
                    ConfirmButton(title: "Re-run failed", confirm: "Run again?") { Task { await store.act(on: push, "rerun_failed_jobs", where: .failed) } }
                }
            }
        }
    }
}

/// Needs a second click within a few seconds, for things that can't be undone.
struct ConfirmButton: View {
    let title: String
    let confirm: String
    let action: () -> Void
    @State private var isArmed = false

    var body: some View {
        Button(isArmed ? confirm : title) {
            if isArmed { action() }
            isArmed.toggle()
        }
        .buttonStyle(Pill(quiet: !isArmed))
        .task(id: isArmed) {
            guard isArmed, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            isArmed = false
        }
    }
}
