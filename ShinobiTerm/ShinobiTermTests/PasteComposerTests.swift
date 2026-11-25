import XCTest
@testable import ShinobiTerm

final class PasteComposerTests: XCTestCase {
    func testSanitizeDropsControlCharactersButKeepsNewlineAndTab() {
        let raw = "a\u{1B}[201~b\u{07}c\u{7F}d\u{9B}e\tf\ng\u{00}"
        XCTAssertEqual(PasteComposer.sanitize(raw), "a[201~bcde\tf\ng")
    }

    func testSanitizeNormalizesLineEndings() {
        XCTAssertEqual(PasteComposer.sanitize("one\r\ntwo\rthree\n"), "one\ntwo\nthree\n")
    }

    func testSanitizeKeepsJapaneseAndEmoji() {
        let text = "日本語のテキスト 👾\n２行目"
        XCTAssertEqual(PasteComposer.sanitize(text), text)
    }

    func testPrepareTrimsSurroundingWhitespace() {
        XCTAssertEqual(PasteComposer.prepare("\n  hello\nworld \n\n"), "hello\nworld")
        XCTAssertEqual(PasteComposer.prepare(" \u{1B}\n"), "")
    }

    func testBracketedWrapsTextInPasteMarkers() {
        let data = PasteComposer.bracketed("行1\n行2")
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "\u{1B}[200~行1\n行2\u{1B}[201~")
    }

    func testMultilineDetection() {
        XCTAssertTrue(PasteComposer.isMultiline("a\nb"))
        XCTAssertFalse(PasteComposer.isMultiline("a b"))
    }

    func testTmuxPasteScriptCarriesExactTextAsBase64() throws {
        let text = "日本語\nit's \"quoted\" $HOME `cmd`"
        let script = PasteComposer.tmuxPasteScript(text: text, target: "=my dev:", bufferName: "shinobi-abc")
        let encoded = Data(text.utf8).base64EncodedString()

        XCTAssertTrue(script.hasPrefix("bash -lc '"))
        XCTAssertTrue(script.contains("printf %s \(encoded) |"))
        XCTAssertTrue(script.contains("load-buffer -b "))
        XCTAssertTrue(script.contains("paste-buffer -p -d -b "))
        XCTAssertTrue(script.contains("-X cancel"))
        XCTAssertFalse(script.contains("$HOME"), "raw text must not reach the shell")

        let decoded = try XCTUnwrap(Data(base64Encoded: encoded))
        XCTAssertEqual(String(decoding: decoded, as: UTF8.self), text)
    }

    func testBufferNamesAreUnique() {
        XCTAssertNotEqual(PasteComposer.makeBufferName(), PasteComposer.makeBufferName())
        XCTAssertTrue(PasteComposer.makeBufferName().hasPrefix("shinobi-"))
    }

    func testSettleDelayGrowsWithTextAndIsCapped() {
        XCTAssertEqual(PasteComposer.settleDelay(for: "short"), .milliseconds(400))
        XCTAssertEqual(PasteComposer.settleDelay(for: String(repeating: "a", count: 4_000)), .milliseconds(600))
        XCTAssertEqual(PasteComposer.settleDelay(for: String(repeating: "a", count: 1_000_000)), .milliseconds(1_500))
    }
}
