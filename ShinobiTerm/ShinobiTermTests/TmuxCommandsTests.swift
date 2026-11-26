import XCTest
@testable import ShinobiTerm

final class TmuxCommandsTests: XCTestCase {
    func testShellQuoteEscapesSingleQuotes() {
        XCTAssertEqual(ShellQuote.single("it's"), "'it'\\''s'")
        XCTAssertEqual(ShellQuote.loginShell("echo 'a'"), "bash -lc 'echo '\\''a'\\'''")
    }

    func testTargetMatchesSessionExactly() {
        XCTAssertEqual(TmuxCommands.target(session: "my dev"), "=my dev:")
    }

    func testCaptureCommandKeepsColorsJoinsWrappedLinesAndReadsHistory() {
        let command = TmuxCommands.capture(target: "=it's:", historyLines: 1000)
        XCTAssertTrue(command.hasPrefix("bash -lc '"))
        XCTAssertTrue(command.contains("capture-pane -p -e -J -S -1000 -t "))
        XCTAssertTrue(command.contains("display-message -p -t "))
        XCTAssertTrue(command.contains("#{history_size}@@#{history_limit}@@#{alternate_on}"))
        XCTAssertTrue(command.contains("=it'\\''\\'\\'''\\''s:"))
    }

    func testCaptureCommandNeverAsksForNegativeHistory() {
        XCTAssertTrue(TmuxCommands.capture(target: "=a:", historyLines: -5).contains("-S -0 "))
    }

    func testListCommandRequestsPaneFieldsWithTitleLast() {
        let command = TmuxCommands.listSessions()
        XCTAssertTrue(command.contains("tmux ls -F"))
        XCTAssertTrue(command.contains("#{pane_current_command}"))
        XCTAssertTrue(command.hasSuffix("#{pane_title}'\\'' 2>/dev/null || true'"))
    }

    func testAttachCommandQuotesSessionName() {
        XCTAssertEqual(
            TmuxService.attachCommand(sessionName: "my dev"),
            "tmux a -t 'my dev' 2>/dev/null || tmux new -s 'my dev'\n"
        )
    }

    func testParseSessionsSortsByActivityAndKeepsSeparatorInTitle() {
        let output = """
        $0@@old@@1@@0@@100@@50@@zsh@@%0@@host
        $1@@new@@3@@1@@200@@60@@claude@@%4@@✳ task @@ with sep

        broken line
        """
        let sessions = TmuxCommands.parseSessions(output)
        XCTAssertEqual(sessions.map(\.name), ["new", "old"])
        let newest = sessions[0]
        XCTAssertEqual(newest.sessionID, "$1")
        XCTAssertEqual(newest.windowCount, 3)
        XCTAssertTrue(newest.isAttached)
        XCTAssertEqual(newest.currentCommand, "claude")
        XCTAssertTrue(newest.runsClaude)
        XCTAssertEqual(newest.paneID, "%4")
        XCTAssertEqual(newest.paneTitle, "✳ task @@ with sep")
        XCTAssertFalse(sessions[1].runsClaude)
    }

    func testParsePreviewsKeepsLastNonBlankLinesPerSession() {
        let output = "\u{1E}$0\nfirst\nsecond   \n\nthird\nfourth\nfifth\n\n\n\u{1E}$1\n\n\n\u{1E}$2\n日本語の行\n"
        let previews = TmuxCommands.parsePreviews(output, lineCount: 4)
        XCTAssertEqual(previews["$0"], ["second", "third", "fourth", "fifth"])
        XCTAssertEqual(previews["$1"], [])
        XCTAssertEqual(previews["$2"], ["日本語の行"])
    }

    func testParseCaptureReadsHistoryInfoAndTrimsTrailingBlankLines() {
        let output = "39@@2000@@0\n\u{1B}[31mline 1\u{1B}[39m\nline 2\n\u{1B}[0m   \n\n"
        let capture = TmuxCommands.parseCapture(output)
        XCTAssertEqual(capture?.historySize, 39)
        XCTAssertEqual(capture?.historyLimit, 2000)
        XCTAssertEqual(capture?.isAlternateScreen, false)
        XCTAssertEqual(capture?.lines, ["\u{1B}[31mline 1\u{1B}[39m", "line 2"])
    }

    func testParseCaptureReadsAlternateScreen() {
        XCTAssertEqual(TmuxCommands.parseCapture("3@@2000@@1\nscreen\n")?.isAlternateScreen, true)
        XCTAssertNil(TmuxCommands.parseCapture("3@@2000\nscreen\n"))
    }

    func testParseCaptureRejectsMissingPane() {
        XCTAssertNil(TmuxCommands.parseCapture("\n"))
        XCTAssertNil(TmuxCommands.parseCapture(""))
    }

    func testRelativeAge() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(TmuxSession.relativeAge(of: 999_990, now: now), "now")
        XCTAssertEqual(TmuxSession.relativeAge(of: 1_000_000 - 180, now: now), "3m ago")
        XCTAssertEqual(TmuxSession.relativeAge(of: 1_000_000 - 7_200, now: now), "2h ago")
        XCTAssertEqual(TmuxSession.relativeAge(of: 1_000_000 - 172_800, now: now), "2d ago")
        XCTAssertEqual(TmuxSession.relativeAge(of: 0, now: now), "")
    }
}
