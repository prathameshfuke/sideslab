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

    func testLimitsAreDroppedAfterTheWindowResets() throws {
        let json = #"{"rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":1000}}}"#
        let limits = try JSONDecoder().decode(Limits.self, from: Data(json.utf8))
        XCTAssertEqual(limits.rate_limits?.five_hour?.percent(now: Date(timeIntervalSince1970: 999)), 23.5)
        XCTAssertNil(limits.rate_limits?.five_hour?.percent(now: Date(timeIntervalSince1970: 1001)))
        XCTAssertNil(limits.rate_limits?.seven_day)
    }

    func testStatusLineEditLeavesTheRestOfTheFileAlone() throws {
        let command = "/bin/sh '/Users/me/Library/Application Support/SideSlab/statusline.sh'"
        for original in ["{\n  \"theme\": \"dark\",\n  \"env\": {\"A\": \"1\"}\n}\n", "{}"] {
            let edited = try StatusLine.inserting(command, into: original)
            XCTAssertNotEqual(edited, original)
            XCTAssertEqual(try StatusLine.removing(edited), original)
        }
    }

    func testStatusLineNeverReplacesAnother() {
        XCTAssertThrowsError(try StatusLine.inserting("x", into: #"{"statusLine":{"type":"command","command":"mine"}}"#))
        XCTAssertThrowsError(try StatusLine.inserting("x", into: "{ not json"))
        XCTAssertEqual(try StatusLine.removing(#"{"statusLine":{"command":"mine"}}"#), #"{"statusLine":{"command":"mine"}}"#)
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

    // MARK: Day, music and settings

    func testOnlyKnownCallLinksAreOffered() {
        XCTAssertEqual(CalendarStore.callLink(in: "Agenda https://example.com/x\nJoin https://us02web.zoom.us/j/123")?.host(), "us02web.zoom.us")
        XCTAssertNil(CalendarStore.callLink(in: "https://zoom.us.evil.com/j/1 http://zoom.us/j/1"))
    }

    @MainActor func testTrackHandlesSpotifyUnitsAndDecimalCommas() {
        let track = MusicStore.Track("playing\nSong\nArtist\n30,5\n61000", lengthInMilliseconds: true, read: .now)
        XCTAssertEqual(track?.position, 30.5)
        XCTAssertEqual(track?.length, 61)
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
