import Foundation

enum PasteComposer {
    static let bracketStart = "\u{1B}[200~"
    static let bracketEnd = "\u{1B}[201~"

    /// A stray ESC would end the bracketed paste early and turn the rest of the
    /// text into key presses, so every control character except newline and tab
    /// is dropped.
    static func sanitize(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var scalars = String.UnicodeScalarView()
        for scalar in normalized.unicodeScalars where isAllowed(scalar) {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    static func prepare(_ text: String) -> String {
        sanitize(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isMultiline(_ text: String) -> Bool {
        text.contains("\n")
    }

    static func bracketed(_ text: String) -> Data {
        Data((bracketStart + text + bracketEnd).utf8)
    }

    /// The text travels base64-encoded inside the command: Citadel cannot close
    /// an exec channel's stdin, so `load-buffer -` would never see EOF, and
    /// `set-buffer` hits tmux's message size limit on long text. Older macOS
    /// `base64` only accepts `-D`.
    static func tmuxPasteScript(text: String, target: String, bufferName: String) -> String {
        let encoded = Data(text.utf8).base64EncodedString()
        let quotedTarget = ShellQuote.single(target)
        let quotedBuffer = ShellQuote.single(bufferName)
        let modeFormat = ShellQuote.single("#{pane_in_mode}")
        let script = [
            "mode=$(tmux display-message -p -t \(quotedTarget) \(modeFormat))",
            "[ -n \"$mode\" ]",
            "{ [ \"$mode\" != 1 ] || tmux send-keys -t \(quotedTarget) -X cancel; }",
            "printf %s \(encoded) | { base64 -d 2>/dev/null || base64 -D; }"
                + " | tmux load-buffer -b \(quotedBuffer) -",
            "tmux paste-buffer -p -d -b \(quotedBuffer) -t \(quotedTarget)",
        ].joined(separator: " && ")
        return ShellQuote.loginShell(script)
    }

    static func makeBufferName() -> String {
        "shinobi-" + UUID().uuidString.prefix(8).lowercased()
    }

    /// Receivers such as Claude Code keep processing a large paste for a moment;
    /// an Enter that arrives during that time becomes part of the text.
    static func settleDelay(for text: String) -> Duration {
        let milliseconds = min(1_500, 400 + text.utf8.count / 20)
        return .milliseconds(milliseconds)
    }

    private static func isAllowed(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A: return true
        case 0x00...0x1F, 0x7F, 0x80...0x9F: return false
        default: return true
        }
    }
}
