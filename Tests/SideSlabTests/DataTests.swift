import XCTest
@testable import SideSlab

final class DataTests: XCTestCase {
    // MARK: Claude

    func testAgentsWaitingForYouComeFirst() throws {
        let agents = try Agent.parse("""
        [{"pid":1,"sessionId":"a","name":"idle one","status":"idle","kind":"interactive"},
         {"pid":2,"sessionId":"b","name":"busy one","status":"busy"},
         {"pid":3,"sessionId":"c","name":"asks","status":"waiting","waitingFor":"permission prompt"},
         {"id":"d","cwd":"/tmp/shop","state":"blocked"}]
        """)
        XCTAssertEqual(agents.map(\.need), [.you, .you, .working, .idle])
        XCTAssertEqual(agents.first { $0.id == "c" }?.detail, "Needs your approval")
        XCTAssertEqual(agents.first { $0.id == "d" }?.title, "shop")
    }

    func testStaleSessionsAreNotCurrent() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func at(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
        let agents = try Agent.parse("""
        [{"id":"dead","state":"blocked","startedAt":999999000},
         {"pid":1,"sessionId":"old","status":"idle"}, {"pid":2,"sessionId":"long","status":"busy"},
         {"pid":3,"sessionId":"earlier","status":"idle"}, {"pid":4,"sessionId":"fresh","status":"idle"}]
        """, active: [1: at(16), 2: at(9), 3: at(2), 4: at(0.1)])
        XCTAssertEqual(agents.filter { $0.isCurrent(at: now) }.map(\.id), ["long", "fresh", "earlier"])
    }

    func testReopeningAnOldJobDoesNotMakeItsQuestionNew() throws {
        let now = try Date("2026-12-22T12:00:00Z", strategy: .iso8601)
        let state = Data(#"{"needs":"Commit and push?","updatedAt":"2026-12-22T11:06:47.422Z"}"#.utf8)
        func job(_ asked: String) -> Job {
            Job(state: state, timeline: Data("{\"at\":\"2026-12-01T08:00:00.000Z\"}\n{\"at\":\"\(asked)\",\"state\":\"blocked\"}\n".utf8))
        }
        let agents = try Agent.parse(#"[{"id":"old","pid":1,"state":"blocked"},{"id":"new","pid":2,"state":"blocked"}]"#,
                                     active: [1: now, 2: now],
                                     jobs: ["old": job("2026-12-13T08:08:16.095Z"), "new": job("2026-12-22T04:00:00.000Z")])
        XCTAssertEqual(agents.filter { $0.isCurrent(at: now) }.map(\.id), ["new"])
        XCTAssertEqual(agents[0].detail, "Commit and push?")
    }

    func testRepoListsTakeTurnsWithoutRepeats() {
        XCTAssertEqual(GitHubStore.mixed(["o/a", "o/a", "o/b"], ["me/x", "o/b", "me/y"], limit: 3), ["o/a", "me/x", "o/b"])
    }

    func testUsageIsReadFromClaudeCodesReply() {
        let usage = Usage("""
        You are currently using your subscription to power your Claude Code usage

        Current session: 13% used · 1h of 5h · resets Dec 22 at 8:20pm (Asia/Calcutta)
        Current week (all models): 36.5% used · day 3 of 7 · resets Dec 26 at 4:30pm (Asia/Calcutta)
        Current week (Opus): 90% used
        """)
        XCTAssertEqual(usage.session, .init(percent: 13, resets: "Dec 22 at 8:20pm"))
        XCTAssertEqual(usage.week, .init(percent: 36.5, resets: "Dec 26 at 4:30pm"))
        XCTAssertEqual(Usage("Current session: 0% used").session, .init(percent: 0, resets: ""))
        XCTAssertNil(Usage("Please log in").session)
    }

    func testAncestorsStopAtLaunchdAndSurviveLoops() {
        let all: [Int32: (parent: Int32, name: String)] = [
            30: (20, "claude"), 20: (10, "zsh"), 10: (1, "tmux"), 5: (6, "a"), 6: (5, "b"),
        ]
        XCTAssertEqual(ClaudeStore.ancestors(of: 30, in: all), [30, 20, 10])
        XCTAssertEqual(ClaudeStore.ancestors(of: 5, in: all), [5, 6])
        XCTAssertEqual(ClaudeStore.ancestors(of: 99, in: all), [])
    }

    @MainActor func testShellQuoting() {
        XCTAssertEqual(ClaudeStore.quoted("/a b/it's"), #"'/a b/it'\''s'"#)
    }

    func testTokensCountEachReplyOnceAndOnlyToday() async {
        let counter = TokenCounter()
        let start = ISO8601DateFormatter().date(from: "2026-01-02T00:00:00Z")!
        func line(_ id: String, _ time: String, _ output: Int) -> String {
            #"{"timestamp":"\#(time)","message":{"id":"\#(id)","usage":{"input_tokens":10,"output_tokens":\#(output),"cache_read_input_tokens":999}}}"# + "\n"
        }
        let first = line("old", "2026-01-01T23:59:59.000Z", 500) + line("a", "2026-01-02T01:00:00.000Z", 5) + line("a", "2026-01-02T01:00:01.000Z", 20)
        let partial = #"{"timestamp":"2026-01-02"#
        let offset = await counter.add(Data((first + partial).utf8), from: 0, since: start)
        XCTAssertEqual(offset, first.utf8.count, "an unfinished line is left for next time")
        var total = await counter.total
        XCTAssertEqual(total, 30)
        _ = await counter.add(Data((first + line("b", "2026-01-02T02:00:00.000Z", 1)).utf8), from: offset, since: start)
        total = await counter.total
        XCTAssertEqual(total, 41)
    }

    // MARK: GitHub

    func testReplyIsReadFromAnEventStreamOrPlainJSON() throws {
        let json = #"{"jsonrpc":"2.0","id":1,"result":{"content":[{"type":"text","text":"hello"}]}}"#
        XCTAssertEqual(try GitHubMCP.unwrap(Data(json.utf8)), "hello")
        XCTAssertEqual(try GitHubMCP.unwrap(Data("event: message\ndata: \(json)\n\n".utf8)), "hello")
        XCTAssertThrowsError(try GitHubMCP.unwrap(Data(#"{"result":{"isError":true,"content":[{"text":"no"}]}}"#.utf8)))
        XCTAssertThrowsError(try GitHubMCP.unwrap(Data("nonsense".utf8)))
    }

    func testEachPullRequestLandsInOneGroup() {
        func pull(_ id: Int, draft: Bool = false) -> PullRequest { PullRequest(id: id, number: id, title: "", html_url: "", draft: draft) }
        let groups = PullRequest.grouped(
            review: [pull(9)], mine: [pull(1), pull(2), pull(3), pull(4), pull(5, draft: true)],
            failing: [2, 5], changes: [2, 3], approved: [4])
        XCTAssertEqual(groups.map(\.status), [.review, .failing, .changes, .approved, .waiting, .draft])
        XCTAssertEqual(groups.map { $0.items.map(\.id) }, [[9], [2], [3], [4], [1], [5]])
    }

    func testConflictsAndReadyComeFromGitHubsMergeState() {
        func pull(_ id: Int, _ state: String, draft: Bool = false) -> PullRequest {
            PullRequest(id: id, number: id, title: "", html_url: "", draft: draft, details: .init(mergeable_state: state))
        }
        let groups = PullRequest.grouped(
            review: [], mine: [pull(1, "dirty"), pull(2, "clean"), pull(3, "clean"), pull(4, "blocked"), pull(5, "dirty", draft: true)],
            failing: [1], changes: [], approved: [1, 2, 4], issues: [pull(6, "")])
        XCTAssertEqual(groups.map(\.status), [.conflicts, .ready, .approved, .waiting, .draft, .issues])
        XCTAssertEqual(groups.map { $0.items.map(\.id) }, [[1], [2], [4], [3], [5], [6]])

        let moved = PullRequest.moved(from: [1: .waiting, 2: .ready, 3: .draft, 4: .ready, 5: .waiting], to: groups)
        XCTAssertEqual(moved.map(\.pull.id), [1], "only the new conflict is news")
        XCTAssertEqual(PullRequest.moved(from: [:], to: groups).map(\.status), [.conflicts, .ready, .approved])
    }

    func testPullRequestDetailsDecode() throws {
        let details = try JSONDecoder().decode(PullRequest.Details.self, from: Data(
            #"{"mergeable_state":"dirty","additions":12,"deletions":3,"head":{"ref":"fix/x","sha":"1"}}"#.utf8))
        let pull = PullRequest(id: 1, number: 1, title: "", html_url: "", details: details)
        XCTAssertTrue(pull.hasConflicts)
        XCTAssertEqual(pull.size, "+12 −3")
        XCTAssertEqual(details.head?.ref, "fix/x")
    }

    func testNewsLinksOpenThePageForPeople() throws {
        let news = try JSONDecoder().decode([News].self, from: Data("""
        [{"id":"1","reason":"mention","unread":true,"updated_at":"2026-12-22T06:02:15Z",
          "subject":{"title":"Fix it","type":"PullRequest","url":"https://api.github.com/repos/a/b/pulls/12"},
          "repository":{"name":"b","html_url":"https://github.com/a/b"}},
         {"id":"2","reason":"ci_activity","unread":false,"subject":{"title":"Failed","type":"CheckSuite","url":null},
          "repository":{"name":"b","html_url":"https://github.com/a/b"}}]
        """.utf8))
        XCTAssertEqual(news.map(\.link), ["https://github.com/a/b/pull/12", "https://github.com/a/b/actions"])
        XCTAssertEqual(news.map(\.number), [12, nil])
        XCTAssertEqual(news[0].what, "Mentioned you")
    }

    func testRunOutcomes() {
        func outcome(_ status: String, _ conclusion: String?) -> Run.Outcome { Run(id: 1, status: status, conclusion: conclusion).outcome }
        XCTAssertEqual(outcome("completed", "success"), .passed)
        XCTAssertEqual(outcome("completed", "failure"), .failed)
        XCTAssertEqual(outcome("completed", "cancelled"), .skipped)
        XCTAssertEqual(outcome("in_progress", nil), .running)
    }

    func testLogTextIsFoundAndTimestampsAreStripped() {
        let reply = #"{"logs":[{"job_name":"build","logs_content":"2026-12-22T10:00:00.1234567Z error: boom\n2026-12-22T10:00:01.1Z done"}]}"#
        XCTAssertEqual(GitHubStore.logText(reply), "error: boom\ndone")
        XCTAssertEqual(GitHubStore.logText("plain"), "plain")
    }

    // MARK: Approvals

    private func approval(_ tool: String, _ input: [String: Any]) -> Approval? {
        Approval(try! JSONSerialization.data(withJSONObject: ["session_id": "s", "cwd": "/x/shop", "tool_name": tool, "tool_input": input]))
    }

    func testApprovalShowsEverythingTheToolWouldDo() {
        let bash = approval("Bash", ["command": "rm -rf build\nls", "description": "List files", "dangerouslyDisableSandbox": true])
        XCTAssertEqual(bash?.text, "rm -rf build\nls\ndangerouslyDisableSandbox: true")
        XCTAssertEqual(bash?.folder, "shop")
        XCTAssertEqual(approval("Write", ["file_path": "/a", "content": "hi"])?.text, "content: hi\nfile_path: /a")
        XCTAssertEqual(approval("mcp__x__y", ["description": "kept", "list": ["a/b"]])?.text, "description: kept\nlist: [\"a/b\"]")
    }

    func testApprovalSpellsOutHiddenCharacters() {
        XCTAssertEqual(approval("Bash", ["command": "ls\r\u{202E}x\u{200B}\ty"])?.text, "ls\\u{d}\\u{202e}x\\u{200b}\ty")
    }

    func testQuestionsAndJunkAreLeftToClaude() {
        XCTAssertNil(approval("AskUserQuestion", [:]))
        XCTAssertNil(approval("ExitPlanMode", [:]))
        XCTAssertNil(Approval(Data("junk".utf8)))
    }

    func testRepliesAreWhatClaudeCodeExpects() throws {
        for (allow, word) in [(true, "allow"), (false, "deny")] {
            let all = try JSONSerialization.jsonObject(with: Data(Approval.reply(allow: allow).utf8)) as? [String: Any]
            let output = all?["hookSpecificOutput"] as? [String: Any]
            XCTAssertEqual(output?["hookEventName"] as? String, "PermissionRequest")
            XCTAssertEqual((output?["decision"] as? [String: Any])?["behavior"] as? String, word)
        }
    }

    @MainActor func testSettingsEditKeepsEverythingElseAndUndoesItself() throws {
        let mine = """
        {
          "z": "a/b",
          "a": 1.5,
          "hooks": {
            "PermissionRequest": [
              {
                "matcher": "Bash",
                "hooks": [
                  {
                    "type": "command",
                    "command": "mine"
                  }
                ]
              }
            ],
            "Stop": []
          }
        }

        """
        let on = try Approvals.edit(mine, on: true)
        XCTAssertTrue(on.contains("SideSlab/approve.sock"))
        XCTAssertEqual(try Approvals.edit(on, on: true), on)
        XCTAssertEqual(try Approvals.edit(on, on: false), mine)
        XCTAssertEqual(try Approvals.edit(try Approvals.edit("", on: true), on: false), "{}\n")
        XCTAssertThrowsError(try Approvals.edit("{ // comment", on: true))
        XCTAssertThrowsError(try Approvals.edit("[]", on: true))
    }

    // MARK: Pace, finished agents and quiet mode

    func testPaceWarnsOnlyWhenTheLimitComesBeforeTheReset() {
        let now = Date(timeIntervalSince1970: 1_800_000_000), hour = 3600.0
        func out(_ percent: Double, left: Double) -> Date? {
            Usage.runsOut(percent: percent, resets: now.addingTimeInterval(left * hour), length: 5 * hour, now: now)
        }
        XCTAssertEqual(out(50, left: 4), now.addingTimeInterval(hour))
        XCTAssertNil(out(10, left: 3))
        XCTAssertNil(out(5, left: 4.8), "too early to say")
        XCTAssertEqual(out(100, left: 1), now)
    }

    func testResetDatesCrossNewYear() throws {
        let calendar = Calendar.current
        let eve = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 22)))
        XCTAssertEqual(Usage.date("Jan 1 at 1:30am", near: eve), calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 1, minute: 30)))
        XCTAssertEqual(Usage.date("Dec 31 at 11pm", near: eve), calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23)))
        XCTAssertNil(Usage.date("", near: eve))
    }

    func testFinishedNeedsAMinuteOfWorkAndSurvivesAQuestion() throws {
        var since: [String: Date] = [:]
        let start = Date.now
        func step(_ status: String, _ after: Double) throws -> Int {
            let agents = try Agent.parse(#"[{"sessionId":"s","name":"A","status":"\#(status)","pid":9}]"#)
            return ClaudeStore.finished(agents, busySince: &since, now: start.addingTimeInterval(after)).count
        }
        XCTAssertEqual(try step("idle", 0), 0)
        XCTAssertEqual(try step("busy", 1), 0)
        XCTAssertEqual(try step("idle", 30), 0, "too short")
        XCTAssertEqual(try step("busy", 40), 0)
        XCTAssertEqual(try step("waiting", 90), 0)
        XCTAssertEqual(try step("busy", 95), 0)
        XCTAssertEqual(try step("idle", 110), 1)
        XCTAssertEqual(try step("idle", 200), 0, "only once")
    }

    func testFullScreenAllowsForTheCameraStrip() {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        XCTAssertTrue(Quiet.covers(CGRect(x: 0, y: 33, width: 1470, height: 923), screen, below: 32))
        XCTAssertFalse(Quiet.covers(CGRect(x: 0, y: 33, width: 1470, height: 850), screen, below: 32))
        XCTAssertFalse(Quiet.covers(CGRect(x: 0, y: 0, width: 735, height: 956), screen, below: 32))
    }

    // MARK: Pushes

    private func run(_ id: Int, _ sha: String, _ name: String, _ status: String, _ conclusion: String?, seconds: Int = 60) -> Run {
        Run(id: id, status: status, conclusion: conclusion, name: name, head_sha: sha,
            run_started_at: "2026-12-22T10:00:00Z", updated_at: "2026-12-22T10:\(String(format: "%02d", seconds / 60)):\(String(format: "%02d", seconds % 60))Z")
    }

    func testRunsForOneCommitBecomeOnePush() {
        let repo = RepoRuns(name: "a/b", runs: [
            run(5, "new", "Build", "in_progress", nil), run(4, "new", "Lint", "completed", "failure"),
            run(3, "old", "Build", "completed", "success", seconds: 90), run(2, "older", "Build", "completed", "success", seconds: 200),
            run(1, "older", "Lint", "completed", "success", seconds: 10),
        ])
        XCTAssertEqual(repo.pushes.map { $0.runs.map(\.id) }, [[5, 4], [3], [2, 1]])
        XCTAssertEqual(repo.pushes.map(\.outcome), [.running, .passed, .passed])
        XCTAssertEqual(repo.pushes[0].usual(in: repo.runs), 200, "the slowest workflow decides")
        XCTAssertNil(repo.pushes[0].usual(in: repo.pushes[0].runs))
    }

    func testAPushIsNewsOnceWhenItEnds() throws {
        let running = RepoRuns(name: "a/b", runs: [run(1, "x", "Build", "in_progress", nil)]).pushes
        let done = RepoRuns(name: "a/b", runs: [run(1, "x", "Build", "completed", "success")]).pushes
        let before = try XCTUnwrap("2026-12-22T09:59:00Z".date), after = try XCTUnwrap("2026-12-22T11:00:00Z".date)
        XCTAssertEqual(Push.finished(running, known: [:], since: before).count, 0)
        XCTAssertEqual(Push.finished(done, known: [done[0].id: .running], since: before).count, 1)
        XCTAssertEqual(Push.finished(done, known: [:], since: before).count, 1, "finished between two looks")
        XCTAssertEqual(Push.finished(done, known: [done[0].id: .passed], since: before).count, 0)
        XCTAssertEqual(Push.finished(done, known: [:], since: after).count, 0, "an old run in a newly followed repo")
    }

    func testJobsSayWhatMatters() throws {
        let jobs = try JSONDecoder().decode([CIJob].self, from: Data("""
        [{"id":1,"name":"a","status":"in_progress","steps":[{"name":"Set up","status":"completed","conclusion":"success"},{"name":"Compile","status":"in_progress"}]},
         {"id":2,"name":"b","status":"completed","conclusion":"failure","steps":[{"name":"Test","status":"completed","conclusion":"failure"},{"name":"Clean","status":"completed","conclusion":"success"}]},
         {"id":3,"name":"c","status":"completed","conclusion":"success","started_at":"2026-12-22T10:00:00Z","completed_at":"2026-12-22T10:01:05Z"},
         {"id":4,"name":"d","status":"queued"}]
        """.utf8))
        XCTAssertEqual(jobs.map { $0.note(at: .now) }, ["Compile", "Test", "1m 5s", "Waiting"])
    }

    // MARK: Mac and shelf

    func testHelpersCountTowardsTheirApp() {
        let apps = BusyApp.parse(" 10.5  2000 Claude\n  4,5  1000 Claude Helper (Renderer)\n 12.0 500 node\njunk\n")
        XCTAssertEqual(apps, [BusyApp(name: "Claude", cpu: 15, memory: 3000), BusyApp(name: "node", cpu: 12, memory: 500)])
    }

    func testBatteryIgnoresUnknownTimeAndMissingBattery() {
        var now = Vitals()
        now.readBattery(["CurrentCapacity": 51, "MaxCapacity": 100, "TimeRemaining": 65535, "PowerTelemetryData": ["SystemLoad": 19443]])
        XCTAssertEqual(now.battery, 51)
        XCTAssertNil(now.minutesLeft)
        XCTAssertEqual(now.watts ?? 0, 19.443, accuracy: 0.001)
        var desktop = Vitals()
        desktop.readBattery(["BatteryInstalled": false, "CurrentCapacity": 0, "MaxCapacity": 0])
        XCTAssertEqual(desktop, Vitals())
    }

    func testShelfKeepsNewestFirstWithoutRepeats() {
        func file(_ name: String) -> URL { URL(fileURLWithPath: "/x/" + name) }
        XCTAssertEqual(ShelfStore.adding([file("b"), file("c")], to: [file("a"), file("b")]), [file("b"), file("c"), file("a")])
        XCTAssertEqual(ShelfStore.adding((0..<50).map { file("\($0)") }, to: []).count, 30)
    }

    // MARK: Local

    func testGitStatus() {
        let repo = LocalRepo(path: "/x/shop", status: "# branch.head main\n# branch.ab +3 -1\n1 .M N... file\n? new\n")
        XCTAssertEqual(repo.detail, "3 to push, 2 changed")
        XCTAssertEqual(LocalRepo(path: "/x", status: "u UU N... 1 2 3 4 a b c file\n1 .M N... x\n").detail, "1 conflict, 2 changed")
        XCTAssertFalse(LocalRepo(path: "/x", status: "# branch.head main\n# branch.ab +0 -4\n").needsWork)
    }

    func testPortsSkipSystemServicesAndRepeats() {
        let ports = Port.parse("p1\ncnode\nn*:3000\nn[::1]:3000\np2\ncControlCenter\nn*:5000\np3\ncpostgres\nn127.0.0.1:5432\np4\ncx\nn*:80\n")
        XCTAssertEqual(ports, [Port(number: 3000, process: "node", pid: 1), Port(number: 5432, process: "postgres", pid: 3)])
    }

    func testAProgramWithManyPortsTakesOneRow() {
        let many = (1...6).map { Port(number: 4000 + $0, process: "busy") }
        XCTAssertEqual(Port.grouped(many + [Port(number: 3000, process: "node")]),
                       [Port(number: 4001, process: "busy", count: 6), Port(number: 3000, process: "node")])
    }

    // MARK: Day, music and settings

    func testOnlyKnownCallLinksAreOffered() {
        XCTAssertEqual(CalendarStore.callLink(in: "Agenda https://example.com/x\nJoin https://us02web.zoom.us/j/123")?.host(), "us02web.zoom.us")
        XCTAssertNil(CalendarStore.callLink(in: "https://zoom.us.evil.com/j/1 http://zoom.us/j/1"))
    }

    @MainActor func testTrackHandlesSpotifyUnitsAndDecimalCommas() {
        let track = MusicStore.Track("playing\nSong\nArtist\n30,5\n61000", lengthInMilliseconds: true, read: .now)
        XCTAssertEqual(track?.position, 30.5)
        XCTAssertEqual(track?.length, 61)
        XCTAssertEqual(track?.album, "")
        let full = MusicStore.Track("paused\nS\nA\n1\n2\nAlbum\ntrue\nfalse\nhttps://i.scdn.co/image/x", lengthInMilliseconds: false)
        XCTAssertEqual(full?.album, "Album")
        XCTAssertEqual(full?.shuffles, true)
        XCTAssertEqual(full?.repeats, false)
        XCTAssertEqual(full?.art?.host(), "i.scdn.co")
        XCTAssertNil(MusicStore.Track("stopped", lengthInMilliseconds: true))
    }

    func testShortcutSurvivesSaving() {
        for shortcut in [Shortcut.standard, .none, Shortcut(keyCode: 43, modifiers: 256, label: ",")] {
            XCTAssertEqual(Shortcut(rawValue: shortcut.rawValue), shortcut)
        }
        XCTAssertEqual(Shortcut.standard.display, "⌃⌥S")
        XCTAssertNil(Shortcut(rawValue: "junk"))
    }

    // MARK: Find

    func testBetterMatchesComeFirst() {
        func score(_ q: String, _ t: String) -> Double { Fuzzy.score(q, t) ?? -1 }
        XCTAssertGreaterThan(score("saf", "Safari"), score("saf", "Open Safari"))
        XCTAssertGreaterThan(score("code", "Visual Studio Code"), score("code", "Xcode"))
        XCTAssertGreaterThan(score("vsc", "Visual Studio Code"), 0)
        XCTAssertGreaterThan(score("cafe", "Café"), 100)
        XCTAssertNil(Fuzzy.score("xyz", "Safari"))
        XCTAssertNil(Fuzzy.score("safari browser", "Safari"))
    }

    func testCalculator() {
        XCTAssertEqual(Calculator.answer("12*7"), "84")
        XCTAssertEqual(Calculator.answer("2 + 3 * 4"), "14")
        XCTAssertEqual(Calculator.answer("-2^2"), "-4")
        XCTAssertEqual(Calculator.answer("(1,000 - 1) / 9"), "111")
        XCTAssertEqual(Calculator.answer("15% of 80"), "12")
        XCTAssertEqual(Calculator.answer("0.1+0.2"), "0.3")
        XCTAssertEqual(Calculator.answer("10 km in m"), "10000 m")
        XCTAssertEqual(Calculator.answer("212f to c"), "100 °C")
        for text in ["", "42", "-5", "1/0", "2+", "(2+3", "10 km in kg", "covid-19", "safari", "2 3", "3-day trip"] {
            XCTAssertNil(Calculator.answer(text), text)
        }
        XCTAssertNil(Calculator.answer(String(repeating: "(", count: 50_000) + "1+1"))
    }

    func testWhatYouTypeCannotChangeASavedLink() {
        let link = Saved(name: "S", text: "https://example.com/?q={query}")
        XCTAssertTrue(link.takesQuery)
        XCTAssertEqual(link.link(for: "a b&x=1#/é")?.absoluteString, "https://example.com/?q=a%20b%26x%3D1%23%2F%C3%A9")
        XCTAssertFalse(Saved(name: "S", text: "javascript:alert(1)").isLink)
        XCTAssertFalse(Saved(name: "S", text: "https://example.com is my site").isLink)
        XCTAssertEqual(Saved(name: "S", text: "> {clipboard}").filled(clipboard: "{date}"), "> {date}")
    }

    func testWindowPlaces() {
        let screen = CGRect(x: 0, y: 25, width: 1440, height: 875), other = CGRect(x: 1440, y: 0, width: 800, height: 600)
        let window = CGRect(x: 10, y: 40, width: 1000, height: 500)
        XCTAssertEqual(Place.right.frame(window, in: screen, next: other), CGRect(x: 720, y: 25, width: 720, height: 875))
        XCTAssertEqual(Place.center.frame(window, in: screen, next: other), CGRect(x: 220, y: 212, width: 1000, height: 501))
        XCTAssertEqual(Place.nextScreen.frame(window, in: screen, next: other), CGRect(x: 1440, y: 50, width: 800, height: 500))
        for place in Place.allCases { XCTAssertTrue(screen.union(other).insetBy(dx: -1, dy: -1).contains(place.frame(window, in: screen, next: other)), place.rawValue) }
    }
}
