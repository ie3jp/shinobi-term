import SwiftUI

struct TmuxSessionRow: View {
    let session: TmuxSession
    let preview: [String]?
    let now: Date
    let onAttach: () -> Void

    private var metaLine: String {
        var parts: [String] = []
        parts.append("\(session.windowCount) window\(session.windowCount == 1 ? "" : "s")")
        let age = TmuxSession.relativeAge(of: session.activityAt, now: now)
        if !age.isEmpty { parts.append(age) }
        parts.append(session.isAttached ? "attached" : "detached")
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Button(action: onAttach) {
            VStack(alignment: .leading, spacing: 10) {
                header
                if let preview, !preview.isEmpty {
                    previewBlock(preview)
                }
            }
            .padding(12)
            .background(Color("bgSurface"))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color("borderPrimary"), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 16))
                .foregroundStyle(Color("greenPrimary"))
                .frame(width: 36, height: 36)
                .background(Color("bgElevated"))
                .cornerRadius(6)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(session.name)
                        .font(.system(size: 14, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color("textPrimary"))
                        .lineLimit(1)
                    if !session.currentCommand.isEmpty {
                        Text(session.currentCommand)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(session.runsClaude ? Color("greenPrimary") : Color("textSecondary"))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color("bgElevated"))
                            .cornerRadius(4)
                            .lineLimit(1)
                    }
                }

                Text(metaLine)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color("textMuted"))
                    .lineLimit(1)

                if !session.paneTitle.isEmpty {
                    Text(session.paneTitle)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color("textSecondary"))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            Spacer(minLength: 0)

            Circle()
                .fill(session.isAttached ? Color("greenPrimary") : Color("textMuted"))
                .frame(width: 8, height: 8)
                .padding(.top, 6)
        }
    }

    private func previewBlock(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color("textMuted"))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color("bgPage"))
        .cornerRadius(6)
    }
}
