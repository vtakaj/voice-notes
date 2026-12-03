# voice-notes

[English](README.md) · **文書サイト: <https://vtakaj.github.io/voice-notes/ja/>**

Mac の会議を録音し、macOS の音声認識で文字起こしし、AI で議事録に要約して、Obsidian の vault かふつうのフォルダにノートとして書き出す。
操作はメニューバー（SwiftBar）の 🔴 と ⏹ だけ。Teams の会議に合わせて自動で録音することもできる。

```
🎤 マイク（自分の声）──────────┐                                                   ┌→ 要約のノート
                               ├→ 録音 → 文字起こし（macOS）→ 要約（AI）→ 推敲（任意）┤
🔊 Mac が鳴らす音（相手の声）──┘                                                   └→ 全文文字起こしのノート
```

macOS 26 以降と [Homebrew](https://brew.sh) が要る。BlackHole は不要（相手の声は Core Audio のプロセスタップで直接録る）。

## インストール

```sh
curl -fsSL -o /tmp/voice-notes-install.sh https://raw.githubusercontent.com/vtakaj/voice-notes/main/install.sh && bash /tmp/voice-notes-install.sh
```

中身を確かめてから実行できるよう、いったんファイルに保存してから動かす。最後に `voice-notes setup` が始まる。

## 文書

英語版が正で、どのページにも日本語版がある。サイトには言語切り替えがある。

| ページ | 内容 |
|---|---|
| [はじめに](https://vtakaj.github.io/voice-notes/ja/) | 概要・必要なもの・初期設定・ふだんの使い方 |
| [インストール](https://vtakaj.github.io/voice-notes/ja/install/) | 新しい Mac から最初のノートまでと、つまずいたときの対処 |
| [使い方](https://vtakaj.github.io/voice-notes/ja/usage/) | 話者名・会議名・スクショ・辞書・手で動かす |
| [設定](https://vtakaj.github.io/voice-notes/ja/config/) | 全変数の一覧 |
| [スクリプト](https://vtakaj.github.io/voice-notes/ja/scripts/) | スクリプトごとの役割とオプション |
| [設計](https://vtakaj.github.io/voice-notes/ja/architecture/) | 設計と、そうなっている理由 |
| [配布の設計](https://vtakaj.github.io/voice-notes/ja/distribution-design/) | 配布・設定・テンプレート・AI 切替・出力形式 |

## 開発

```sh
brew bundle --file=Brewfile.dev   # shellcheck
bash tests/run.sh                 # テスト一式
git config core.hooksPath hooks   # コミット前の確認を有効にする
```

文書は 2 枚 1 組になっている（`docs/x.md` が英語で正、`docs/x.ja.md` が日本語）。片方を直したらもう片方も直す必要があり、`tools/docs-sync.sh` が pre-commit フック・テスト・CI の 3 か所でそれを確かめる。

手元でサイトを見るには:

```sh
uv venv .venv-docs --python 3.12 && uv pip install --python .venv-docs/bin/python -r requirements-docs.txt
.venv-docs/bin/python -m mkdocs serve
```

## ライセンス

MIT License — [LICENSE](LICENSE)
