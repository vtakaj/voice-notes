# 他の人が使えるようにするための設計（v1）

2026-12-02。voice-notes を作者以外の Mac に入れて使えるようにする。利用者の要望は
「mac 限定」「インストールできる」「初期設定（業種・辞書）」「要約 AI をローカル／API で選べる」
「出力形式を選べる」「プロンプトとテンプレートを変えられる」「その他の設定変更」「音声認識は macOS のものだけ」。

この文書は実装チームへの契約。変数名・ファイル名・コマンド名はここに書いたとおりに実装する。
変えたくなったら、まずこの文書を直す。

## 0. 決めたこと（推奨案で進める。理由は末尾の「検討した代替案」）

| 論点 | 決定 |
|---|---|
| メニューバー UI | **SwiftBar を続ける**。プラグインは薄く保ち、後でネイティブ化できる余地を残す |
| 配布 | GitHub の `vtakaj/voice-notes` を `install.sh` で clone/更新する。Homebrew tap・.pkg は作らない |
| 置き場所 | リポジトリ: `~/.local/share/voice-notes`（既に clone 済みならその場所）。ユーザー設定とデータ: `~/.config/voice-notes/` |
| 設定の優先順位 | 環境変数 ＞ `~/.config/voice-notes/config.sh` ＞ リポジトリの `config.sh` の既定値 |
| 辞書・プロンプトの置き場所 | ユーザーのものは `~/.config/voice-notes/` に置く。リポジトリの `data/` は出荷物（既定テンプレート・プロファイル・`*.example`）だけ |
| 業種 | `profile.txt`（自由文）をプロンプトに差し込む。プリセット `data/profiles/*.txt` から選んで作る |
| 要約テンプレート | `templates/<名前>.md`（フロントマター＋プロンプト本文）。検証（節の有無・タスク表）もテンプレートから決める |
| 要約 AI | `lib/llm.py` に統一。`ollama` / `anthropic` / `openai`（OpenAI 互換の base URL も）。API キーは macOS キーチェーン |
| 推敲 | `POLISH=off|api|claude-cli`。新規利用者の既定は `off`。`claude-cli` は現行の yomiyasu（Claude Code が要る） |
| 出力 | `OUTPUT_TARGET=obsidian|folder` × `OUTPUT_LAYOUT=daily|meeting`。全文文字起こしの保存は `OUTPUT_TRANSCRIPT=1|0` |
| 音声認識 | macOS 26 以降の音声認識だけを前提にする。whisper は選べば使えるが、インストーラは入れない。失敗時の自動 fallback は whisper-cli があるときだけ |
| CLI | `bin/voice-notes`（`setup` / `doctor` / `config` / `templates` / `profiles` / `update` / `uninstall` / `migrate` / `start` / `stop` / `process`） |
| 状態ファイル（/tmp） | v1 では据え置き（別タスク） |
| ライセンス | 利用者の判断。追加しない |

## 1. ディレクトリと変数

```
$ROOT/                          リポジトリ（既存どおり。各スクリプトは自分の位置から割り出す）
  config.sh                     既定値。ユーザー設定を読み込んでから既定を埋める
  bin/voice-notes               CLI の入口（サブコマンドは lib/cli/<name>.sh）
  lib/config-lib.sh             設定ファイルの読み書き（vn_config_get / vn_config_set / vn_user_file）
  lib/llm.py                    要約・タグ・画像説明・推敲が使う LLM クライアント
  lib/vnpaths.py                Python 側のパス解決（ユーザーデータ → data/ の順）
  lib/write-notes.sh            ノート（要約・文字起こし・画像）の書き出し。process-audio.sh が呼ぶ
  lib/setup/*.sh                初期設定ウィザードの各ステップ
  data/templates/*.md           出荷する要約テンプレート（minutes, oneonone, sales, lecture, simple）
  data/profiles/*.txt           業種・役割のプリセット（it-engineer, sales, consulting, manufacturing, backoffice, general）
  data/polish-prompt.txt        POLISH=api の推敲プロンプト
  data/*.example                辞書の雛形（既存）
  data/noise.tsv                既定のノイズ辞書（既存。ユーザー版があれば両方読む）
  install.sh / uninstall.sh / Brewfile
  tests/                        unittest（python3 -m unittest discover tests）と sh のスモークテスト

$VN_CONFIG_DIR/                 既定 ${XDG_CONFIG_HOME:-$HOME/.config}/voice-notes
  config.sh                     ユーザー設定（KEY=value の行。voice-notes config set が書く。手で編集してもよい）
  profile.txt                   業種・役割（自由文。{{PROFILE}} に入る）
  me.txt terms.tsv tags.tsv vocab.txt vocab-ignore.txt noise.tsv voices.json tag-candidates.tsv
  templates/<名前>.md           ユーザーが足した・直したテンプレート（同名なら data/templates より優先）
  speakers/ auto-rec shots cleanup.log cleanup-last   （既存）
```

### 1.1 config.sh の読み込み順（A が実装）

1. `VN_CONFIG_DIR` を決める（環境変数が無ければ既定）。`VN_USER_DATA="${VN_USER_DATA:-$VN_CONFIG_DIR}"`。
2. `$VN_CONFIG_DIR/config.sh` があれば **未設定の変数だけ** 取り込む（環境変数での一時上書き `SUM_MODEL=x bin/rec-stop.sh` を壊さない）。
   行の形式は `KEY=value` / `KEY="value"` / `export KEY=value` / `# コメント`。値の中の `~` と `$HOME` は展開する。それ以外の展開は行わない。
3. 既定値を `${VAR:-既定}` で埋める（既存どおり）。

`lib/config-lib.sh` の関数（bash。`. "$ROOT/lib/config-lib.sh"` で読む）:

```
vn_config_get KEY            → ユーザー設定ファイルの値（無ければ空、戻り値 1）
vn_config_set KEY VALUE      → ファイルの該当行を置き換える。無ければ末尾に足す。ファイルが無ければ作る（0600）
vn_config_unset KEY
vn_config_path               → ユーザー設定ファイルのパス
vn_user_file NAME            → $VN_USER_DATA/NAME があればそのパス、無ければ $ROOT/data/NAME（それも無ければ空、戻り値 1）
vn_template_path NAME        → NAME が / を含めばそのまま。$VN_USER_DATA/templates/NAME.md → $ROOT/data/templates/NAME.md
vn_secret_get ACCOUNT        → security find-generic-password -s voice-notes -a ACCOUNT -w
vn_secret_set ACCOUNT VALUE  → security add-generic-password -U -s voice-notes -a ACCOUNT -w VALUE
```

Python 側は `lib/vnpaths.py`（B が実装）:

```python
user_data_dir() -> str                 # VN_USER_DATA か既定
user_file(name) -> str | None          # ユーザー → data/ の順で最初に存在するもの
user_files(name) -> list[str]          # 両方（noise.tsv のように重ねて読むもの）
template_path(name_or_path) -> str     # vn_template_path と同じ規則
secret(account) -> str | None          # VN_API_KEY → <PROVIDER>_API_KEY → キーチェーン
```

### 1.2 新しい設定変数（config.sh に既定値とコメントを足す。README の表にも載せる）

| 変数 | 既定 | 意味 |
|---|---|---|
| `VN_CONFIG_DIR` | `~/.config/voice-notes` | ユーザー設定・データの置き場所 |
| `VN_USER_DATA` | `$VN_CONFIG_DIR` | 辞書・プロファイル・テンプレートの置き場所 |
| `OUTPUT_TARGET` | `obsidian` | `obsidian`（`[[リンク]]`、`obsidian://` で開く）/ `folder`（相対リンク、`open` で開く） |
| `OUTPUT_LAYOUT` | `daily` | `daily`（日付ノートに追記）/ `meeting`（会議ごとに 1 ファイル） |
| `OUTPUT_TRANSCRIPT` | `1` | 全文文字起こしを別ファイルに残す。0 なら要約だけ |
| `NOTES_DAILY_DIR` | `daily_notes` | `$VAULT` の下の日付ノートのフォルダ名 |
| `NOTES_MEETING_DIR` | `meetings` | `OUTPUT_LAYOUT=meeting` のときのフォルダ名 |
| `NOTES_TRANSCRIPT_DIR` | `transcripts` | 全文文字起こしのフォルダ名 |
| `SUM_PROVIDER` | `ollama` | `ollama` / `anthropic` / `openai` |
| `SUM_MODEL` | provider ごと | ollama `gemma4:latest`、anthropic `claude-sonnet-5-5`、openai `gpt-5.5` |
| `SUM_BASE_URL` | provider ごと | ollama `http://localhost:11434`、anthropic `https://api.anthropic.com`、openai `https://api.openai.com/v1`（LM Studio や Azure OpenAI など OpenAI 互換はここを変える） |
| `SUM_TEMPLATE` | `minutes` | 要約テンプレート（名前か、`.md` へのパス） |
| `PROFILE_FILE` | `$VN_USER_DATA/profile.txt` | 業種・役割の文 |
| `SHOT_PROVIDER` | `$SUM_PROVIDER` | 画像説明に使うプロバイダ（モデルは既存の `SHOT_MODEL`） |
| `POLISH` | `off` | `off` / `api`（`SUM_PROVIDER` の LLM で `data/polish-prompt.txt`）/ `claude-cli`（現行の yomiyasu）。旧 `YOMIYASU=1` は `claude-cli`、`YOMIYASU=0` は `off` と読む |
| `POLISH_MODEL` | `$SUM_MODEL` | `POLISH=api` のモデル |
| `VN_API_KEY` | （なし） | どのプロバイダにも使う API キー（環境変数で渡すとき）。無ければ `ANTHROPIC_API_KEY` / `OPENAI_API_KEY`、無ければキーチェーン（service `voice-notes`、account = provider 名） |

既存の `VAULT` は **ノートの置き場所** として両 TARGET で使う（名前は互換のため変えない）。
`VAULT` の既定 `~/vtakaj/haru` は作者固有なので、既定を空にし、空なら `voice-notes setup` を促して止める。
`MIC_NAME` の既定 `MacBook Proのマイク` も同様に、空なら「内蔵マイク」を自動で選ぶ（`rec-start.sh` が `ffmpeg -list_devices` の一覧から `Built-in` / `内蔵` / `MacBook` を含む最初の入力を使う）。

## 2. 要約テンプレート（B が実装）

`templates/<名前>.md`:

```markdown
---
name: 議事録
description: 会議の議事録。概要・議題ごとの詳細・決定事項・タスク・未決
sections:
  - 概要
  - 議題ごとの詳細
  - 決定事項
  - タスク
  - 未決・要確認事項
task_table: タスク
title: true
---
（ここから下が LLM に渡す指示。現在の data/summary-prompt.txt の本文を置く）
{{PROFILE}}
...
```

- フロントマターは標準ライブラリだけで読む（`key: value` と `- item` のリストだけを解釈する。それ以上の YAML は使わない）。
- `sections` … 本文の `### ` 見出し。`summarize.validate` は **この一覧** で「節が揃っているか」を見る。
- `task_table` … その名前の節を「やること／担当／期限」の 3 列の表として検証する（`task_table` が無いテンプレートでは表の検査をしない）。
- `title: true` … 1 行目に `タイトル: …` を要求する（既存の挙動）。`false` なら要求せず、`--title-file` は空のまま。
- 本文のプレースホルダ: `{{PROFILE}}`（profile.txt の内容。無ければ空行）、`{{ME}}`（me.txt から作る「あなたはこう呼ばれます」の文。既存の文面）、`{{TERMS}}`（terms.py の `--prompt` 出力）、`{{SECTIONS}}`（`### 名前` を改行で並べたもの）。本文にプレースホルダが無いときは、従来どおり末尾に TERMS と ME を足す（互換）。
- `data/summary-prompt.txt` は `data/templates/minutes.md` に移す（ファイル削除。ユーザーが `$VN_USER_DATA/summary-prompt.txt` を持っていればそれを本文として使う互換は不要）。
- 出荷するテンプレート: `minutes`（現行の議事録）、`oneonone`（1on1: 近況・相談・フィードバック・次回まで）、`sales`（商談: 顧客の状況・課題・提案・次のアクション）、`lecture`（講演・ウェビナー: 要点・学び・疑問）、`simple`（概要・要点・ToDo）。各 100〜200 行以内。minutes 以外は `task_table` の有無をテンプレートごとに決める。
- `polish-summary.py` の指示文も `sections` と `task_table` から組む（「5 つの節」「タスク表」を固定文で書かない）。
- CLI: `lib/summarize.py --list-templates`、`--template NAME`（`SUM_TEMPLATE` と同じ）、`--check-template PATH`（フロントマターの検証だけ）。

## 3. LLM クライアント `lib/llm.py`（B が実装）

```python
class LLM:
    def __init__(self, provider=None, model=None, base_url=None, api_key=None): ...   # 省略時は環境変数（SUM_*）
    def generate(self, prompt, *, system=None, images=None, max_tokens=8192,
                 num_ctx=None, temperature=None) -> Result   # images: PNG/JPEG の bytes のリスト
    def ping(self) -> str        # 接続とモデルの存在確認。問題があれば例外（メッセージは日本語）
Result: .text, .done_reason ('stop' | 'length' | その他), .usage (dict, 無ければ {})
```

- 通信は `urllib.request` だけ（追加パッケージなし）。タイムアウトは環境変数 `LLM_TIMEOUT`（既定 600 秒）。
- `ollama` … `/api/generate`（既存どおり。`num_ctx` は ollama にだけ渡す。画像は `images` に base64）。
- `anthropic` … Messages API `POST /v1/messages`、ヘッダ `x-api-key`、`anthropic-version: 2023-06-01`。画像は `image` ブロック（base64）。`stop_reason` を `done_reason` に写す（`max_tokens`→`length`、`end_turn`→`stop`）。実装前に `claude-api` スキルを読む。
- `openai` … `POST {base_url}/chat/completions`、`Authorization: Bearer`。画像は `image_url` の data URL。`finish_reason` を写す（`length`→`length`）。
- API キーの探し方は `vnpaths.secret(provider)`。見つからなければ「`voice-notes setup` で設定してください」と日本語で例外。
- `summarize.py` の `num_ctx` 自動決定は `ollama` のときだけ働かせる。再生成の仕組み（検証→やり直し）は provider に関係なく残す。
- `tags.py`、`describe-shots.py`、`polish-summary.py`（`POLISH=api`）も `LLM` を使う。`describe-shots.py` は `SHOT_PROVIDER`。
- テスト: `urllib.request.urlopen` を差し替えて、各 provider のリクエスト本文と応答の読み取りを確かめる。実 API は叩かない。

### 3.1 推敲 `POLISH`

- `off` … 何もしない（新規利用者の既定）。
- `api` … `data/polish-prompt.txt`（意味を変えない・情報を足さない・補助動詞はひらがな・Markdown 構造は維持、という yomiyasu の中核原則を 30 行以内にまとめたもの）＋テンプレートの構造条件を `LLM.generate` に渡す。検証は現行と同じ（`check()`）。
- `claude-cli` … 現行の `claude -p /yomiyasu` 経路。`YOMIYASU_*` の変数名はそのまま使える。
- 旧 `YOMIYASU` は互換のため読む（`YOMIYASU=1`→`claude-cli`、`0`→`off`。`POLISH` が明示されていればそちらが勝つ）。

## 4. 出力 `lib/write-notes.sh`（C が実装）

`process-audio.sh` の「3) 文字起こしの保存」「3c) 画像の埋め込み」「4) デイリーノートへの追記」「通知」を `lib/write-notes.sh` に移し、
process-audio.sh からは変数（`TITLE` `TIME_RANGE` `DATE` `START` `SUMMARY` `TRANSCRIPT` `TAGS` `REC_ID` `SHOT_TSV` `SHOTS_DIR`）を export して呼ぶ。
標準出力に「追記完了: パス」と「文字起こし: パス」を出し、最後に書いたノートのパスを `$VN_CONFIG_DIR/last-note` に残す（メニューの「最後のノートを開く」用）。

| | `daily`（既定） | `meeting` |
|---|---|---|
| 要約の行き先 | `$VAULT/$NOTES_DAILY_DIR/YYYY-MM-DD.md` に `## 🎙️ タイトル HH:MM〜HH:MM` の節を追記（現行） | `$VAULT/$NOTES_MEETING_DIR/YYYY-MM-DD_HHMM_タイトル.md` を新規作成。フロントマター（date, time, tags）＋ `# タイトル` ＋要約 |
| 全文文字起こし | `$VAULT/$NOTES_TRANSCRIPT_DIR/YYYY-MM-DD_HHMM_タイトル.md`（現行） | 同じ。`OUTPUT_TRANSCRIPT=0` なら作らず、要約ファイルの末尾に `## 全文` として入れる…ではなく **入れない**（0 は「残さない」の意味） |
| リンクの書き方 | `obsidian`: `[[名前]]` / `folder`: `[名前](../transcripts/名前.md)` の相対パス | 同じ |
| 画像 | `obsidian`: `![[media/voice-notes/ID/x.png]]` / `folder`: `![](../media/voice-notes/ID/x.png)` | 同じ |

- `bin/open-daily-note.sh` は `bin/open-note.sh` に改名し（旧名は symlink か 1 行のラッパで残す）、`obsidian` なら `obsidian://open?path=`、`folder` なら `open <ファイル>`。引数なしなら `last-note`、`--today` で今日の日付ノート（`daily` のとき）。
- `lib/name-speakers.py` は `OUTPUT_LAYOUT` の両方で動くようにする（`meeting` では当該ファイル全体が対象）。`folder` のリンク形式も壊さない。
- 文字起こしの保存先・デイリーの保存先をすべて `NOTES_*_DIR` から組む（`daily_notes` / `transcripts` のハードコードを `process-audio.sh`、`name-speakers.py`、`cleanup-recordings.sh`、`retag-notes.sh`、`dedup-notes.sh`、`suggest-corrections.sh` から消す）。
- テスト: `VAULT=$TMPDIR/vault` と偽の `SUMMARY`/`TRANSCRIPT` で `lib/write-notes.sh` を 4 通り（target × layout）走らせ、生成物を確かめる。

### 4.1 音声認識の整理（C が実装）

- `ASR_ENGINE=apple` でビルドや実行に失敗したとき: `whisper-cli` が PATH にあれば従来どおり whisper に切り替える。無ければ「文字起こしに失敗しました（macOS 26 以降が必要。`voice-notes doctor` で確認）」と通知してその録音の処理を止める（録音ファイルは残す）。
- `WPROMPT` / `VAD` / `WHISPER_MODEL` の既存設定はそのまま（whisper を選んだ人のため）。README の表では whisper 系を「上級」に下げる。

## 5. CLI `bin/voice-notes`（A が実装。`setup` の中身は D）

```
voice-notes setup [--defaults]      初期設定ウィザード（再実行可。既存の値を既定にする）。lib/setup/main.sh
voice-notes doctor [--report]       依存・権限・デバイス・LLM 接続・テンプレートの検証。--report はログと設定（キーは伏せる）を 1 つの txt にまとめる
voice-notes config list|get KEY|set KEY VALUE|unset KEY|edit|path
voice-notes templates list|show NAME|new NAME [--from BASE]|check NAME
voice-notes profiles list|show NAME|use NAME        （use は profile.txt にコピーして、編集を促す）
voice-notes update                  git pull --ff-only → swift バイナリを作り直す（rec-audio, speech-ja, win-list）
voice-notes migrate                 $ROOT/data/ にあるユーザー辞書（terms.tsv, me.txt, tags.tsv, vocab*.txt, voices.json, tag-candidates.tsv, corrections.tsv）を $VN_USER_DATA へ移し、data/ 側には置かない（作者の環境の移行用）
voice-notes uninstall               uninstall.sh を呼ぶ
voice-notes start [--no-mic] | stop | process <録音>   既存スクリプトのラッパ
voice-notes version                 git describe か短い SHA
```

- `~/.local/bin/voice-notes` へ symlink（install.sh が作る）。`$HOME/bin` の旧 symlink 群は触らない。
- `doctor` の検査項目: macOS ≥ 26、Apple Silicon か、Xcode CLT（`swiftc`）、`ffmpeg` `jq` `SwitchAudioSource`、BlackHole の入力デバイス、BlackHole 入りの複数出力装置、SwiftBar のインストールとプラグイン symlink、`VAULT` の存在、`SUM_PROVIDER` の接続（`llm.py --ping`）、`POLISH=claude-cli` なら `claude` と yomiyasu スキル、テンプレートの検証、`DIARIZE=1` なら `DIARIZE_PY` の存在、Terminal の権限（マイク・アクセシビリティ・画面収録。`tccutil` では読めないので、`bin/win-list` のタイトルが空か・`osascript` で System Events に触れるか、で間接的に判定し、確定できないものは「未確認」と表示する）。
  結果は ✅ / ⚠️ / ❌ の 1 行ずつと、直し方。

## 6. インストーラとウィザード（D が実装）

### 6.1 `install.sh`

`curl -fsSL https://raw.githubusercontent.com/vtakaj/voice-notes/main/install.sh | bash` と、clone 済みの `./install.sh` のどちらでも動く。

1. macOS 26 以降か（`sw_vers -productVersion`）。満たさなければ理由を書いて止める。Intel なら警告して続ける。
2. Xcode Command Line Tools。無ければ `xcode-select --install` を起こし、入るまで待つ（60 秒ごとに確認、15 分で諦める）。
3. Homebrew。無ければ公式の 1 行を表示して**止める**（他人の Mac に勝手に入れない）。
4. `brew bundle --file=Brewfile`。Brewfile: `ffmpeg` `jq` `switchaudio-osx`、cask `blackhole-2ch` `swiftbar`。`ollama` は `SUM_PROVIDER=ollama`（既定）のときだけ cask で入れる（`--no-ollama` で飛ばす）。BlackHole は管理者パスワードを求める。
5. リポジトリ: `VN_HOME`（既定 `~/.local/share/voice-notes`）に clone、既にあれば `git pull --ff-only`。clone 済みの中から実行されたときはその場所を使う。
6. swift バイナリを先にビルド（録音開始時の待ちを無くす）。
7. symlink: `~/.local/bin/voice-notes`、SwiftBar プラグイン `~/.config/swiftbar/plugins/recording.2s.sh`。SwiftBar のプラグインフォルダが未設定なら `defaults write com.ameba.SwiftBar PluginDirectory "$HOME/.config/swiftbar/plugins"` を書く。
8. `voice-notes setup` を起動（`--no-setup` で飛ばす）。
9. 最後に「残っている手作業」を箇条書きで出す: 複数出力装置（自動作成に失敗したとき）、Terminal の 3 つの権限、SwiftBar の起動とログイン時起動。
- `--dry-run` で「何をするか」だけを出す（テストはこれで行う。brew を実行しない）。
- `uninstall.sh`: symlink と SwiftBar プラグインを外し、`$VN_CONFIG_DIR` と録音を残すか聞く。brew のパッケージは消さない（他で使っている可能性）。

### 6.2 `voice-notes setup`（`lib/setup/main.sh` と `lib/setup/NN-*.sh`）

対話は bash の `read -p`。各ステップは既存の設定値を既定として `[Enter で既定]`。`--defaults` では聞かずに既定で埋める（テスト用）。書き込みは `vn_config_set`。

1. **保存先** … Obsidian の vault 一覧（`~/Library/Application Support/obsidian/obsidian.json` の `vaults[].path`）を番号で出し、選べば `OUTPUT_TARGET=obsidian`、`VAULT=そのパス`。「フォルダを指定」なら `OUTPUT_TARGET=folder`。続けて `OUTPUT_LAYOUT`（daily / meeting）、`NOTES_*_DIR`（既定のまま可）。
2. **マイクと BlackHole** … `ffmpeg -f avfoundation -list_devices true -i ""` の入力一覧から `MIC_NAME` を選ぶ。BlackHole が無ければ再起動を案内。複数出力装置（BlackHole を含む出力）が無ければ `lib/make-multi-output.swift`（CoreAudio の `AudioHardwareCreateAggregateDevice`、`kAudioAggregateDeviceIsStackedKey=1`、サブデバイス = 既定の出力 + BlackHole、マスター = BlackHole）で作る。失敗したら Audio MIDI 設定での手順を表示して先へ進む。
3. **業種・役割** … `data/profiles/` の一覧から選び `profile.txt` に書く。選んだ後に「追記する一文（任意）」を聞く。**自分の呼ばれ方** を聞いて `me.txt` に書く（姓・あだ名）。
4. **要約 AI** … `ollama` / `anthropic` / `openai` / `OpenAI 互換（URL 指定）`。
   - ollama: 入っていなければ案内。`sysctl hw.memsize` で RAM を見て、16GB 以上は `gemma4:latest`、それ未満は `qwen2.5:7b` を提案し、`ollama pull` を実行する（進捗はそのまま流す）。
   - anthropic / openai: **「文字起こしの全文がそのサービスへ送られる。会社の規程を確認したか」** を y/N で確認（N なら ollama に戻る）。キーは `read -s` で受け、`vn_secret_set` でキーチェーンへ。モデル名の既定を提示。`llm.py --ping` で接続を確かめる。
5. **推敲** … `off`（既定）/ `api` / `claude-cli`（`claude` コマンドと `~/.claude/skills/yomiyasu` があるときだけ候補に出す）。
6. **テンプレート** … `templates list` の一覧から `SUM_TEMPLATE` を選ぶ。
7. **任意の機能** … Teams 自動録音（`AUTO_REC_APPS`、Zoom を足すか）、会議名の取得（`MEETING_TITLE`。アクセシビリティの権限が要る旨）、話者分離（`bin/setup-diarize.sh` を今走らせるか。Hugging Face のアカウントと約 1GB が要る旨）。
8. **辞書の初期化** … `terms.tsv` `tags.tsv` `vocab.txt` `vocab-ignore.txt` が無ければ `*.example` から複製（存在するものは触らない）。
9. **仕上げ** … `voice-notes doctor` を走らせ、残る手作業（権限・複数出力装置・SwiftBar の起動）を表示。

### 6.3 SwiftBar メニューの追加（`swiftbar/recording.2s.sh`、D が実装）

停止中のメニューの末尾（「📁 録音フォルダを開く」の前）に:

```
📝 要約テンプレート: 議事録 ▸      サブメニューに templates list の各名前（選ぶと voice-notes config set SUM_TEMPLATE）
🤖 要約 AI: ollama / gemma4:latest  （表示だけ。サブメニューに「変更する（設定ウィザード）」）
⚙️ 設定…                            Terminal で voice-notes setup（rec-start-term.sh 経由）
🩺 診断                             Terminal で voice-notes doctor
📝 最後のノートを開く                bin/open-note.sh
```

「📝 今日のノートを開く（Obsidian）」は `OUTPUT_LAYOUT=daily` のときだけ出し、文言から Obsidian を外す。
`VAULT` が空（未設定）のときは、録音開始の代わりに「⚙️ まず初期設定を行ってください」を出す。

## 7. ドキュメント（E が実装。実装が終わってから）

- `README.md` … 利用者向けに作り直す（1 画面で: 何をするものか → 必要なもの → インストール → 初期設定 → ふだんの使い方 → 設定の変え方 → 困ったとき）。いまの README の詳細な説明は `docs/usage.md`（機能の詳細）と `docs/config.md`（全変数の表）へ移す。内容は削らず移す。
- `docs/install.md` … 手順書（tejunsho スキル）。「新しい Mac にゼロから入れて最初の録音を取るまで」を、権限ダイアログの出る順番込みで。
- `docs/architecture.md` … 開発者向けのまま。この設計の「決めたこと」を 1 節足す。

## 8. テストと検証

- `tests/` … `python3 -m unittest discover -s tests`（テンプレートのフロントマター、`validate` のテンプレート追従、`llm.py` の 3 provider のリクエスト組み立てと応答解釈、`vnpaths` の順序、`polish` の `YOMIYASU` 互換）。`tests/sh/*.sh`（`config.sh` の優先順位、`vn_config_set` の置換、`write-notes.sh` の 4 通り、`install.sh --dry-run`、`voice-notes doctor` が落ちないこと）。
- 実機の end-to-end … 既存の録音 1 本を `VAULT=$TMPDIR/vault OUTPUT_TARGET=folder OUTPUT_LAYOUT=meeting bin/process-audio.sh …` で流し、ollama で要約が付くこと（PM が行う。サンドボックスからは localhost に届かないので外で実行）。
- 互換 … 作者の環境（`OUTPUT_TARGET=obsidian`、`OUTPUT_LAYOUT=daily`、`POLISH=claude-cli`）で従来どおりの出力になること。`voice-notes migrate` で `data/` の辞書を移した後も同じ結果。

## 9. 実装の分担とファイルの持ち主（同じファイルを 2 人で触らない）

| 担当 | 持ち物 |
|---|---|
| A 設定基盤・CLI | `config.sh`、`lib/config-lib.sh`、`bin/voice-notes`、`lib/cli/*.sh`、`bin/rec-start.sh`（MIC_NAME 自動選択だけ）、`bin/setup-diarize.sh`・`bin/suggest-corrections.sh`・`lib/build-whisper-prompt.sh`・`bin/retag-notes.sh`・`bin/dedup-notes.sh`・`bin/cleanup-recordings.sh`（`$DATA/x` → `vn_user_file x`、`transcripts` → `$NOTES_TRANSCRIPT_DIR`）、`tests/sh/config*.sh` |
| B LLM・テンプレート・プロファイル | `lib/llm.py`、`lib/vnpaths.py`、`lib/summarize.py`、`lib/tags.py`、`lib/describe-shots.py`、`lib/polish-summary.py`、`lib/terms.py`、`lib/fix-transcript.py`、`data/templates/`、`data/profiles/`、`data/polish-prompt.txt`、`data/summary-prompt.txt`（削除）、`tests/test_*.py` |
| C 出力・ASR | `bin/process-audio.sh`、`lib/write-notes.sh`、`bin/open-note.sh`（旧 `open-daily-note.sh`）、`lib/name-speakers.py`、`bin/name-speakers.sh`、`tests/sh/write-notes*.sh` |
| D インストーラ・ウィザード・メニュー | `install.sh`、`uninstall.sh`、`Brewfile`、`lib/setup/`、`lib/make-multi-output.swift`、`swiftbar/recording.2s.sh`、`bin/rec-start-term.sh`（必要なら）、`tests/sh/install*.sh` |
| E ドキュメント | `README.md`、`docs/usage.md`、`docs/config.md`、`docs/install.md`、`docs/architecture.md`（追記のみ） |

共通の約束: コミットしない（PM がまとめる）。コメント・メッセージは日本語。`sed -i ''`（BSD）。`rm` は `command rm`。
サンドボックスでは `~/.config` に書けないので、テストは `VN_CONFIG_DIR=$TMPDIR/…` を使う。`open` / `osascript` / localhost への通信はサンドボックスで失敗する（コードの不具合ではない）。

## 10. 検討した代替案

- **ネイティブのメニューバーアプリ** … マイク・アクセシビリティ・画面収録の権限をアプリ自身に付けられ、Terminal 経由の回り道が要らなくなる。だが UI 層の書き直しと、配布に署名と公証（Apple Developer Program）が要る。利用者が同僚のエンジニアなら SwiftBar と Terminal の権限で足りる。次の段階の候補。
- **Homebrew tap** … `brew install vtakaj/tap/voice-notes` は格好がよいが、formula の保守と、ユーザーデータの置き場所の問題（Cellar は書き換わる）がある。`install.sh` + `voice-notes update` で足りる。
- **whisper.cpp を残す** … 「音声認識は macOS のものだけで良い」との要望に合わせ、インストーラから外す。コードは `ASR_ENGINE=whisper` として残す（消すより安い）。
- **推敲を必須にする** … yomiyasu は作者の Claude Code のスキルで、他の人の Mac には無い。`POLISH=api` に簡略版のプロンプトを持たせ、既定は off。
- **出力に docx / txt** … 要望の「出力形式」をノートの形（置き場所 × レイアウト）と解釈した。docx は pandoc が要るので v1 では見送り。必要なら `OUTPUT_FORMAT` を足す余地を残す。
