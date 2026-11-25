import SwiftUI
import XCTest
@testable import ShinobiTerm

final class ANSITextTests: XCTestCase {
    private func plain(_ attributed: AttributedString) -> String {
        String(attributed.characters)
    }

    private func style(after sequence: String) -> ANSIStyle {
        var scanner = ANSIScanner(sequence)
        var style = ANSIStyle()
        while let token = scanner.next() {
            if case .sgr(let parameters) = token { style.apply(parameters) }
        }
        return style
    }

    func testStripRemovesSGRAndHyperlinks() {
        let line = "\u{1B}[1;31mred\u{1B}[0m \u{1B}]8;;https://example.com\u{1B}\\link\u{1B}]8;;\u{1B}\\ end"
        XCTAssertEqual(ANSIStripper.strip(line), "red link end")
        XCTAssertEqual(plain(ANSIText.attributed(line)), "red link end")
    }

    func testCursorSequencesAreIgnored() {
        XCTAssertEqual(plain(ANSIText.attributed("a\u{1B}[2Kb\u{1B}[?25lc")), "abc")
    }

    func testBasicAndBrightColors() {
        XCTAssertEqual(style(after: "\u{1B}[31m").foreground, ANSIColor.base[1])
        XCTAssertEqual(style(after: "\u{1B}[92m").foreground, ANSIColor.base[10])
        XCTAssertEqual(style(after: "\u{1B}[44m").background, ANSIColor.base[4])
        XCTAssertNil(style(after: "\u{1B}[31m\u{1B}[39m").foreground)
    }

    func testIndexedAndTrueColor() {
        XCTAssertEqual(style(after: "\u{1B}[38;5;196m").foreground, ANSIColor(red: 0xFF, green: 0, blue: 0))
        XCTAssertEqual(style(after: "\u{1B}[38;5;244m").foreground, ANSIColor(red: 128, green: 128, blue: 128))
        XCTAssertEqual(style(after: "\u{1B}[48;2;10;20;30m").background, ANSIColor(red: 10, green: 20, blue: 30))
    }

    func testColonSeparatedTrueColor() {
        XCTAssertEqual(style(after: "\u{1B}[38:2::1:2:3m").foreground, ANSIColor(red: 1, green: 2, blue: 3))
        let underlined = style(after: "\u{1B}[4:3;31m")
        XCTAssertTrue(underlined.underline)
        XCTAssertEqual(underlined.foreground, ANSIColor.base[1])
    }

    func testAttributesAndReset() {
        let styled = style(after: "\u{1B}[1;3;4;7m")
        XCTAssertTrue(styled.bold && styled.italic && styled.underline && styled.inverse)
        XCTAssertEqual(style(after: "\u{1B}[1;31m\u{1B}[m"), ANSIStyle())
    }

    func testInverseSwapsColorsWithDefaults() {
        let inverted = style(after: "\u{1B}[7m")
        XCTAssertEqual(inverted.resolvedForeground, ANSIColor.defaultBackground)
        XCTAssertEqual(inverted.resolvedBackground, ANSIColor.defaultForeground)
    }

    func testAttributedRunsCarryColor() {
        let attributed = ANSIText.attributed("a\u{1B}[31mb\u{1B}[0mc")
        let runs = Array(attributed.runs)
        XCTAssertEqual(runs.count, 3)
        XCTAssertNil(runs[0].foregroundColor)
        XCTAssertEqual(runs[1].foregroundColor, ANSIColor.base[1].color)
        XCTAssertNil(runs[2].foregroundColor)
    }

    func testJapaneseSurvives() {
        XCTAssertEqual(plain(ANSIText.attributed("\u{1B}[32m日本語\u{1B}[0mテキスト")), "日本語テキスト")
    }

    func testReadLinesIdsCountFromNewestAndBlankLinesKeepHeight() {
        let lines = ReadModeLoader.makeLines(["old", "", "new"])
        XCTAssertEqual(lines.map(\.id), [2, 1, 0])
        XCTAssertEqual(plain(lines[1].text), " ")
    }
}
