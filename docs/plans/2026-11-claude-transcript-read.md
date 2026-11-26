# Read: Claude Code の会話を会話記録から読む（2026-11）

ブランチ: `feature/read-write-refresh`（[Read / Write / tmux 一覧の刷新](2026-11-read-write-refresh.md) の続き）

## 実機で分かったこと

- tmux の履歴を `capture-pane` で読む Read は、Claude Code のペインでは遡れなかった。すぐ「start of history (history-limit 2000)」が出る。
- 原因: 現行の Claude Code は代替画面（全画面表示用の別バッファ）に描く。tmux の履歴は通常画面の表示しか溜めないので、Claude Code のペインでは `history_size` が 0〜3 行になる。確かめ方: `tmux list-panes -a -F '#{session_name} alt=#{alternate_on} hist=#{history_size}'`。
- 通常画面で動くペイン（シェル・ログ・dev サーバー）では、tmux の履歴の方式で遡れる。この方式は残す。

## 変えること

### 1. Claude Code のペインでは会話記録を読む

Claude Code は会話を `<設定フォルダ>/projects/<プロジェクト名>/<sessionId>.jsonl` に 1 行 1 JSON で書く。Read に入るとき、同じ SSH 接続の exec チャネルで python3 のスクリプトを 1 本流し、リモート側でこの記録から表示に要る分だけを抜き出して返す。

- **ペインから会話記録を特定する**: `tmux display-message` でペインの tty を取る → その tty のプロセスのうち `<設定フォルダ>/sessions/<pid>.json` を持つものを探す → その `sessionId` で `projects/*/<sessionId>.jsonl` を探す。設定フォルダは、そのプロセスの環境変数 `CLAUDE_CONFIG_DIR`、無ければ `~/.claude`。
- **`sessions/<pid>.json` が無いとき**（古い Claude Code）: tty 上の `claude` プロセスの cwd からプロジェクト名（英数字以外を `-` に置換）を作り、そのフォルダで最も新しい `.jsonl` を使う。
- **末尾から読む**: 記録は数百 MB になり、1 行が 10 万文字を超えることがある。ファイルは送らず、リモートで末尾から 1MB ずつ逆向きに読み、表示する項目が 120 件たまった所で止める。返すのは項目と、次に古い側を読むためのバイト位置。上に着いたら、その位置から続きを取る。
- **表示する項目**: 利用者の発言・Claude の返答・ツール呼び出しの 1 行要約・区切り（文脈の圧縮、API エラー）。思考、ツールの実行結果、サブエージェントの行（`isSidechain`）、メタ行（`isMeta`）、`system-reminder`、コマンドの出力は出さない。スラッシュコマンドは `/名前 引数` の 1 行にする。
- **壊れた行・知らない種類の行は捨てて続ける**。Claude Code が書き込んでいる途中の最終行がありうる。
- **会話と画面を切り替えられる**: 実行中の出力と承認ダイアログは画面にしか出ない。会話記録が見つかったペインでは、操作パネルのボタンで「会話」と「画面」（tmux の `capture-pane`）を切り替える。

### 2. 会話記録が無いペインの表示を直す

- 代替画面のペインで tmux の履歴が無いときは、「start of history (history-limit N)」ではなく、全画面のアプリには tmux の履歴が無いことを 1 行で出す。

## 対象外

- tmux を使わずに開いた Claude Code（アプリの PTY の tty をリモートで特定する手段が要る）。
- ツールの実行結果・思考の表示。
- サブエージェントの会話。

## 先行実装の比較

Claude Code の会話記録を読む OSS を 5 件比べた（2026-11-26）。

| リポ | ライセンス | 読み方 | 記録の特定 |
|---|---|---|---|
| [daaain/claude-code-log](https://github.com/daaain/claude-code-log) | MIT | 全行を読む。キャッシュがあればバイト位置から続きを読む | cwd の `/` を `-` に置換 |
| [siteboon/claudecodeui](https://github.com/siteboon/claudecodeui) | AGPL-3.0 | 全件を正規化してから末尾のページを切る | ファイル内の `sessionId` |
| [d-kimuson/claude-code-viewer](https://github.com/d-kimuson/claude-code-viewer) | MIT | 全文を行に分ける。スキーマに合わない行はエラー行として残す | cwd の `/` を `-` に置換 |
| [simonw/claude-code-transcripts](https://github.com/simonw/claude-code-transcripts) | Apache-2.0 | 全件を読む。`user` と `assistant` だけ残す | `projects/` のフォルダを更新時刻順に並べる |
| [ryoppippi/ccusage](https://github.com/ryoppippi/ccusage) | MIT | 使用量の集計用。`CLAUDE_CONFIG_DIR` に対応 | `projects/` を再帰的に探す |

- **採った扱い**: 壊れた行は捨てて続ける（4 件が同じ）。知らない種類の行は捨てる。メタ行と `system-reminder` は出さない（claudecodeui と同じ）。
- **先行実装に無かったもの**: 末尾から逆向きに読む実装と、実行中のプロセスから会話記録を特定する実装は、5 件のどれにも無かった。どちらも実機（Claude Code 2.1.327〜2.1.332・macOS）で確かめた経路で作る。
- **コードは取り込んでいない**（考え方の参照だけ）。

## 捨てた案

- **Claude Code にスクロールのキーを送り、画面を取り直す**: 1 画面ずつしか進まず、Mac 側で同じセッションを開いている画面も一緒に動く。
- **全画面表示をやめる設定を利用者に案内する**: 利用者に設定変更を強いる。
- **会話記録のファイルを丸ごと取って端末側で読む**: 数百 MB を SSH の 1 回の実行結果として受けることになる。
- **cwd からプロジェクト名を作って記録を探す方式を主にする**: 置換の規則が実装ごとに違い、元のパスに戻せない。`sessionId` でファイルを直接探す方式を主にし、cwd は `sessions/<pid>.json` が無いときの予備にする。

## 注意

- `sessions/<pid>.json` と会話記録の形式は Claude Code の内部の作りで、公開された仕様ではない。版が上がって読めなくなったときは、会話記録なしとして tmux の履歴の表示に戻る。
- リモートに python3 が要る（Claude Usage の表示と同じ前提）。
