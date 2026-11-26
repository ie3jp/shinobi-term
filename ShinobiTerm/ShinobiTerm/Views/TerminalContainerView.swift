import SwiftData
import SwiftUI

struct TerminalContainerView: View {
    private static let readRefreshDelay: Duration = .seconds(1)

    let session: SSHSession
    let profileName: String
    var tmuxSession: String?
    var initialCommand: String?
    var fontName: String = "Menlo"

    @Environment(\.dismiss) private var dismiss
    @Query private var allSettings: [AppSettings]

    private var settings: AppSettings {
        allSettings.first ?? AppSettings()
    }

    // Modifier keys
    @State private var isCtrlActive = false
    @State private var isAltActive = false

    // Read mode
    @State private var isReadMode = false
    @StateObject private var readLoader: ReadModeLoader

    // Terminal
    @State private var inputText = ""
    @FocusState private var isInputFocused: Bool

    // Claude Usage
    @State private var isClaudeUsageVisible = false
    @State private var claudeUsage: ClaudeUsage?
    @State private var isLoadingUsage = false
    @State private var claudeUsageError: String?

    init(
        session: SSHSession,
        profileName: String,
        tmuxSession: String? = nil,
        initialCommand: String? = nil,
        fontName: String = "Menlo"
    ) {
        self.session = session
        self.profileName = profileName
        self.tmuxSession = tmuxSession
        self.initialCommand = initialCommand
        self.fontName = fontName
        _readLoader = StateObject(wrappedValue: ReadModeLoader(session: session))
    }

    var body: some View {
        GeometryReader { _ in
            VStack(spacing: 0) {
                terminalBar

                ZStack {
                    ShinobiTerminalView(
                        session: session,
                        handle: readLoader.terminal,
                        fontName: fontName,
                        fontSize: settings.fontSize,
                        scrollbackLines: settings.scrollbackLines,
                        hapticFeedback: settings.hapticFeedback,
                        autoFocus: false
                    )

                    if isReadMode {
                        ReadModeView(loader: readLoader, fontName: fontName)
                    }

                    if isClaudeUsageVisible {
                        VStack {
                            Spacer()
                            ClaudeUsageOverlayView(
                                usage: claudeUsage,
                                isLoading: isLoadingUsage,
                                errorMessage: claudeUsageError,
                                onRefresh: { fetchClaudeUsage() },
                                onDismiss: { isClaudeUsageVisible = false }
                            )
                        }
                        .padding(.bottom, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }

                }
                .clipped()

                ExtraKeysView(
                    onKey: { handleExtraKey($0) },
                    isCtrlActive: isCtrlActive,
                    isAltActive: isAltActive,
                    isReadActive: isReadMode,
                    isClaudeActive: isClaudeUsageVisible
                )

                InputBarView(
                    text: $inputText,
                    isFocused: $isInputFocused,
                    onSend: { submitInput(pressEnter: true) },
                    onPasteOnly: { submitInput(pressEnter: false) }
                )
            }
        }
        .background(.black)
        .preferredColorScheme(.dark)
        .navigationBarHidden(true)
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            session.send("export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8\n")
            if let cmd = initialCommand {
                try? await Task.sleep(for: .milliseconds(100))
                session.send(cmd)
            }
            isInputFocused = true
        }
    }

    // MARK: - Top Bar

    private var terminalBar: some View {
        HStack {
            HStack(spacing: 8) {
                Circle()
                    .fill(session.state == .connected ? Color("greenPrimary") : Color("redError"))
                    .frame(width: 8, height: 8)
                Text(profileName)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color("textPrimary"))
                if let tmux = tmuxSession {
                    Text("// tmux:\(tmux)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color("textMuted"))
                }
                if isReadMode {
                    Text("READ")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color("greenPrimary"))
                        .cornerRadius(4)
                }
            }

            Spacer()

            Button {
                session.disconnect()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14))
                    .foregroundStyle(Color("textTertiary"))
                    .frame(width: 32, height: 32)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(Color("bgSurface"))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color("borderPrimary"))
                .frame(height: 1)
        }
    }

    // MARK: - Read Mode

    private func toggleReadMode() {
        isReadMode.toggle()
        guard isReadMode else { return }
        isInputFocused = false
        Task {
            if let target = await activeTmuxTarget() {
                readLoader.start(tmuxTarget: target)
            } else {
                readLoader.start(source: .terminal)
            }
        }
    }

    /// `tmuxSession` is the profile's last attached session and is passed even
    /// when the user opened a plain shell, so it only counts while the terminal
    /// shows an alternate screen (tmux draws on one) and the session exists.
    private func activeTmuxTarget() async -> String? {
        guard let name = tmuxSession,
              readLoader.terminal.isAlternateScreen,
              await TmuxService.hasSession(name, session: session)
        else { return nil }
        return TmuxCommands.target(session: name)
    }

    // MARK: - Input

    private func submitInput(pressEnter: Bool) {
        let text = inputText
        guard !PasteComposer.prepare(text).isEmpty else { return }
        inputText = ""
        isInputFocused = false

        Task {
            let sender = InputSender(session: session, tmuxTarget: await activeTmuxTarget())
            await sender.send(text, submit: pressEnter)
            guard isReadMode else { return }
            try? await Task.sleep(for: Self.readRefreshDelay)
            readLoader.refresh()
        }
    }

    // MARK: - Claude Usage

    private func toggleClaudeUsage() {
        withAnimation(.easeInOut(duration: 0.2)) {
            isClaudeUsageVisible.toggle()
        }
        if isClaudeUsageVisible {
            fetchClaudeUsage()
        }
    }

    private func fetchClaudeUsage() {
        guard !isLoadingUsage else { return }
        isLoadingUsage = true
        claudeUsageError = nil
        Task {
            let result = await ClaudeUsageService.fetchUsage(session: session)
            claudeUsage = result.usage
            claudeUsageError = result.error
            isLoadingUsage = false
        }
    }

    // MARK: - Extra Keys

    private func handleExtraKey(_ key: ExtraKey) {
        switch key {
        case .ctrl:
            isCtrlActive.toggle()
        case .alt:
            isAltActive.toggle()
        case .read:
            toggleReadMode()
        case .keyboard:
            isInputFocused.toggle()
        case .claude:
            toggleClaudeUsage()
        default:
            if isCtrlActive {
                isCtrlActive = false
                if let char = key.label.lowercased().first,
                   let ascii = char.asciiValue {
                    session.send(Data([ascii & 0x1F]))
                } else {
                    session.send(key.sequence)
                }
            } else {
                session.send(key.sequence)
            }
        }
    }
}
