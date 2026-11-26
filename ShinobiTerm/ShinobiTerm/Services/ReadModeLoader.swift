import SwiftUI

struct ReadLine: Identifiable {
    /// Distance from the newest line, so a line keeps its id when older history
    /// is prepended.
    let id: Int
    let text: AttributedString
}

enum ReadSource: Equatable {
    case tmux(target: String)
    case claude(target: String)
    case terminal
}

@MainActor
final class ReadModeLoader: ObservableObject {
    enum ScrollRequest: Equatable {
        case bottom
        case keep(lineID: Int)
    }

    static let pageSize = 1_000
    static let emptyTranscriptPageRetries = 20

    @Published private(set) var lines: [ReadLine] = []
    @Published private(set) var isLoading = false
    @Published private(set) var reachedStart = false
    @Published private(set) var historyLimit: Int?
    @Published private(set) var isAlternateScreen = false
    @Published private(set) var hasTranscript = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var source: ReadSource = .terminal
    @Published private(set) var scrollRequest: ScrollRequest?
    @Published private(set) var scrollRequestToken = 0

    let terminal = TerminalHandle()
    private let session: SSHSession
    private var requestedHistory = 0
    private var transcriptEntries: [ClaudeTranscriptEntry] = []
    private var transcriptStart = 0
    private var transcriptSessionID: String?

    private enum TranscriptFetch {
        case page(ClaudeTranscriptPage)
        case unavailable
        case failed(Error)
    }

    init(session: SSHSession) {
        self.session = session
    }

    func start(source: ReadSource) {
        hasTranscript = false
        resetPaging(source: source)
        Task { await reload(scroll: .bottom) }
    }

    func start(tmuxTarget target: String) {
        hasTranscript = false
        resetPaging(source: .tmux(target: target))
        Task {
            isLoading = true
            let page = try? await TmuxService.claudeTranscript(target: target, before: -1, session: session)
            isLoading = false
            guard let page else {
                await reload(scroll: .bottom)
                return
            }
            hasTranscript = true
            source = .claude(target: target)
            await showTranscript(page)
        }
    }

    func loadOlder() {
        guard !isLoading, !reachedStart else { return }
        let anchor = lines.first?.id
        let scroll = anchor.map { ScrollRequest.keep(lineID: $0) } ?? .bottom
        switch source {
        case .tmux:
            requestedHistory += Self.pageSize
            Task { await reload(scroll: scroll) }
        case .claude(let target):
            Task { await loadOlderTranscript(target: target, scroll: scroll) }
        case .terminal:
            return
        }
    }

    func refresh() {
        guard !isLoading else { return }
        Task { await reload(scroll: .bottom) }
    }

    func toggleClaudeView() {
        guard hasTranscript, !isLoading else { return }
        switch source {
        case .claude(let target):
            resetPaging(source: .tmux(target: target))
        case .tmux(let target):
            resetPaging(source: .claude(target: target))
        case .terminal:
            return
        }
        Task { await reload(scroll: .bottom) }
    }

    private func resetPaging(source: ReadSource) {
        self.source = source
        lines = []
        errorMessage = nil
        reachedStart = false
        historyLimit = nil
        isAlternateScreen = false
        requestedHistory = Self.pageSize
        transcriptEntries = []
        transcriptStart = 0
        transcriptSessionID = nil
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
                isAlternateScreen = capture.isAlternateScreen
                reachedStart = requestedHistory >= capture.historySize
                await apply(rawLines: capture.lines, scroll: scroll)
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
        case .claude(let target):
            switch await fetchTranscript(target: target, before: -1) {
            case .page(let page):
                await showTranscript(page)
            case .unavailable:
                hasTranscript = false
                resetPaging(source: .tmux(target: target))
                await reload(scroll: scroll)
            case .failed(let error):
                errorMessage = error.localizedDescription
            }
        case .terminal:
            reachedStart = true
            let rawLines = Self.trimTrailingBlankLines(terminal.normalBufferText().components(separatedBy: "\n"))
            await apply(rawLines: rawLines, scroll: scroll)
        }
    }

    private func showTranscript(_ page: ClaudeTranscriptPage) async {
        transcriptSessionID = page.sessionID
        transcriptEntries = page.entries
        transcriptStart = page.start
        reachedStart = page.atStart
        errorMessage = nil
        await apply(rawLines: ClaudeTranscript.displayLines(transcriptEntries), scroll: .bottom)
    }

    private func loadOlderTranscript(target: String, scroll: ScrollRequest) async {
        isLoading = true
        defer { isLoading = false }

        var before = transcriptStart
        for _ in 0..<Self.emptyTranscriptPageRetries {
            guard let page = await olderTranscriptPage(target: target, before: before) else { return }
            guard page.sessionID == transcriptSessionID else {
                if let latest = await olderTranscriptPage(target: target, before: -1) {
                    await showTranscript(latest)
                }
                return
            }
            before = page.start
            transcriptStart = page.start
            reachedStart = page.atStart
            if !page.entries.isEmpty {
                transcriptEntries = ClaudeTranscript.prepending(page.entries, to: transcriptEntries)
                await apply(rawLines: ClaudeTranscript.displayLines(transcriptEntries), scroll: scroll)
                return
            }
            if page.atStart { return }
        }
    }

    private func olderTranscriptPage(target: String, before: Int) async -> ClaudeTranscriptPage? {
        switch await fetchTranscript(target: target, before: before) {
        case .page(let page):
            return page
        case .unavailable:
            errorMessage = RemoteExecError.transcriptUnavailable.localizedDescription
            return nil
        case .failed(let error):
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func fetchTranscript(target: String, before: Int) async -> TranscriptFetch {
        do {
            guard let page = try await TmuxService.claudeTranscript(target: target, before: before, session: session) else {
                return .unavailable
            }
            return .page(page)
        } catch {
            return .failed(error)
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
