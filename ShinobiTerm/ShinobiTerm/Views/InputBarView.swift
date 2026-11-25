import SwiftUI

struct InputBarView: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    var onSend: () -> Void
    var onPasteOnly: () -> Void

    private var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var lineCount: Int {
        text.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                TextField("command or message...", text: $text, axis: .vertical)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(Color("textPrimary"))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused(isFocused)
                    .lineLimit(1...10)

                if lineCount > 1 {
                    Text("\(lineCount) lines · sent as one paste")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color("textMuted"))
                }
            }

            if hasContent {
                Button(action: onPasteOnly) {
                    Image(systemName: "text.insert")
                        .font(.system(size: 18))
                        .foregroundStyle(Color("textSecondary"))
                        .frame(width: 32, height: 32)
                        .background(Color("bgElevated"))
                        .cornerRadius(6)
                }
                .accessibilityLabel("Paste without sending")
            }

            Button(action: onSend) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(hasContent ? Color("greenPrimary") : Color("textTertiary"))
            }
            .disabled(!hasContent)
            .accessibilityLabel("Paste and send")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color("bgSurface"))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color("borderPrimary"))
                .frame(height: 1)
        }
    }
}
