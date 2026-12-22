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

    // MARK: Local

    func testGitStatus() {
        let repo = LocalRepo(path: "/x/shop", status: "# branch.head main\n# branch.ab +3 -1\n1 .M N... file\n? new\n")
        XCTAssertEqual(repo.detail, "3 to push, 2 changed")
        XCTAssertFalse(LocalRepo(path: "/x", status: "# branch.head main\n# branch.ab +0 -4\n").needsWork)
    }

    func testPortsSkipSystemServicesAndRepeats() {
        let ports = Port.parse("p1\ncnode\nn*:3000\nn[::1]:3000\np2\ncControlCenter\nn*:5000\np3\ncpostgres\nn127.0.0.1:5432\np4\ncx\nn*:80\n")
        XCTAssertEqual(ports, [Port(number: 3000, process: "node"), Port(number: 5432, process: "postgres")])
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
}
