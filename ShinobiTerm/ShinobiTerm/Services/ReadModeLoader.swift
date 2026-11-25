import SwiftUI

struct ReadLine: Identifiable {
    /// Distance from the newest line, so a line keeps its id when older history
    /// is prepended.
    let id: Int
    let text: AttributedString
}

enum ReadSource: Equatable {
    case tmux(target: String)
    case terminal
}

@MainActor
final class ReadModeLoader: ObservableObject {
    enum ScrollRequest: Equatable {
        case bottom
        case keep(lineID: Int)
    }

    static let pageSize = 1_000

    @Published private(set) var lines: [ReadLine] = []
    @Published private(set) var isLoading = false
    @Published private(set) var reachedStart = false
    @Published private(set) var historyLimit: Int?
    @Published private(set) var errorMessage: String?
    @Published private(set) var source: ReadSource = .terminal
    @Published private(set) var scrollRequest: ScrollRequest?
    @Published private(set) var scrollRequestToken = 0

    let terminal = TerminalHandle()
    private let session: SSHSession
    private var requestedHistory = 0

    init(session: SSHSession) {
        self.session = session
    }

    func start(source: ReadSource) {
        self.source = source
        lines = []
        errorMessage = nil
        reachedStart = false
        historyLimit = nil
        requestedHistory = Self.pageSize
        Task { await reload(scroll: .bottom) }
    }

    func loadOlder() {
        guard !isLoading, !reachedStart, case .tmux = source else { return }
        let anchor = lines.first?.id
        requestedHistory += Self.pageSize
        Task { await reload(scroll: anchor.map { .keep(lineID: $0) } ?? .bottom) }
    }

    func refresh() {
        guard !isLoading else { return }
        Task { await reload(scroll: .bottom) }
    }

    private func reload(scroll: ScrollRequest) async {
        isLoading = true
        defer { isLoading = false }

        switch source {
        case .tmux(let target):
            do {
                let capture = try await TmuxService.capture(
                    target: target,
                    historyLines: requestedHistory,
                    session: session
                )
                historyLimit = capture.historyLimit
                reachedStart = requestedHistory >= capture.historySize
                await apply(rawLines: capture.lines, scroll: scroll)
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        case .terminal:
            reachedStart = true
            let rawLines = Self.trimTrailingBlankLines(terminal.normalBufferText().components(separatedBy: "\n"))
            await apply(rawLines: rawLines, scroll: scroll)
        }
    }

    private func apply(rawLines: [String], scroll: ScrollRequest) async {
        lines = await Task.detached(priority: .userInitiated) {
            Self.makeLines(rawLines)
        }.value
        scrollRequest = scroll
        scrollRequestToken += 1
    }

    nonisolated static func makeLines(_ rawLines: [String]) -> [ReadLine] {
        let count = rawLines.count
        return rawLines.enumerated().map { index, raw in
            let text = ANSIText.attributed(raw)
            return ReadLine(id: count - 1 - index, text: text.characters.isEmpty ? AttributedString(" ") : text)
        }
    }

    nonisolated static func trimTrailingBlankLines(_ lines: [String]) -> [String] {
        var result = lines
        while let last = result.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            result.removeLast()
        }
        return result
    }
}
