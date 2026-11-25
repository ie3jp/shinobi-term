import Foundation

struct TmuxSession: Identifiable, Equatable {
    var id: String { name }
    let sessionID: String
    let name: String
    let windowCount: Int
    let isAttached: Bool
    let activityAt: TimeInterval
    let createdAt: TimeInterval
    let currentCommand: String
    let paneID: String
    let paneTitle: String

    var runsClaude: Bool {
        currentCommand.lowercased().contains("claude")
    }

    /// The title is the last field because a program can set it to anything,
    /// including the separator.
    static func parse(_ line: String) -> TmuxSession? {
        let fields = line.components(separatedBy: TmuxCommands.fieldSeparator)
        guard fields.count >= TmuxCommands.sessionFields.count else { return nil }

        let name = fields[1]
        guard !name.isEmpty else { return nil }

        let titleStart = TmuxCommands.sessionFields.count - 1
        return TmuxSession(
            sessionID: fields[0],
            name: name,
            windowCount: Int(fields[2]) ?? 1,
            isAttached: (Int(fields[3]) ?? 0) > 0,
            activityAt: TimeInterval(fields[4]) ?? 0,
            createdAt: TimeInterval(fields[5]) ?? 0,
            currentCommand: fields[6],
            paneID: fields[7],
            paneTitle: fields[titleStart...].joined(separator: TmuxCommands.fieldSeparator)
        )
    }

    static func relativeAge(of timestamp: TimeInterval, now: Date) -> String {
        guard timestamp > 0 else { return "" }
        let seconds = max(0, Int(now.timeIntervalSince1970 - timestamp))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(seconds / 60)m ago"
        case ..<86400: return "\(seconds / 3600)h ago"
        default: return "\(seconds / 86400)d ago"
        }
    }
}
