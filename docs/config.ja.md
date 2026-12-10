# 設定の一覧

voice-notes のすべての設定変数。一次情報はリポジトリの `config.sh`（既定値と説明のコメント）で、この表はそこから起こした。
食い違ったら `config.sh` が正しい。

## 値の決まり方

強い順に次の 3 つ。

1. **環境変数** … その場かぎりの上書き。`SUM_MODEL=qwen2.5:7b voice-notes process ~/recordings/20261120-140034`
2. **ユーザー設定ファイル** … `~/.config/voice-notes/config.sh`（`voice-notes config path` で場所が分かる）。
   `voice-notes config set KEY VALUE` が書く。手で編集してもよい（`voice-notes config edit`）
3. **リポジトリの `config.sh` の既定値**。このファイルは直さない（`voice-notes update` で上書きされる）

```sh
voice-notes config list              # 主な設定の値と出どころ（環境変数／ユーザー設定／既定）
voice-notes config set SUM_TEMPLATE oneonone
voice-notes config unset SUM_TEMPLATE   # 既定値に戻す
```

- ユーザー設定ファイルの行の形は `KEY=value` / `KEY="value"` / `export KEY=value` / `# コメント`。値の先頭の `~` と `$HOME` は展開する。それ以外の展開はしない
- ユーザー設定ファイルの値は、まだ値の無い変数（空の環境変数も含む）にだけ入る
- `config set` は API キー（名前に `API_KEY` `TOKEN` `SECRET` `PASSWORD` を含む変数）と `VN_CONFIG_DIR` `ROOT` `DATA` `LIB` `PATH` `HOME` を書かない。API キーは `voice-notes setup` がキーチェーンに保存する

## 置き場所

| 変数 | 既定 | 意味 |
|---|---|---|
| `VN_CONFIG_DIR` | `~/.config/voice-notes`（`$XDG_CONFIG_HOME` があれば `$XDG_CONFIG_HOME/voice-notes`） | ユーザー設定・データの置き場所。**環境変数でだけ**変えられる（ユーザー設定ファイルには書けない） |
| `VN_USER_DATA` | `$VN_CONFIG_DIR` | 辞書（terms.tsv など）・`profile.txt`・`templates/` の置き場所。読むときはここ → リポジトリの `data/` の順に探す。ユーザー設定ファイルにも書ける |
| `VAULT` | （空） | ノートの置き場所。`OUTPUT_TARGET=obsidian` なら Obsidian の vault、`folder` ならただのフォルダ。空のままだと録音の処理は「voice-notes setup を実行してください」と言って止まる |
| `REC_DIR` | `~/recordings` | 録音した wav の置き場所。ディレクトリ名を変えるなら `REC_PROC_PATTERN` も直す（[usage.md の既知の問題 3](usage.md#3-rec_dir-を変えると野良プロセスの検出が外れる)） |
| `REC_PROC_PATTERN` | `(rec-audio\|rec-tap\|ffmpeg.*avfoundation).*recordings/` | 止め損ねた録音プロセスを探すパターン（`pgrep -f`） |

## ノートの書き方（出力）

| 変数 | 既定 | 意味 |
|---|---|---|
| `OUTPUT_TARGET` | `obsidian` | `obsidian`（`[[リンク]]` で書き、`obsidian://` で開く）/ `folder`（相対リンクで書き、`open` で開く） |
| `OUTPUT_LAYOUT` | `daily` | `daily`（日付ノートに会議ごとの節を追記）/ `meeting`（会議ごとに 1 ファイル） |
| `OUTPUT_TRANSCRIPT` | `1` | 全文文字起こしを別ファイルに残す。`0` なら要約だけ（画面のスクショは要約のノートに入る） |
| `NOTES_DAILY_DIR` | `daily_notes` | `$VAULT` の下の日付ノートのフォルダ名（`OUTPUT_LAYOUT=daily`） |
| `NOTES_MEETING_DIR` | `meetings` | 会議ごとのノートのフォルダ名（`OUTPUT_LAYOUT=meeting`） |
| `NOTES_TRANSCRIPT_DIR` | `transcripts` | 全文文字起こしのフォルダ名 |

出力の形は 4 通り（target × layout）。

| | `daily` | `meeting` |
|---|---|---|
| 要約 | `$VAULT/daily_notes/YYYY-MM-DD.md` に `## 🎙️ タイトル HH:MM〜HH:MM` の節を追記 | `$VAULT/meetings/YYYY-MM-DD_HHMM_タイトル.md` を新規作成（フロントマターに date・time・title・tags） |
| 全文文字起こし | `$VAULT/transcripts/YYYY-MM-DD_HHMM_タイトル.md` | 同じ |
| リンク | `obsidian`: `[[名前]]` / `folder`: `[名前](相対パス)` | `obsidian`: `[[transcripts/名前]]` のように vault からのパス / `folder`: 相対パス |

## 録音

| 変数 | 既定 | 意味 |
|---|---|---|
| `MIC_NAME` | （空） | 自分の声を録るマイク。`ffmpeg -f avfoundation -list_devices true -i ""` に出る名前と一致させる。空なら入力一覧から `Built-in` / `内蔵` / `MacBook` を含む最初の入力（内蔵マイク）を使う |
| `SYS_CAPTURE` | `tap` | 相手の声（Mac が鳴らす音）の録り方。`tap`（Core Audio のプロセスタップ。追加インストール不要。出力デバイスを切り替えない）/ `blackhole`（従来の方法。BlackHole と複数出力装置が要る。録音中だけ出力を切り替える）/ `off`（録らない。対面の会議だけの人向け） |
| `SYS_NAME` | `BlackHole 2ch` | 相手の声の入力デバイス名（`SYS_CAPTURE=blackhole` のとき） |
| `REC_TAP_ENGINE` | `tap` | `bin/rec-tap` の方式。`tap`（プロセスタップ。「システムオーディオの録音」の許可）/ `sck`（ScreenCaptureKit。「画面収録」の許可）。ふだんは設定しない（タップの許可が無ければ `rec-start.sh` が自動で `sck` を試す） |
| `REC_TAP_APPS` | （空） | 空白区切りの bundle id。指定があれば、そのアプリの音だけを録る（空は Mac の音すべて） |
| `REC_MIC` | `1` | 自分のマイクを録るか。`0` で相手の声（Mac が鳴らす音）だけを録り、「自分」の行を書かない。1 回だけならメニューの「🔴 録音開始（マイクなし）」か `voice-notes start --no-mic` |
| `REC_ENGINE` | `rec-audio` | マイクを録るプログラム。`rec-audio`（`lib/rec-audio.swift`）/ `ffmpeg`（録音の 10〜12% が欠落するので保険）。rec-audio のビルドや起動に失敗すると自動で ffmpeg に切り替わる |
| `VN_APP_RUN` | `1` | `0` で、録音プログラムを録音ヘルパー `bin/voice-notes.app` の下ではなく直接動かす。権限はコマンドを起こしたものに対して判定される（テストが使う） |
| `ADECLICK` | `1` | クリックノイズの除去 |

## 文字起こし

| 変数 | 既定 | 意味 |
|---|---|---|
| `ASR_ENGINE` | `apple` | `apple`（macOS 26 以降の音声認識。幻聴と暴走が起きず数秒で終わるが、発言を落とすことがある）/ `whisper`（whisper.cpp。**上級**。インストーラは入れない）。`apple` が失敗したとき、`whisper-cli` があれば whisper に切り替え、無ければ通知して止める（録音ファイルは残す） |
| `ASR_LANG` | `ja` | 文字起こしの言語。`apple` はロケールに変換する（ja→ja-JP、en→en-US）。1 言語しか指定できず、日英混在だと指定しなかった側が崩れる。`auto` は録音ごとに `ja` か `en` を選ぶ: まず会議名（下の `*_TITLES` の 2 つ）、決まらなければ `apple` では `ja` で一度仮認識して英字の割合で決める（`lib/detect-lang.py`）。`whisper` には `auto` をそのまま `-l` に渡し、whisper 自身の判定に任せる。`SUM_LANG` は結果に追従する |
| `ASR_LANG_EN_TITLES` | `English\|英語` | `ASR_LANG=auto` のとき、会議名がこの正規表現（大文字小文字を区別しない）に当たれば英語で文字起こしする。空にすると規則を切る |
| `ASR_LANG_JA_TITLES` | `日本語\|Japanese` | 同じく日本語 |
| `ASR_LANG_AUTO_LATIN` | `0.4` | `ASR_LANG=auto` かつ `apple` のとき、`ja` での仮認識の英字の割合がこれ以上なら英語の会議と見る。英語の会議は 0.9 前後、英語の用語が混ざる日本語の会議は 0.1〜0.2 |

### whisper を使う人向け（上級）

| 変数 | 既定 | 意味 |
|---|---|---|
| `WHISPER_MODEL` | `~/whisper-models/ggml-large-v3-turbo.bin` | whisper.cpp のモデル（1.5GB） |
| `VAD` | `0` | 無音区間のスキップ。ON にすると**話者の並び順が壊れる** |
| `VAD_MODEL` | `~/whisper-models/ggml-silero-v5.1.2.bin` | VAD のモデル |
| `WPROMPT` | `0` | 語彙ヒントの初期プロンプト（`vocab.txt` から作る）。ON にすると **whisper が暴走することがある** |

## 要約 AI

| 変数 | 既定 | 意味 |
|---|---|---|
| `SUM_PROVIDER` | `ollama` | `ollama`（この Mac の Ollama。文字起こしは外へ出ない）/ `anthropic`（Claude の API）/ `openai`（OpenAI の API か、OpenAI 互換のサーバ）。**API を選ぶと文字起こしの全文が API へ送られる** |
| `SUM_MODEL` | provider ごと | ollama `gemma4:latest` / anthropic `claude-sonnet-5-5` / openai `gpt-5.5` |
| `SUM_BASE_URL` | provider ごと | ollama `http://localhost:11434` / anthropic `https://api.anthropic.com` / openai `https://api.openai.com/v1`。LM Studio など OpenAI 互換のサーバはここを変える（Azure OpenAI は対象外） |
| `VN_API_KEY` | （なし） | どの provider にも使う API キー。**環境変数でだけ渡す**（ファイルに書かない）。探す順は `VN_API_KEY` → `ANTHROPIC_API_KEY` / `OPENAI_API_KEY` → macOS のキーチェーン（service `voice-notes`、account = provider 名。`voice-notes setup` が保存する） |
| `SUM_TEMPLATE` | `minutes` | 要約テンプレート。名前（`$VN_USER_DATA/templates/<名前>.md` → `data/templates/<名前>.md` の順に探す）か、`.md` へのパス。一覧は `voice-notes templates list` |
| `PROFILE_FILE` | `$VN_USER_DATA/profile.txt` | 業種・役割の文（自由文）。テンプレートの `{{PROFILE}}` に入る。`voice-notes profiles use 名前` で作れる |
| `SUM_LANG` | `$ASR_LANG` | 要約・タイトル・タグの指示・推敲の言語。`ja` か `en`。未設定なら `ASR_LANG` に従い、それ以外（whisper の `auto`、他の言語）は `ja` と読む。`en` のときは、探すものすべてで英語版を先に見る: テンプレートは `<名前>.en.md`、プロファイルのプリセットは `<名前>.en.txt`、`PROFILE_FILE` の隣の `profile.en.txt`、`data/polish-prompt.en.txt`。[英語の会議](usage.ja.md#英語の会議) を参照 |
| `SUM_RETRIES` | `3` | 要約の作り直しの上限 |
| `SUM_CTX` | 自動 | コンテキスト長（ollama のときだけ）。既定では文字起こしの長さから決める |
| `LLM_TIMEOUT` | 600 秒（ollama の要約は 3600 秒） | LLM の応答を待つ秒数 |

## 推敲

| 変数 | 既定 | 意味 |
|---|---|---|
| `POLISH` | `off` | `off`（推敲しない）/ `api`（`SUM_PROVIDER` の LLM で `data/polish-prompt.txt` の指示に沿って整える）/ `claude-cli`（Claude Code の `/yomiyasu` スキルで整える。Claude Code とスキルが要る。要約の本文を Anthropic に送る）。`0`/`none` は off、`1`/`yomiyasu` は claude-cli と読む |
| `POLISH_MODEL` | `$SUM_MODEL` | `POLISH=api` のモデル |
| `YOMIYASU` | （互換の旧名） | 旧設定。`POLISH` が無いときだけ読む（`1` → `claude-cli`、`0` → `off`）。新しく書くなら `POLISH` |
| `YOMIYASU_MODEL` | `sonnet` | `POLISH=claude-cli` に使う Claude のモデル |
| `YOMIYASU_TIMEOUT` | `900` | `POLISH=claude-cli` の打ち切り秒数。超えたら推敲前の要約を使う |

推敲がどの理由で失敗しても（コマンドが無い・時間切れ・検証に落ちた）、推敲前の要約をそのまま使う。

## 話者分離

| 変数 | 既定 | 意味 |
|---|---|---|
| `DIARIZE` | `1` | 相手側を声で分けて「相手A」「相手B」…と書く（pyannote）。準備（`bin/setup-diarize.sh`）が無ければ飛ばして「相手」のまま。`0` で止める |
| `DIARIZE_PY` | `~/.cache/voice-notes/pyannote-venv/bin/python` | pyannote の入った Python（`bin/setup-diarize.sh` が作る。約 1GB） |
| `DIARIZE_DEVICE` | `auto` | 計算装置。`auto` は Mac の GPU（MPS）があれば使う。`mps` / `cpu` |
| `DIARIZE_MIC` | `auto` | mic 側も声で分けて「話者A」「話者B」…と書く（対面の会議向け）。`auto` は相手側が無音で飛ばされた録音にだけ掛ける。`1` で常に、`0` で掛けない |
| `HF_HUB_CACHE` | `~/.cache/voice-notes/hf` | pyannote のモデルの置き場所 |
| `SPEAKERS_DIR` | `$VN_CONFIG_DIR/speakers` | 録音ごとの話者の声の特徴（`<録音ID>.json`） |
| `VOICES_FILE` | `$VN_USER_DATA/voices.json` | 名前付きで覚えた声。`bin/name-speakers.sh` が溜める（生体情報なので git に入れない） |
| `VOICE_MATCH_MIN` | `0.7` | 覚えた声と「同じ人」とみなす類似度（コサイン）の下限。実測では同じ人が 0.67〜0.91、別の人が最大 0.68 |
| `VOICE_MATCH_MARGIN` | `0.1` | いちばん似た人と 2 番目との差がこれ未満なら名前を付けない |

## 漏れ込みの除去

| 変数 | 既定 | 意味 |
|---|---|---|
| `BLEED_DEDUP` | `auto` | スピーカーで聞いてマイクに入った相手の声を「自分」から落とす。`auto` は録音開始時の出力デバイス名が `BLEED_OUTPUTS` に合う録音だけ。`1` で常に、`0` で掛けない |
| `BLEED_OUTPUTS` | `スピーカー\|Mac と BlackHole` | 漏れ込みがあるとみなす出力デバイス名（`grep -E`） |

## タグ

| 変数 | 既定 | 意味 |
|---|---|---|
| `TAG_BASE` | `文字起こし` | すべての文字起こしノートに付けるタグ |
| `TAG_LLM` | `1` | タグを LLM にも選ばせる。`0` にするとキーワードが出てきたタグだけ付ける |
| `TAG_MAX` | `3` | LLM が選べるタグの上限。キーワードで付く分は数えない |

## 自動録音

| 変数 | 既定 | 意味 |
|---|---|---|
| `AUTO_REC_APPS` | `com.microsoft.teams2` | 自動録音の対象アプリ（bundle id、空白区切り）。Zoom は `us.zoom.xos`。調べ方: `osascript -e 'id of app "Microsoft Teams"'` |
| `AUTO_REC_STOP_GRACE` | `20` | 対象アプリがマイクを手放してから録音を止めるまでの秒数 |
| `AUTO_REC_FLAG` | `$VN_CONFIG_DIR/auto-rec` | 自動録音 ON の印（再起動後も残る） |
| `MIC_WATCH_STATE` / `MIC_WATCH_PID` / `MIC_WATCH_LOG` | `/tmp/mic-watch-state` / `-pid` / `.log` | マイク監視の状態・PID・ログ |
| `REC_AUTO_MARK` | `/tmp/rec-auto` | いまの録音を自動で始めた印。自動停止はこれがある録音にだけ働く |

## 会議名の取得

| 変数 | 既定 | 意味 |
|---|---|---|
| `MEETING_TITLE` | `1` | 録音開始時に Teams の会議名を読んで見出しに使う。`0` で止める（アクセシビリティの権限が不要になる） |
| `MEETING_TITLE_RETRY_SEC` | `15` | 開始時に取れなかったとき、録音中に読み直す間隔（秒） |
| `MEETING_TITLE_RETRY_MAX` | `900` | 読み直しを諦めるまでの秒数 |
| `MEETING_TITLE_LOG` | `/tmp/rec-meeting-title.log` | 何が読めてどう判断したかの記録 |
| `TEAMS_MAIN_PAGES` | `アクティビティ チャット チーム …` | 会議ではないと見なす Teams の画面名（空白区切り。表示言語に合わせて足す） |
| `TEAMS_TITLE_PREFIXES` | `会議への参加` | 会議名の前に付く画面の名前。落として会議名だけにする（空白区切り） |

## 古い録音の片付け

| 変数 | 既定 | 意味 |
|---|---|---|
| `REC_KEEP_DAYS` | `7` | 文字起こし済みの録音（wav）を何日残すか。`0` で自動の片付けを止める |
| `REC_KEEP_DAYS_UNPROCESSED` | `60` | 文字起こしが無い録音を何日残すか |
| `REC_CLEANUP_LOG` | `$VN_CONFIG_DIR/cleanup.log` | 何をいつ消したかの記録 |
| `REC_CLEANUP_LAST` | `$VN_CONFIG_DIR/cleanup-last` | 前回の片付けの日時と結果 |

## 録音中のスクリーンショット

| 変数 | 既定 | 意味 |
|---|---|---|
| `SHOTS` | `auto` | `auto`＝メニューの「📸 画面のスクショ」の ON/OFF（印 `SHOTS_FLAG`）に従う。`1`/`0` で強制 |
| `SHOTS_FLAG` | `$VN_CONFIG_DIR/shots` | スクショ ON の印 |
| `SHOT_TARGET` | `front` | `front`＝いちばん手前のウィンドウ 1 枚（自分が共有しているときも撮れる）/ `meeting`＝Teams の会議ウィンドウだけ（自分の共有は写らない）/ `screen`＝メインディスプレイ全体（メニューバーは切り落とす）/ `window`＝自分で選んだウィンドウ 1 枚（下の `SHOT_WINDOW_*` の 3 つ）。メニューの「撮る対象」か `bin/shots-target.sh` で選ぶ。録音中に変えると次の撮影から効く |
| `SHOT_WINDOW_APP` / `SHOT_WINDOW_TITLE` / `SHOT_WINDOW_ID` | （空） | `SHOT_TARGET=window` で撮るウィンドウ。持ち主のアプリ名・ウィンドウのタイトル・選んだ時点の `CGWindowID`。`bin/shots-target.sh window <id>` が 3 つまとめて書く。監視は id → 同じアプリの同じタイトル → 同じアプリの手前のウィンドウ の順に探す |
| `SHOT_INTERVAL` | `30` | 自動で撮る間隔（秒）。`0` で自動は止め、手動と ⌘⇧ のスクショだけ集める |
| `SHOT_SIMILAR` | `0.80` | 前回残した画面とこれ以上似ていれば（SSIM）残さない。実測: 参加者の映像の揺れ 0.84〜0.90、資料の切り替わり 0.65〜0.76 |
| `SHOT_MAX` | `60` | 1 回の録音で自動で残す上限 |
| `SHOT_NATIVE_DIR` | （`defaults` から） | ⌘⇧3/4 のスクショの保存先。空なら macOS の設定から読む（既定 ~/Desktop） |
| `SHOT_DESCRIBE` | `0` | スクショの内容を LLM に書き出させて要約に混ぜる。1 枚 10〜30 秒かかる。API の provider なら画像も送られる |
| `SHOT_PROVIDER` | `$SUM_PROVIDER` | 画像の説明に使う provider |
| `SHOT_MODEL` | provider が要約と同じなら `$SUM_MODEL`、違えばその provider の既定 | 画像入力に対応したモデル |
| `SHOT_BASE_URL` | provider が要約と同じなら `$SUM_BASE_URL`、違えばその provider の既定 | 画像の説明の接続先 |
| `SHOT_DESCRIBE_PX` | `1280` | 説明に渡す前に縮める長辺のピクセル数 |
| `SHOTS_VAULT_DIR` | `$VAULT/media/voice-notes` | ノートに埋め込む画像の置き場所（`<録音ID>/` の下） |
| `SHOT_NOW_FLAG` / `SHOTS_PID` / `SHOTS_LOG` | `/tmp/rec-shot-now` / `/tmp/rec-shots-pid` / `/tmp/rec-shots.log` | 手動撮影の合図・監視の PID・ログ |

## その他（テストや調べもの用）

| 変数 | 既定 | 意味 |
|---|---|---|
| `VN_NOTIFY` | `1` | `0` で通知を出さない（テスト用） |
| `VN_APP_BUNDLE` | リポジトリの `bin/voice-notes.app` | 録音ヘルパーのアプリを作り、起こす場所。**環境変数でだけ** |
| `VN_APP_OPEN` | `/usr/bin/open` | ヘルパーを起こすコマンド（テストはスタブに差し替える）。**環境変数でだけ** |
| `VN_OSASCRIPT` | `/usr/bin/osascript` | `doctor` がアクセシビリティの確認に使うコマンド（テストはスタブに差し替える）。**環境変数でだけ** |
| `REC_PROCESS_LOCK` | `/tmp/rec-process.lock` | 処理中の印。停止処理が重なったとき、後の処理はこれが消えるまで待つ |
| `LOCK_WAIT_MAX` | `5400` | ↑を待つ上限（秒） |

## 一時的に変える例

```sh
VAD=1 voice-notes stop                    # 一時的に VAD を有効にする
SUM_MODEL=qwen2.5:7b voice-notes stop
POLISH=off voice-notes stop               # 推敲を飛ばす
BLEED_DEDUP=0 voice-notes stop            # スピーカーで聞いていても、漏れ込みの除去を掛けない
DIARIZE=0 voice-notes stop                # 相手を分けず、全員「相手」にする
ASR_LANG=en voice-notes process ~/recordings/20261120-140034   # 英語の会議を処理し直す（SUM_LANG も追従し、要約も英語になる）
```
