import XCTest
@testable import ShinobiTerm

final class ClaudeTranscriptTests: XCTestCase {
    private let esc = "\u{1B}"

    func testCommandRunsScriptWithQuotedTargetThroughLoginShell() {
        let command = ClaudeTranscript.command(target: "=it's:", before: -1)
        let inner = "python3 -c " + ShellQuote.single(ClaudeTranscriptScript.source) + " " + ShellQuote.single("=it's:") + " -1 120"
        XCTAssertEqual(command, ShellQuote.loginShell(inner))
        XCTAssertTrue(ClaudeTranscript.command(target: "=a:", before: 4096).hasSuffix(" 4096 120'"))
    }

    func testScriptIsSelfContained() {
        let source = ClaudeTranscriptScript.source
        XCTAssertLessThanOrEqual(source.count, 12_000)
        XCTAssertTrue(source.hasSuffix("if __name__ == \"__main__\":\n    main()"))
    }

    func testParseOkPage() {
        let output = """
        login banner
        {"status":"ok","sessionId":"s1","start":10,"end":99,"atStart":false,"entries":[{"k":"user","t":"hi"},{"k":"tool","t":"Bash  ls"}]}

        """
        let page = ClaudeTranscript.parse(output)
        XCTAssertEqual(page, ClaudeTranscriptPage(
            sessionID: "s1",
            start: 10,
            end: 99,
            atStart: false,
            entries: [
                ClaudeTranscriptEntry(kind: .user, text: "hi"),
                ClaudeTranscriptEntry(kind: .tool, text: "Bash  ls"),
            ]
        ))
    }

    func testParseTreatsOtherStatusesAndGarbageAsNoTranscript() {
        XCTAssertNil(ClaudeTranscript.parse(#"{"status":"no_claude"}"#))
        XCTAssertNil(ClaudeTranscript.parse(#"{"status":"no_transcript"}"#))
        XCTAssertNil(ClaudeTranscript.parse(#"{"status":"error","message":"boom"}"#))
        XCTAssertNil(ClaudeTranscript.parse(#"{"status":"ok","entries":[{"k":"weird","t":"x"}]}"#))
        XCTAssertNil(ClaudeTranscript.parse("Traceback (most recent call last):"))
        XCTAssertNil(ClaudeTranscript.parse(""))
    }

    func testDisplayLinesFormatEachKind() {
        let lines = ClaudeTranscript.displayLines([
            ClaudeTranscriptEntry(kind: .user, text: "first\nsecond"),
            ClaudeTranscriptEntry(kind: .assistant, text: "answer\n\n- item"),
            ClaudeTranscriptEntry(kind: .tool, text: "Bash  make"),
            ClaudeTranscriptEntry(kind: .tool, text: "Read  /a"),
            ClaudeTranscriptEntry(kind: .note, text: "context compacted"),
        ])
        XCTAssertEqual(lines, [
            "\(esc)[1;32m❯ \(esc)[0m\(esc)[1mfirst\(esc)[0m",
            "  \(esc)[1msecond\(esc)[0m",
            "",
            "answer",
            "",
            "- item",
            "",
            "\(esc)[2m⏺ Bash  make\(esc)[0m",
            "\(esc)[2m⏺ Read  /a\(esc)[0m",
            "",
            "\(esc)[2m── context compacted ──\(esc)[0m",
        ])
    }

    func testMultiLineNoteStaysOnOneLine() {
        let lines = ClaudeTranscript.displayLines([ClaudeTranscriptEntry(kind: .note, text: "API Error\ndetail")])
        XCTAssertEqual(lines, ["\(esc)[2m── API Error detail ──\(esc)[0m"])
    }

    func testPrependingDropsRepeatedNoteAtPageBoundary() {
        let note = ClaudeTranscriptEntry(kind: .note, text: "context compacted")
        let question = ClaudeTranscriptEntry(kind: .user, text: "q")
        let answer = ClaudeTranscriptEntry(kind: .assistant, text: "a")
        XCTAssertEqual(ClaudeTranscript.prepending([question, note], to: [note, answer]), [question, note, answer])
        XCTAssertEqual(
            ClaudeTranscript.prepending([question, ClaudeTranscriptEntry(kind: .note, text: "API Error")], to: [note]),
            [question, ClaudeTranscriptEntry(kind: .note, text: "API Error"), note]
        )
        XCTAssertEqual(ClaudeTranscript.prepending([question], to: [question]), [question, question])
        XCTAssertEqual(ClaudeTranscript.prepending([], to: [answer]), [answer])
    }

    func testPrependingOlderEntriesKeepsExistingLineIDs() {
        let newer = [
            ClaudeTranscriptEntry(kind: .user, text: "q2"),
            ClaudeTranscriptEntry(kind: .assistant, text: "a2"),
        ]
        let older = [
            ClaudeTranscriptEntry(kind: .user, text: "q1"),
            ClaudeTranscriptEntry(kind: .tool, text: "Bash  x"),
        ]
        let before = ReadModeLoader.makeLines(ClaudeTranscript.displayLines(newer))
        let after = ReadModeLoader.makeLines(ClaudeTranscript.displayLines(older + newer))
        XCTAssertGreaterThan(after.count, before.count)
        for line in before {
            let match = after.first { $0.id == line.id }
            XCTAssertEqual(match.map { String($0.text.characters) }, String(line.text.characters))
        }
    }
}
