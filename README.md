# voice-notes

Mac の音声（自分の声＋Mac が鳴らす音）を録音し、macOS の音声認識で文字起こし、
相手の声を話者ごとに分け、ローカルの LLM で要約し、Claude の yomiyasu スキルで読みやすく整えてから
Obsidian のデイリーノートに追記する。メニューバー（SwiftBar）から開始／停止する。
Teams の会議に合わせて自動で録音することもできる。

**音声と文字起こしは外部に送らない**。文字起こし（macOS の音声認識）も話者分離（pyannote）も
Mac の中で動く。外に出るのは推敲にかける要約の本文だけで、
これも `YOMIYASU=0` で止められる（止めるとローカル LLM の要約がそのまま入る）。

```
🎤 マイク ─┐                                                      ┌→ daily_notes/YYYY-MM-DD.md（要約）
           ├→ rec-audio → speech-ja → Ollama → Claude(yomiyasu) ──┤
🔊 BlackHole ┘   (録音)     (文字起こし)  (要約)      (推敲)         └→ transcripts/…md（全文文字起こし）
```

- 自分の声はマイク、相手の声は BlackHole 経由の「Mac が鳴らす音」から録る。
  この2系統を別々に文字起こしするので、**話者が「自分／相手」に分かれる**。
- 相手側は声の特徴で「相手A」「相手B」…に分かれる（`DIARIZE=1`、既定）。準備（`bin/setup-diarize.sh`）が
  無ければ全員「相手」のまま。
- 「この録音の相手A は河地さん」と一度教えると（`bin/name-speakers.sh`）、ノートのラベルが実名になり、
  その声を覚える。以後の会議では似た声に最初から名前が付く。迷ったら名前を付けず「相手A」のまま残す。
- 対面の会議（同席者の声も自分のマイクに入り、BlackHole 側が無音）では mic 側も声で分け、「自分」「話者A」
  「話者B」…と書く（`DIARIZE_MIC=auto`、既定）。「自分」が付くのは自分の声を一度覚えさせてから
  （`bin/diarize-mic.sh` → `bin/name-speakers.sh … 話者A=自分`）。覚えさせていなければ自分も 話者A・B… のどれかになる。
- 文字起こしは既定で macOS 26 以降の音声認識（`ASR_ENGINE=apple`）。whisper.cpp は無音部で同じ文を
  繰り返す暴走を起こし、本当の発言まで失うことがあったため。`ASR_ENGINE=whisper` で戻せる。
- 全文文字起こしのノートには、要約から選んだ**タグ**（案件・顧客・話題・会議の種別）が付く。
  付けてよいタグは辞書 `data/tags.tsv` で決める。
- メニューの「📸 画面のスクショ」を ON にした会議では、録音中に手前のウィンドウを 30 秒おきに撮り、
  **画面に出た資料が変わったときだけ残して**文字起こしノートに埋め込む。⌘⇧3/4 で自分が撮ったスクショも取り込む。
  ふだんは OFF。資料の内容を LLM に書き出させて要約に混ぜることもできる（`SHOT_DESCRIBE=1`、既定は OFF）。

詳しい設計と、そうなっている理由は [docs/architecture.md](docs/architecture.md) に書いてある。

## 使い方

ふだんは録音の開始と停止だけ。文字起こしから追記までは裏で勝手に進む。

1. 通話アプリの**スピーカー出力を BlackHole 入りの複数出力装置**にする
   （マイクは「MacBook Pro のマイク」のまま）
2. メニューバーの 🎙️ →「🔴 録音開始」
3. 会議
4. 「⏹ 停止して文字起こし」→ 数秒でアイコンが戻り、裏で処理が走って通知が出る

録音中はアイコンが 🔴 になり経過時間が出る。90分で ⚠️、180分で 🚨 に変わり、
止め忘れを知らせる通知が1回だけ出る。

### 自分のマイクを録らない

聞くだけの会議やウェビナー、ミュート中の独り言をノートに残したくないときは、
「🔴 録音開始（マイクなし）」で始める。自分のマイクを開かず BlackHole（相手の声/PC音）だけを録るので、
ノートに「自分」の行は入らない。録音中はメニューに「🎤 マイクなし」と出る。

- **Teams のミュートは、この録音には効かない**。Teams は自分の音声を相手に送らなくするだけで、
  Mac のマイクそのものは止めない。voice-notes はマイクデバイスを直接開いて録っているので、
  ふだんの「🔴 録音開始」ではミュート中の声も「自分」として文字起こしされる。
- 手で動かすなら `bin/rec-start.sh --no-mic`（環境変数 `REC_MIC=0` でも同じ）。
- 自動録音（Teams に合わせて始まるもの）は、これまで通り両方を録る。

### Teams 会議に合わせて自動で録音する

メニューの「🤖 Teams 会議の自動録音」を ON にすると、Teams がマイクを使い始めた時点で
録音が始まり、使い終えて 20 秒たつと止まって文字起こしに進む。開始・停止のたびに通知が出る。

- 検知には macOS の統合ログ（コントロールセンターがマイク使用マークを出すために書いている
  「どのアプリがマイクを使っているか」の一覧）を使う。Teams 側の設定や権限は要らない。
- Teams でミュートしてもマイクは開いたままなので、録音は切れない。
- 会議の参加前画面でもマイクが開くので、録音は入室の数秒前から始まる。
- **自動で止まるのは自動で始めた録音だけ**。手で始めた録音は今まで通り手で止める。
  同じ通話の途中で手で止めた場合、その通話では再開しない。
- 対象アプリは `AUTO_REC_APPS`（bundle id、空白区切り）で増やせる。Zoom なら `us.zoom.xos`。
- 監視は SwiftBar が面倒を見る（ON なら起動し、OFF なら止める）。SwiftBar を終了すると
  自動録音も止まる。ON/OFF の印は `~/.config/voice-notes/auto-rec` の有無で、再起動後も残る。
- 相手の声を録るには、Teams のスピーカーが「システム既定」か BlackHole 入りの複数出力装置に
  なっている必要がある（手動のときと同じ条件）。

```sh
bin/auto-rec-toggle.sh on|off|status   # メニューを使わずに切り替える
bin/mic-watch.sh                       # 監視だけ手で動かす（状態は /tmp/mic-watch-state に出る）
```

### 会議名を見出しに使う

録音を始めるとき、Teams の会議ウィンドウの名前を読んで、デイリーノートの見出しと
文字起こしのファイル名に使う（手動・自動どちらの開始でも）。取れなければ今まで通り
要約から作ったタイトルになる。

- 読むのは Teams の「ウィンドウ」メニューの項目。会議ウィンドウは「会議名 | 組織名 | アカウント」
  という名前で載るので、後ろ 2 つを落として会議名にする。メイン画面のウィンドウ
  （「チャット | …」など）は画面名で除く（`TEAMS_MAIN_PAGES`）。
- 会議を 2 つ以上開いていれば手前のものを採り、それでも決まらなければ要約から作る。
- 1 対 1 の通話では相手の名前が会議名になる。
- 会議に入る前の画面は「会議への参加 | 会議名」と前置きが付くので、それは落とす（`TEAMS_TITLE_PREFIXES`）。
  入る前に録音が始まっても、入った後と同じ会議名になる。
- **Terminal に「アクセシビリティ」の権限が要る**（システム設定 > プライバシーとセキュリティ >
  アクセシビリティ で「ターミナル」を ON）。録音開始は Terminal の中で動くため。初回は
  「ターミナルが System Events を制御することを許可」のダイアログも出るので許可する。
  権限が無いと録音用の Terminal ウィンドウに「読めませんでした」と出るだけで、録音は普通に進む。
- 録音を始めた直後に見つからなければ（入室前でウィンドウ名が揃っていない等）、録音が続く間
  15 秒おきに読み直す（`MEETING_TITLE_RETRY_SEC`、最長 `MEETING_TITLE_RETRY_MAX`=900 秒）。
  取れた時点で通知が出る。停止後に読まないのは、自動停止のときには会議ウィンドウがもう閉じているため。
- 何が読めてどう判断したかは `/tmp/rec-meeting-title.log` に残る（`MEETING_TITLE_LOG`）。
  会議名が付かなかったら、まずここを見る。
- 権限を付けたくないときは `MEETING_TITLE=0`。

```sh
lib/meeting-title.sh --debug   # いま何が読めて、どう判断したかを見る
bin/teams-windows.sh --watch   # Teams のウィンドウ名を全部、変わるたびに表示する（調べもの用）
tail /tmp/rec-meeting-title.log   # 録音ごとの会議名の取得結果と読み直しの経過
```

### 録音中の画面をスクショに残す

資料を見ながら話す会議では、画面に出た資料を録音と一緒に残し、文字起こしノートに埋め込める。
ふだんは OFF にしておき、要る会議だけメニューの「📸 画面のスクショ」を ON にする（印は `~/.config/voice-notes/shots`。
再起動後も残る。録音中に ON にしてもよく、その場から撮り始める）。

- ON のとき、録音が始まると `lib/rec-shots.sh` が裏で動き、**いちばん手前のウィンドウ 1 枚**を 30 秒おきに撮る
  （`SHOT_TARGET=front`、`SHOT_INTERVAL`）。前回残したものと見た目が変わったとき（SSIM が `SHOT_SIMILAR`=0.80 未満）だけ
  `~/recordings/<録音ID>_shots/` に残す。参加者の映像が揺れただけでは残らない。
- 手前のウィンドウを撮るのは、**自分が資料を共有しているときは Teams の会議ウィンドウに資料が出ない**ため
  （会議ウィンドウ固定にしていた初版では撮れなかった）。相手の共有を見ている会議では、その Teams ウィンドウが手前に
  あるので同じ理屈で撮れる。Zoom や Meet、対面でも同じ。`SHOT_TARGET=meeting`（Teams の会議ウィンドウ固定）、
  `screen`（画面全体、メニューバーは切り落とす）も選べる。
- ウィンドウ単位で撮る（`screencapture -l`）ので、**メニューバーも SwiftBar の 🔴 も写らない**。
- いま見ている画面を残したいときは、メニューの「📸 画面を撮る（まとめに入れる）」。
  SwiftBar は合図を送るだけで、撮るのは監視側（メニューが閉じてから撮る）。
- **録音中に ⌘⇧3/4/5 で撮った macOS 標準のスクショも、停止時に取り込まれる**（ON の録音だけ）。
  保存先は `defaults read com.apple.screencapture location`（既定 ~/Desktop）から読む。
- 画像は vault の `media/voice-notes/<録音ID>/` に置き、文字起こしノートの末尾「## 画面に出た資料」に
  時刻付きで埋め込む。デイリーノートの「文字起こし:」の行に枚数が付く。
- **資料の内容を要約にも反映したいときは `SHOT_DESCRIBE=1`**。停止後に `lib/describe-shots.py` が 1 枚ずつ
  Ollama（`SHOT_MODEL`、既定は要約と同じ gemma4）に資料の内容を書き出させ（実画面で 1 枚 10〜30 秒、Mac の中だけで処理）、
  `[12:34 画面] …` の行として文字起こしの該当時刻に差し込んで要約に渡す。参加者の映像だけの画面は「資料なし」として捨てる。
  既定では行わない（停止後の処理が長くなるため）。
- **Terminal に「画面収録」の権限が要る**（システム設定 > プライバシーとセキュリティ > 画面収録 で
  「ターミナル」を ON にし、Terminal を開き直す）。無ければ録音開始の直後に 1 回だけ通知が出て、その録音ではスクショを撮らない（録音は普通に進む）。

```sh
bin/shots-toggle.sh on|off|status                     # メニューを使わずに切り替える
tail /tmp/rec-shots.log                               # 何を撮って何を捨てたか
SHOT_DESCRIBE=1 bin/process-audio.sh ~/recordings/20261130-090005   # 処理し直して、資料の内容も要約に入れる
lib/describe-shots.py ~/recordings/20261130-090005_shots --stats    # 画像の説明だけ（desc.tsv に溜まる。--force でやり直し）
SHOTS_TEST=front lib/rec-shots.sh ~/.cache/voice-notes/t/20260101-000000  # 録音せずに手前のウィンドウを 1 枚撮って終わる（権限の確認用。screen / meeting も可）
bin/win-list | awk -F'\t' '$4==0 && $9!=""'          # 画面に出ているウィンドウとタイトル（タイトルが空なら画面収録の権限が無い）
```

### 古い録音を自動で片付ける

録音の wav は 1 時間の会議で mic+sys 合わせて 230MB ほどになり、放っておくとディスクを
食いつぶす。文字起こしは vault の `transcripts/` に残るので、wav は処理し直すときにしか要らない。
そこで、**文字起こし済みの録音は 7 日より前のものを自動で消す**。

- SwiftBar のプラグインが 1 日 1 回、裏で `bin/cleanup-recordings.sh` を呼ぶ。
  メニューの「🧹 古い録音を片付ける」から今すぐ走らせることもでき、前回の結果がその下に出る。
- 「いつの録音か」はファイル名（`YYYYmmdd-HHMMSS`）で決める。文字起こし済みかどうかは
  `transcripts/` に同じ日時で始まるファイルがあるかで決める。
- 文字起こしが無い録音（処理に失敗した、無音で飛ばした）は消さずに「保留」と出し、
  60 日より前になったら消す。`--dry-run` で何が保留されているか分かる。
- 消すのは `$REC_DIR` 直下の録音ファイルだけ。サブフォルダや別名のファイル、録音中のファイルには触らない。
- 何をいつ消したかは `~/.config/voice-notes/cleanup.log` に残る。

```sh
bin/cleanup-recordings.sh --dry-run   # 何を消すかを見るだけ
bin/cleanup-recordings.sh             # 今すぐ消す
REC_KEEP_DAYS=14 bin/cleanup-recordings.sh  # 一時的に 14 日まで残す
```

日数を変えるなら `config.sh` の `REC_KEEP_DAYS`（0 で片付けを止める）。

### 手で動かす

```sh
bin/rec-start.sh                      # 録音開始
bin/rec-start.sh --no-mic             # 自分のマイクを録らず、相手の声/PC音だけで録音開始
bin/rec-stop.sh                       # 停止して文字起こし→要約→追記まで
bin/process-audio.sh ~/recordings/20261021-130000   # 既存の録音を処理し直す
ASR_ENGINE=whisper bin/process-audio.sh ~/recordings/20261021-130000   # whisper で処理し直して比べる
ASR_LANG=en bin/process-audio.sh ~/recordings/20261120-140034      # 英語中心の会議を英語で処理し直す
bin/setup-diarize.sh                  # 話者分離に要る Python 環境とモデルを用意する（初回だけ）
bin/name-speakers.sh 20261110-140049 A=河地 B=ソミ          # 相手A・B が誰だったかを教える（表示だけ。--apply で書き込む）
bin/diarize-mic.sh 20261119-085936                          # mic 側だけを声で分け、話者ごとの秒数を表示（自分の声を覚えさせる前段）
bin/name-speakers.sh --apply --voice-only 20261119-085936 話者A=自分   # 自分の声を覚える。以後、対面の会議で「自分」が付く

cat transcript.txt | lib/fix-transcript.py --stats   # 幻聴と反復の除去だけ
cat transcript.txt | lib/summarize.py --stats        # 要約だけ
cat summary.md | lib/polish-summary.py --stats       # yomiyasu での推敲だけ
lib/terms.py                          # 用語集の一覧
lib/terms.py --prompt                 # 要約プロンプトに差し込まれる文面
cat summary.md | lib/tags.py --pick --title タイトル --stats   # タグ選びだけ
lib/tags.py                           # タグ辞書の一覧
lib/tags.py --candidates              # 辞書に無いタグの候補（LLM が挙げた回数の多い順）
bin/retag-notes.sh                    # 過去の文字起こしノートにタグを付け直す（プレビュー。--apply で書き込む）
bin/dedup-notes.sh --since=2026-10-26 # 過去の文字起こしノートから漏れ込みの重複を落とす（プレビュー。--apply で書き込む）
```

`~/bin/` に同名の symlink があるので、`~/bin/rec-stop.sh` のような従来の呼び方もそのまま使える。

### 挙動を変える環境変数

既定値は「安全側」に寄せてある。OFF になっているものには理由があり、
`bin/process-audio.sh` の該当箇所にその実測値まで書いてある。

| 変数 | 既定 | 意味 |
|---|---|---|
| `REC_MIC` | 1 | 自分のマイクを録るか。0 で BlackHole（相手の声/PC音）だけを録り、「自分」の行を書かない。1 回だけならメニューの「🔴 録音開始（マイクなし）」か `bin/rec-start.sh --no-mic` |
| `ADECLICK` | 1 | クリックノイズの除去 |
| `DIARIZE` | 1 | 相手側を声で分けて「相手A」「相手B」…と書く（pyannote）。`bin/setup-diarize.sh` で準備する。準備が無ければ飛ばして「相手」のまま。0 で止める |
| `DIARIZE_DEVICE` | `auto` | 話者分離に使う計算装置。`auto` は Mac の GPU（MPS）があれば使う。`cpu` で強制 |
| `DIARIZE_MIC` | `auto` | mic 側も声で分けて「話者A」「話者B」…と書く（対面の会議向け）。`auto` は BlackHole 側が無音で飛ばされた録音にだけ掛ける。`1` で Teams の会議でも掛ける、`0` で掛けない。自分の声を覚えさせてあれば一致した話者は「自分」 |
| `VOICE_MATCH_MIN` | 0.7 | 覚えた声と「同じ人」とみなす類似度（コサイン）の下限。実測では同じ人が 0.67〜0.91、別の人が最大 0.68 |
| `VOICE_MATCH_MARGIN` | 0.1 | いちばん似た人と 2 番目との差がこれ未満なら名前を付けない |
| `ASR_ENGINE` | `apple` | 文字起こしのプログラム。`apple` は macOS 26 以降の音声認識（幻聴と暴走が起きず数秒で終わるが、発言を落とすことがある）。`whisper` で whisper.cpp に戻す |
| `ASR_LANG` | `ja` | 文字起こしの言語。英語中心の会議は `ASR_LANG=en bin/process-audio.sh <録音>` で処理し直せる。`apple` は 1 言語しか指定できず（ja→ja-JP、en→en-US）、日英混在だと指定しなかった側が崩れる。`whisper` は `-l` にそのまま渡す（`auto` も可） |
| `VAD` | 0 | 無音区間のスキップ。ONにすると**話者の並び順が壊れる** |
| `WPROMPT` | 0 | 語彙ヒントの初期プロンプト。ONにすると**whisper が暴走することがある** |
| `SUM_MODEL` | `gemma4:latest` | 要約に使う Ollama のモデル |
| `SUM_RETRIES` | 3 | 要約の作り直しの上限 |
| `SUM_CTX` | 自動 | コンテキスト長。既定では文字起こしの長さから決める |
| `YOMIYASU` | 1 | 要約を Claude の yomiyasu スキルで推敲する。**要約の本文を Anthropic の API に送る**。0 で止める |
| `YOMIYASU_MODEL` | `sonnet` | 推敲に使う Claude のモデル |
| `YOMIYASU_TIMEOUT` | 900 | 推敲の打ち切り秒数。超えたら推敲前の要約を使う |
| `TAG_BASE` | `文字起こし` | すべての文字起こしノートに付けるタグ |
| `TAG_LLM` | 1 | タグを LLM にも選ばせる。0 にするとキーワードが出てきたタグだけ付ける |
| `TAG_MAX` | 3 | LLM が選べるタグの上限。キーワードで付く分は数えない |
| `AUTO_REC_APPS` | `com.microsoft.teams2` | 自動録音の対象アプリ（bundle id、空白区切り） |
| `AUTO_REC_STOP_GRACE` | 20 | 対象アプリがマイクを手放してから録音を止めるまでの秒数 |
| `MEETING_TITLE` | 1 | 録音開始時に Teams の会議名を読んで見出しに使う。0 で止める（アクセシビリティの権限が不要になる） |
| `TEAMS_MAIN_PAGES` | `アクティビティ チャット …` | 会議ではないと見なす Teams の画面名（空白区切り） |
| `TEAMS_TITLE_PREFIXES` | `会議への参加` | 会議名の前に付く画面の名前。落として会議名だけにする（空白区切り） |
| `REC_KEEP_DAYS` | 7 | 文字起こし済みの録音(wav)を何日残すか。0 で自動の片付けを止める |
| `REC_KEEP_DAYS_UNPROCESSED` | 60 | 文字起こしが無い録音を何日残すか |
| `SHOTS` | `auto` | 録音中に画面のスクショを残すか。`auto`=メニューの「📸 画面のスクショ」の ON/OFF（印 `~/.config/voice-notes/shots`）に従う。`1`/`0` で強制 |
| `SHOT_DESCRIBE` | 0 | スクショの内容を LLM に書き出させて要約に混ぜる。1 枚 10〜30 秒かかる |
| `SHOT_TARGET` | `front` | 自動で撮る対象。`front`=いちばん手前のウィンドウ 1 枚（自分が共有しているときも撮れる）、`meeting`=Teams の会議ウィンドウだけ（自分の共有は写らない）、`screen`=メインディスプレイ全体（メニューバーは切り落とす） |
| `SHOT_INTERVAL` | 30 | 自動で撮る間隔（秒）。0 で自動は止め、手動と ⌘⇧ のスクショだけ集める |
| `SHOT_SIMILAR` | 0.80 | 前回残した画面とこれ以上似ていれば（SSIM）残さない。実測: 参加者の映像の揺れ 0.84〜0.90、資料の切り替わり 0.65〜0.76 |
| `SHOT_MAX` | 60 | 1 回の録音で自動で残す上限。説明に回す LLM の時間を抑える |
| `SHOT_MODEL` | `SUM_MODEL` | 画像の説明に使う Ollama のモデル（`ollama show` の Capabilities に vision があるもの） |
| `SHOT_DESCRIBE_PX` | 1280 | 説明に渡す前に縮める長辺のピクセル数 |
| `SHOT_NATIVE_DIR` | （`defaults` から） | ⌘⇧3/4 のスクショの保存先。空なら macOS の設定から読む |
| `SHOTS_VAULT_DIR` | `$VAULT/media/voice-notes` | ノートに埋め込む画像の置き場所（`<録音ID>/` の下） |

```sh
VAD=1 bin/rec-stop.sh            # 一時的にVADを有効にする
SUM_MODEL=qwen2.5:7b bin/rec-stop.sh
YOMIYASU=0 bin/rec-stop.sh       # 推敲を飛ばし、何も外部に送らない
BLEED_DEDUP=0 bin/rec-stop.sh    # スピーカーで聞いていても、漏れ込みの除去を掛けない
DIARIZE=0 bin/rec-stop.sh        # 相手を分けず、全員「相手」にする
```

推敲は `claude` コマンドが見つからない・失敗した・時間切れ・推敲後の本文が検証に落ちた、
のどの場合も**推敲前の要約をそのまま使う**。推敲のせいで要約が消えることはない。
何を直したかは `/tmp/rec-stop.log` に「変えたところ」として残る。

## ディレクトリ構成

```
config.sh      置き場所・入力デバイス・使うモデル。外部パスはすべてここに集約
bin/           実行エントリ
  rec-start.sh          録音開始（出力を録音用に切替、rec-audio×2。無ければビルドする。Teams の会議名も読む）
  rec-audio             ↑がビルドする録音プログラム（git には入れない）
  speech-ja             process-audio.sh がビルドする音声認識プログラム（git には入れない）
  rec-stop.sh           停止 → process-audio.sh
  rec-start-term.sh     ↑を Terminal 経由で起動（SwiftBar用。マイク権限のため。ウィンドウは1枚を使い回す）
  rec-stop-bg.sh        ↑を nohup で実行し即復帰（SwiftBar用）
  mic-watch.sh          どのアプリがマイクを使っているかを統合ログから見張り、状態ファイルに書く
  auto-rec-toggle.sh    自動録音の ON/OFF（SwiftBar用。判断と開始/停止はプラグイン側で行う）
  process-audio.sh      文字起こし→補正→要約→ノート追記。本体
  cleanup-recordings.sh 古い録音(wav)を消す。SwiftBar が1日1回呼ぶ（--dry-run で確認だけ）
  suggest-corrections.sh  transcripts/ を走査し、辞書に未登録の頻出語を探す（terms.tsv を育てる入口）
  retag-notes.sh          過去の文字起こしノートにタグを付け直す（辞書を育てたあとに使う）
  dedup-notes.sh          過去の文字起こしノートから、スピーカーの漏れ込みでできた「自分」の重複を落とす
  setup-diarize.sh        話者分離（DIARIZE=1）に要る Python 環境とモデルを用意する
  name-speakers.sh        「相手A は河地さん」と教える。ノートを実名にし、声を覚える（lib/name-speakers.py の入口）。「話者A=自分」で自分の声も
  diarize-mic.sh          録音の mic 側だけを声で分け、話者ごとの声の特徴を残す（自分の声を覚えさせる前段。ノートには触らない）
  open-daily-note.sh      今日のデイリーノートを Obsidian で開く（SwiftBar用）
  teams-windows.sh        【検証用】Teams のウィンドウ名を全部表示する。会議名が取れないときの調べもの
  rec-shot.sh             「📸 画面を撮る」（SwiftBar用）。録音中のスクショ監視に合図を送るだけ
  shots-toggle.sh         画面のスクショの ON/OFF（SwiftBar用。録音中に ON にすればプラグインが監視を起こす）
  win-list                lib/rec-shots.sh がビルドするウィンドウ一覧プログラム（git には入れない）
lib/           部品
  rec-audio.swift       入力デバイス1つを WAV に録る。bin/rec-audio のソース
  meeting-title.sh      Teams でいま開いている会議の名前を 1 行で出す（rec-start.sh が呼ぶ）
  meeting-title-watch.sh 録音開始時に会議名が取れなかったとき、録音中に読み直す
  rec-shots.sh          録音中、手前のウィンドウを定期的に撮り、変わったものだけ <BASE>_shots/ に残す
  rec-shots-start.sh    ↑を、いまの録音に対して Terminal の中から切り離して起こす（rec-start.sh と、録音中に ON にしたときの SwiftBar が呼ぶ）
  win-list.swift        画面のウィンドウ一覧（CGWindowID・タイトル・位置）を出す。bin/win-list のソース
  collect-shots.sh      録音中に ⌘⇧3/4 で撮った macOS 標準のスクショを <BASE>_shots/ に取り込む（process-audio.sh が呼ぶ）
  describe-shots.py     スクショの資料の内容を Ollama（画像入力）に書き出させ、desc.tsv に溜める
  speech-ja.swift       macOS の音声認識で文字起こしし whisper と同じ形の JSON を書く。bin/speech-ja のソース（既定の ASR_ENGINE=apple）
  dedup-bleed.py        スピーカーからマイクに漏れた相手の声（「自分」に出る重複）を落とす
  diarize.py            相手側の文字起こしを声で「相手A」「相手B」…に分ける（pyannote。DIARIZE=1 のとき）。覚えた声には名前を付ける。
                        対面の会議では mic 側にも掛け（--label 話者）、「自分」「話者A」「話者B」…に分ける
  name-speakers.py      ↑に名前を教える。ノートのラベルを実名に書き換え、声を data/voices.json に溜める
  fix-transcript.py     反復ループの圧縮と幻聴の除去
  summarize.py          Ollama で要約。完結性を検証して駄目なら作り直す
  polish-summary.py     要約を Claude Code（claude -p）の /yomiyasu で推敲。駄目なら元に戻す
  terms.py              用語集の読み込みと適用（summarize.py が import する）
  tags.py               文字起こしノートに付けるタグを要約から選ぶ（辞書にあるタグだけ）
  build-whisper-prompt.sh  vocab.txt → whisper の初期プロンプト
data/          辞書とプロンプト
docs/          設計ドキュメント
swiftbar/      メニューバープラグイン（~/.config/swiftbar/plugins/ から symlink）
```

各スクリプトは自分の位置からリポジトリのルートを割り出す。

```sh
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
```

`readlink -f`（Python 側は `os.path.realpath`）を通すので、symlink 経由で呼ばれても
実体に解決する。リポジトリごと別の場所へ移しても動く。

## 辞書（data/）

音声認識は固有名詞と専門用語を外す。その直し方が3種類あり、**役割が違う**。

| ファイル | 使う所 | 役割 |
|---|---|---|
| `terms.tsv` | 要約時 | 正しい表記を要約プロンプトに添え、LLM に文脈で判断させる。要約に誤表記が残っていたら作り直す。最後の保険として機械置換もする |
| `noise.tsv` | 文字起こし直後 | 「ご視聴ありがとうございました」のような幻聴の定型句を消す |
| `vocab.txt` | 文字起こし時 | whisper の初期プロンプトの材料（`ASR_ENGINE=whisper` かつ `WPROMPT=1` のときだけ）。既定の Apple 音声認識には語彙を渡す手段がなく**効かない**（docs/architecture.md「Apple の音声認識に語彙ヒントを渡せない理由」） |
| `vocab-ignore.txt` | 候補探し | 「これは誤認識ではない」と判断済みの語。提案から除くため |
| `corrections.tsv` | （なし） | **どこからも読まれていない**。中身は `terms.tsv` / `noise.tsv` へ移す（※下記「既知の問題」） |
| `me.txt` | 要約時 | 会議で自分がどう呼ばれるか。自分のタスクを「相手待ち」に振り分けさせないため |
| `tags.tsv` | 要約後 | 文字起こしノートに付けてよいタグと、その手がかりになるキーワード |
| `voices.json` | 話者分離時 | 会議の相手の声の特徴（名前付き）。`bin/name-speakers.sh` が溜める。手では書かない。「自分」の名前で自分の声も入れられる（対面の会議で自分を見分けるため） |

このうち `noise.tsv` 以外の 7 つには顧客名や人名（`voices.json` は声の特徴という生体情報）が入るので、
**git には入れない**（`.gitignore` 済み）。
代わりに架空の例を入れた `*.example` を置いてあるので、使い始めるときに複製して自分の会議に合わせて育てる。
`whisper-prompt.txt` は `vocab.txt` から生成されるファイルで、これも git には入れない。

```sh
for f in terms.tsv me.txt vocab.txt vocab-ignore.txt tags.tsv; do
  [ -f "data/$f" ] || cp "data/$f.example" "data/$f"
done
```

辞書が無くても動く（用語の正規化と自分の呼ばれ方の扱いが効かなくなり、
タグは `文字起こし` だけになる）。

### タグ（tags.tsv）

タグは「あとで同じ案件・同じ話題の録音をまとめて引く」ために付ける。
表記がゆれると引けなくなるので、**ノートに書くのは `tags.tsv` に登録したタグだけ**にしている。

```
タグ <TAB> キーワード（カンマ区切り） <TAB> 補足
efTIP	EFTIP	自社商品
?定例		毎週・隔週などの定例会議
```

- タグ名かキーワードが要約かタイトルに出てきたら、そのタグが付く（固有名詞向き）。
- それとは別に、LLM が一覧を見て主題に合うタグを最大 `TAG_MAX` 個選ぶ。補足は LLM が読む。
- 先頭に `?` を付けた語は機械的には探さず、LLM の判断だけに任せる。
  「定例」「テスト」のように、語が出てきただけでは付けたくないタグに使う。
- LLM が「一覧に無いが主題になっている」と見た語は、ノートには書かず
  `data/tag-candidates.tsv` に貯まる。`lib/tags.py --candidates` で回数の多い順に見て、
  何度も挙がる語を `tags.tsv` へ足す。足したら `bin/retag-notes.sh` で過去のノートにも効かせる。

`bin/retag-notes.sh` が書き換えるのはフロントマターの `tags` だけで、
辞書に無いタグ（手で足したもの）は残す。書き込む前に vault の
`.transcripts_backup_<日時>/` へ元のファイルを退避する。

**文字起こし本文は書き換えない**という方針になっている。生の記録として残し、
用語の正規化は要約を作るときに文脈込みで行う。
「確度」と「撮影角度」のように文脈でしか判別できない語があるため。

## 必要なもの

すべて Homebrew か公式インストーラで入る。macOS 専用（`avfoundation`、`osascript`、
`date -j` 等に依存）。

| | 用途 |
|---|---|
| Xcode Command Line Tools (`swiftc`) | 録音プログラム `bin/rec-audio` のビルド（`xcode-select --install`）。無ければ ffmpeg で録る（音が約1割欠ける） |
| ffmpeg | 前処理。録音プログラムが使えないときの代役 |
| whisper.cpp (`whisper-cli`) | 文字起こし。既定（`ASR_ENGINE=apple`）では macOS 26 以降の音声認識を使い、whisper は失敗時の代役。`ASR_ENGINE=whisper` で主役に戻せる |
| jq | 文字起こしの JSON を読む |
| switchaudio-osx (`SwitchAudioSource`) | 出力デバイスの自動切替 |
| BlackHole 2ch | Mac の出力音を録音側へ引き込む仮想オーディオ |
| Ollama | 要約（`http://localhost:11434`） |
| Claude Code (`claude`) + yomiyasu スキル | 要約の推敲。`~/.local/bin/claude` と `~/.claude/skills/yomiyasu/`。無ければ推敲を飛ばすだけ |
| SwiftBar | メニューバーのUI |
| Terminal の「画面収録」権限 | 録音中のスクショ（メニューで ON にしたとき）。システム設定 > プライバシーとセキュリティ > 画面収録。無ければスクショだけ飛ばす |
| python3 | 標準ライブラリのみ。追加パッケージなし |
| uv + pyannote.audio（任意） | 話者分離（`DIARIZE=1`）。`bin/setup-diarize.sh` が `~/.cache/voice-notes/pyannote-venv` に作る（約 1GB）。モデルの初回取得に Hugging Face のアカウントが要る。無ければ「相手」のまま書くだけ |

モデルの置き場所（`config.sh` で変えられる）:

- whisper … `~/whisper-models/ggml-large-v3-turbo.bin`（1.5GB）
- macOS の音声認識 … 日本語モデルは初回に macOS が自動で取る（システム設定の管理下）
- 話者分離 … `~/.cache/voice-notes/hf/`（pyannote のモデル、31MB）と `~/.cache/voice-notes/pyannote-venv/`
  （Python 環境、約 1GB）。どちらも `bin/setup-diarize.sh` が作る

Audio MIDI 設定で**複数出力装置**を作り、BlackHole と実際の出力先（ヘッドホン等）を
束ねておく必要がある。プライマリ装置は BlackHole にする。理由は architecture.md に書いた。

## 既知の問題

作業中に見つかったもの。1 と 4 は修正済み、2 と 3 は**未修正**。

### 1. `suggest-corrections.sh` と `refix-notes.sh` が何も拾わない（2026-11-17 に直した）

どちらもデイリーノート内の

```
<details><summary>全文文字起こし</summary>
```

という形式を正規表現で探していた。しかし全文文字起こしを `transcripts/` へ
別ファイルに分離した時点でこの形式は出力されなくなり、デイリーノートには
`文字起こし: [[...]]` のリンクだけが残る。結果、どちらのスクリプトも常に
「対象が見つかりません」で終わっていた。

対処:

- `suggest-corrections.sh` は走査対象を `$VAULT/transcripts/*.md`（本文は ``` で囲まれている）に
  向けた。日数の絞り込みはファイル名の先頭の日付で行い、行頭の `[mm:ss 話者]` は候補から外す。
  既知語の除外は `vocab.txt` / `vocab-ignore.txt` / `terms.tsv`（正表記と誤認識の例）で行い、
  `corrections.tsv` は読まなくなった。実データ 30 日分（105 ファイル）で候補が出ることを確認した
- `refix-notes.sh` は**削除した**。保存済みの文字起こし本文を書き換えるスクリプトで、
  「文字起こしは生の記録として残し、用語の正規化は要約時に `terms.tsv` で行う」方針と矛盾する。
  畳み込みの対象（反復ループと幻聴）も既定の Apple 音声認識では起きないので、新形式に直す価値がなかった

### 2. `corrections.tsv` の59件がどこにも適用されていない

以前は `suggest-corrections.sh` が「既知の語だから候補に出さない」というフィルタに読んでいたが、
2026-11-17 にその依存も外したので、いまは**どこからも読まれていない**。

実際に効いているのは `noise.tsv`（7件、幻聴の除去）と `terms.tsv`（41語、要約時の正規化）。
文字起こしを書き換えない方針に変えた際、`corrections.tsv` の中身が
`terms.tsv` へ移されずに残ったものと思われる。

### 3. `REC_DIR` を変えると野良プロセスの検出が外れる

`rec-start.sh` と `rec-stop.sh` が多重録音を防ぐために
`pgrep -f "(rec-audio|ffmpeg.*avfoundation).*recordings/"` というパターンを使っている
（`config.sh` の `REC_PROC_PATTERN`）。
`REC_DIR` をディレクトリ名ごと変える場合は、このパターンも直す必要がある。

### 4. マイク監視（`mic-watch.sh`）が多重に動くことがある（2026-11-10 に直した）

日付が変わる 00:00:01 に新しい監視が起動して古いものが残り、2026-11-10 には 3 本が同時に動いていた
（`/tmp/mic-watch.log` に `mv: rename …: No such file or directory` が 1 万行以上。朝会で Teams が
マイクを使い始めても録音が始まらなかった）。

原因は macOS の `/usr/libexec/tmp_cleaner`（毎日 0:00）。`/tmp` 直下で 3 日より長く触られていない
ファイルを消すが、macOS は読んでも atime を進めないため、起動時に 1 度書くだけだった
`/tmp/mic-watch-pid` が 4 日目の 0:00 に消えていた。SwiftBar は監視が死んだと見てもう 1 本起こし、
古い方は PID ファイルに載っていないので止まらなかった。

直し方: 監視が 5 分ごとに PID ファイルを `touch` し、消えていれば書き直し、別の監視が持ち主になって
いれば自分が終了する。状態ファイルの一時名にも PID を付けた。SwiftBar 側も、状態を書いた監視が
PID ファイルの持ち主と違えば止める。詳しくは `docs/architecture.md` の第 8 節。

**直す前から動いている監視には効かない**ので、修正を取り込んだら一度だけ立て直す
（SwiftBar が 2 秒以内に新しい監視を起こす。会議中でも録音は続く）:

```sh
kill $(cat /tmp/mic-watch-pid)
```

確認:

```sh
ps -axo pid,lstart,command | grep '[m]ic-watch.sh'   # 1 本だけのはず
cat /tmp/mic-watch-pid; grep wpid /tmp/mic-watch-state   # 一致するはず
```

### 5. 処理中に `bin/` のスクリプトを書き換えると、その処理が途中で止まる

bash はスクリプトを先読みせず、実行しながらファイルを読む。`process-audio.sh` が走っている最中に
同じファイルを書き換えると、続きをずれた位置から読んで `正:: command not found` のような
エラーで止まり（`set -e`）、要約もノートも書かれない（2026-11-10 09:00 の録音で発生。
`bin/process-audio.sh ~/recordings/<ID>` で処理し直せる）。
録音の停止直後は数分間、`bin/` と `lib/` のシェルスクリプトを編集しない。
Python と Swift のプログラムは起動時に読み切るので、この問題は起きない。

## 出力先と一時ファイル

```
$VAULT/daily_notes/YYYY-MM-DD.md     要約の追記先（録音を開始した日のノート）
$VAULT/transcripts/<日付>_<時刻>_<タイトル>.md   全文文字起こし（フロントマターにタグ）
data/tag-candidates.tsv                          辞書に無いタグの候補（日付・候補・ノート名）
$REC_DIR/YYYYmmdd-HHMMSS_{mic,sys}.wav           録音
$REC_DIR/YYYYmmdd-HHMMSS_out.txt                 録音開始時の出力デバイス名（漏れ込みの除去を掛けるかの判断に使う）
$REC_DIR/YYYYmmdd-HHMMSS_title.txt               録音開始時に Teams から読めた会議名（無ければファイルも無い）

/tmp/rec-pid           録音中のプロセスの PID（mic/sys の2行）
/tmp/rec-audio-*.log   録音プログラムのログ（録れた長さと、無音で埋めた欠落。mic/sys）
/tmp/rec-build.log     録音プログラムのビルドログ
/tmp/rec-asr-build.log 音声認識プログラム（bin/speech-ja）のビルドログ
/tmp/rec-asr.log       音声認識の実行ログ（音声の長さ・処理時間・セグメント数）
/tmp/rec-diarize.log   話者分離の実行ログ（人数・話者ごとの秒数・処理時間。失敗の理由もここ）
/tmp/rec-diarize-mic.log   同じく mic 側（対面の会議で掛けたとき）
~/.config/voice-notes/speakers/<録音ID>.json   その録音の話者ごとの声の特徴と秒数（数 KB）。name-speakers.sh が後から読む
~/.config/voice-notes/speakers/<録音ID>.mic.json   同じく mic 側（対面の会議、または bin/diarize-mic.sh で作ったもの）
/tmp/rec-current       録音中ファイルのベース名
/tmp/rec-prev-output   復帰先の出力デバイス
/tmp/rec-stop.log      停止処理のログ（SwiftBar から裏で走るため、失敗はここに出る。追記式で、停止ごとに日時の区切り行が入る）
/tmp/rec-process.lock  処理中の印（pid）。会議が続けて終わって停止処理が重なったとき、後の処理はこれが消えるまで待つ
/tmp/rec-warned-*      止め忘れ通知を出した印
/tmp/rec-auto          いまの録音を自動で始めた印（call_since/started_at）。自動停止はこれがある時だけ
/tmp/mic-watch-state   監視の状態（present/since/updated/apps/wpid）
/tmp/mic-watch-pid     監視スクリプトの PID（監視が 5 分ごとに touch する。macOS の tmp_cleaner に消されないため）
/tmp/mic-watch.log     監視のログ（マイク使用の変化が1行ずつ残る）
/tmp/auto-rec.log      自動開始・停止の判断ログ（何を根拠に動いたか）
~/.config/voice-notes/auto-rec   自動録音 ON の印（再起動後も残る）
~/.config/voice-notes/cleanup.log    古い録音を消した記録（何をいつ消したか）
~/.config/voice-notes/cleanup-last   前回の片付けの日時と結果。SwiftBar が「今日はもう走ったか」の判断に使う

~/.cache/voice-notes/yomiyasu/   推敲の作業場所。summary.md（推敲前）と summary.final.md（推敲後）、
                                 yomiyasu の検査記録(.yomiyasu/)。毎回消してから使う
~/.cache/voice-notes/hf/             話者分離のモデル（pyannote）。bin/setup-diarize.sh が取る。以降は通信しない
~/.cache/voice-notes/pyannote-venv/  話者分離の Python 環境（約 1GB）。同上
```

日付は**処理した日ではなく録音を開始した日**で決まる。日をまたいだ録音も開始日側に入る。
