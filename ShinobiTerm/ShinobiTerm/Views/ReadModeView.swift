import SwiftUI

struct ReadModeView: View {
    @ObservedObject var loader: ReadModeLoader
    var fontName: String = "Menlo"

    @AppStorage("readModeFontSize") private var fontSize: Double = 13
    @AppStorage("readModeWrapLines") private var wrapLines = true
    @State private var pinchBaseFontSize: Double?
    @State private var hasSettledAtBottom = false

    private static let fontSizeRange = 8.0...32.0
    private static let prefetchDistance: CGFloat = 400
    private static let controlsClearance: CGFloat = 64

    private var font: Font {
        Font(FontManager.terminalFont(name: fontName, size: CGFloat(fontSize)))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollViewReader { proxy in
                ScrollView(wrapLines ? .vertical : [.vertical, .horizontal]) {
                    VStack(alignment: .leading, spacing: 0) {
                        historyHeader
                            .onGeometryChange(for: CGFloat.self) { geometry in
                                geometry.frame(in: .scrollView).minY
                            } action: { headerTop in
                                if hasSettledAtBottom, headerTop > -Self.prefetchDistance {
                                    loader.loadOlder()
                                }
                            }
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(loader.lines) { line in
                                Text(line.text)
                                    .font(font)
                                    .foregroundStyle(ANSIColor.defaultForeground.color)
                                    .fixedSize(horizontal: !wrapLines, vertical: true)
                                    .frame(maxWidth: wrapLines ? .infinity : nil, alignment: .leading)
                                    .id(line.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .textSelection(.enabled)
                    .padding(.horizontal, 8)
                    .padding(.bottom, Self.controlsClearance)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: loader.scrollRequestToken) {
                    applyScrollRequest(proxy)
                }
            }

            if loader.lines.isEmpty, loader.isLoading {
                ProgressView()
                    .tint(Color("greenPrimary"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            controls
                .padding(.bottom, 8)
        }
        .background(.black)
        .simultaneousGesture(pinchGesture)
    }

    // MARK: - Header

    @ViewBuilder
    private var historyHeader: some View {
        if loader.reachedStart {
            Text(startOfHistoryLabel)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Color("textMuted"))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 10)
        } else if !loader.lines.isEmpty {
            HStack(spacing: 8) {
                if loader.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Color("greenPrimary"))
                }
                Text(loader.isLoading ? "loading older lines…" : "older lines load as you scroll")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color("textMuted"))
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 10)
        }
    }

    private var startOfHistoryLabel: String {
        switch loader.source {
        case .claude:
            return "── start of conversation ──"
        case .tmux where loader.isAlternateScreen:
            return "── full-screen app: tmux keeps no scrollback ──"
        default:
            break
        }
        if let limit = loader.historyLimit {
            return "── start of history (history-limit \(limit)) ──"
        }
        return "── start of history ──"
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 6) {
            if let message = loader.errorMessage {
                Text(message)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color("redError"))
                    .lineLimit(2)
            }

            HStack(spacing: 14) {
                controlButton("textformat.size.smaller", enabled: fontSize > Self.fontSizeRange.lowerBound) {
                    fontSize = max(Self.fontSizeRange.lowerBound, fontSize - 1)
                }

                Text("\(Int(fontSize))px")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color("textMuted"))
                    .monospacedDigit()
                    .frame(minWidth: 32)

                controlButton("textformat.size.larger", enabled: fontSize < Self.fontSizeRange.upperBound) {
                    fontSize = min(Self.fontSizeRange.upperBound, fontSize + 1)
                }

                divider

                Button {
                    wrapLines.toggle()
                } label: {
                    Image(systemName: wrapLines ? "text.word.spacing" : "arrow.left.and.right.text.vertical")
                        .font(.system(size: 14))
                        .foregroundStyle(wrapLines ? Color("greenPrimary") : Color("textPrimary"))
                        .frame(width: 28, height: 28)
                }
                .accessibilityLabel(wrapLines ? "Wrap lines: on" : "Wrap lines: off")

                if loader.hasTranscript {
                    Button {
                        loader.toggleClaudeView()
                    } label: {
                        Image(systemName: isShowingConversation ? "text.bubble" : "terminal")
                            .font(.system(size: 14))
                            .foregroundStyle(isShowingConversation ? Color("greenPrimary") : Color("textPrimary"))
                            .frame(width: 28, height: 28)
                    }
                    .accessibilityLabel(isShowingConversation ? "Show screen" : "Show conversation")
                }

                controlButton("arrow.down.to.line", enabled: !loader.isLoading) {
                    loader.refresh()
                }
                .accessibilityLabel("Jump to latest")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .cornerRadius(12)
    }

    private var isShowingConversation: Bool {
        if case .claude = loader.source { return true }
        return false
    }

    private var divider: some View {
        Rectangle()
            .fill(Color("borderPrimary"))
            .frame(width: 1, height: 18)
    }

    private func controlButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(enabled ? Color("textPrimary") : Color("textTertiary"))
                .frame(width: 28, height: 28)
        }
        .disabled(!enabled)
    }

    // MARK: - Gestures & Scrolling

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let base = pinchBaseFontSize ?? fontSize
                pinchBaseFontSize = base
                let scaled = (base * value.magnification).rounded()
                fontSize = min(Self.fontSizeRange.upperBound, max(Self.fontSizeRange.lowerBound, scaled))
            }
            .onEnded { _ in
                pinchBaseFontSize = nil
            }
    }

    private func applyScrollRequest(_ proxy: ScrollViewProxy) {
        guard let request = loader.scrollRequest else { return }
        DispatchQueue.main.async {
            switch request {
            case .bottom:
                if let newest = loader.lines.last?.id {
                    proxy.scrollTo(newest, anchor: .bottom)
                }
                hasSettledAtBottom = true
            case .keep(let lineID):
                proxy.scrollTo(lineID, anchor: .top)
            }
        }
    }
}
