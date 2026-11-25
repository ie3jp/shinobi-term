import Foundation

@MainActor
struct InputSender {
    private static let carriageReturn = Data([0x0D])
    private static let enterCheckDelay: Duration = .milliseconds(700)

    let session: SSHSession
    /// tmux target of the pane shown in the terminal, or nil outside tmux.
    let tmuxTarget: String?

    func send(_ rawText: String, submit: Bool) async {
        let text = PasteComposer.prepare(rawText)
        guard !text.isEmpty else { return }

        if let target = tmuxTarget, await pasteThroughTmux(text, target: target, submit: submit) {
            return
        }
        await typeIntoPTY(text, submit: submit)
    }

    private func pasteThroughTmux(_ text: String, target: String, submit: Bool) async -> Bool {
        let script = PasteComposer.tmuxPasteScript(
            text: text,
            target: target,
            bufferName: PasteComposer.makeBufferName()
        )
        guard (try? await session.run(script)) != nil else { return false }
        guard submit else { return true }

        try? await Task.sleep(for: PasteComposer.settleDelay(for: text))
        let beforeEnter = try? await session.run(TmuxCommands.screen(target: target))
        _ = try? await session.run(TmuxCommands.sendEnter(target: target))

        try? await Task.sleep(for: Self.enterCheckDelay)
        let afterEnter = try? await session.run(TmuxCommands.screen(target: target))
        if let beforeEnter, beforeEnter == afterEnter {
            _ = try? await session.run(TmuxCommands.sendEnter(target: target))
        }
        return true
    }

    private func typeIntoPTY(_ text: String, submit: Bool) async {
        if PasteComposer.isMultiline(text) {
            session.send(PasteComposer.bracketed(text))
            guard submit else { return }
            try? await Task.sleep(for: PasteComposer.settleDelay(for: text))
        } else {
            session.send(text)
            guard submit else { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
        session.send(Self.carriageReturn)
    }
}
