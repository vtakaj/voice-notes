# 他の人が使えるようにするための設計（v1）

2026-12-02。voice-notes を作者以外の Mac に入れて使えるようにする。利用者の要望は
「mac 限定」「インストールできる」「初期設定（業種・辞書）」「要約 AI をローカル／API で選べる」
「出力形式を選べる」「プロンプトとテンプレートを変えられる」「その他の設定変更」「音声認識は macOS のものだけ」。

この文書は実装チームへの契約。変数名・ファイル名・コマンド名はここに書いたとおりに実装する。
変えたくなったら、まずこの文書を直す。

## 0. 決めたこと（推奨案で進める。理由は末尾の「検討した代替案」）

| 論点 | 決定 |
|---|---|
| メニューバー UI | **SwiftBar を続ける**。プラグインは薄く保ち、後でネイティブ化できる余地を残す。2026-12-11 に自前のメニューバーのアプリに置き換えた（26 節） |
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
| 相手の声の録音 | **BlackHole を使わない**。macOS の Core Audio プロセスタップ（`lib/rec-tap.swift`）で「Mac が鳴らす音」を直接録る（`SYS_CAPTURE=tap`、既定）。BlackHole は `SYS_CAPTURE=blackhole` の保険として残す |
| 状態ファイル（/tmp） | v1 では据え置き（別タスク。Codex のレビューでも指摘あり: `$TMPDIR/voice-notes-$UID` への移動と排他ロック） |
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
2. `$VN_CONFIG_DIR/config.sh` があれば **未設定の変数だけ** 取り込む（環境変数での一時上書き `SUM_MODEL=x bin/rec-stop.sh` を壊さない）。「未設定」は `${VAR+x}` で判定する（`${VAR:-}` は空文字も既定に置き換えてしまい、`VAULT=` のような意図的な空を表せない）。取り込んだ変数と 1.2 の新しい変数はすべて `export` する（Python 側が読む）。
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
vn_secret_set ACCOUNT        → 値は引数に取らず、標準入力（tty なら read -s）から受けて security add-generic-password -U -s voice-notes -a ACCOUNT -w に渡す（キーをプロセス引数に出さない）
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
| `SUM_BASE_URL` | provider ごと | ollama `http://localhost:11434`、anthropic `https://api.anthropic.com`、openai `https://api.openai.com/v1`（LM Studio など OpenAI 互換のサーバはここを変える。Azure OpenAI は URL と認証の形が違うので v1 では対象外） |
| `SUM_TEMPLATE` | `minutes` | 要約テンプレート（名前か、`.md` へのパス） |
| `PROFILE_FILE` | `$VN_USER_DATA/profile.txt` | 業種・役割の文 |
| `SHOT_PROVIDER` | `$SUM_PROVIDER` | 画像説明に使うプロバイダ（モデルは既存の `SHOT_MODEL`） |
| `POLISH` | `off` | `off` / `api`（`SUM_PROVIDER` の LLM で `data/polish-prompt.txt`）/ `claude-cli`（現行の yomiyasu）。旧 `YOMIYASU=1` は `claude-cli`、`YOMIYASU=0` は `off` と読む |
| `POLISH_MODEL` | `$SUM_MODEL` | `POLISH=api` のモデル |
| `SYS_CAPTURE` | `tap` | 相手の声（Mac が鳴らす音）の録り方。`tap`（Core Audio プロセスタップ。追加インストール不要）/ `blackhole`（従来。BlackHole と複数出力装置が要る）/ `off`（録らない。対面の会議だけの人向け） |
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

- 通信は `urllib.request` だけ（追加パッケージなし）。読み取りのタイムアウトは環境変数 `LLM_TIMEOUT`（既定 600 秒）、接続のタイムアウトは 10 秒。HTTP 429 と 5xx、接続エラーは 2 回まで待って再試行する（1 秒→4 秒。`Retry-After` があればそれに従う）。それ以外の 4xx は再試行せず、応答本文の `error.message` を日本語の説明に添えて例外にする。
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
| 要約の行き先 | `$VAULT/$NOTES_DAILY_DIR/YYYY-MM-DD.md` に `## 🎙️ タイトル HH:MM〜HH:MM` の節を追記（現行） | `$VAULT/$NOTES_MEETING_DIR/YYYY-MM-DD_HHMM_タイトル.md` を新規作成（同名があれば `_2` を付ける）。フロントマター（date, time, title, tags。値は `"…"` で囲み、中の `"` は `\"`）＋ `# タイトル` ＋要約 |
| 全文文字起こし | `$VAULT/$NOTES_TRANSCRIPT_DIR/YYYY-MM-DD_HHMM_タイトル.md`（現行） | 同じ。`OUTPUT_TRANSCRIPT=0` なら作らず、要約ファイルの末尾に `## 全文` として入れる…ではなく **入れない**（0 は「残さない」の意味） |
| リンクの書き方 | `obsidian`: `[[名前]]` / `folder`: `[名前](相対パス)`。相対パスは書き出し先と対象の 2 つの絶対パスから計算する（`os.path.relpath` 相当）。`../transcripts/` のように固定で書かない | 同じ |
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
voice-notes update                  `git status --porcelain` が空でなければ「手で直した変更があります」と止める → git pull --ff-only → swift バイナリを作り直す（rec-audio, rec-tap, speech-ja, win-list）。失敗したら pull 前の SHA を表示して戻し方を案内
voice-notes migrate                 $ROOT/data/ にあるユーザー辞書（terms.tsv, me.txt, tags.tsv, vocab*.txt, voices.json, tag-candidates.tsv, corrections.tsv）を $VN_USER_DATA へ移す（コピーして cmp で一致を確かめてから元を消す。宛先に既にあれば .bak を付けて退避）。作者の環境の移行用
voice-notes uninstall               uninstall.sh を呼ぶ
voice-notes start [--no-mic] | stop | process <録音>   既存スクリプトのラッパ
voice-notes version                 git describe か短い SHA
```

- `~/.local/bin/voice-notes` へ symlink（install.sh が作る）。`$HOME/bin` の旧 symlink 群は触らない。
- `doctor` の検査項目: macOS ≥ 26、Apple Silicon か、Xcode CLT（`swiftc`）、`ffmpeg` `jq` `SwitchAudioSource`、BlackHole の入力デバイス、BlackHole 入りの複数出力装置、SwiftBar のインストールとプラグイン symlink、`VAULT` の存在、`SUM_PROVIDER` の接続（`llm.py --ping`）、`POLISH=claude-cli` なら `claude` と yomiyasu スキル、テンプレートの検証、`DIARIZE=1` なら `DIARIZE_PY` の存在、Terminal の権限（マイク・アクセシビリティ・画面収録。`tccutil` では読めないので、`bin/win-list` のタイトルが空か・`osascript` で System Events に触れるか、で間接的に判定し、確定できないものは「未確認」と表示する）。
  結果は ✅ / ⚠️ / ❌ の 1 行ずつと、直し方。

## 6. インストーラとウィザード（D が実装）

### 6.1 `install.sh`

正式な手順は 2 段階: `curl -fsSL -o /tmp/voice-notes-install.sh https://raw.githubusercontent.com/vtakaj/voice-notes/main/install.sh && bash /tmp/voice-notes-install.sh`。clone 済みの `./install.sh` でも動く。パイプで実行されたとき（stdin が tty でない）も壊れないよう、対話の `read` は `/dev/tty` から読む。何度実行しても安全（冪等）に作る。

1. macOS 26 以降か（`sw_vers -productVersion`）。満たさなければ理由を書いて止める。Intel なら警告して続ける。
2. Xcode Command Line Tools。無ければ `xcode-select --install` を起こし、「インストールが終わったら同じコマンドをもう一度実行してください」と表示して終了する（待ち続けない）。
3. Homebrew。無ければ公式の 1 行を表示して**止める**（他人の Mac に勝手に入れない）。
4. リポジトリ: `VN_HOME`（既定 `~/.local/share/voice-notes`）に clone、既にあれば `git pull --ff-only`。clone 済みの中から実行されたときはその場所を使う（Brewfile は clone の中にあるので、clone が先）。
5. `brew bundle --file="$VN_HOME/Brewfile"`。Brewfile: `ffmpeg` `jq` `switchaudio-osx`、cask `swiftbar`。**BlackHole と Ollama は Brewfile に入れない**: 既定の録音（12 のプロセスタップ）には BlackHole が要らない。BlackHole はウィザードで `SYS_CAPTURE=blackhole` を選んだときだけ独立のステップで入れる（`brew install --cask blackhole-2ch`。管理者パスワードが要る旨を先に表示し、入れた後に `ffmpeg -list_devices` で BlackHole が見えるまで待つ。見えなければ再起動を案内して止める）。Ollama はウィザードで `ollama` を選んだときに `brew install --cask ollama` する。
6. swift バイナリを先にビルド（録音開始時の待ちを無くす）。
7. symlink: `~/.local/bin/voice-notes`、SwiftBar プラグイン `~/.config/swiftbar/plugins/recording.2s.sh`。SwiftBar のプラグインフォルダが未設定なら `defaults write com.ameba.SwiftBar PluginDirectory "$HOME/.config/swiftbar/plugins"` を書く。
8. `voice-notes setup` を起動（`--no-setup` で飛ばす）。
9. 最後に「残っている手作業」を箇条書きで出す: 複数出力装置（自動作成に失敗したとき）、Terminal の 3 つの権限、SwiftBar の起動とログイン時起動。
- `--dry-run` で「何をするか」だけを出す（テストはこれで行う。brew を実行しない）。
- `uninstall.sh`: symlink と SwiftBar プラグインを外し（`readlink` でリンク先がこのリポジトリを指すものだけ消す）、`$VN_CONFIG_DIR` と録音を残すか聞く。brew のパッケージは消さない（他で使っている可能性）。

### 6.2 `voice-notes setup`（`lib/setup/main.sh` と `lib/setup/NN-*.sh`）

対話は bash の `read -p`。各ステップは既存の設定値を既定として `[Enter で既定]`。`--defaults` では聞かずに既定で埋める（テスト用）。書き込みは `vn_config_set`。

1. **保存先** … Obsidian の vault 一覧（`~/Library/Application Support/obsidian/obsidian.json` の `vaults[].path`）を番号で出し、選べば `OUTPUT_TARGET=obsidian`、`VAULT=そのパス`。「フォルダを指定」なら `OUTPUT_TARGET=folder`。続けて `OUTPUT_LAYOUT`（daily / meeting）、`NOTES_*_DIR`（既定のまま可）。
2. **マイクと相手の声の録り方** … `ffmpeg -f avfoundation -list_devices true -i ""` の入力一覧から `MIC_NAME` を選ぶ。相手の声（Mac が鳴らす音）は既定で **プロセスタップ**（`SYS_CAPTURE=tap`、12 を参照。追加のインストール不要）。`bin/rec-tap --probe` で 2 秒だけ録って権限ダイアログを出し、録れたことを確かめる。失敗したら理由を表示して `blackhole` を選べるようにする（BlackHole の導入 → 複数出力装置の作成を `lib/make-multi-output.swift`（CoreAudio の `AudioHardwareCreateAggregateDevice`、`kAudioAggregateDeviceIsStackedKey=1`、サブデバイス = 既定の出力 + BlackHole、マスター = BlackHole、物理側に drift compensation）で試み、失敗したら Audio MIDI 設定の手順を表示）。
3. **業種・役割** … `data/profiles/` の一覧から選び `profile.txt` に書く。選んだ後に「追記する一文（任意）」を聞く。**自分の呼ばれ方** を聞いて `me.txt` に書く（姓・あだ名）。
4. **要約 AI** … `ollama` / `anthropic` / `openai` / `OpenAI 互換（URL 指定）`。
   - ollama: 入っていなければ案内。`sysctl hw.memsize` で RAM を見て、16GB 以上は `gemma4:latest`、それ未満は `qwen2.5:7b` を提案し、`ollama pull` を実行する（進捗はそのまま流す）。
   - anthropic / openai: 送られるものを列挙して確認する（**文字起こしの全文、要約、タグの候補、`SHOT_DESCRIBE=1` なら画面の画像、用語集とプロファイルの文**。送信先は `SUM_BASE_URL`）。「会社の規程を確認したか」を y/N で聞き、N なら ollama に戻る。キーは `read -s` で受け、`vn_secret_set` の標準入力に渡してキーチェーンへ（引数に載せない）。モデル名の既定を提示。`llm.py --ping` で接続を確かめる。
5. **推敲** … `off`（既定）/ `api` / `claude-cli`（`claude` コマンドと `~/.claude/skills/yomiyasu` があるときだけ候補に出す）。
6. **テンプレート** … `templates list` の一覧から `SUM_TEMPLATE` を選ぶ。
7. **任意の機能** … Teams 自動録音（`AUTO_REC_APPS`、Zoom を足すか）、会議名の取得（`MEETING_TITLE`。アクセシビリティの権限が要る旨）、話者分離（`bin/setup-diarize.sh` を今走らせるか。Hugging Face のアカウントと約 1GB が要る旨）。
8. **辞書の初期化** … `terms.tsv` `tags.tsv` `vocab.txt` `vocab-ignore.txt` が無ければ `*.example` から複製（存在するものは触らない）。
9. **仕上げ** … `voice-notes doctor` を走らせ、残る手作業（権限・複数出力装置・SwiftBar の起動）を表示。

### 6.3 SwiftBar メニューの追加（`swiftbar/recording.2s.sh`、D が実装）

停止中のメニューの末尾（「📁 録音フォルダを開く」の前）に:

```
📝 要約テンプレート: 議事録 ▸      サブメニューにテンプレート名（`$VN_USER_DATA/templates/*.md` と `data/templates/*.md` を bash の glob で拾い、フロントマターの name 行を sed で読む。2 秒おきに Python を起こさない）。選ぶと `voice-notes config set SUM_TEMPLATE <ファイル名の語幹>`（param1/param2 に分けて渡す。名前は `[A-Za-z0-9_-]` だけを許す）
🤖 要約 AI: ollama / gemma4:latest  （表示だけ。サブメニューに「変更する（設定ウィザード）」）
⚙️ 設定…                            Terminal で voice-notes setup（rec-start-term.sh 経由）
🩺 診断                             Terminal で voice-notes doctor
📝 最後のノートを開く                bin/open-note.sh
```

「📝 今日のノートを開く（Obsidian）」は `OUTPUT_LAYOUT=daily` のときだけ出し、文言から Obsidian を外す。
`VAULT` が空（未設定）のときは、録音開始の代わりに「⚙️ まず初期設定を行ってください」を出す。

## 7. ドキュメント（E が実装。実装が終わってから）

- `README.md` … 利用者向けに作り直す（1 画面で: 何をするものか → 必要なもの → インストール → 初期設定 → ふだんの使い方 → 設定の変え方 → 困ったとき）。いまの README の詳細な説明は `usage.md`（機能の詳細）と `config.md`（全変数の表）へ移す。内容は削らず移す。
- `install.md` … 手順書（tejunsho スキル）。「新しい Mac にゼロから入れて最初の録音を取るまで」を、権限ダイアログの出る順番込みで。
- `architecture.md` … 開発者向けのまま。この設計の「決めたこと」を 1 節足す。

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
| G BlackHole なしの録音 | `lib/rec-tap.swift`、`bin/rec-start.sh`（A の MIC_NAME の修正が終わってから。sys 側の起動と出力切替の分岐）、`bin/rec-stop.sh`（出力の戻しの分岐）、`tests/sh/rec-tap*.sh` |
| D インストーラ・ウィザード・メニュー | `install.sh`、`uninstall.sh`、`Brewfile`、`lib/setup/`、`lib/make-multi-output.swift`、`swiftbar/recording.2s.sh`、`bin/rec-start-term.sh`（必要なら）、`tests/sh/install*.sh` |
| E ドキュメント | `README.md`、`usage.md`、`config.md`、`install.md`、`architecture.md`（追記のみ） |

共通の約束: コミットしない（PM がまとめる）。コメント・メッセージは日本語。`sed -i ''`（BSD）。`rm` は `command rm`。
サンドボックスでは `~/.config` に書けないので、テストは `VN_CONFIG_DIR=$TMPDIR/…` を使う。`open` / `osascript` / localhost への通信はサンドボックスで失敗する（コードの不具合ではない）。

## 10. 検討した代替案

- **ネイティブのメニューバーアプリ** … マイク・アクセシビリティ・画面収録の権限をアプリ自身に付けられ、Terminal 経由の回り道が要らなくなる。だが UI 層の書き直しと、配布に署名と公証（Apple Developer Program）が要る。利用者が同僚のエンジニアなら SwiftBar と Terminal の権限で足りる。次の段階の候補。（26 節で取り上げた。公証はしていない。アプリは利用者の Mac でビルドし、ad-hoc 署名する。）
- **Homebrew tap** … `brew install vtakaj/tap/voice-notes` は格好がよいが、formula の保守と、ユーザーデータの置き場所の問題（Cellar は書き換わる）がある。`install.sh` + `voice-notes update` で足りる。
- **whisper.cpp を残す** … 「音声認識は macOS のものだけで良い」との要望に合わせ、インストーラから外す。コードは `ASR_ENGINE=whisper` として残す（消すより安い）。
- **推敲を必須にする** … yomiyasu は作者の Claude Code のスキルで、他の人の Mac には無い。`POLISH=api` に簡略版のプロンプトを持たせ、既定は off。
- **出力に docx / txt** … 要望の「出力形式」をノートの形（置き場所 × レイアウト）と解釈した。docx は pandoc が要るので v1 では見送り。必要なら `OUTPUT_FORMAT` を足す余地を残す。

## 12. BlackHole を使わない録音（G が実装。利用者の追加要望 2026-12-02）

要望は「BlackHole を使わない方法も検討」「インストールと初期設定だけで、すぐ使えるように」。

### 12.1 比べた方法

| 方法 | 追加インストール | 権限 | 出力デバイスの切替 | 備考 |
|---|---|---|---|---|
| BlackHole + 複数出力装置（現行） | 仮想デバイス（管理者パスワード、再起動が要ることがある）と Audio MIDI 設定での装置作成 | マイクのみ | 録音中だけ切り替える（音量スライダーが効かなくなる） | 実績あり。Bluetooth をプライマリにすると無音になる事故が起きる |
| **Core Audio プロセスタップ**（`CATapDescription` + `AudioHardwareCreateProcessTap`、macOS 14.2 以降） | 不要 | 「システムオーディオの録音」（システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音。初回にダイアログ） | 不要 | Mac が鳴らす音を出力デバイスの手前で取れる。アプリ単位（Teams だけ）にも絞れる。本ツールは macOS 26 以降が前提なので常に使える |
| ScreenCaptureKit の音声キャプチャ（`SCStream` の `capturesAudio`） | 不要 | 「画面収録」 | 不要 | 画面を撮らないのに画面収録の権限が要る。タップが使えないときの第 2 候補 |
| Aggregate Device で mic と BlackHole を束ねる | BlackHole | マイク | 不要 | 作者が試して起動時に丸ごと無音化した（architecture.md 2 節）。採らない |

**採る方法**: プロセスタップを既定（`SYS_CAPTURE=tap`）にし、BlackHole は保険（`blackhole`）として残す。

### 12.2 `lib/rec-tap.swift`（`bin/rec-tap`）

```
bin/rec-tap <出力.wav>                 Mac が鳴らす音を 16kHz mono の WAV に録る。SIGINT/SIGTERM で閉じて終わる（rec-audio と同じ）
bin/rec-tap --probe                    2 秒録って終了コードで成否を返す（0: 録れた / 2: 権限なし / 3: タップを作れない）。ウィザードと doctor が使う。権限ダイアログを出すのもこれ
bin/rec-tap --list                     出力デバイスと、音を出しているプロセスの一覧（調べもの用）
環境変数 REC_TAP_APPS                  空白区切りの bundle id。指定があればそのアプリの音だけを録る（既定は空＝全部。`CATapDescription(stereoGlobalTapButExcludeProcesses:)` で自分を除く）
```

- 作り方: `CATapDescription`（`isPrivate = true`、`muteBehavior = .unmuted`）→ `AudioHardwareCreateProcessTap` → タップだけを持つ集約デバイス（`kAudioAggregateDeviceTapListKey`、`kAudioAggregateDeviceIsPrivateKey = 1`、`kAudioAggregateDeviceTapAutoStartKey = 1`）→ `AudioDeviceCreateIOProcIDWithBlock` で入力バッファを受け、`AVAudioConverter` で 16kHz mono に落として書く。終了時にデバイスとタップを破棄する。
- `rec-audio.swift` と同じく、バッファの時刻から欠落を見つけたら無音で埋め、埋めた回数と長さを終了時にログへ出す（`rec-stop.sh` が写す。1 回に埋めるのは 5 秒まで）。
- 権限: `bin/rec-tap` は Terminal の中で動く（既存の `rec-start-term.sh` の経路）。初回に macOS が「"ターミナル"がシステムオーディオを録音しようとしています」のダイアログを出す。拒否されていれば `--probe` が 2 を返し、`rec-start.sh` は「システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音 で ターミナル を許可」と通知して **mic だけで録音を続ける**（録音を失わない）。**Terminal から起こした CLI でこのダイアログが出るかは実機で確かめる**（出ないなら、`Info.plist` に `NSAudioCaptureUsageDescription` を埋め込んだバイナリ（`swiftc -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist`）を試し、それでも駄目なら ScreenCaptureKit の音声キャプチャに切り替える。どれを採ったかと根拠を `architecture.md` に書く）。
- 実装前に Apple の公式文書（`CATapDescription`、`AudioHardwareCreateProcessTap`、`kAudioAggregateDeviceTapListKey`）を WebFetch で確かめる。記憶で書かない。

### 12.3 `bin/rec-start.sh` / `bin/rec-stop.sh` の分岐

- `SYS_CAPTURE=tap` … sys 側は `bin/rec-tap "${BASE}_sys.wav"` を起こす。**出力デバイスは切り替えない**（`/tmp/rec-prev-output` も書かない）。`REC_PROC_PATTERN` に `rec-tap` を足す。`rec-stop.sh` は出力を戻す処理を飛ばす。
- `SYS_CAPTURE=blackhole` … 現行どおり。
- `SYS_CAPTURE=off` … sys 側を起こさない（`--no-mic` の逆。両方 off なら止める）。
- 漏れ込み除去（`BLEED_DEDUP=auto`）は「録音開始時の出力デバイス名」で判断しているので、tap でも `SwitchAudioSource -c -t output` の名前を `${BASE}_out.txt` に残す（現行の書き方を確かめて同じ場所に書く）。
- 後段（`process-audio.sh` 以降）は `_sys.wav` の形が同じなので変更なし。

### 12.4 テストと受け入れ

- `tests/sh/rec-tap-build.sh` … `swiftc` でビルドが通ること（サンドボックス内で可）。
- 実機（PM と G が外で行う）: `bin/rec-tap --probe` で権限ダイアログが出て 0 が返る → 音楽か YouTube を鳴らしながら 20 秒録って `ffmpeg -af volumedetect` でピークが -50dB より大きい → `bin/rec-start.sh` → Teams のテスト通話か動画の音声で 1 分録って `bin/rec-stop.sh` → `_sys.wav` が文字起こしされ「相手」の行が出る。
- 既存の BlackHole 録音（`SYS_CAPTURE=blackhole`）が従来どおり動くこと。

### 12.5 「インストールと初期設定だけで使える」ための残り

タップを既定にすると、利用者がインストール後に手で行うのは次の 3 つだけになる（ウィザードの最後と `doctor` が、済んでいないものを列挙する）。

1. 最初の録音のときに出る権限ダイアログ 2 つ（マイク、システムオーディオの録音）を「許可」する。
2. SwiftBar を起こし、ログイン時に起動する設定にする（ウィザードが `open -a SwiftBar` と、`osascript` でログイン項目への追加を試みる）。
3. 任意の機能を使うときだけ: 会議名の取得（アクセシビリティ）、画面のスクショ（画面収録）、話者分離（Hugging Face のアカウント）。

Ollama を選んだ場合はモデルの取得（9.6GB）に時間がかかるので、ウィザードは「API なら数分で使い始められる。ローカル LLM は取得に 10〜30 分」と所要時間を先に示す。

## 13. 実装で設計から変えたこと（担当からの報告を PM が確認して採用）

- **設定（A）** … `VN_USER_DATA` の既定はユーザー設定ファイルを読んだ後に決める（ファイルにも書けるように）。`config set` は `*API_KEY*`・`VN_CONFIG_DIR`・`PATH`・`HOME` を拒否する（キーはキーチェーンへ）。`vn_secret_set` は `security -i` の標準入力にコマンドを流し、保存後に読み戻して照合する。`cleanup-recordings.sh` だけは VAULT が空でも止めず、何もせず exit 0（SwiftBar が 2 秒おきに呼ぶため）。`SHOT_BASE_URL`、`migrate --dry-run`、`profiles use NAME`（profile.txt を作る）を追加。`migrate` は profile.txt が無ければ `it-engineer` から作る。
- **LLM（B）** … anthropic には `temperature` を送らない（Sonnet 5.5 が 400 を返す）。本家 anthropic には `fallbacks: "default"` を付ける。API のモデルは `max_tokens` の下限 2048、要約は ollama 8192 / API 16000。OpenAI 本家は `max_completion_tokens`、互換サーバは `max_tokens`+`temperature`。`generate()` に `think`（ollama）・`json_schema`・`timeout` を追加。ollama の要約は `LLM_TIMEOUT` 未設定なら従来どおり 3600 秒。`title: false` のテンプレートではタイトルを作らない。タスク表は minutes / oneonone / sales にあり、lecture / simple には無い。`POLISH` は `0`/`none`→off、`1`/`yomiyasu`→claude-cli も受け付ける。
- **出力（C）** … `meeting` のときの Obsidian リンクは `[[transcripts/名前]]`・`[[meetings/名前]]` と vault からのパスで書く（会議ファイルと文字起こしが同名のため）。会議ファイルに `_2` が付いたら文字起こしも同じ名前にそろえる。`OUTPUT_TRANSCRIPT=0` でも画像は要約ノートに入れる（`### 画面に出た資料` → `#### mm:ss`）。`folder` の相対リンクは空白・`(`・`)`・`%` だけを `%xx` にする。`open-daily-note.sh` のラッパは `readlink -f` で実体を解決する（`~/bin` の symlink から呼ばれるため）。追加: `open-note.sh --print`、`open-note.sh <ファイル>`、`open-note.sh --today YYYY-MM-DD`、`write-notes.sh --name`（ノートのファイル名を決める唯一の場所）、`VN_NOTIFY=0`（テスト用）。name-speakers の退避先は vault からの相対パスにする（同名の衝突を避ける）。
- **ASR（C）** … whisper-cli が無いときは `ASR_ENGINE=whisper` でも、単一 WAV の古い録音でも、通知して exit 1。
- **録音（G）** … `bin/rec-tap` は Core Audio のプロセスタップに加え、第 2 の方式として ScreenCaptureKit の音声キャプチャ（`REC_TAP_ENGINE=sck`、権限は「画面収録」）を持つ。`--probe` は自分で -80dBFS の音を鳴らし、自分のプロセスだけを mute で取るタップで判定する（権限が無くても 0 のデータが届き、無音と見分けられないため）。`TapAutoStart` は 0（1 だと最初の音まで開始を待ち、mic と頭がずれる）。`rec-start.sh` は tap が使えないとき sck → BlackHole（あれば）→ mic だけ、の順に退避する。**権限の判定は rec-tap ではなく起動元の責任プロセス（Terminal）に対して行われる**。Claude Code のシェルから起こすと、`NSAudioCaptureUsageDescription` の無いアプリとしてダイアログ無しで拒否された（実測。tccd のログ）。Info.plist をバイナリに埋め込んでも判定の対象は変わらなかった。Terminal.app の Info.plist にもこのキーは無いので、Terminal からも拒否される恐れがある（**未確認**。確認用のスクリプトを用意済み）。拒否されれば rec-start.sh が sck（画面収録の権限）に自動で切り替える。根本的な解決は rec-tap を `.app` にして `open` で起こし、自分を責任プロセスにすること（v1.1 の候補。25 節で実施）。
- **インストーラ・ウィザード（D）** … `setup --only 手順,…`（メニューの「変更する」は `--only llm`）。辞書の初期化は `.example` の架空の社名・人名の行を `# ` でコメントにして写す（`vocab-ignore.txt` だけはそのまま）。`--probe` が 2/3 でもウィザードは止めず「もう一度 / BlackHole / このまま」を選ばせる。API の同意の既定は、新しいプロバイダは N、前回と同じなら Y。URL が localhost の OpenAI 互換は同意を聞かない。ログイン項目への追加の既定は Y。任意の機能に「自動録音の ON/OFF」と「話者分離を断ったら DIARIZE=0」を追加。install.sh は clone 済みの中から実行したときは pull しない（更新は `voice-notes update`）、`brew bundle --no-upgrade`、brew 以外で入れた SwiftBar があれば cask を飛ばす。uninstall は消さずに `~/.Trash` へ移し、既定はすべて「残す」。SwiftBar のテンプレート・AI・設定・診断の項目は停止中だけ出す。`lib/make-multi-output.swift` はビルドのみ確認（実機で装置を作る動作は未確認。作る装置の名前は内蔵スピーカーなら「Mac と BlackHole」）。
- **レビュー後の修正と、設計書に無かった実装（PM）** … `$VN_CONFIG_DIR/processed.tsv`（write-notes.sh が「録音 ID<TAB>ノートのパス」を追記し、cleanup-recordings.sh が `OUTPUT_TRANSCRIPT=0` のときの「処理済み」の判定に使う）。rec-start.sh は SwitchAudioSource が無いとき `rec-tap --list` から出力名を読む。install.sh は `VN_HOME` に手で直した変更があれば pull を飛ばす。uninstall.sh はキーチェーンのキーとリポジトリ本体も片付けるか聞く。doctor が BlackHole と複数出力装置を検査するのは `SYS_CAPTURE=blackhole` のときだけ。migrate は `whisper-prompt.txt` も移す。`BLEED_OUTPUTS` の既定に `Speakers`（英語表示の Mac）を足した。blackhole の出力切替の対応表に `Speakers` と「それ以外は `<出力名>とBlackHole`」（make-multi-output.swift が作る名前）を足した。tap が使えないときの sck への退避は終了コード 2 だけでなく 3 やビルド失敗でも試す。tap / off の録音開始時に古い `/tmp/rec-prev-output` を消す。`POLISH` の別名は config.sh で一度だけ正規化する。録音フォルダがまだ無い Mac で SwiftBar が cleanup を 2 秒おきに起こし続けないよう、cleanup は印を残し、プラグインはフォルダがあるときだけ呼ぶ。全角文字の直前の `$VAR` は `${VAR}` に統一した（既存コードの分も）。
- **採らなかった指摘** … `install.sh` 全体を `main()` で包む（正式手順をダウンロード→実行の 2 段階にしたので、パイプ実行の問題は起きにくい。対話は /dev/tty から読む）。rec-start.sh の分岐のテスト（/tmp に固定で書くパスを変数にする必要があり、状態ファイルの移動（別タスク）と一緒に行う）。

## 14. メニューから録音が始まらなかった不具合（2026-12-03 に修理）

### 症状
SwiftBar の「🔴 録音開始」を押しても録音が始まらない。Teams の自動録音も、`/tmp/auto-rec.log` には
「開始: 対象アプリがマイクを使い始めた」と残るのに録音ファイルができない（2026-12-02 13:59 以降の
4 回すべて）。`voice-notes doctor` は 23 ✅ / 1 ❌ で、マイクの検査も ✅ だった。

### 原因（実測で確認）
Terminal.app の環境変数に、voice-notes の設定が**壊れた形で**残っていた。

- `config.sh` は設定を `export` するので、設定は子プロセスの環境変数として広がる。
- Terminal.app は起動したときの環境変数を持ち続け、あとで開くウィンドウ（`do script`）にも渡す。
  voice-notes の設定が入った環境から Terminal.app が起こされると、以後すべてのウィンドウが
  その設定を環境変数として持つ。
- その途中で日本語の値が UTF-8 として二重に符号化されていた。
  `MacBook Proのマイク`（`e3 81 ae …`）→ `MacBook Proã®ã¤ã¯`（`c3 a3 c2 81 c2 ae …`）。
  同じように `TAG_BASE`（文字起こし）・`TEAMS_TITLE_PREFIXES`（会議への参加）・`TEAMS_MAIN_PAGES` も壊れていた。
  どこで二重に符号化されるのかは**未確認**（Apple Events / LaunchServices のどちらかと見ている）。
- `vn_config_load` は環境変数を設定ファイルより優先する（`SUM_MODEL=x bin/rec-stop.sh` のための仕様）。
  そのため壊れた `MIC_NAME` が勝ち、`idx_of "$MIC_NAME"` が入力一覧と一致せず、
  `rec-start.sh` が「エラー: 入力デバイスが見つかりません」で `exit 1` していた。
- `doctor` を Terminal 以外（Claude Code のシェルなど）から動かすと環境が綺麗なので ✅ になり、
  症状が再現しない。これが「診断は通るのに録音が始まらない」の正体。

`MIC_NAME` が環境変数として広がり始めたのは配布対応のときから。それまで `MIC_NAME` は
リポジトリの `config.sh` に書かれた（`export` しない）値だったが、`voice-notes setup` が
ユーザー設定ファイルに書くようになり、`vn_config_load` が `export` するようになった。

### 直したこと
1. **メニューから Terminal で動かすものは、設定ファイルと既定値だけで動かす。**
   `bin/rec-start-term.sh` が `lib/run-clean.sh` を間に挟み、voice-notes の設定変数を
   `unset` してから本体を `exec` する。落とす変数の名前は `vn_env_strip_names`（`lib/config-lib.sh`）が
   リポジトリの `config.sh` とユーザー設定ファイルから集める。置き場所
   （`ROOT` / `DATA` / `LIB` / `VN_CONFIG_DIR` / `VN_USER_DATA` / `PATH` / `HOME`）は落とさない。
   1 回だけの上書き（`SUM_MODEL=x bin/rec-stop.sh`）はこの経路を通らないので影響しない。
   `env -u` を並べる案は採らなかった（Terminal に渡せるコマンド行は 1000 文字ほどで切られ、
   変数が 60 個あると途中で千切れて実行される。実測）。
2. **デバイスが見つからないときは、録音を諦めずに録れるものだけで始める。**
   設定のマイクが入力一覧に無ければ内蔵マイクに退避し、BlackHole が無ければ相手の声を諦め、
   両方だめなときだけ `exit 1`。会議を丸ごと失うほうが、マイク名の違う録音より困る。
3. テスト … `tests/sh/config-lib.sh` に `vn_env_strip_names` と `lib/run-clean.sh` の検査を足した。

### 確認したこと
メニューと同じ経路（`bin/rec-start-term.sh`）で録音が始まり、`_mic.wav` と `_sys.wav`（BlackHole）が
両方録れ、出力装置が「Mac と BlackHole」に切り替わって停止で戻ることを実測した。
Terminal の中で `MIC_NAME` が正しいバイト列になり、`idx_of` が 1 を返すことも確認した。

## 15. 作者の Mac を tap に切り替えた（2026-12-03）

12 節で保留にしていた「Terminal にシステムオーディオ録音の許可が付くか」を実測し、付くことを確認した。
作者の Mac の `SYS_CAPTURE` を `blackhole` から `tap`（リポジトリの既定）に変えた。

| 確かめたこと | 結果 |
|---|---|
| `rec-tap --probe`（方式 tap、Terminal の中） | 終了コード 0。10 バッファ中 4 に音 |
| `rec-tap --probe`（方式 sck、Terminal の中） | 終了コード 0 |
| `SYS_CAPTURE=tap` で 32 秒の実録音 | `_sys.wav` が mean -22.6dB / max -4.3dB（`say` と Glass.aiff が入った）。`_mic.wav` も録れた |
| 録音中の出力デバイス | 切り替わらない（`MacBook Proのスピーカー` のまま）。`/tmp/rec-prev-output` も作られない |
| Terminal からの `voice-notes doctor` | ❌ 0 / ⚠️ 0 / ✅ 23 |

BlackHole と複数出力装置はもう使わない（消していない。`SYS_CAPTURE=blackhole` に戻せば使える）。

### doctor の誤判定を直した
システムオーディオ録音の許可は rec-tap ではなく**起こしたアプリ**に対して判定されるので、
Terminal 以外（Claude Code のシェル、エディタの端末など）から `doctor` を動かすと、許可があっても
必ず拒否され「許可がありません」と ❌ を出していた。アクセシビリティ・画面収録と同じように
`TERM_PROGRAM != Apple_Terminal` のときは「未確認」とし、Terminal から実行し直すよう促す。

## 16. メニューの「設定」「診断」が開かなく見えた（2026-12-03）

`bin/rec-start-term.sh` は Terminal のウィンドウを 1 枚使い回す（毎回開くと録音のたびに溜まるため）。
AppleScript の `do script … in <window>` はそのウィンドウに流すだけで Terminal を前面に出さないので、
使い回しが起きた後は、設定ウィザードも診断も**裏のウィンドウで黙って動いていた**。
利用者には「押しても何も開かない」としか見えない（新しく開くときは Terminal が前に出るので、
使い回しが始まるまで気づけない）。

`--front` を足した。付けると `set index of <window> to 1` でそのウィンドウを手前にし、
`tell application "Terminal" to activate` で Terminal を前面に出す（`activate` は `tell` の外で行う。
ウィンドウを探している途中で前に出ると利用者の操作を奪う）。

SwiftBar のメニューで `--front` を付けるのは、利用者が見て入力するものだけ。

| メニュー | --front |
|---|---|
| ⚙️ 設定… / ⚙️ まず初期設定を行ってください / 要約 AI の「変更する」/ 🩺 診断 | 付ける |
| 🔴 録音開始 / 🔴 録音開始（マイクなし）/ 録音中のスクショ監視の起動 | 付けない（自動録音が会議中に Teams の前へ Terminal を出さないため） |

テストは `tests/sh/install-swiftbar-menu.sh` に、4 つの項目が `param1=--front` を持ち、
録音開始は持たないことを足した。

## 17. CI と規約の lint（2026-12-03。動画と cursor/plugins の調査から）

`cursor/plugins` の作り方を調べた結論は「散文の約束より、機械が守れる関門に移す」だった。
この repo で空白だったのは静的解析と CI なので、そこだけを埋めた。

- `.github/workflows/test.yml` … ジョブ 2 つ。`lint` は ubuntu（shellcheck が入っていて速い）で
  規約の lint と `shellcheck -S error`、`test` は macOS で `tests/run.sh`。
  `docs/**` と `README.md` だけの変更では走らせない ── **2026-12-04 にフィルターを外した。21 節を参照**。
  shellcheck は **error だけを関門**にし、warning 以下は `continue-on-error` で参考として出す
  （この repo に当てた実績がなく件数が未確認なので、関門にすると CI が赤のまま始まる）。
  件数を片付けてから `-S warning` に上げる ── **2026-12-04 に実施。20 節を参照**。
- `tests/sh/lint-conventions.sh` … shellcheck が見ないこの repo 独自の規約。最初は 4 本、24 節からはコメント禁止、
  `--help` の見出しの範囲、`command rm`、ruff も見る。
  `sed -i` の BSD 形式（9 節）、ノートのフォルダ名を `NOTES_*_DIR` から組む（4 節）、
  作者固有の値を配布物に残さない（1.2 節）、`/tmp` の直書きを増やさない。
  最後は既存の負債なので「基準値 116 件（2026-12-03 実測）から増えていないこと」を見る。
  `$TMPDIR` へ移したら基準値を下げる（上げてはいけない）。
- `tests/run.sh` に `VN_TEST_SKIP="a.sh b.sh"` … CI で環境が足りないテストを外す。
  いま外しているのは `rec-tap-build.sh`（swiftc で Core Audio のタップをビルドする。
  GitHub の macOS runner の版が**未確認**）。
- `Brewfile.dev` … 開発用。`install.sh` は使わない（利用者に shellcheck は要らない）。
  shfmt は入れない（66 本すべてが書き換わる差分になるため）。

push したあと、2026-12-04 に確認した。GitHub では `lint`・`test`・`docs` のすべてが通り、
`test` ジョブは macOS runner で Homebrew のものを何も必要としなかった。残ったのは 2 つ。
`rec-tap-build.sh` はいまも外しているので、runner でタップをビルドできるかは**未確認**。
それと `shellcheck` の warning 以下が 19 ファイルに 28 件（うち 8 件はテスト）あり、
これが関門を `-S warning` に上げる前に片付ける件数だった ── 同じ日に 20 節で片付けた。

採らなかった案は、並列エージェント（1 人・10,600 行には過剰）、コメント禁止（この repo は
日本語コメントを説明として使う方針。**2026-12-04 に撤回した。19 節を参照**）、
プラグインのマニフェスト階層（第三者が拡張を出す場ではない）。

## 18. プロジェクトの言語を英語にする（2026-12-04）

リポジトリを公開したので、他人に向けて書くものはすべて英語にした。ドキュメント（7 節と下のサイト）、
コミットメッセージ、PR のタイトルと本文、GitHub のリポジトリの説明。

- **ドキュメントは英語が正で、日本語を対で置く。** 各ページの隣に `.ja.md` を置く。`tools/docs-sync.sh` が
  両方の blob を `tools/i18n-sync.tsv` に記録し、`hooks/pre-commit` が片方だけを変えた commit を止める。
  `tests/sh/docs-i18n-sync.sh` で CI でも同じことを見る。両方を直したら `tools/docs-sync.sh --accept`。
- **`_jp` ではなく `.ja.md`。** mkdocs-static-i18n の suffix 構造が `.{locale}.md` を要求する。`_jp` では
  言語の切り替えがまったく働かない。
- **サイトは mkdocs + Material + mkdocs-static-i18n。** `.github/workflows/docs.yml` が main 合流時に
  GitHub Pages へ出す。英語は `/voice-notes/`、日本語は `/voice-notes/ja/`。
  見出しの anchor は pymdownx の unicode 対応 slugify を使う。既定では日本語見出しが `_2` のような id になり、
  ページをまたぐリンクが全部切れる。
- **日本語のまま残すもの**: 利用者に向けて道具が話す言葉すべて。CLI の出力、SwiftBar のメニュー、
  `voice-notes help`、スクリプトが自分のヘッダーから印字するヘルプ、要約のプロンプトとテンプレート、
  テストの判定文字列。これは日本語の会議のための道具で、プロンプトは要約する言語で書く必要がある。
  実行時の文字列の英語化は別のタスクで、この変更には**含めない**。

## 19. ソースコードのコメントを消す（2026-12-04）

17 節では「コメント禁止」を採らなかった案として記録していた。理由は「この repo は日本語コメントを
説明として使う方針」だった。これを撤回し、説明をドキュメントへ移してコメントを消した。

**撤回の理由。** ドキュメントが成果物になった（18 節）時点で、同じ説明が `docs/` とコードの隣の
コメントの 2 か所に存在し、やがて食い違う。置き場所は 1 つのほうがよく、人が実際に見つけるのは
ドキュメントのほうである。

**消したもの**: 92 ファイル・1,618 件。説明だけをしている `#` / `//` のコメントすべて。

**残したもの。説明ではなく、挙動だから:**

| 残したもの | 場所 | 理由 |
|---|---|---|
| shebang | 全スクリプト | カーネルが読む |
| `# shellcheck disable=…` | `bin/teams-windows.sh` 2 か所、`lib/meeting-title.sh` | ディレクティブ。消すと CI が落ちる |
| `# <bitbar.*>` のメタデータ | `swiftbar/recording.2s.sh` | SwiftBar がプラグインの題と説明を先頭から読む |
| `--help` として印字されるヘッダー | 12 本 | `sed -n 'a,bp' "$0"` がこの行をそのまま出す。手前の行を 1 行でも消すと範囲がずれるので、各ファイルの 1〜b 行目を凍結した |

ヘッダーを印字する 12 本は `install.sh`、`uninstall.sh`、`tests/run.sh`、`bin/open-note.sh`、
`bin/cleanup-recordings.sh`、`lib/setup/main.sh`、`lib/cli/{config,doctor,migrate,profiles,templates,update}.sh`。

**中身の行き先。** 設計の判断と実測は既に [architecture.ja.md](architecture.md) にあり、変数の一覧は
[config.ja.md](config.md) にある。ヘッダーのコメントにしか無かった「各スクリプトの役割とオプション」は
[scripts.ja.md](scripts.md) に移した。

**どう安全に消したか。** 行単位の削除はテストを壊す。`tests/sh/write-notes.sh` はヒアドキュメントの中に
`#` と `###` の行を持ち（期待するノートの中身で、バイト単位で比べている）、`tests/sh/setup-defaults.sh` と
`tests/sh/config-lib.sh` はヒアドキュメントの中で `#!/bin/bash` のスタブを書き、`tests/test_templates.py` は
Python の文字列の中に `### 概要` を持つ。そこで除去ツールは、shell のヒアドキュメントと複数行にまたがる
引用符を追跡し、`.py` は Python 自身の `tokenize` を使い、Swift は文字列リテラルを追跡した。
あとで確かめたこと: 全 shell に `bash -n`、全 Python に `py_compile`、Swift 5 本に `swiftc -parse`、
`tests/run.sh` が 12/12 緑（バイト単位のノート比較を含む）、`shellcheck -S error` が無指摘。

ソースではなく設定のファイル（`.gitignore` と `Brewfile` 類）はコメントを残した。

## 20. shellcheck の関門を `-S warning` に上げる（2026-12-04）

17 節では `shellcheck -S error` だけを関門にしていた。warning の件数を測ったことがなく、初回から赤い CI は
「見なくていいもの」を教えてしまうからである。測ったら 19 ファイルに 28 件だった。28 件すべてを片付け、
関門を `-S warning` に上げた。新しく 1 件出れば `lint` ジョブが落ちる。

**28 件の中身と、それぞれどうしたか。** 3 分の 2 は同じ 2 種類の誤検知で、残りは本物だった。

| 指摘 | 件数 | したこと |
|---|---|---|
| SC2088 引用符の中の `~` は展開されない | 8 | ディレクティブ。どれも literal な `~` を保存・照合・表示するコード（`expand_path`、`short_path`、`_vn_expand`、SwiftBar のプラグインフォルダ、`~` が往復しても残ることを見る試験）。展開したら機能が壊れる |
| SC2034 変数が使われていない | 7 | 3 種は本当に死んでいたので削除（`install.sh` の `IN_PLACE`、`meeting-title.sh` の `best`/`best_mark`、`10-output.sh` の `i`、SwiftBar プラグインの `apps`）。2 件はディレクティブ。`CHOICE` は `choose` の返り値で、読むのは source される `lib/setup/[0-9][0-9]-*.sh` の側。`SILENT_mic` は `eval "SILENT_$KEY=1"` が立てる |
| SC2155 宣言と代入を分ける | 5 | 分けた。`set -e` がコマンドの終了状態を見られるようになる。`install.sh` ではあわせて `dirname "$BREW"` の二度呼びも消えた |
| SC2010 `ls \| grep` | 3 | `find -mindepth 1 -maxdepth 1` に置き換え。ファイルを数える・探す 3 つの試験の判定 |
| SC1090 source 先を静的に追えない | 3 | `# shellcheck source=/dev/null`。3 つとも実行時にしか存在しない状態ファイルを読む |
| SC2046 引用符で単語分割を防ぐ | 1 | **本物の不具合。** 下記 |
| SC2209 `var=$(command)` を使う | 1 | `PRESET=env` を `PRESET='env'` に。`env` コマンドではなく文字列だった |

**本物だった 1 件。** `lib/config-lib.sh` の `vn_env_strip_names` は、`sed` の引数を
`"$ROOT/config.sh" $([ -f "$f" ] && printf '%s' "$f")` と組み、利用者の設定ファイルが「あるときだけ足す」のを
単語分割に任せていた。`VN_CONFIG_DIR` のどこかに空白があると、ファイル名が 2 つの引数に割れて `sed` が失敗し、
`2>/dev/null` がその失敗を飲み込むので、**利用者自身の KEY が黙って漏れていた**。配列で組むように直した。
`space dir` という名前のフォルダで新旧を実測し、古いコードは KEY を拾えず、直した方は拾うことを確認した。
既定の `~/.config/voice-notes` に空白は無いので、踏むのはホームか設定パスに空白がある人だけ。

**`info` 以下は関門にしない。** 118 件あり、そうなる見込みも薄い。72 件が SC2016（`'…'` は展開されない ──
要約のプロンプトや、literal な文字列を比べる試験では正しい）、31 件が SC2015（`A && B || C` は if-then-else
ではない ── この repo の試験の判定がすべてこの形）。`lint` ジョブは `continue-on-error` で今も出している。

**これからは、関門を越える唯一の方法がディレクティブになる**ので、抑制そのものを正直に保つ価値が上がった。
いま 16 件あり、どれも同じ行に理由を書いてある。一覧は
`grep -rn 'shellcheck \(disable\|source\)' --include='*.sh' .` で出る。
`bin/teams-windows.sh` に理由なしの `disable=SC1090` が 1 件残っていたので、ついでに理由を書いた。

## 21. `main` の必須チェックと、経路フィルターの廃止（2026-12-04）

リポジトリの設定を評価して、CLAUDE.md の関門の表に出てこない穴が 2 つ見つかった。`main` のルールセットは
PR を必須にしていたが**ステータスチェックを必須にしていなかった**ので、`lint`・`test`・`build` が赤でも
マージを止めなかった。同じ日に足された 2 つ目のルールセットは承認 1 件を必須にし bypass が無く、
コントリビューターが 1 人のこの repo では、どの PR もマージできなくなる。

- 古いルールセットは消し、`protect-main` だけにした。PR 必須、承認 0 件、レビューのスレッドは解決済み、
  force-push と削除は禁止、そして `lint`・`test`・`build` の**チェックが通ることを必須**にした。
- ワークフローが飛ばした必須チェックは報告されず、PR はそれをいつまでも待つ。だから両ワークフローから
  **`paths` / `paths-ignore` のフィルターを外した**。どの PR も、`main` へのどの push も、3 つのジョブを全部
  走らせる。1 分以内で終わるし、17 節の穴（文書だけの変更で対の検査が走らない）も副作用で閉じる。
  `docs.yml` は自分でも `tools/docs-sync.sh --check` を走らせる。
- `docs.yml` は PR では古い build を取り消すままだが、**`main` の deploy は取り消さない**。PR 2 と 3 が
  20 秒差でマージされたとき 1 本目の deploy が cancelled になり、2 本目が失敗していたらサイトが古いまま残った。
- shellcheck の対象は、すべての `*.sh` に加えて**1 行目が bash の shebang の追跡ファイル全部**にした。
  `bin/voice-notes` と `hooks/pre-commit` が入り、69 本から 71 本になる。`bin/voice-notes` は `-S warning` の
  関門を越えるのにディレクティブが 2 つ要った（`VN_ENV_BEFORE` は source される `lib/cli/config.sh` が読む。
  コマンドのファイルは名前で source する）。20 節の `grep` は `*.sh` しか見ないのでこの 2 件は出ない。
  ディレクティブは全部で 18 件になる。
- 続けて、18 件すべての理由を**英語に書き直した**。この repo で開発者向けの文は英語（docs の原本、コミットメッセージ）で、
  日本語なのは利用者に見える文だけなので、ディレクティブの横の理由は英語側に属する。CLAUDE.md にそう明記し、
  理由の役目も書いた。その行で指摘が当たらない根拠を書く場であって、コードの説明ではない ── ソースに残る
  人向けの文はこれだけ。

確認したこと: `tests/run.sh` 12/12、CI と同じファイル一覧で `shellcheck -s bash -S warning` 無指摘、規約の lint 無指摘、
ワークフロー 2 本がパースできる、`mkdocs build --strict` 終了コード 0。

## 22. Dependabot（2026-12-04、issue #8）

リポジトリ設定では Dependabot の alerts と security updates が有効だったが、`.github/dependabot.yml` が無かった。
脆弱性のある依存は報告・修正される一方で、アクションや MkDocs の通常の新版は一度も提案されない状態だった。
このファイルで version updates も求めるようにした。

- エコシステムは 2 つ。`test.yml` と `docs.yml` の `uses:` 6 件を見る `github-actions` と、`requirements-docs.txt`
  を見る `pip`。pip の更新はディレクトリ内の `.txt` をすべて読む
  （[対応エコシステム](https://docs.github.com/en/code-security/dependabot/ecosystems-supported-by-dependabot/supported-ecosystems-and-repositories)）
  ので、標準でないファイル名でも追加の設定は要らない。`directory: /` は GitHub Actions 側の要件でもある。
- 週 1 回、**エコシステムごとに 1 本のまとめ PR**（`groups` に `patterns: ["*"]`）。月曜に PR が 10 本来て、
  それぞれが必須チェック 3 つを回すことにならないようにした。
- `Brewfile` / `Brewfile.dev` は Dependabot のエコシステムに無いので、`shellcheck` などの brew formula は
  `brew upgrade` のまま。
- alerts と security updates は既に有効だった（API で確認: `vulnerability-alerts` が 204、
  `automated-security-fixes` が enabled）ので、issue の 2 つ目の項目は変更なし。

確認したこと: YAML がパースできる、`tools/docs-sync.sh --check` が通る、`mkdocs build --strict` 終了コード 0。

## 23. 会議の言語で要約する（`SUM_LANG`、2026-12-04）

18 節は「日本語の会議向けの道具だから」と指示文を日本語のままにした。issue #6 で英語の会議への要望が出たので、
「会議の言語で」に規則を改めた。既定は日本語のまま。

- **設定は `SUM_LANG` の 1 つ**で、既定は `ASR_LANG`。`ASR_LANG=en voice-notes process …` だけで 1 回の会議が済む。
  `vnpaths.lang()`（Python）と `vn_lang`（bash）が `ja` か `en` に正規化する。whisper の `auto` は `ja` と読む。
- **言語版は元のファイルの隣に置く**: `minutes.en.md`、`it-engineer.en.txt`、`polish-prompt.en.txt`、`profile.en.txt`。
  文書と同じ `.<言語>.` の約束。探す順はユーザーの `en` → 同梱の `en` → ユーザー → 同梱。同梱の英語版が、ユーザーが
  手を入れた日本語版より勝つ。出力の言語のほうが、手を入れた内容より大事だから。言語版は `templates list`、
  `profiles list`、メニューには出さない。
- **検証は言語で切り替えず、両方を同時に受け付ける**: `Title:` と `タイトル:`、`None` と `なし`、`TBD` と `未定`。
  表のヘッダーは区切り行の直前の行とする。英語の曖昧な担当は単語単位で見て、「All」が「Allison」に当たらないようにする。
  日本語の要約に英語の印は現れず、逆も同じなので、和集合にしても損は無く、既存のテストはそのまま走る。
- **タイトル**: 英語は 60 文字、日本語は 20 文字。`shorten` は英語を区切りか空白で切る。
- **`ASR_LANG=auto`** は `process-audio.sh` が文字起こしの前に録音ごとに言語を選ぶ。まず会議名
  （`ASR_LANG_EN_TITLES` / `ASR_LANG_JA_TITLES`）、決まらなければ相手側の音声を `ja` で仮認識し、英字の割合で決める
  （`lib/detect-lang.py`、閾値 `ASR_LANG_AUTO_LATIN`）。2026-12-04 の録音で測ると、英語の daily を日本語として
  認識したものが 94%、英語の用語が混ざる日本語の会議が 16%。仮認識は 11 分の録音で 3〜4 秒なので、結果は使い回さない。
  whisper では `-l auto` が whisper 自身の判定で、`SUM_LANG` はその JSON の `result.language` から取る。
  発話単位の判定はやらなかった。どちらの認識器もロケールを 1 つ取る作りで、同じ区間の 2 つの認識結果を比べる基準が無い。
- **やっていないこと（issue の後半）**: process-audio.sh と diarize.py が書く話者ラベル 自分/相手/話者/画面、
  ノートの見出し、CLI の出力、メニュー。代わりに英語テンプレートがラベルの意味を説明する。

## 24. 守るだけだった規則を lint の関門にする（2026-12-04）

19 節は 4 種類のコメントを残し、それ以外は人の注意に任せた。shell の規約にも「lint が見ない」ものが 2 本あった。
コーディングエージェントは文章の規則を守るが、守らなくなる時が来る。そこで書いてあるだけだった規則を
`tests/sh/lint-conventions.sh` の検査にした。`lint` ジョブと `tests/run.sh` の両方で走る。

- **ソースにコメントを書かない**: すべての `*.sh`（`bin/voice-notes` と `hooks/pre-commit` を含む）、`*.py`、`*.swift`。
  許すのは shebang、`# shellcheck disable=…` / `source=…`、`# <bitbar.*>` の 2 行、12 本のスクリプトの `--help` の見出し
  （範囲はそのファイル自身の `sed -n 'a,bp'` から読む）。shell の走査は here-document、複数行の引用、引用の中の `$( )` を
  追うので、テストの fixture の `###` や `#!/bin/bash` のスタブは誤検知しない。`.py` と、`exec python3 - <<'PY'` で
  埋め込んだ Python は Python の `tokenize` で見るので、文字列の中の `#` も誤検知しない。走査が引用を追えなくなったら、
  黙って検査を弱めずに失敗として報告する。
- **`--help` の見出しの範囲**: 自分自身を指す `sed -n 'a,bp'` ごとに、a〜b 行がすべて `#` で始まり、b+1 行がそうでなく、
  a が 2 なら 1 行目が shebang であること。19 節が「どのテストも捕まえない」と書いた穴がこれ。
- **`rm` は `command rm`。**
- **ruff**（`ruff.toml`: 構文エラーの `E9` と pyflakes の `F`。target は macOS 同梱の Python 3.9）。入っていれば走る。
  CI は入れてから `VN_REQUIRE_RUFF=1` で走らせるので、無ければ飛ばさず失敗する。手元では飛ばしたと表示する。
  `Brewfile.dev` で入る。

初回に見つかったものと、その始末:

- `voice-notes migrate --help` が `DRY=0` を表示していた。範囲 `2,7p` が 1 行長かった。`config`・`profiles`・`templates`
  は空行で終わっていた。19 節で見出しの行を消したのに範囲を動かしていなかった。
- 19 節を生き残ったコメントが 60 件。source される shell 25 本（`lib/cli/`、`lib/setup/`、`lib/config-lib.sh`、
  `config.sh`）と Swift 5 本の 1 行目の題（ツールが shebang かもしれないとして飛ばした）。`bin/dedup-notes.sh`・
  `bin/retag-notes.sh`・`bin/suggest-corrections.sh`・`lib/build-whisper-prompt.sh` に埋め込んだ Python の行コメント 13 件と
  行末コメント 16 件（here-document の中身を飛ばした）。`swiftbar/recording.2s.sh` の 1 件。すべて消した。
  見出しを持つ `lib/cli/` の 6 本は 1 行目を消したので範囲が 1 行目から始まる: `config` 1–7、`doctor` 1–7、`migrate` 1–5、
  `profiles` 1–5、`templates` 1–6、`update` 1–5。
- `bin/`・`lib/`・`swiftbar/` の素の `rm` 36 件を `command rm` にした。
- ruff はプレースホルダーの無い f 文字列を 1 件見つけた（`lib/name-speakers.py`）。広い規則は見たうえで入れなかった。
  `E4`/`E7` は import の前の `sys.path` の操作や 1 文字の変数名を指すが、それは体裁で、欠陥ではない。

あえてやらなかったこと: コメントに `TMP_BASELINE` のような基準値を置くこと。状態ファイルを移すのと違って
コメントを消すのはただなので、関門はゼロから始める。pre-commit フックは引き続きドキュメントの対だけを見る。
ここで lint を走らせるには shellcheck も要るし、CI が 1 分以内に同じ結果を返す。

## 25. 録音ヘルパーのアプリ `bin/voice-notes.app`（2026-12-09）

macOS 27.2.1 への更新（2026-12-08 08:11）からこの変更までの間、SwiftBar のメニューから始めた録音はすべてマイクが
無音で、相手の声だけが録れていた。原因は tccd のログにある。27.2.1 では、Terminal が AppleScript の `do script` で
動かしたコマンドが、イベントを送ったアプリのものとして扱われる（`AttributionChain: responsible={com.ameba.SwiftBar}`）。
SwiftBar には `NSMicrophoneUsageDescription` が無いので、マイクの要求は `Unknown (None)` でダイアログも出ずに終わり、
rec-audio が終了し、rec-start.sh が ffmpeg に落ち、ffmpeg は 0 のデータを録る。この属性は fork・exec・`setsid` を
越えて引き継がれ、親が終わっても残る。26.6.2 では同じ経路が Terminal に帰属していて、10 節と 15 節はそれに
依っていた。

直し方は、10 節で「本当の解決」と書いたもの。自分が責任プロセスになるバンドルを作る。

- `lib/app-run.swift` → `bin/voice-notes.app`（bundle id `local.voice-notes.helper`、ad-hoc 署名、`LSBackgroundOnly`、
  マイク・システムオーディオ・Apple Events・音声認識の用途説明）。コマンド 1 つを `posix_spawn` して待ち、
  SIGINT/SIGTERM/SIGHUP を転送し、終了コードを status ファイルに書く。入出力は tty、ログ、または一時ファイルの対に
  向ける。`lib/app-build.sh` が作る（`install.sh`、`voice-notes update`、必要時に `--if-needed`）。バンドルは
  `.gitignore` に入れた。
- `lib/app-run.sh [--wait] [--tty] [--log] [--pid-file] [--env]… -- cmd` が `open -n -g -a`（待つなら `-W`）で起こし、
  環境にある設定の変数を渡す。`VN_APP_RUN=0`、ビルドの失敗、`open` の失敗のときは `VN_APP=direct` で直接実行に落ちる。
- `rec-start.sh` と `lib/rec-shots-start.sh` は `VN_APP` が無ければ自分をこの下で exec し直す。`shots-target.sh`、
  `setup` の音の試し録り、`doctor` は `win-list`・`rec-tap --probe`・System Events の確認をこれ経由で動かす。
  `doctor` の「Terminal から動かせ」の関門（15 節）は無くし、代わりにアプリが要る。`lib/config-lib.sh` の
  `vn_perm_app` が、権限のメッセージすべてで「voice-notes」と名指しする（アプリが使えないときだけ端末の名前）。
- Terminal は、人が見るもののために残す。録音のウィンドウ、ウィザード、`doctor`、ウィンドウの選択。

変更後の実測: アプリ経由で起こした `win-list` と System Events の確認は `responsible={identifier=local.voice-notes.helper}`。
`tests/sh/app-run.sh` がビルド・実行ファイル・ラッパーの切り替えを確かめる。他のテストはすべて `VN_APP_RUN=0` を
置き、本物のアプリを起こさない。ad-hoc 署名はバイナリのハッシュで識別するので、作り直すと権限をもう一度聞かれる。
1 人が自分の Mac で動かす道具なので受け入れ、`--if-needed` がソースの変更時だけ作り直す理由でもある。
やっていないこと: `bin/teams-windows.sh` は osascript を直接呼ぶままで、確かめているのは端末の権限で、ヘルパーの
権限ではない。

追補（2026-12-10）: マージ後、ヘルパーが「画面収録」「アクセシビリティ」の一覧に一度も現れず、ON にするものが無かった。
macOS がアプリをその一覧に載せるのは、正式な API で要求したときだけで、権限が無くて失敗した `screencapture` や
`osascript` は痕跡を残さない。`win-list --request-access [screen] [accessibility]` が `CGRequestScreenCaptureAccess` と
プロンプト付きの `AXIsProcessTrustedWithOptions` を呼ぶようにし、`doctor` は確認が ❌ のとき、ウィザードは会議名を ON に
したとき、監視は最初に撮れなかったときに、いずれもヘルパー経由でこれを呼ぶ。載る項目は voice-notes になる。それまでは
一覧の ＋ にバンドルのパスを入れるのが唯一の入口だった。

## 26. SwiftBar を自前のメニューバーのアプリに置き換える（2026-12-11、issue #17）

25 節で権限は `bin/voice-notes.app` に移ったが、それを操作するメニューは別のアプリのものとして残った。SwiftBar の
役目は小さい。`swiftbar/recording.2s.sh` を 2 秒ごとに実行し、出力を描き、クリックされたコマンドを実行するだけだった。
一方で、入れるには cask、プラグインフォルダの `defaults write`、そのフォルダへの symlink、System Events で足す
ログイン項目が要った。要望（[issue #17](https://github.com/vtakaj/voice-notes/issues/17)）は、この役目を自前で行うこと。

- `lib/menubar.swift` → `bin/voice-notes-menu.app`（bundle id `local.voice-notes.menu`、ad-hoc 署名、`LSUIElement`、
  Terminal を操作するための Apple Events の用途説明）。`NSStatusItem` の表示がスクリプトの 1 行目で、残りから `NSMenu` を
  組み立てる。`lib/menubar-build.sh` が作る（`install.sh`、`voice-notes update`、`voice-notes menubar start` が
  `--if-needed` で呼ぶ）。バンドルは `.gitignore` に入れた。
- **メニューのスクリプトは場所を変えず、SwiftBar の行の書式のままにした。** 代わりの案は、メニューを Swift で書き直すこと
  だった。そうすると、メニューの文言が `tests/sh/install-swiftbar-menu.sh` で確かめられなくなり、状態ファイルの読み取りも
  すべて Swift に移る。アプリが読むのはスクリプトが使っているものだけ。`--` の階層、区切り線、`bash`・`param1`…・
  `refresh`・`checked`・`href`・`color`・`font`・`size`。スクリプトは SwiftBar の下でも動くので、既存のインストールは
  持ち主が切り替えるまでそのまま使える。
- **録音ヘルパーの動作の 1 つにせず、2 つ目のバンドルにした。** 1 つにすればメニューと権限が同じ名前になるが、ad-hoc 署名は
  バンドルをハッシュで識別するので、メニューを直すたびに macOS がマイクの権限をもう一度聞く。
- **ログイン項目ではなく LaunchAgent にした。** `voice-notes menubar start|stop|restart|status`（`lib/cli/menubar.sh`）が
  `~/Library/LaunchAgents/local.voice-notes.menu.plist` を書き、`launchctl bootstrap` で読み込む。シェルから書けて、
  確かめられて、消せる。テストでは `launchctl` をスタブにできる。`KeepAlive` は、異常終了の後にはアプリを起こし直すが、
  「メニューバーの voice-notes を終了」の後には起こし直さない。代わりの案は `SMAppService` で、これは試していない。
- **切り替え。** `menubar start` は、このリポジトリを指す SwiftBar のプラグインの symlink を消してからアプリを起動する。
  メニューが 2 つあると、自動録音の判断が両方で動くため。`voice-notes update` はアプリをビルドし、その symlink が
  まだあれば切り替え方を知らせる。自分では切り替えない。`doctor` は残っているプラグインを警告する。SwiftBar 自体は
  アンインストールしない。
- `install.sh` は SwiftBar を入れず、設定もしない（Brewfile に cask は無くなった）。ウィザードの最後の手順の質問は
  2 つから 1 つになった。`uninstall.sh` はエージェントの読み込みを外し、plist を消す。

確かめたこと: `tests/sh/menubar.sh`（ビルド、`--dump` を通した解釈（実際のスクリプトの出力を含む）、スタブの
`launchctl` に対する CLI）。作者の Mac（macOS 27.2）で、確認用のメニューのスクリプトを使って確かめたこと:
メニューバーの表示とその色・フォント、2 秒ごとの更新、メニューが開くこと。実機で確かめていないこと: 項目のクリック、
本物の `launchctl` に対する `voice-notes menubar start`、アプリの名前で出る Terminal へのオートメーションのダイアログ。
していないこと: Terminal を経由する回り道は変えていない（このアプリから始めた録音がマイクの権限を直接取れるかは
試していない）。

この変更では、フォルダの名前は `swiftbar/` のままにした。2026-12-12 に、スクリプトを `swiftbar/recording.2s.sh` から
`menu/recording.sh` へ移した。これより前の節は、書いた時点のパスのままにしてある。`voice-notes update` はアプリを
作り直し、動いていれば出し直すので、LaunchAgent は新しいパスで書き直される。以前の SwiftBar のプラグインの symlink は
切れたリンクになるため、`vn_swiftbar_links` と `uninstall.sh` は、移す前のパスを指すリンクも対象にする。
