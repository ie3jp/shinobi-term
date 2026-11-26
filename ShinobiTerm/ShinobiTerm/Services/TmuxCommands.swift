import Foundation

enum ShellQuote {
    static func single(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Homebrew installs tmux outside the PATH of a non-login shell, so remote
    /// commands go through `bash -lc`.
    static func loginShell(_ script: String) -> String {
        "bash -lc " + single(script)
    }
}

struct TmuxCapture: Equatable {
    let historySize: Int
    let historyLimit: Int
    let isAlternateScreen: Bool
    let lines: [String]
}

enum TmuxCommands {
    static let fieldSeparator = "@@"
    static let previewMarker = "\u{1E}"

    static let sessionFields = [
        "#{session_id}",
        "#{session_name}",
        "#{session_windows}",
        "#{session_attached}",
        "#{session_activity}",
        "#{session_created}",
        "#{pane_current_command}",
        "#{pane_id}",
        "#{pane_title}",
    ]

    /// `=name:` matches the session name exactly and resolves to the active pane
    /// of its current window.
    static func target(session name: String) -> String {
        "=\(name):"
    }

    static func listSessions() -> String {
        let format = sessionFields.joined(separator: fieldSeparator)
        return ShellQuote.loginShell("tmux ls -F \(ShellQuote.single(format)) 2>/dev/null || true")
    }

    static func previews() -> String {
        let script = """
        tmux ls -F '#{session_id}' 2>/dev/null | while IFS= read -r id; do \
        printf '\\036%s\\n' "$id"; tmux capture-pane -p -t "$id:" 2>/dev/null; done; true
        """
        return ShellQuote.loginShell(script)
    }

    static func hasSession(_ name: String) -> String {
        ShellQuote.loginShell("tmux has-session -t \(ShellQuote.single("=\(name)"))")
    }

    static func capture(target: String, historyLines: Int) -> String {
        let quotedTarget = ShellQuote.single(target)
        let info = ShellQuote.single("#{history_size}\(fieldSeparator)#{history_limit}\(fieldSeparator)#{alternate_on}")
        let script = "tmux display-message -p -t \(quotedTarget) \(info)"
            + " && tmux capture-pane -p -e -J -S -\(max(0, historyLines)) -t \(quotedTarget)"
        return ShellQuote.loginShell(script)
    }

    static func screen(target: String) -> String {
        ShellQuote.loginShell("tmux capture-pane -p -t \(ShellQuote.single(target))")
    }

    static func sendEnter(target: String) -> String {
        ShellQuote.loginShell("tmux send-keys -t \(ShellQuote.single(target)) Enter")
    }

    // MARK: - Parsing

    static func parseSessions(_ output: String) -> [TmuxSession] {
        output
            .split(separator: "\n", omittingEmptySubsequences: true)
            .compactMap { TmuxSession.parse(String($0)) }
            .sorted { $0.activityAt > $1.activityAt }
    }

    static func parsePreviews(_ output: String, lineCount: Int) -> [String: [String]] {
        var result: [String: [String]] = [:]
        var currentID: String?
        var currentLines: [String] = []

        func flush() {
            guard let id = currentID else { return }
            result[id] = lastNonBlankLines(currentLines, count: lineCount)
        }

        for line in output.components(separatedBy: "\n") {
            if line.hasPrefix(previewMarker) {
                flush()
                currentID = String(line.dropFirst(previewMarker.count))
                currentLines = []
            } else if currentID != nil {
                currentLines.append(line)
            }
        }
        flush()
        return result
    }

    static func parseCapture(_ output: String) -> TmuxCapture? {
        var lines = output.components(separatedBy: "\n")
        guard !lines.isEmpty else { return nil }
        let info = lines.removeFirst().components(separatedBy: fieldSeparator)
        guard info.count == 3,
              let historySize = Int(info[0].trimmingCharacters(in: .whitespaces)),
              let historyLimit = Int(info[1].trimmingCharacters(in: .whitespaces))
        else { return nil }

        while let last = lines.last, ANSIStripper.strip(last).trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        return TmuxCapture(
            historySize: historySize,
            historyLimit: historyLimit,
            isAlternateScreen: info[2].trimmingCharacters(in: .whitespaces) == "1",
            lines: lines
        )
    }

    static func lastNonBlankLines(_ lines: [String], count: Int) -> [String] {
        var trimmed = lines.map { $0.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
        while let last = trimmed.last, last.isEmpty {
            trimmed.removeLast()
        }
        return Array(trimmed.filter { !$0.isEmpty }.suffix(count))
    }
}

enum ANSIStripper {
    static func strip(_ text: String) -> String {
        guard text.contains("\u{1B}") else { return text }
        var output = String.UnicodeScalarView()
        var scanner = ANSIScanner(text)
        while let token = scanner.next() {
            if case .text(let scalar) = token {
                output.append(scalar)
            }
        }
        return String(output)
    }
}

enum ANSIToken: Equatable {
    case text(Unicode.Scalar)
    case sgr([Int])
    case ignored
}

struct ANSIScanner {
    private let scalars: [Unicode.Scalar]
    private var index = 0

    init(_ text: String) {
        scalars = Array(text.unicodeScalars)
    }

    mutating func next() -> ANSIToken? {
        guard index < scalars.count else { return nil }
        let scalar = scalars[index]
        index += 1
        guard scalar == "\u{1B}" else { return .text(scalar) }
        guard index < scalars.count else { return .ignored }

        let kind = scalars[index]
        index += 1
        switch kind {
        case "[":
            return readCSI()
        case "]", "P", "_", "^":
            skipString()
            return .ignored
        default:
            return .ignored
        }
    }

    private mutating func readCSI() -> ANSIToken {
        var parameters = ""
        while index < scalars.count {
            let scalar = scalars[index]
            index += 1
            if (0x40...0x7E).contains(scalar.value) {
                return scalar == "m" ? .sgr(Self.parseParameters(parameters)) : .ignored
            }
            parameters.unicodeScalars.append(scalar)
        }
        return .ignored
    }

    private mutating func skipString() {
        while index < scalars.count {
            let scalar = scalars[index]
            index += 1
            if scalar == "\u{07}" { return }
            if scalar == "\u{1B}", index < scalars.count, scalars[index] == "\\" {
                index += 1
                return
            }
        }
    }

    private static func parseParameters(_ raw: String) -> [Int] {
        guard !raw.isEmpty else { return [0] }
        return raw
            .split(separator: ";", omittingEmptySubsequences: false)
            .flatMap { group -> [Int] in
                let parts = group.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
                guard parts.count > 1 else { return parts }
                return normalizeColonGroup(parts)
            }
    }

    /// ITU T.416 form: `38:2:<colorspace>:r:g:b`, `38:5:n`, `4:<style>`.
    private static func normalizeColonGroup(_ parts: [Int]) -> [Int] {
        switch (parts[0], parts[1]) {
        case (38, 2), (48, 2), (58, 2):
            return [parts[0], 2] + parts.suffix(3)
        case (38, 5), (48, 5), (58, 5):
            return Array(parts.prefix(3))
        default:
            return [parts[0]]
        }
    }
}
