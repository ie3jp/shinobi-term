import Citadel
import Foundation
import NIO

enum RemoteExecError: LocalizedError {
    case notConnected
    case unexpectedOutput
    case transcriptUnavailable

    var errorDescription: String? {
        switch self {
        case .notConnected: return "SSH connection is not open"
        case .unexpectedOutput: return "unexpected output from tmux"
        case .transcriptUnavailable: return "Claude Code transcript is no longer available"
        }
    }
}

extension SSHSession {
    /// Runs a command on a separate exec channel of the existing connection, so
    /// it never touches the interactive PTY and needs no new authentication.
    func run(_ command: String) async throws -> String {
        guard let client else { throw RemoteExecError.notConnected }
        var buffer = try await client.executeCommand(command)
        return buffer.readString(length: buffer.readableBytes) ?? ""
    }
}

struct TmuxService {
    static let previewLineCount = 4

    @MainActor
    static func listSessions(session: SSHSession) async throws -> [TmuxSession] {
        let output = try await session.run(TmuxCommands.listSessions())
        return TmuxCommands.parseSessions(output)
    }

    @MainActor
    static func fetchPreviews(session: SSHSession) async throws -> [String: [String]] {
        let output = try await session.run(TmuxCommands.previews())
        return TmuxCommands.parsePreviews(output, lineCount: previewLineCount)
    }

    @MainActor
    static func hasSession(_ name: String, session: SSHSession) async -> Bool {
        (try? await session.run(TmuxCommands.hasSession(name))) != nil
    }

    @MainActor
    static func capture(target: String, historyLines: Int, session: SSHSession) async throws -> TmuxCapture {
        let output = try await session.run(TmuxCommands.capture(target: target, historyLines: historyLines))
        guard let capture = TmuxCommands.parseCapture(output) else {
            throw RemoteExecError.unexpectedOutput
        }
        return capture
    }

    @MainActor
    static func claudeTranscript(target: String, before: Int, session: SSHSession) async throws -> ClaudeTranscriptPage? {
        let output = try await session.run(ClaudeTranscript.command(target: target, before: before))
        return ClaudeTranscript.parse(output)
    }

    static func attachCommand(sessionName: String) -> String {
        let quoted = ShellQuote.single(sessionName)
        return "tmux a -t \(quoted) 2>/dev/null || tmux new -s \(quoted)\n"
    }
}
