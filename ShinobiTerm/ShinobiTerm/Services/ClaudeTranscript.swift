import Foundation

struct ClaudeTranscriptEntry: Codable, Equatable {
    enum Kind: String, Codable {
        case user, assistant, tool, note
    }

    let kind: Kind
    let text: String

    private enum CodingKeys: String, CodingKey {
        case kind = "k"
        case text = "t"
    }
}

struct ClaudeTranscriptPage: Equatable {
    let sessionID: String
    let start: Int
    let end: Int
    let atStart: Bool
    let entries: [ClaudeTranscriptEntry]
}

enum ClaudeTranscript {
    static let pageLimit = 120

    private static let escape = "\u{1B}"
    private static let reset = escape + "[0m"

    static func command(target: String, before: Int, limit: Int = pageLimit) -> String {
        ShellQuote.loginShell(
            "python3 -c " + ShellQuote.single(ClaudeTranscriptScript.source)
                + " " + ShellQuote.single(target) + " \(before) \(limit)"
        )
    }

    private struct Payload: Decodable {
        let status: String
        let sessionId: String?
        let start: Int?
        let end: Int?
        let atStart: Bool?
        let entries: [ClaudeTranscriptEntry]?
    }

    /// A login shell may print to stdout before the script runs; the script's
    /// JSON is always the last line.
    static func parse(_ output: String) -> ClaudeTranscriptPage? {
        guard let line = output.split(whereSeparator: \.isNewline).last,
              let payload = try? JSONDecoder().decode(Payload.self, from: Data(line.utf8)),
              payload.status == "ok",
              let sessionID = payload.sessionId,
              let start = payload.start,
              let end = payload.end,
              let entries = payload.entries
        else { return nil }
        return ClaudeTranscriptPage(
            sessionID: sessionID,
            start: start,
            end: end,
            atStart: payload.atStart ?? (start == 0),
            entries: entries
        )
    }

    /// Two pages can each end with the note for the same compaction when the
    /// page boundary falls between its two transcript lines.
    static func prepending(_ older: [ClaudeTranscriptEntry], to newer: [ClaudeTranscriptEntry]) -> [ClaudeTranscriptEntry] {
        guard let last = older.last, last.kind == .note, last == newer.first else { return older + newer }
        return Array(older.dropLast()) + newer
    }

    static func displayLines(_ entries: [ClaudeTranscriptEntry]) -> [String] {
        var lines: [String] = []
        var previous: ClaudeTranscriptEntry.Kind?
        for entry in entries {
            if let previous, !(previous == .tool && entry.kind == .tool) {
                lines.append("")
            }
            lines += displayLines(entry)
            previous = entry.kind
        }
        return lines
    }

    private static func displayLines(_ entry: ClaudeTranscriptEntry) -> [String] {
        let bodyLines = entry.text.components(separatedBy: "\n")
        switch entry.kind {
        case .user:
            return bodyLines.enumerated().map { index, line in
                index == 0
                    ? escape + "[1;32m❯ " + reset + escape + "[1m" + line + reset
                    : "  " + escape + "[1m" + line + reset
            }
        case .assistant:
            return bodyLines
        case .tool:
            return [escape + "[2m⏺ " + bodyLines.joined(separator: " ") + reset]
        case .note:
            return [escape + "[2m── " + bodyLines.joined(separator: " ") + " ──" + reset]
        }
    }
}
