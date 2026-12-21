# スクリプト一覧

スクリプトごとの役割とオプション。ふだんの使い方は [usage.ja.md](usage.md)、変数は [config.ja.md](config.md)、
なぜそう作ったかは [architecture.ja.md](architecture.md) にある。

パスはリポジトリからの相対（`install.sh` の後なら `~/.local/share/voice-notes`）。
`lib/` の下は他から呼ばれるもので、手で動かすのは 1 段だけ試すときだけ。

## `voice-notes` コマンド

入口は `bin/voice-notes`。`install.sh` が `~/.local/bin/voice-notes` に symlink を張る。
サブコマンドの中身は `lib/cli/<名前>.sh` にあり、同じシェルで読み込むので `config.sh` の変数と関数がそのまま使える。

| コマンド | 何をするか |
|---|---|
| `voice-notes setup [--defaults]` | 初期設定ウィザード。何度でも実行でき、今の値を既定にする |
| `voice-notes setup --only llm[,audio…]` | 一部の手順だけ（`output`・`audio`・`profile`・`llm`・`polish`・`template`・`options`・`dictionary`・`finish`） |
| `voice-notes doctor [--report [ファイル]]` | 依存・権限・デバイス・要約 AI・テンプレートを確かめる |
| `voice-notes config list \| get KEY \| set KEY VALUE \| unset KEY \| edit \| path` | ユーザー設定を見る・変える |
| `voice-notes templates list [--names] \| show NAME \| new NAME [--from BASE] \| check NAME` | 要約テンプレート |
| `voice-notes profiles list [--names] \| show NAME \| use NAME` | 業種・役割のプリセット（`use` は `profile.txt` に写す） |
| `voice-notes start [--no-mic]` | 録音を始める |
| `voice-notes stop` | 録音を止めて、文字起こしと要約を作る |
| `voice-notes menubar start \| stop \| restart \| status` | メニューバーに 🎙️ を出してログイン後も出るようにする・消す・出ているかを確かめる |
| `voice-notes process <録音>` | 録音を処理し直す |
| `voice-notes update` | `git pull --ff-only` のあと swift の補助プログラムとメニューバーのアプリを作り直す（出ていれば出し直す） |
| `voice-notes migrate [--dry-run]` | リポジトリの `data/` にある辞書を `~/.config/voice-notes/` へ移す |
| `voice-notes uninstall` | `uninstall.sh` を呼ぶ |
| `voice-notes version` | `git describe`（タグが無ければ短い SHA） |
| `voice-notes help` | コマンドの一覧 |

**`doctor`** は 1 行ずつ結果を出す。✅ そろっている／⚠️ 動くが一部が使えない・確かめられない／❌ 直さないと動かない。
直し方は `→` の行に添える。終了コードは常に 0 なので、結果は出力で見る。
録音ヘルパー（`bin/voice-notes.app`）の権限（マイク・アクセシビリティ・画面収録）は macOS から直接は読めないので、前回の録音のログや
ヘルパー経由で実際に触ってみた結果から間接的に判断し、確定できないものは「未確認」と出す。
アクセシビリティか画面収録が無いと分かったときは、ヘルパー経由で許可を要求し（`win-list --request-access`）、voice-notes が
システム設定の一覧にスイッチ OFF で載るようにして、`→` の行でそう伝える。テストでは `VN_OSASCRIPT` が `/usr/bin/osascript` の代わりになる。
`--report` は「診断結果」「設定の一覧（API キーの値は伏せる）」「`/tmp/rec-*.log` の末尾 200 行」**だけ**を
1 つの txt にまとめる（問い合わせ用）。ファイル名を省くとデスクトップ（無ければ `~/.config/voice-notes/`）に
`voice-notes-report-日時.txt` を作る。

**`config`** は API キーをファイルに書かない（`voice-notes setup` が macOS のキーチェーンに保存する）。
`config list` は値と、その出どころ（環境変数／ユーザー設定／既定）を出す。

**`templates`** は名前を `$VN_USER_DATA/templates/<名前>.md` → `data/templates/<名前>.md` の順に探す。
同じ名前ならユーザーのものが勝つ。`check` はフロントマターを検証する。

**`menubar`** は、メニューバーのアプリ `bin/voice-notes-menu.app` を LaunchAgent
（`~/Library/LaunchAgents/local.voice-notes.menu.plist`）で管理する。`start` は必要ならアプリを作り、このリポジトリを指す
以前の SwiftBar のプラグインの symlink を外し（メニューが 2 つあると、自動録音の判断が両方で動く）、plist を書いて
`launchctl bootstrap` で読み込む。以後はログインのたびに起動し、異常終了すれば起こし直される。`stop` は読み込みを外して
plist を消す。`status` の終了コードは、動いていれば 0、いなければ 1。
`VN_LAUNCHCTL`・`VN_LAUNCH_AGENTS`・`VN_MENU_BUNDLE`・`VN_MENU_ID` は、テスト用に `launchctl`、LaunchAgents のフォルダ、
バンドルの場所、ラベルを差し替える。アプリの標準エラーは `~/.config/voice-notes/menubar.log` に出る。

**`update`** は `git status --porcelain` が空でなければ何もせずに止まるので、手で直した変更を失わない。
失敗したら、更新前の SHA と戻し方を表示する。

**`migrate`** はコピー → `cmp` で一致を確かめる → 元を消す、の順なので、途中で失敗しても元は残る。
移し先に同じ名前があれば `<名前>.bak` に退避する。移す前でも各スクリプトは `$VN_USER_DATA` → `data/` の順に
探すので、どちらにあっても動く。

## 録音と処理

### `bin/rec-start.sh`

```sh
bin/rec-start.sh            # マイクと相手の声の両方を録る
bin/rec-start.sh --no-mic   # 相手の声だけを録る（REC_MIC=0 と同じ）
```

デバイスごとに 1 プロセスで録り、`$REC_DIR/YYYYmmdd-HHMMSS_{mic,sys}.wav` を書く。
あわせて `<BASE>_out.txt`（録音開始時の出力デバイス名。漏れ込みの除去を掛けるかの判断に使う）と、
読めたときは `<BASE>_title.txt`（会議名）を残す。

`--no-mic` は聞くだけの会議や、ミュート中の独り言を残したくないとき用。Teams のミュートは Teams が送らなく
するだけで、この録音はマイクのデバイスを直接開いている。

相手の声の録り方は `SYS_CAPTURE` に従う。`tap`（Core Audio のプロセスタップ。既定。BlackHole も出力の切り替えも
要らない）、`blackhole`（録音中だけ出力を複数出力装置に切り替える）、`off`。
`tap` が使えなければ ScreenCaptureKit → BlackHole → マイクだけ、の順に落ちる。録音を諦めることはない。
デバイスも同じで、設定のマイクが見つからなくても録れるものだけで始める。会議を丸ごと失うほうが、
マイク名が違う録音より困るため。

### `bin/rec-stop.sh`

録音プロセス 2 つに SIGINT を送り（WAV のヘッダを正しく書かせる）、各レコーダーの終了報告（録れた長さと、
無音で埋めた欠落）をログに残し、出力を切り替えていたなら戻し、`bin/process-audio.sh` を呼ぶ。

### `bin/process-audio.sh`

```sh
bin/process-audio.sh ~/recordings/20261021-130000
ASR_ENGINE=whisper bin/process-audio.sh ~/recordings/20261021-130000   # whisper で取り直して比べる
ASR_LANG=en        bin/process-audio.sh ~/recordings/20261120-140034   # 英語中心の会議（要約も英語）
ASR_LANG=auto      bin/process-audio.sh ~/recordings/20261120-140034   # 会議名、無ければ仮認識で ja / en を決める
SUM_TEMPLATE=oneonone bin/process-audio.sh ~/recordings/20261120-140034
SHOT_DESCRIBE=1    bin/process-audio.sh ~/recordings/20261021-130000   # 画面の中身も書き出す
```

文字起こし → 話者分離 → 統合 → 補正 → 要約 → 推敲 → タグ → ノートの書き出し。
2 つを同時に走らせない。作業ファイル（`/tmp/rec-seg-*.tsv` など）を共用しているので、`/tmp/rec-process.lock` で
前の処理を待ち、持ち主が死んでいれば引き取る。

ノートの日付は録音の**ファイル名**から取る。日をまたいだ録音は開始日側のノートに入り、後日まとめ直しても
正しい日付になる。

### `bin/rec-stop-bg.sh`

メニューバー用。停止と処理をバックグラウンドで走らせてすぐ戻るので、文字起こしと要約にかかる数分のあいだ
メニューが固まらない。ログは上書きではなく追記する（会議が続けて終わると停止処理が 2 つ走るため）。

### `bin/rec-start-term.sh`

```sh
bin/rec-start-term.sh                              # rec-start.sh を動かす
bin/rec-start-term.sh <スクリプト> [引数…]          # 別のスクリプトを同じ Terminal ウィンドウで動かす
bin/rec-start-term.sh --front <コマンド> [引数…]    # Terminal を前面にも出す
```

メニューバー用。出力が見えるように Terminal のウィンドウで起こす。macOS 27.2.1 までは、このウィンドウが
録音にマイク権限を与える場所でもあった（Terminal が責任プロセス）。今は権限は `bin/voice-notes.app` に付き
（`rec-start.sh` が自分をその下で実行し直す。後述の `lib/app-run.sh`）、Terminal は表示だけを担う。
ウィンドウは 1 枚を使い回す（id を覚えておく）。
`--front` はウィザードと診断のように、利用者が見て入力するもの用。録音には付けない（自動録音が会議中に
Terminal を前へ出さないため）。

## 保守

### `bin/cleanup-recordings.sh`

```sh
bin/cleanup-recordings.sh             # 消す
bin/cleanup-recordings.sh --dry-run   # 何を消すかを出すだけ
```

文字起こし済みで `REC_KEEP_DAYS` 日より前の録音と、文字起こしが無く `REC_KEEP_DAYS_UNPROCESSED` 日より前の
録音を消す。「いつの録音か」はファイル名で見る。更新時刻だとコピーや処理し直しでずれるため。
触るのは `$REC_DIR` 直下の `YYYYmmdd-HHMMSS{,_mic,_sys,_clean}.wav` と、その録音の `_out.txt` / `_title.txt` /
`_shots/` だけ。サブフォルダや別名のファイル、録音中のファイルには触らない。
ふだんはメニューバーのスクリプトが 1 日 1 回これを裏で呼ぶ。

### `bin/dedup-notes.sh`

```sh
bin/dedup-notes.sh                          # プレビューのみ
bin/dedup-notes.sh --apply                  # 書き換える（事前にバックアップを取る）
bin/dedup-notes.sh 2026-11 efTIP            # ファイル名にこの文字列をすべて含むノートだけ
bin/dedup-notes.sh --since=2026-10-26       # この日以降のノートだけ
bin/dedup-notes.sh --show 2026-11-05_0900   # 落とす行と残す断片を表示する
```

過去の文字起こしノートから、スピーカーの漏れ込みでできた「自分」の重複を落とす。`lib/dedup-bleed.py` を
入れる前に録った分を直すためのもの。考え方は同じだが、ノートには whisper のセグメントが残っていないので
ノートの行どうしを比べる。書き換えるのは「自分」の行だけで、漏れ込みと判定した行が `LEAK_MIN` に満たない
ノートには手を付けない（ヘッドホンで聞いた会議で、復唱が本物だから）。要約は直さない。

### `bin/retag-notes.sh`

```sh
bin/retag-notes.sh                 # プレビューのみ
bin/retag-notes.sh --apply         # 書き換える（事前にバックアップを取る）
bin/retag-notes.sh --no-llm        # キーワードだけで付ける（速い・毎回同じ結果）
bin/retag-notes.sh 2026-11 efTIP   # ファイル名にこの文字列をすべて含むノートだけ
```

`tags.tsv` を育てたあと、過去の文字起こしノートにタグを付け直す。タグは録音時と同じく要約から決めるので、
ノートへのリンクを手がかりに該当の節を探す。書き換えるのはフロントマターの `tags` だけで、本文と、辞書に
無い手書きのタグは残す。
LLM を使うと 1 件あたり数秒〜十数秒かかり、結果も実行のたびに少し変わる。プレビューと同じ結果で書き込みたい
ときは `--no-llm`。

### `bin/suggest-corrections.sh`

```sh
bin/suggest-corrections.sh     # 直近 30 日分
bin/suggest-corrections.sh 7   # 直近 7 日分
bin/suggest-corrections.sh 0   # 全期間
```

全文文字起こしを走査し、辞書に未登録の語を頻度順に 3 つに分けて出す。反復ループ（whisper の暴走）、
幻聴っぽい定型句、未登録の頻出語。何も書き込まない。
ここに出た語を `noise.tsv`（定型句）・`terms.tsv`（誤認識する用語）・`vocab-ignore.txt`（誤認識ではなかった語）
に振り分けていくのがフィードバックの回し方。

### `bin/name-speakers.sh`

```sh
bin/name-speakers.sh 20261110-140049 A=河地 B=ソミ                      # 何を変えるかを表示
bin/name-speakers.sh --apply 20261110-140049 A=河地 B=ソミ              # 書き込む
bin/name-speakers.sh --apply --no-voice 20261119-140300 A=小池 C=自分   # ラベルだけ直し、声は覚えない
bin/name-speakers.sh --apply --voice-only 20261119-085936 話者A=自分    # 声だけ覚え、ノートは直さない
```

「この録音の相手A は誰か」を教える。ノートのラベルが実名になり、その声が名前付きで覚えられる。
`A=` は sys 側（相手A）、`話者A=` は mic 側。
`--no-voice` は、その声を記録に残したくないとき（2 人が混ざった塊や、自分の声が相手側に漏れたもの）。
書き換える前に、元のノートを `$VAULT/.notes_backup_<日時>/` に写す。

### `bin/diarize-mic.sh`

```sh
bin/diarize-mic.sh 20261119-085936
```

録音の mic 側を声で分け、話者ごとの声の特徴を `$SPEAKERS_DIR/<録音ID>.mic.json` に残す。
文字起こしやノートには触らない。自分の声を覚えさせる前段として使う。覚えている人の声には名前が付くので、
名前の付かない中でいちばん長く話した話者が自分。

```sh
bin/name-speakers.sh --apply --voice-only 20261119-085936 話者A=自分
```

### `bin/setup-diarize.sh`

話者分離に必要なものを用意する。pyannote の入った Python 環境（`~/.cache/voice-notes/pyannote-venv`、
約 1GB、`uv` で作る）と、モデル `pyannote/speaker-diarization-community-1`（`~/.cache/voice-notes/hf`）。

モデルは Hugging Face のアカウント（無料）が要る。モデルのページで利用条件に同意し、Read 権限のトークンを
作り、環境ができた後に `~/.cache/voice-notes/pyannote-venv/bin/hf auth login` でログインする。
取れたらトークンは要らず、以降 `process-audio.sh` は通信しない。

### `bin/teams-windows.sh`

```sh
bin/teams-windows.sh           # いまの状態を 1 回表示する
bin/teams-windows.sh --watch   # 2 秒ごとに読み、変わったときだけ表示する（Ctrl-C で止める）
```

検証用。通話アプリが出しているウィンドウ名を 2 通り（AX のウィンドウ一覧と「ウィンドウ」メニューの項目）で
読んで並べる。会議名の検出がどれを選ぶべきかを確かめるための道具で、録音には何も影響しない。
osascript を録音ヘルパー経由ではなく自分で呼ぶので、確かめているのは動かした端末自身のアクセシビリティ権限で、
`rec-start.sh` が使うもの（voice-notes）とは別。ここで駄目でも、録音に権限が無いとは限らない。
表示した内容は `TEAMS_WINDOWS_LOG` にも追記される。

### メニュー用の小物

| スクリプト | 何をするか |
|---|---|
| `bin/auto-rec-toggle.sh [on\|off\|status]` | 自動録音の ON/OFF（印は `AUTO_REC_FLAG`） |
| `bin/shots-toggle.sh [on\|off\|status]` | 録音中のスクショの ON/OFF（印は `SHOTS_FLAG`） |
| `bin/rec-shot.sh` | 「いま撮る」の合図。`SHOT_NOW_FLAG` を触るだけで、撮るのは監視 |
| `bin/shots-target.sh [status\|front\|screen\|meeting\|window <id>\|--list\|--pick]` | スクショで撮る対象（`SHOT_TARGET`）。`window <id>` はそのウィンドウのアプリ名・タイトル・id を書く（`SHOT_WINDOW_*`）。`--list` は選べるウィンドウを `id<TAB>表示名` でメニュー向けに出す。`--pick` は Terminal で番号から選ぶ（タイトルが読める） |
| `bin/open-note.sh [--today [日付]] [ファイル] [--print]` | 最後に書いたノート・日付ノート・ファイルを開く |
| `bin/open-daily-note.sh` | 旧名。`open-note.sh --today` を呼ぶ |
| `bin/mic-watch.sh` | どのアプリがマイクを使っているかを見張り、`MIC_WATCH_STATE` に書く |

`status` の終了コードは 0=ON、1=OFF。
`bin/rec-shot.sh` が自分で撮らないのは、メニューバーのアプリに画面収録の権限を付けさせないためと、閉じたメニューを
写さないため。
`bin/shots-target.sh --list` は画面収録の権限が無いメニューバーのアプリから走るので、ウィンドウのタイトルは空で返り、
アプリ名と大きさで表示される。`--pick` は Terminal で走り、タイトルが出る。
`bin/open-note.sh` は、覚えている最後のノートが実在する通常ファイルで、`$VAULT` の下にあるときだけ開く。

**`bin/mic-watch.sh`** は判断も操作もしない。`menu/recording.sh` が状態ファイルを読んで動く。
書くのは `present` / `since` / `updated` / `apps` / `wpid`。監視は 1 本だけ動く。持ち主は `MIC_WATCH_PID` に
PID を書いた方で、TICK ごとに PID ファイルを見直し、自分が持ち主なら `touch` し（macOS の `tmp_cleaner` に
3 日放置と見られて消されないため）、消えていれば書き直し、別の生きた監視が持ち主なら自分が終了する。
手で動かすなら `bin/mic-watch.sh &`、止めるなら `kill $(cat /tmp/mic-watch-pid)`。
`MIC_WATCH_INPUT=<ファイル>` を与えると `log stream` の代わりにそのファイルを読む（テスト用）。

## 処理の各段（`lib/`）

どれも `process-audio.sh` の 1 段。手で動かすのは、その段だけを試すとき。

```sh
cat transcript.txt | lib/fix-transcript.py --stats   # 反復の圧縮と幻聴の除去だけ
cat transcript.txt | lib/summarize.py --stats        # 要約だけ
lib/summarize.py --list-templates                    # テンプレートの一覧
cat summary.md | lib/polish-summary.py --stats       # 推敲だけ（POLISH に従う）
lib/llm.py --ping                                    # 要約 AI に届くか
lib/terms.py                                         # 用語集の一覧
lib/terms.py --prompt                                # 要約の指示に差し込まれる文
cat summary.md | lib/tags.py --pick --title TITLE --stats
lib/tags.py                                          # タグ辞書の一覧
lib/tags.py --candidates                             # LLM が挙げた、辞書に無いタグ
```

| ファイル | 何か |
|---|---|
| `lib/dedup-bleed.py` | マイクに漏れた相手の声を落とす。`lib/dedup-bleed.py [--stats] mic.tsv sys.tsv > 残したmic.tsv` |
| `lib/diarize.py` | トラックを声で分ける。`lib/diarize.py [--stats] [--device auto\|mps\|cpu] [--threshold 0.6] [--label 相手] [--save 話者.json] sys.wav sys.tsv`（`tsv` が `-` なら声の特徴だけ） |
| `lib/fix-transcript.py` | 反復ループの圧縮、`noise.tsv` の定型句の削除、後始末。標準入力→標準出力 |
| `lib/summarize.py` | 要約し、完結性を検証し、駄目なら作り直す。`--title-file PATH` で抽出したタイトルを別に書き出す |
| `lib/polish-summary.py` | `POLISH`（`off` / `api` / `claude-cli`）に従って推敲する。どう失敗しても推敲前の要約をそのまま返す |
| `lib/tags.py` | 要約とタイトルから、辞書にあるタグを選ぶ |
| `lib/terms.py` | 用語集。プロンプトの作成、残っている誤表記の検出、機械置換 |
| `lib/llm.py` | LLM クライアント（`ollama` / `anthropic` / `openai`）。通信は `urllib` だけ |
| `lib/name-speakers.py` | `bin/name-speakers.sh` の中身 |
| `lib/describe-shots.py` | スクショの中身を書き出す。`lib/describe-shots.py <shots_dir> [--stats] [--force] [--no-llm]` |
| `lib/write-notes.sh` | ノートを書き出す。`--name` はファイル名だけを出す |
| `lib/collect-shots.sh` | 録音中に ⌘⇧3/4 で撮ったスクショを取り込む。`lib/collect-shots.sh <BASE> <終了エポック秒>` |
| `lib/rec-shots.sh` | スクショの監視。`lib/rec-shots.sh <BASE>`。画面収録の権限が無くて撮れなかったときは一度だけ許可を要求し（`win-list --request-access screen`）、ヘルパーをシステム設定の一覧に載せてから警告する |
| `lib/rec-shots-start.sh` | いまの録音に対して上の監視を起こす。`--force` は ON/OFF を見ない。`SHOTS_PID` の隣のロックディレクトリで、同じ秒に重なった起動（メニューと `rec-start.sh`）を1本にする |
| `lib/meeting-title.sh` | いまの会議名を 1 行出す。`--debug` は判断を stderr に出す。Teams の「ウィンドウ」メニューから読み、アクセシビリティの権限が無ければ `bin/win-list` から読む。終了コード 0=取れた 1=無い 2=読めない（どちらの権限も無い） |
| `lib/meeting-title-watch.sh` | 録音が続く間、会議名を読み直す。`lib/meeting-title-watch.sh <BASE>` |
| `lib/build-whisper-prompt.sh` | `vocab.txt` から whisper の初期プロンプトを作る（224 トークンで打ち切る） |
| `lib/config-lib.sh` | ユーザー設定ファイルの読み書き、ユーザーデータの探索、キーチェーン |
| `lib/run-clean.sh` | voice-notes の設定を環境変数から落としてからコマンドを exec する |
| `lib/vnpaths.py` | 同じ置き場所の約束の Python 側 |
| `lib/setup/*.sh` | ウィザードの 9 手順と、`common.sh`・`main.sh` |

本物が無くても動かせるよう、いくつかにテスト用の口がある。`meeting-title.sh` とその監視は
`MEETING_TITLE_INPUT=<ファイル>`、`mic-watch.sh` は `MIC_WATCH_INPUT=<ファイル>`、`rec-shots.sh` は
`SHOTS_TEST=screen|front|meeting|window`（1 枚撮って終わる。権限と切り抜きの確認用）。`WIN_BIN=<パス>` を与えると
`rec-shots.sh`・`shots-target.sh`・`meeting-title.sh`・メニューバーのスクリプトは `bin/win-list` の代わりにそれを使う。
`meeting-title.sh` が呼ぶ 2 つのシステムコマンドは、`VN_OSASCRIPT` と `VN_LSAPPINFO` で差し替えられる。

**`lib/run-clean.sh`** が要る理由: `config.sh` は設定を export し、Terminal.app は起動時の環境変数を持ち続けて
後のウィンドウにも渡す。その中で日本語の値が UTF-8 として二重に符号化されて壊れる。壊れた環境変数が設定
ファイルに勝ち、録音が始まらなくなった。メニューから動かすものはこれを通し、設定ファイルと既定値だけで決まる。

## swift の補助プログラム

`rec-start.sh`・`process-audio.sh`・`rec-shots.sh` が初回に `swiftc` で作り、ソースより古ければ作り直す。
`voice-notes update` は全部を作り直す。

| 作られるもの | ソース | 何をするか |
|---|---|---|
| `bin/rec-audio` | `lib/rec-audio.swift` | 入力デバイス 1 つを 16kHz mono WAV に録る。`rec-audio <デバイス名> <出力.wav>`、`rec-audio --list` |
| `bin/rec-tap` | `lib/rec-tap.swift` | BlackHole なしで Mac が鳴らす音を録る。`rec-tap <出力.wav>`、`rec-tap --probe`、`rec-tap --list` |
| `bin/speech-ja` | `lib/speech-ja.swift` | macOS の音声認識で文字起こしし、whisper と同じ形の JSON を書く。`speech-ja <wav> <出力.json>` |
| `bin/win-list` | `lib/win-list.swift` | 画面に出ているウィンドウを `CGWindowID` 付きで並べる。`win-list`、`win-list --screens`。`win-list --request-access [screen] [accessibility]` は正式な API でその権限を macOS に要求し（これでヘルパーがシステム設定の一覧に載る）、`screen`／`accessibility` と 1 か 0 を出す |
| `bin/voice-notes.app` | `lib/app-run.swift` | 録音ヘルパーのアプリ。コマンド 1 つを子として動かし、macOS に権限をこのアプリで判定させる。`lib/app-build.sh` が作り、`lib/app-run.sh`（後述）から起こす。手では起こさない |
| `bin/voice-notes-menu.app` | `lib/menubar.swift` | メニューバーのアプリ。`menu/recording.sh` を 2 秒ごとに実行し、その出力を 🎙️ のメニューとして表示する。`lib/menubar-build.sh` が作り、`voice-notes menubar start` が起動する（下記） |
| （一時） | `lib/make-multi-output.swift` | BlackHole 入りの複数出力装置を作る。ウィザードが呼ぶ |

`rec-tap --probe` の終了コードは 0（録れた）・2（権限なし）・3（タップを作れない）。
`REC_TAP_APPS` で特定の bundle id だけに絞れる。`REC_TAP_ENGINE=sck` はプロセスタップの代わりに
ScreenCaptureKit を使い、必要な権限が「システムオーディオの録音」ではなく「画面収録」になる。

`make-multi-output` は `--blackhole`・`--output`・`--name`・`--dry-run` を取り、終了コードは
0（作った、または既にある）・1（作れなかった）・3（BlackHole か出力が見つからない）。

どちらのレコーダーも、欠落を見つけたら同じ長さの無音で埋める。mic と sys を時刻順に統合するので、音が抜けるより
「時刻がずれる」ほうが害が大きいため。埋めた回数と長さは終了時に出す。

### `lib/app-run.sh` と `lib/app-build.sh`

```sh
lib/app-run.sh [--wait] [--tty] [--log FILE] [--pid-file FILE] [--env K=V]... -- <コマンド> [引数…]
lib/app-build.sh [--if-needed] [--quiet]
```

`app-run.sh` はコマンドを録音ヘルパー `bin/voice-notes.app` の下で動かす。マイク・システムオーディオ・画面収録・
アクセシビリティの権限が、起点（メニューバーのアプリ、Terminal、エディタのシェル）ではなく「voice-notes」に聞かれ、付くようにするため。
`--wait` が無ければ起動だけして 0 で終わり、あれば待ってコマンドの終了コードで終わる。`--tty` はいまの端末に入出力を
つなぐ（端末が無ければ終了後にまとめて出す）。`--log` は全部をファイルに追記する。`--env` は、環境にある設定の変数に
加えて渡す変数。先にアプリを作り（`app-build.sh --if-needed`）、`VN_APP_RUN=0` のとき、アプリを作れないとき、`open` が
失敗したときは、`VN_APP=direct` で直接実行して 1 行知らせる。`rec-start.sh` と `lib/rec-shots-start.sh` は自分自身に、
`shots-target.sh`・ウィザード・`doctor` は `win-list`・`rec-tap --probe`・`osascript` にこれを使う。
`app-build.sh` は `lib/app-run.swift` をコンパイルし、Info.plist（bundle id `local.voice-notes.helper`、用途説明、
`LSBackgroundOnly`）を書き、ad-hoc 署名する。`install.sh` と `voice-notes update` が呼ぶ。作り直すと署名のハッシュが
変わるので、macOS は権限をもう一度聞く。

### `lib/menubar.swift` と `lib/menubar-build.sh`

```sh
bin/voice-notes-menu.app/Contents/MacOS/voice-notes-menu [--plugin FILE] [--interval 秒] [--timeout 秒]
bin/voice-notes-menu.app/Contents/MacOS/voice-notes-menu --dump < メニューの出力
lib/menubar-build.sh [--if-needed] [--quiet]
```

メニューバーのアプリは SwiftBar の代わりになる。メニューのスクリプト（`--plugin`。既定はバンドルの隣の
`menu/recording.sh`）を `--interval` 秒（2）ごとに `/bin/bash` で実行し、その出力を表示する。1 行目がメニューバーの
表示で、最初の `---` より後がメニューになる。SwiftBar の行の書式のうち、スクリプトが使っている部分を読む。階層を表す
`--` の接頭辞、区切り線を表すダッシュだけの行、` | ` の後ろのパラメータ `bash`・`param1`…・`refresh`・`checked`・`href`・
`color`・`font`・`size`（`terminal` は受け取って無視する。アプリ自身が端末で何かを実行することはない）。動作のない行は
薄く表示される。項目をクリックすると、その `bash` のコマンドを切り離して実行し、`refresh=true` ならコマンドの終了後に
スクリプトを実行し直す。メニューを開いているあいだもスクリプトは走り続けるので、自動録音の判断は遅れない。メニューは
閉じたときに作り直す。`--timeout` 秒（60）たっても終わらないスクリプトは止める。メニューのスクリプト 1 つにつき 1 つだけ
動く（一時ディレクトリのロックファイル）。最後の項目「メニューバーの voice-notes を終了」は、次のログインか
`voice-notes menubar start` までアプリを終了する。
`--dump` は標準入力を解釈し、1 件を 1 行のタブ区切りで出す（`title`、`sep`、`item` と段・題・on/off・checked・refresh・
書式・コマンド）。テストはこれで、ウィンドウサーバーなしに解釈を確かめる。
`menubar-build.sh` はソースをコンパイルし、Info.plist（bundle id `local.voice-notes.menu`、`LSUIElement`、Terminal を
操作するための Apple Events の用途説明）を書き、ad-hoc 署名する。録音ヘルパーとは別のバンドルにしてある。ヘルパーを
作り直すと署名が変わり、macOS がマイクの権限をもう一度聞くため。

## テスト

```sh
bash tests/run.sh             # tests/sh/*.sh を順に、続けて Python の unittest
bash tests/run.sh --sh-only   # tests/sh/*.sh だけ
bash tests/run.sh -v          # 各テストの出力を全部出す（既定は失敗したものだけ）
VN_TEST_SKIP="a.sh b.sh"      # その名前の sh テストを飛ばす（CI で環境が足りないもの）
KEEP=1 bash tests/sh/<名前>.sh   # 作業ディレクトリを消さずに残す
```

`tests/sh/` は glob で拾うので、担当ごとに足していける。各ファイルは単体で走り、失敗があれば 0 以外を返す
約束で、`run.sh` は終了コードだけで合否を決める。各テストは `VN_CONFIG_DIR` と `HOME` を一時ディレクトリに
向けるので、サンドボックスでも走り、`~/.config` や本物の辞書には触らない。

| テスト | 何を見るか |
|---|---|
| `sh/app-run.sh` | `lib/app-build.sh` がヘルパーを一時ディレクトリに作れること。実行ファイルの使い方・終了コード・status/pid ファイル・環境変数・シグナル転送。`lib/app-run.sh` をスタブの `open` で通し、直接実行への切り替えも確かめる |
| `sh/cli-commands.sh` | 偽のリポジトリに対する `config` / `templates` / `profiles` / `migrate` / `version` / `setup` |
| `sh/cli-doctor.sh` | `doctor` が終了コード 0 で最後まで出力すること。`--report` が許したものだけを集め、キーを伏せること |
| `sh/config-layering.sh` | 環境変数 ＞ ユーザー設定 ＞ 既定の順。`~` と `$HOME` の展開。provider ごとの既定。旧 `YOMIYASU` |
| `sh/config-lib.sh` | `vn_config_get` / `set` / `unset` / `path`、`vn_user_file`、`vn_template_path`、`vn_secret_*`（キーチェーンはスタブ） |
| `sh/docs-i18n-sync.sh` | すべてのドキュメントに日本語の対があり、対が記録されていること |
| `sh/install-dry-run.sh` | `install.sh --dry-run` が実行せず計画だけ出すこと。版・CLT・Homebrew の関門。symlink が冪等なこと。SwiftBar を入れず、設定もしないこと。`uninstall.sh` がメニューバーのアプリを止め、このリポジトリを指すリンクだけを外すこと |
| `sh/install-swiftbar-menu.sh` | メニューのスクリプトの出力が SwiftBar の書式を崩さず、2 秒ごとに Python を起こさないこと |
| `sh/lint-conventions.sh` | この repo 独自の規約: BSD 形式の `sed -i`、`NOTES_*_DIR`、作者固有の値を残さない、`/tmp` の基準値、ソースにコメントを書かない、`--help` の見出しの範囲、`command rm`、入っていれば ruff（配布の設計の 17 節と 24 節） |
| `sh/menubar.sh` | `lib/menubar-build.sh` がメニューバーのアプリを一時ディレクトリに作れること。`--dump` が行の書式（実際のメニューのスクリプトの出力を含む）を解釈すること。スタブの `launchctl` に対する `voice-notes menubar start/stop/status`（以前の SwiftBar のプラグインを外すことを含む） |
| `sh/rec-tap-build.sh` | `lib/rec-tap.swift` がビルドでき、使い方を表示すること。Core Audio の HAL に触らないのでサンドボックスでも動く |
| `sh/setup-defaults.sh` | ウィザードの `--defaults` と、標準入力で答えたとき。外部コマンドはすべてスタブ |
| `sh/write-notes.sh` | `OUTPUT_TARGET` × `OUTPUT_LAYOUT` の 4 通り。既定の出力は切り出す前のコードの出力とバイト単位で比べる |
| `test_llm.py` / `test_polish.py` / `test_templates.py` / `test_vnpaths.py` | Python の単体 |

実際に録れるかは実機で確かめる（`bin/rec-tap --probe` と [architecture.ja.md](architecture.md) の 2 節）。

## ドキュメントの道具

```sh
tools/docs-sync.sh            # 英語と日本語の対がそろっているか（既定、--check）
tools/docs-sync.sh --staged   # stage したものについて同じことを見る（hooks/pre-commit が呼ぶ）
tools/docs-sync.sh --accept   # いまの対を「そろっている」として記録する
tools/docs-sync.sh --list     # 対の一覧
```

英語が正。英語を先に書き、それを `*.ja.md` に写す。
`hooks/pre-commit` が片方だけを直した commit を止める。一度だけ次を実行して有効にする。

```sh
git config core.hooksPath hooks
```

意図して片方だけを直すときは `--no-verify`。

## インストールとアンインストール

```sh
curl -fsSL -o /tmp/voice-notes-install.sh https://raw.githubusercontent.com/vtakaj/voice-notes/main/install.sh \
  && bash /tmp/voice-notes-install.sh
```

```sh
./install.sh --dry-run    # 何をするかだけを表示する
./install.sh --no-setup   # 最後に初期設定ウィザードを起動しない
```

`install.sh` は何度実行してもよい。入っているものは飛ばし、リポジトリは `git pull --ff-only` で更新する。
置き場所は `VN_HOME`・`VN_REPO_URL`・`VN_BIN_DIR` で変えられる。
Homebrew は勝手に入れない。BlackHole と Ollama はウィザードで選んだときだけ入れる。

```sh
./uninstall.sh             # 外すものを表示し、残すかどうかを聞きながら進める
./uninstall.sh --dry-run   # 何をするかだけを表示する
```

`uninstall.sh` はメニューバーのアプリを止めて LaunchAgent を消し、`voice-notes` の symlink と以前の SwiftBar の
プラグインの symlink を外す。symlink はこのリポジトリを指すものだけ。設定・辞書・録音・キーチェーンの項目・リポジトリ本体は、答えなければ残り、
片付けるときもゴミ箱へ移すだけで消さない。
Homebrew のパッケージは消さない（他で使っている可能性があるため）。
