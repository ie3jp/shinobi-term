<p align="center">
  <img src="icon.png" width="128" height="128" alt="Shinobi Term">
</p>

<h1 align="center">Shinobi Term</h1>

<p align="center">
  <strong>One-tap tmux attach from your iPhone.</strong><br>
  An iOS SSH client built for Claude Code over Tailscale.
</p>

<p align="center">
  <a href="https://github.com/ie3jp/shinobi-term/blob/main/LICENSE">
    <img src="https://img.shields.io/badge/license-MIT-green.svg" alt="License: MIT">
  </a>
  <img src="https://img.shields.io/badge/platform-iOS%2017%2B-blue.svg" alt="Platform: iOS 17+">
  <img src="https://img.shields.io/badge/Swift-5.9-orange.svg" alt="Swift 5.9">
</p>

---

```
iPhone (ShinobiTerm) ── Tailscale / SSH ──→ Mac (tmux → Claude Code)
```

Leave Claude Code running in tmux on your Mac. Pick up where you left off from anywhere — one tap.

<p align="center">
  <img src="design/capture_2x.gif" width="320" alt="Shinobi Term Demo">
</p>

## Features

- **One-tap tmux attach** — Browse sessions sorted by last activity with a preview of each screen, the running command and pane title, then connect instantly
- **Claude Usage monitor** — Check API usage (session / weekly) via OAuth, displayed as color-coded overlay
- **Read mode** — Scroll back through the whole tmux history (re-wrapped to your screen width, colors kept), with font size, pinch, and wrap controls. In a pane running Claude Code, it reads the conversation from Claude Code's transcript on the Mac (newest first, older turns load as you scroll) and lets you switch between the conversation and the screen; requires `python3` on the Mac
- **Multi-line input** — Long prompts are sent as one bracketed paste, so newlines never submit early; paste without sending to review first
- **CJK-first rendering** — Japanese, Chinese, and Korean text displays correctly (Menlo + Hiragino Sans fallback)
- **Extended keyboard** — Ctrl, Alt, Esc, Tab, arrow keys + expandable multi-line input bar
- **SSH key auth** — Generate Ed25519 keys on-device; private keys stored in iOS Keychain
- **Host switching** — Quick-switch between saved connections via dropdown
- **Font size settings** — Adjustable terminal font size, persisted across sessions
- **Free & open source** — MIT License, no ads, no tracking

## Quick Start

### 1. Mac Setup

Enable SSH, install tmux and Claude Code:

```bash
# System Settings → General → Sharing → Remote Login → ON

brew install tmux
npm install -g @anthropic-ai/claude-code
export ANTHROPIC_API_KEY="sk-ant-..."  # also add to ~/.zshrc
```

Start a session:

```bash
tmux new -s dev
claude
```

### 2. Remote Access (Recommended)

Install [Tailscale](https://tailscale.com/) on both Mac and iPhone. Use the Tailscale IP (`100.x.x.x`) as the host in ShinobiTerm.

### 3. Connect from iPhone

1. Open ShinobiTerm → tap **+ add**
2. Enter host, port (`22`), and credentials
3. Tap **tmux attach** → select your session → done

> tmux sessions persist across disconnects — your work is never lost.

## Design

<p align="center">
  <img src="design/pencil2.png" width="800" alt="Shinobi Term UI Design">
</p>

## Tech Stack

| Component | Library |
|-----------|---------|
| UI | SwiftUI |
| Terminal | [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (xterm-256color) |
| SSH | [Citadel](https://github.com/orlandos-nl/Citadel) (Pure Swift / SwiftNIO) |
| SSH Keys | Apple CryptoKit (Ed25519) |
| Data | SwiftData |
| Credentials | iOS Keychain |
| Project | [XcodeGen](https://github.com/yonaskolb/XcodeGen) |

## Build

```bash
brew install xcodegen
xcodebuild -downloadComponent MetalToolchain   # SwiftTerm ships Metal shaders
cd ShinobiTerm
xcodegen generate
xcodebuild -scheme ShinobiTerm -destination 'platform=iOS Simulator,name=iPhone 16' build
```

SwiftTerm ships a build tool plugin (`SwiftTermBuildInfoPlugin`, which writes its own Git commit into a generated source file). The first build stops with "must be enabled before it can be used": open the project in Xcode, click that error in the Issue navigator, and choose **Trust & Enable**. Command-line builds work after that.

Tests:

```bash
# Swift unit tests (run inside ShinobiTerm/)
xcodebuild test -scheme ShinobiTerm -destination 'platform=iOS Simulator,name=iPhone 16' -derivedDataPath ./build CODE_SIGNING_ALLOWED=NO

# The Python script that reads Claude Code transcripts on the Mac (run from the repository root)
python3 -m unittest discover -s ShinobiTerm/RemoteScriptTests -v
```

## Architecture

```
ShinobiTerm/ShinobiTerm/
├── ShinobiTermApp.swift              # App entry point
├── ContentView.swift                 # Root view
├── Models/
│   ├── ConnectionProfile.swift       # Connection profiles (SwiftData)
│   ├── TmuxSession.swift             # tmux session list entry
│   ├── AppSettings.swift             # App settings
│   └── ClaudeUsage.swift             # Claude API usage metrics
├── Views/
│   ├── ConnectionListView.swift      # Connection list
│   ├── ConnectionFormView.swift      # Add / edit connection
│   ├── TmuxAttachView.swift          # tmux session picker
│   ├── TerminalContainerView.swift   # Terminal + extended keyboard
│   ├── ShinobiTerminalView.swift     # SwiftTerm wrapper
│   ├── ExtraKeysView.swift           # Extended keyboard
│   ├── InputBarView.swift            # Multi-line input bar
│   ├── ReadModeView.swift            # Read mode history viewer
│   ├── TmuxSessionRow.swift          # tmux session row with preview
│   ├── ClaudeUsageOverlayView.swift  # Claude usage display
│   ├── SSHKeyManagementView.swift    # SSH key management
│   └── SettingsView.swift            # Settings
└── Services/
    ├── SSHSession.swift              # Citadel SSH + PTY
    ├── SSHConnectionManager.swift    # Session lifecycle
    ├── SSHKeyService.swift           # Ed25519 keygen + Keychain
    ├── TmuxService.swift             # tmux ls / previews / capture over exec channels
    ├── TmuxCommands.swift            # tmux command builders and output parsers
    ├── ReadModeLoader.swift          # Read mode history paging
    ├── ClaudeTranscript.swift        # Claude Code transcript pages → Read mode lines
    ├── ClaudeTranscriptScript.swift  # Remote Python that reads Claude Code transcripts
    ├── ANSIText.swift                # SGR colors → AttributedString
    ├── PasteComposer.swift           # Input sanitizing and bracketed paste
    ├── InputSender.swift             # Sends input via tmux paste-buffer or the PTY
    ├── ClaudeUsageService.swift      # Claude API usage via OAuth
    ├── FontManager.swift             # Terminal font management
    ├── TipJarService.swift           # StoreKit 2 Tip Jar
    └── KeychainService.swift         # Keychain read/write
```

## License

MIT License — Copyright (c) 2025 [you tanaka / IE3](https://github.com/rettuce)

---

<details>
<summary>🇯🇵 日本語</summary>

## Shinobi Term

**iPhone から tmux にワンタップで attach する iOS SSH クライアント。**

自宅 Mac の tmux で Claude Code を動かしておけば、外出先から Tailscale 経由でそのまま再開できます。

### 使い方

#### Mac 側

```bash
# システム設定 → 一般 → 共有 → リモートログイン → ON
brew install tmux
npm install -g @anthropic-ai/claude-code
export ANTHROPIC_API_KEY="sk-ant-..."

tmux new -s dev
claude
```

#### リモートアクセス

Mac と iPhone の両方に [Tailscale](https://tailscale.com/) をインストール。Tailscale IP (`100.x.x.x`) を ShinobiTerm の接続先に設定してください。

#### iPhone 側

1. ShinobiTerm を開く → **+ add** をタップ
2. ホスト・ポート (`22`)・認証情報を入力
3. **tmux attach** → セッション選択 → 接続完了

tmux セッションはデタッチしても維持されるため、接続が切れても作業は失われません。

### 主な機能

- **tmux ワンタップ attach** — 最終アクティビティ順のセッション一覧（画面のプレビュー・実行中のコマンド・ペインのタイトル付き）から選んで即接続
- **Claude Usage モニター** — OAuth 経由で API 使用量（セッション / 週間）を確認
- **Read モード** — tmux の履歴を最後まで遡って読める（画面幅で折り返し直し・色付き）。文字サイズ・ピンチ・折り返しの切り替え。Claude Code が動いているペインでは、Mac 上の Claude Code の会話記録から会話を読み（新しい方から表示し、上へ戻ると古いやり取りを読み込む）、会話と画面を切り替えられる。Mac に `python3` が必要
- **複数行入力** — 長い指示はひとまとまりの貼り付けとして送るので、改行で途中送信されない。送信せずに貼り付けだけもできる
- **CJK 対応** — 日本語・中国語・韓国語が正しく表示される
- **拡張キーボード** — Ctrl, Alt, Esc, Tab, 矢印キー + 複数行入力バー
- **SSH 鍵認証** — デバイス上で Ed25519 鍵ペアを生成、Keychain に安全に保管
- **ホスト切替** — ドロップダウンで保存済み接続先を素早く切替
- **フォントサイズ設定** — ターミナルのフォントサイズを調整、セッション間で保持
- **無料・OSS** — MIT License、広告なし、トラッキングなし

</details>
