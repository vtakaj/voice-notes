# 機能の詳細

README の「ふだんの使い方」より詳しい説明。設定変数の一覧は [config.md](config.md)、設計の理由は [architecture.md](architecture.md)。

この文書の `bin/` `lib/` は、リポジトリ（`install.sh` で入れたなら `~/.local/share/voice-notes`）からの相対パス。
手で動かすときは、先にリポジトリへ移る。

```sh
cd ~/.local/share/voice-notes     # clone した場所で使っているなら、その場所
```

よく使うものは `voice-notes` コマンドからも呼べる（`voice-notes start` / `stop` / `process <録音>`）。

## 処理の流れ

```
🎤 マイク ──────────────┐                                                    ┌→ 日付ノート（要約）
                        ├→ rec-audio / rec-tap → speech-ja → 要約 AI → 推敲 ─┤
🔊 Mac が鳴らす音（タップ）┘     (録音)          (文字起こし) (要約)  (任意)   └→ transcripts/…md（全文文字起こし）
```

- 自分の声はマイク、相手の声は「Mac が鳴らす音」から録る（`SYS_CAPTURE=tap`、既定。BlackHole は要らない）。
  この 2 系統を別々に文字起こしするので、**話者が「自分／相手」に分かれる**。
- 相手側は声の特徴で「相手A」「相手B」…に分かれる（`DIARIZE=1`、既定）。準備（`bin/setup-diarize.sh`）が
  無ければ全員「相手」のまま。
- 「この録音の相手A は河地さん」と一度教えると（`bin/name-speakers.sh`）、ノートのラベルが実名になり、
  その声を覚える。以後の会議では似た声に最初から名前が付く。迷ったら名前を付けず「相手A」のまま残す。
- 対面の会議（同席者の声も自分のマイクに入り、相手側が無音）では mic 側も声で分け、「自分」「話者A」
  「話者B」…と書く（`DIARIZE_MIC=auto`、既定）。「自分」が付くのは自分の声を一度覚えさせてから
  （`bin/diarize-mic.sh` → `bin/name-speakers.sh … 話者A=自分`）。覚えさせていなければ自分も 話者A・B… のどれかになる。
- 文字起こしは macOS 26 以降の音声認識（`ASR_ENGINE=apple`）。whisper.cpp は無音部で同じ文を
  繰り返す暴走を起こし、本当の発言まで失うことがあったため。`ASR_ENGINE=whisper` で戻せる（whisper-cli は自分で入れる）。
- 要約は `SUM_PROVIDER` の AI（既定はこの Mac の Ollama）が、テンプレート（`SUM_TEMPLATE`）に沿って書く。
- 全文文字起こしのノートには、要約から選んだ**タグ**（案件・顧客・話題・会議の種別）が付く。
  付けてよいタグは辞書 `~/.config/voice-notes/tags.tsv` で決める。

### 何が外に出るか

- 録音の音声と文字起こしの処理（macOS の音声認識）、話者分離（pyannote）は Mac の中で動く。
- `SUM_PROVIDER=ollama`（既定）なら要約も Mac の中。**`anthropic` / `openai` を選ぶと、文字起こしの全文・要約・タグの候補・
  用語集とプロファイルの文が、その API に送られる**（`SHOT_DESCRIBE=1` なら画面の画像も）。
- `POLISH=claude-cli` は要約の本文を Anthropic に送る。`POLISH=api` は `SUM_PROVIDER` の送り先と同じ。

## 録音する

ふだんは録音の開始と停止だけ。文字起こしからノートへの書き出しまでは裏で進む。

1. メニューバーの 🎙️ →「🔴 録音開始」（Terminal のウィンドウが開き、その中で録音が始まる）
2. 会議
3. 「⏹ 停止して文字起こし」→ 数秒でアイコンが戻り、裏で処理が走って通知が出る

録音中はアイコンが 🔴 になり経過時間が出る。90分で ⚠️、180分で 🚨 に変わり、
止め忘れを知らせる通知が1回だけ出る。

通話アプリのスピーカー出力は変えなくてよい（`SYS_CAPTURE=tap` は出力デバイスの手前で音を取る）。
`SYS_CAPTURE=blackhole` にした人だけ、通話アプリのスピーカーを「システム既定」か BlackHole 入りの複数出力装置にする。

### 相手の声が録れないとき

録音開始のたびに `bin/rec-tap --probe` で「Mac が鳴らす音」を録れるか確かめる。

1. プロセスタップ（「システムオーディオの録音」の許可）で録れればそれを使う。
2. 許可が無ければ、ScreenCaptureKit（「画面収録」の許可）で録れるか試す。スクショ機能のために録音ヘルパー「voice-notes」に
   画面収録を許可してあれば、こちらで録れる。
3. どちらも駄目なら、BlackHole が入っていれば BlackHole で、無ければマイクだけで録る（録音は止めない）。
   このとき「システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音 で voice-notes を許可」の通知が出る。

初回に許可しても、その録音には間に合わない（次の録音から相手の声が入る）。
録音プログラムはヘルパーアプリ `bin/voice-notes.app` の下で動くので、どの端末やメニューから始めても、ダイアログは「voice-notes」の名前で出る（[architecture.md](architecture.md) の「ヘルパーアプリを経由する理由」）。

### 自分のマイクを録らない

聞くだけの会議やウェビナー、ミュート中の独り言をノートに残したくないときは、
「🔴 録音開始（マイクなし）」で始める。自分のマイクを開かず相手の声（Mac が鳴らす音）だけを録るので、
ノートに「自分」の行は入らない。録音中はメニューに「🎤 マイクなし」と出る。

- **Teams のミュートは、この録音には効かない**。Teams は自分の音声を相手に送らなくするだけで、
  Mac のマイクそのものは止めない。voice-notes はマイクデバイスを直接開いて録っているので、
  ふだんの「🔴 録音開始」ではミュート中の声も「自分」として文字起こしされる。
- 手で動かすなら `voice-notes start --no-mic`（環境変数 `REC_MIC=0` でも同じ）。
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
- 対象アプリは `AUTO_REC_APPS`（bundle id、空白区切り）で増やせる。Zoom なら `us.zoom.xos`
  （`voice-notes setup` の「任意の機能」でも足せる）。
- 監視はメニューバーのアプリが面倒を見る（ON なら起動し、OFF なら止める）。これを終了すると
  （メニューの最後の項目か `voice-notes menubar stop`）自動録音も止まる。ON/OFF の印は `~/.config/voice-notes/auto-rec` の有無で、再起動後も残る。

```sh
bin/auto-rec-toggle.sh on|off|status   # メニューを使わずに切り替える
bin/mic-watch.sh                       # 監視だけ手で動かす（状態は /tmp/mic-watch-state に出る）
```

## 会議名を見出しに使う

録音を始めるとき、Teams の会議ウィンドウの名前を読んで、ノートの見出しと
文字起こしのファイル名に使う（手動・自動どちらの開始でも）。取れなければ
要約から作ったタイトルになる。

- 読むのは Teams の「ウィンドウ」メニューの項目。会議ウィンドウは「会議名 | 組織名 | アカウント」
  という名前で載るので、後ろ 2 つを落として会議名にする。メイン画面のウィンドウ
  （「チャット | …」など）は画面名で除く（`TEAMS_MAIN_PAGES`）。
- 会議を 2 つ以上開いていれば手前のものを採り、それでも決まらなければ要約から作る。
- 1 対 1 の通話では相手の名前が会議名になる。
- 会議に入る前の画面は「会議への参加 | 会議名」と前置きが付くので、それは落とす（`TEAMS_TITLE_PREFIXES`）。
  入る前に録音が始まっても、入った後と同じ会議名になる。
- **録音ヘルパー「voice-notes」に「アクセシビリティ」の権限が要る**（システム設定 > プライバシーとセキュリティ >
  アクセシビリティ で「voice-notes」を ON）。録音開始は `bin/voice-notes.app` の下で動くため。初回は
  「voice-notes が System Events を制御することを許可」のダイアログも出るので許可する
  （後から直すのは システム設定 > プライバシーとセキュリティ > オートメーション）。
  この権限が無ければ、同じ名前をウィンドウの一覧から読む（こちらはヘルパーの「画面収録」の権限を使う）。どちらも無いと
  通知を出し、「アクセシビリティ」の一覧に voice-notes を載せて読み直しを続けるので、録音中に ON にしても間に合う
  ことがある。録音そのものには影響しない。
- 録音を始めた直後に見つからなければ（入室前でウィンドウ名が揃っていない等）、録音が続く間
  15 秒おきに読み直す（`MEETING_TITLE_RETRY_SEC`、最長 `MEETING_TITLE_RETRY_MAX`=900 秒）。
  取れた時点で通知が出る。停止後に読まないのは、自動停止のときには会議ウィンドウがもう閉じているため。
- 何が読めてどう判断したかは `/tmp/rec-meeting-title.log` に残る（`MEETING_TITLE_LOG`）。
  会議名が付かなかったら、まずここを見る。
- 権限を付けたくないときは `voice-notes config set MEETING_TITLE 0`。

```sh
lib/meeting-title.sh --debug      # いま何が読めて、どう判断したかを見る
bin/teams-windows.sh --watch      # Teams のウィンドウ名を全部、変わるたびに表示する（調べもの用）
tail /tmp/rec-meeting-title.log   # 録音ごとの会議名の取得結果と読み直しの経過
```

## 録音中の画面をスクショに残す

資料を見ながら話す会議では、画面に出た資料を録音と一緒に残し、文字起こしノートに埋め込める。
ふだんは OFF にしておき、要る会議だけメニューの「📸 画面のスクショ」を ON にする（印は `~/.config/voice-notes/shots`。
再起動後も残る。録音中に ON にしてもよく、その場から撮り始める）。

- ON のとき、録音が始まると `lib/rec-shots.sh` が裏で動き、**いちばん手前のウィンドウ 1 枚**を 30 秒おきに撮る
  （`SHOT_TARGET=front`、`SHOT_INTERVAL`）。前回残したものと見た目が変わったとき（SSIM が `SHOT_SIMILAR`=0.80 未満）だけ
  `~/recordings/<録音ID>_shots/` に残す。参加者の映像が揺れただけでは残らない。
- 手前のウィンドウを撮るのは、**自分が資料を共有しているときは Teams の会議ウィンドウに資料が出ない**ため。
  相手の共有を見ている会議では、その Teams ウィンドウが手前にあるので同じ理屈で撮れる。Zoom や Meet、対面でも同じ。
  `SHOT_TARGET=meeting`（Teams の会議ウィンドウ固定）、`screen`（画面全体、メニューバーは切り落とす）も選べる。
- **手前のウィンドウ以外を撮りたいときは、メニューの「📸 画面のスクショ」の下にある「撮る対象」で選ぶ**。
  画面全体、Teams の会議ウィンドウ、**いま開いているウィンドウのどれか 1 枚**（`SHOT_TARGET=window`）から選べる。
  メニューバーのアプリは画面収録の権限を持たず、ウィンドウのタイトルを読めないので、その一覧ではアプリ名と大きさで並ぶ（表示中のウィンドウが先）。「ウィンドウ名を見て選ぶ（Terminal で）」は
  Terminal にタイトル付きの番号一覧を開く（`bin/shots-target.sh --pick`）。選んだ対象は設定ファイルに書かれるので
  変えるまで残り、録音中に変えれば次の撮影から効く。選んだウィンドウが閉じられたら、監視は同じアプリの同じタイトル → 
  同じアプリの手前のウィンドウ の順に探し、どれを採ったかをログに残す。
- ウィンドウ単位で撮る（`screencapture -l`）ので、**メニューバーもその 🔴 も写らない**。
- いま見ている画面を残したいときは、メニューの「📸 画面を撮る（まとめに入れる）」。
  メニューは合図を送るだけで、撮るのは監視側（メニューが閉じてから撮る）。
- **録音中に ⌘⇧3/4/5 で撮った macOS 標準のスクショも、停止時に取り込まれる**（ON の録音だけ）。
  保存先は `defaults read com.apple.screencapture location`（既定 ~/Desktop）から読む。
- 画像は `$VAULT/media/voice-notes/<録音ID>/` に置き、文字起こしノートの末尾「## 画面に出た資料」に
  時刻付きで埋め込む（`OUTPUT_TRANSCRIPT=0` なら要約のノートに入れる）。日付ノートの「文字起こし:」の行に枚数が付く。
- **資料の内容を要約にも反映したいときは `SHOT_DESCRIBE=1`**。停止後に `lib/describe-shots.py` が 1 枚ずつ
  画像入力に対応した LLM（`SHOT_PROVIDER` / `SHOT_MODEL`。既定は要約と同じ）に資料の内容を書き出させ（1 枚 10〜30 秒）、
  `[12:34 画面] …` の行として文字起こしの該当時刻に差し込んで要約に渡す。参加者の映像だけの画面は「資料なし」として捨てる。
  既定では行わない（停止後の処理が長くなるため）。API の provider なら画像も送られる。
- **録音ヘルパー「voice-notes」に「画面収録」の権限が要る**（システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音 で
  「voice-notes」を ON）。無ければ録音開始の直後に 1 回だけ通知が出て、その録音ではスクショを撮らない（録音は普通に進む）。

```sh
bin/shots-toggle.sh on|off|status                     # メニューを使わずに切り替える
bin/shots-target.sh screen                            # 撮る対象: front / screen / meeting、または window <id>（id は --list か bin/win-list）
bin/shots-target.sh --pick                            # いま開いているウィンドウを番号で選ぶ（Terminal で。タイトルが読める）
tail /tmp/rec-shots.log                               # 何を撮って何を捨てたか
SHOT_DESCRIBE=1 voice-notes process ~/recordings/20261130-090005   # 処理し直して、資料の内容も要約に入れる
lib/describe-shots.py ~/recordings/20261130-090005_shots --stats    # 画像の説明だけ（desc.tsv に溜まる。--force でやり直し）
SHOTS_TEST=front lib/rec-shots.sh ~/.cache/voice-notes/t/20260101-000000  # 録音せずに手前のウィンドウを 1 枚撮って終わる（権限の確認用。screen / meeting / window も可）
bin/win-list | awk -F'\t' '$4==0 && $9!=""'          # 画面に出ているウィンドウとタイトル（タイトルが空なら画面収録の権限が無い）
```

## 話者を分ける・名前を付ける

```sh
bin/setup-diarize.sh                  # 話者分離に要る Python 環境とモデルを用意する（初回だけ。約 1GB、Hugging Face のアカウントが要る）
bin/name-speakers.sh 20261110-140049 A=河地 B=ソミ          # 相手A・B が誰だったかを教える（表示だけ。--apply で書き込む）
bin/diarize-mic.sh 20261119-085936                          # mic 側だけを声で分け、話者ごとの秒数を表示（自分の声を覚えさせる前段）
bin/name-speakers.sh --apply --voice-only 20261119-085936 話者A=自分   # 自分の声を覚える。以後、対面の会議で「自分」が付く
```

`voice-notes setup` の「任意の機能」でも `bin/setup-diarize.sh` を走らせられる。
用意できたら `voice-notes config set DIARIZE 1`。

## ノートを開く

- メニューの「📝 最後のノートを開く」… 最後に書いたノート（`~/.config/voice-notes/last-note`）
- メニューの「📝 今日のノートを開く」… 今日の日付ノート（`OUTPUT_LAYOUT=daily` のときだけ出る）

```sh
bin/open-note.sh                      # 最後に書いたノート
bin/open-note.sh --today              # 今日の日付ノート（--today 2026-10-21 でその日）
bin/open-note.sh --print              # 開かずに、open へ渡すもの（URI かパス）を出す
```

`OUTPUT_TARGET=obsidian` なら `obsidian://open?path=…` で、`folder` なら既定のアプリで開く。
旧名の `bin/open-daily-note.sh` は `open-note.sh --today` を呼ぶラッパとして残っている。

## 古い録音を自動で片付ける

録音の wav は 1 時間の会議で mic+sys 合わせて 230MB ほどになり、放っておくとディスクを
食いつぶす。文字起こしは `$VAULT/transcripts/` に残るので、wav は処理し直すときにしか要らない。
そこで、**文字起こし済みの録音は 7 日より前のものを自動で消す**。

- メニューバーのスクリプトが 1 日 1 回、裏で `bin/cleanup-recordings.sh` を呼ぶ。
  メニューの「🧹 古い録音を片付ける」から今すぐ走らせることもでき、前回の結果がその下に出る。
- 「いつの録音か」はファイル名（`YYYYmmdd-HHMMSS`）で決める。文字起こし済みかどうかは
  `$VAULT/$NOTES_TRANSCRIPT_DIR/` に同じ日時で始まるファイルがあるかで決める。
- 文字起こしが無い録音（処理に失敗した、無音で飛ばした）は消さずに「保留」と出し、
  60 日より前になったら消す。`--dry-run` で何が保留されているか分かる。
- 消すのは `$REC_DIR` 直下の録音ファイルだけ。サブフォルダや別名のファイル、録音中のファイルには触らない。
- 何をいつ消したかは `~/.config/voice-notes/cleanup.log` に残る。
- `VAULT` が未設定のあいだは何もしない。

```sh
bin/cleanup-recordings.sh --dry-run   # 何を消すかを見るだけ
bin/cleanup-recordings.sh             # 今すぐ消す
REC_KEEP_DAYS=14 bin/cleanup-recordings.sh  # 一時的に 14 日まで残す
```

日数を変えるなら `voice-notes config set REC_KEEP_DAYS 14`（0 で片付けを止める）。

## 手で動かす

```sh
voice-notes start                     # 録音開始（bin/rec-start.sh）
voice-notes start --no-mic            # 自分のマイクを録らず、相手の声（Mac が鳴らす音）だけで録音開始
voice-notes stop                      # 停止して文字起こし→要約→ノートへの書き出しまで（bin/rec-stop.sh）
voice-notes menubar start             # メニューバーに 🎙️ を出す（ログイン時にも出る。stop で消し、status で出ているかを確かめる）
voice-notes process ~/recordings/20261021-130000   # 既存の録音を処理し直す（bin/process-audio.sh）
ASR_ENGINE=whisper voice-notes process ~/recordings/20261021-130000   # whisper で処理し直して比べる（whisper-cli が要る）
ASR_LANG=en voice-notes process ~/recordings/20261120-140034      # 英語の会議を処理し直す。文字起こしも要約も英語（「英語の会議」を参照）
SUM_TEMPLATE=oneonone voice-notes process ~/recordings/20261120-140034   # 別のテンプレートで要約し直す

cat transcript.txt | lib/fix-transcript.py --stats   # 幻聴と反復の除去だけ
cat transcript.txt | lib/summarize.py --stats        # 要約だけ
lib/summarize.py --list-templates                    # テンプレートの一覧
cat summary.md | lib/polish-summary.py --stats       # 推敲だけ（POLISH の設定に従う）
lib/llm.py --ping                                    # 要約 AI に接続できるか
lib/terms.py                          # 用語集の一覧
lib/terms.py --prompt                 # 要約の指示に差し込まれる文面
cat summary.md | lib/tags.py --pick --title タイトル --stats   # タグ選びだけ
lib/tags.py                           # タグ辞書の一覧
lib/tags.py --candidates              # 辞書に無いタグの候補（LLM が挙げた回数の多い順）
bin/retag-notes.sh                    # 過去の文字起こしノートにタグを付け直す（プレビュー。--apply で書き込む）
bin/dedup-notes.sh --since=2026-10-26 # 過去の文字起こしノートから漏れ込みの重複を落とす（プレビュー。--apply で書き込む）
```

`~/.local/bin/voice-notes` は install.sh が張る symlink。`~/.local/bin` が PATH に無ければ、
install.sh の表示どおり `~/.zshrc` に `export PATH="$HOME/.local/bin:$PATH"` を足す。

## 要約テンプレート

テンプレートは「要約の節の並び」と「AI への指示」を 1 つの `.md` にまとめたもの。

| 名前 | 表示名 | 節 | タスク表 |
|---|---|---|---|
| `minutes`（既定） | 議事録 | 概要／議題ごとの詳細／決定事項／タスク／未決・要確認事項 | タスク |
| `oneonone` | 1on1 | 近況／相談・課題／フィードバック／次回まで | 次回まで |
| `sales` | 商談 | 顧客の状況／課題／提案／次のアクション | 次のアクション |
| `lecture` | 講演・ウェビナー | 要点／学び／疑問 | なし |
| `simple` | シンプル | 概要／要点／ToDo | なし |

切り替え方は 3 つ。

- メニューの「📝 要約テンプレート」のサブメニューから選ぶ（次の録音から効く）
- `voice-notes config set SUM_TEMPLATE oneonone`
- 1 回だけなら `SUM_TEMPLATE=oneonone voice-notes process ~/recordings/<録音ID>`

自分のテンプレートを作る:

```sh
voice-notes templates new teirei --from minutes   # ~/.config/voice-notes/templates/teirei.md ができる
${EDITOR:-vi} ~/.config/voice-notes/templates/teirei.md
voice-notes templates check teirei                # フロントマターを検証する
voice-notes config set SUM_TEMPLATE teirei
```

フロントマターの書き方（標準ライブラリで読むので、`key: value` と `- 項目` のリストだけ）:

```markdown
---
name: 議事録                  # メニューと一覧に出る名前
description: 会議の議事録。…   # 一覧に出る説明
sections:                     # 要約の ### 見出し。要約がこれを全部含むか検証し、欠けていれば作り直す
  - 概要
  - タスク
task_table: タスク            # この節を「やること／担当／期限」の 3 列の表として検証する（無ければ表の検査をしない）
title: true                   # 1 行目に「タイトル: …」を要求する（false ならタイトルを作らない）
---
（ここから下が AI への指示）
```

本文に書けるプレースホルダ: `{{PROFILE}}`（profile.txt の内容）、`{{ME}}`（me.txt から作る「あなたはこう呼ばれます」の文）、
`{{TERMS}}`（用語集）、`{{SECTIONS}}`（`### 名前` を並べたもの）。
同じ名前なら `~/.config/voice-notes/templates/` のものが出荷版（`data/templates/`）より優先される。

## 業種・役割（プロファイル）

要約 AI に「あなたはどんな仕事をしているか」を伝え、聞き間違いの一般語を仕事の文脈で読み替えさせる
（例: エンジニアなら「補修→保守」「可動→稼働」）。中身は `~/.config/voice-notes/profile.txt` の自由文で、
テンプレートの `{{PROFILE}}` に入る。

```sh
voice-notes profiles list              # it-engineer / sales / consulting / manufacturing / backoffice / general
voice-notes profiles show sales
voice-notes profiles use sales         # profile.txt に写す（今の内容は profile.txt.bak に退避）
${EDITOR:-vi} ~/.config/voice-notes/profile.txt   # 自分の仕事に合わせて書き足す
```

## 英語の会議

`ASR_LANG=en` で文字起こしが英語になり、要約もそれに従う。`SUM_LANG`（要約・タイトル・タグの指示・推敲の言語）の既定は `ASR_LANG` なので、1 回だけなら変数 1 つで足りる。

```sh
ASR_LANG=en voice-notes process ~/recordings/20261204-140023   # この録音だけ、文字起こしも要約も英語で
voice-notes config set ASR_LANG en                             # これからの会議をすべて英語で
voice-notes config set SUM_LANG en                             # 文字起こしは日本語のまま、要約だけ英語で書く
```

録音ごとに決めさせるなら `voice-notes config set ASR_LANG auto`。まず会議名を見る（`English` か `英語` が入っていれば英語、`日本語` か `Japanese` なら日本語。パターンは `ASR_LANG_EN_TITLES` / `ASR_LANG_JA_TITLES`）。決まらなければ、相手側の音声を日本語で一度仮認識し（数秒）、英字の割合で決める。英語の会議を日本語として認識すると英字の断片と片仮名の混ざった文になり英字が 9 割前後、英語の用語が混ざる日本語の会議は 1〜2 割に収まる（`ASR_LANG_AUTO_LATIN`、既定 0.4）。`ASR_ENGINE=whisper` では `auto` を whisper 自身に渡す。どちらでも要約は判定した言語に追従する。判定は会議単位で、発話単位ではない。途中で言語が切り替わる会議も 1 言語で文字起こしされ、もう一方の言語の発話は崩れる。

`SUM_LANG=en` で変わるもの:

- **テンプレート** — `<名前>.md` の代わりに `data/templates/<名前>.en.md` を使う。同梱の 5 つにはすべて英語版があり、節の名前も英語（`minutes` なら `Overview` / `Discussion by topic` / `Decisions` / `Tasks` / `Open questions`）、表は `| Task | Owner | Due |`。探す順は `~/.config/voice-notes/templates/<名前>.en.md` → `data/templates/<名前>.en.md` → 同じ 2 か所の `<名前>.md`。自分で作ったテンプレートに英語版が無ければ、そのまま使う。`voice-notes templates list` に英語版は別項目として出ない。`templates show` と `templates new --from` は `SUM_LANG=en` の間は英語版を取る。
- **プロファイル** — `profile.txt` の隣に `profile.en.txt` があればそれ（`SUM_LANG=en voice-notes profiles use it-engineer` が書く）。`profile.txt` が同梱プリセットの写しのままなら、そのプリセットの英語版を使う。どちらでもなければ日本語の文がそのまま英語の指示に入る（LLM は読める）。
- **指示文** — 用語集のブロック、「自分の呼ばれ方」のブロック、タイトルとタグの指示、画面の説明（`SHOT_DESCRIBE=1`）、推敲の指示（`data/polish-prompt.en.txt`。`POLISH=claude-cli` では `/yomiyasu` ではなく英語の素の指示）が英語になる。タイトルは 20 文字ではなく 60 文字まで。
- **検証** — 要約を作り直させる検査（節の欠落、文末の途切れ、3 列でないタスク表、「the team」のような曖昧な担当）は日英どちらも読み、なし／未定 の代わりに `None` / `TBD` を認める。

変わらないもの（[issue #6](https://github.com/vtakaj/voice-notes/issues/6) の後半）: 文字起こしの話者ラベル（自分、相手A、話者A、画面）、ノートの見出しとタグ、CLI の出力、メニュー。英語テンプレートがラベルの意味を LLM に説明するので、要約には漏れない。辞書（`terms.tsv`、`tags.tsv`、`me.txt`）はどちらの言語でもそのまま使う。

## 推敲

`POLISH` で、要約の文章をもう一度 AI に整えさせるかを決める。既定は `off`。

- `api` … 要約 AI（`SUM_PROVIDER`）に `data/polish-prompt.txt` の指示（意味を変えない・情報を足さない・Markdown の構造を保つ）を渡して整える。
- `claude-cli` … Claude Code（`claude -p`）の `/yomiyasu` スキルで整える。Claude Code と `~/.claude/skills/yomiyasu` が要る。
  要約の本文を Anthropic に送る。

推敲は `claude` コマンドが見つからない・失敗した・時間切れ・推敲後の本文が検証に落ちた、
のどの場合も**推敲前の要約をそのまま使う**。推敲のせいで要約が消えることはない。
何を直したかは `/tmp/rec-stop.log` に「変えたところ」として残る。

## 辞書（~/.config/voice-notes/）

音声認識は固有名詞と専門用語を外す。その直し方が3種類あり、**役割が違う**。
置き場所は `VN_USER_DATA`（既定 `~/.config/voice-notes/`）。無ければリポジトリの `data/` も探す。

| ファイル | 使う所 | 役割 |
|---|---|---|
| `terms.tsv` | 要約時 | 正しい表記を要約の指示に添え、LLM に文脈で判断させる。要約に誤表記が残っていたら作り直す。最後の保険として機械置換もする |
| `noise.tsv` | 文字起こし直後 | 「ご視聴ありがとうございました」のような幻聴の定型句を消す。出荷版（`data/noise.tsv`）とユーザー版の両方を読む |
| `vocab.txt` | 文字起こし時 | whisper の初期プロンプトの材料（`ASR_ENGINE=whisper` かつ `WPROMPT=1` のときだけ）。既定の Apple 音声認識には語彙を渡す手段がなく**効かない**（architecture.md「Apple の音声認識に語彙ヒントを渡せない理由」） |
| `vocab-ignore.txt` | 候補探し | 「これは誤認識ではない」と判断済みの語。提案から除くため |
| `corrections.tsv` | （なし） | **どこからも読まれていない**。中身は `terms.tsv` / `noise.tsv` へ移す（下記「既知の問題 2」） |
| `me.txt` | 要約時 | 会議で自分がどう呼ばれるか。自分のタスクを「相手待ち」に振り分けさせないため。`voice-notes setup` が書く |
| `tags.tsv` | 要約後 | 文字起こしノートに付けてよいタグと、その手がかりになるキーワード |
| `voices.json` | 話者分離時 | 会議の相手の声の特徴（名前付き）。`bin/name-speakers.sh` が溜める。手では書かない。「自分」の名前で自分の声も入れられる（対面の会議で自分を見分けるため） |

`voice-notes setup` の「辞書」の手順が、`terms.tsv` `tags.tsv` `vocab.txt` `vocab-ignore.txt` が無ければ
リポジトリの `data/*.example` から作る（見本の行はコメントにしてある。書き方の参考に残す）。
ある辞書には触らない。辞書が無くても動く（用語の正規化と自分の呼ばれ方の扱いが効かなくなり、
タグは `文字起こし` だけになる）。

これらの辞書には顧客名や人名（`voices.json` は声の特徴という生体情報）が入るので、リポジトリには置かない。
以前リポジトリの `data/` に置いていたものは `voice-notes migrate` で `~/.config/voice-notes/` へ移せる（`--dry-run` で確認だけ）。
`whisper-prompt.txt` は `vocab.txt` から生成されるファイル。

### 辞書を育てる

```sh
bin/suggest-corrections.sh            # 文字起こしノートを走査し、辞書に未登録の頻出語を探す（terms.tsv を育てる入口）
lib/tags.py --candidates              # タグの候補を回数の多い順に見る
bin/retag-notes.sh --apply            # tags.tsv を足したら、過去のノートにも効かせる
```

`suggest-corrections.sh` は `$VAULT/transcripts/*.md` を走査し、`vocab.txt` / `vocab-ignore.txt` / `terms.tsv` にある語を除いて候補を出す。
誤認識なら `terms.tsv` に正しい表記と誤認識の例を、誤認識でなければ `vocab-ignore.txt` に足す。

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
  `~/.config/voice-notes/tag-candidates.tsv` に貯まる。`lib/tags.py --candidates` で回数の多い順に見て、
  何度も挙がる語を `tags.tsv` へ足す。足したら `bin/retag-notes.sh` で過去のノートにも効かせる。

`bin/retag-notes.sh` が書き換えるのはフロントマターの `tags` だけで、
辞書に無いタグ（手で足したもの）は残す。書き込む前に vault の
`.transcripts_backup_<日時>/` へ元のファイルを退避する。

**文字起こし本文は書き換えない**という方針になっている。生の記録として残し、
用語の正規化は要約を作るときに文脈込みで行う。
「確度」と「撮影角度」のように文脈でしか判別できない語があるため。

## 依存するもの

`install.sh` が入れるもの、選んだときだけ入るもの、自分で入れるもの。macOS 専用（`avfoundation`、`osascript`、
`date -j` 等に依存）。

| | 入れ方 | 用途 |
|---|---|---|
| macOS 26 以降 | — | 音声認識（SpeechAnalyzer）。日本語モデルは初回に macOS が自動で取る |
| Xcode Command Line Tools (`swiftc`) | `xcode-select --install`（install.sh が起こす） | 録音・タップ・音声認識・ウィンドウ一覧の補助プログラムのビルド。無ければマイクは ffmpeg で録る（音が約1割欠ける） |
| Homebrew | 自分で入れる（install.sh は入れない） | 下の 4 つを入れる |
| ffmpeg / jq / switchaudio-osx | install.sh（`Brewfile`） | 前処理と入力デバイスの一覧 / 文字起こしの JSON / 出力デバイス名の取得と切替 |
| Ollama | ウィザードで `ollama` を選んだとき（`brew install --cask ollama`） | この Mac での要約（`http://localhost:11434`）。モデル `gemma4:latest` は約 9.6GB |
| BlackHole 2ch | ウィザードで `blackhole` を選んだとき（`brew install --cask blackhole-2ch`。管理者パスワードが要る） | 従来の相手の声の録り方。Audio MIDI 設定で BlackHole をプライマリにした「複数出力装置」も要る |
| Claude Code (`claude`) + yomiyasu スキル | 自分で入れる | `POLISH=claude-cli` のときだけ |
| whisper.cpp (`whisper-cli`) | 自分で入れる | `ASR_ENGINE=whisper` のときと、apple が失敗したときの代役 |
| uv + pyannote.audio（任意） | `bin/setup-diarize.sh` | 話者分離（`DIARIZE=1`）。`~/.cache/voice-notes/pyannote-venv` に作る（約 1GB）。モデルの初回取得に Hugging Face のアカウントが要る |
| python3 | macOS 付属 | 標準ライブラリのみ。追加パッケージなし |

モデルの置き場所（`voice-notes config set` で変えられる）:

- whisper … `~/whisper-models/ggml-large-v3-turbo.bin`（1.5GB）
- 話者分離 … `~/.cache/voice-notes/hf/`（pyannote のモデル、31MB）と `~/.cache/voice-notes/pyannote-venv/`（Python 環境、約 1GB）

## ディレクトリ構成

```
config.sh      設定の既定値。ユーザー設定（~/.config/voice-notes/config.sh）を読んでから既定を埋める
install.sh / uninstall.sh / Brewfile
bin/           実行エントリ
  voice-notes           CLI の入口（サブコマンドは lib/cli/<名前>.sh）
  rec-start.sh          録音開始（rec-audio と rec-tap を起こす。無ければビルドする。Teams の会議名も読む）
  rec-audio             ↑がビルドするマイクの録音プログラム（git には入れない）
  rec-tap               ↑がビルドする「Mac が鳴らす音」の録音プログラム（git には入れない）
  speech-ja             process-audio.sh がビルドする音声認識プログラム（git には入れない）
  rec-stop.sh           停止 → process-audio.sh
  rec-start-term.sh     ↑を Terminal のウィンドウで起動（メニューバー用。出力を見せるため。ウィンドウは1枚を使い回す）
  rec-stop-bg.sh        ↑を nohup で実行し即復帰（メニューバー用）
  mic-watch.sh          どのアプリがマイクを使っているかを統合ログから見張り、状態ファイルに書く
  auto-rec-toggle.sh    自動録音の ON/OFF（メニューバー用。判断と開始/停止はメニューのスクリプト側で行う）
  process-audio.sh      文字起こし→補正→要約→ノート書き出し。本体
  cleanup-recordings.sh 古い録音(wav)を消す。メニューバーのスクリプトが1日1回呼ぶ（--dry-run で確認だけ）
  suggest-corrections.sh  transcripts/ を走査し、辞書に未登録の頻出語を探す（terms.tsv を育てる入口）
  retag-notes.sh          過去の文字起こしノートにタグを付け直す（辞書を育てたあとに使う）
  dedup-notes.sh          過去の文字起こしノートから、スピーカーの漏れ込みでできた「自分」の重複を落とす
  setup-diarize.sh        話者分離（DIARIZE=1）に要る Python 環境とモデルを用意する
  name-speakers.sh        「相手A は河地さん」と教える。ノートを実名にし、声を覚える（lib/name-speakers.py の入口）。「話者A=自分」で自分の声も
  diarize-mic.sh          録音の mic 側だけを声で分け、話者ごとの声の特徴を残す（自分の声を覚えさせる前段。ノートには触らない）
  open-note.sh            最後のノート／今日の日付ノートを開く（メニューバー用。旧名 open-daily-note.sh はラッパ）
  teams-windows.sh        【検証用】Teams のウィンドウ名を全部表示する。会議名が取れないときの調べもの
  rec-shot.sh             「📸 画面を撮る」（メニューバー用）。録音中のスクショ監視に合図を送るだけ
  shots-toggle.sh         画面のスクショの ON/OFF（メニューバー用。録音中に ON にすればメニューのスクリプトが監視を起こす）
  shots-target.sh         スクショで撮る対象を選ぶ。手前のウィンドウ／画面全体／会議ウィンドウ／自分で選んだウィンドウ 1 枚（メニューバー用。--pick は Terminal で一覧から選ぶ）
  win-list                lib/rec-shots.sh がビルドするウィンドウ一覧プログラム（git には入れない）
lib/           部品
  config-lib.sh         設定ファイルの読み書き・ユーザーデータの探索・キーチェーン
  vnpaths.py            Python 側のパス解決（ユーザーデータ → data/ の順）と API キーの探索
  llm.py                要約・タグ・画像説明・推敲が使う LLM クライアント（ollama / anthropic / openai）
  write-notes.sh        ノート（要約・文字起こし・画像）の書き出し。process-audio.sh が呼ぶ
  cli/                  voice-notes のサブコマンド
  setup/                初期設定ウィザードの各手順
  rec-audio.swift       入力デバイス1つを WAV に録る。bin/rec-audio のソース
  rec-tap.swift         Mac が鳴らす音を WAV に録る（プロセスタップ／ScreenCaptureKit）。bin/rec-tap のソース
  make-multi-output.swift  BlackHole 入りの複数出力装置を作る（ウィザードが blackhole を選んだときに使う）
  meeting-title.sh      Teams でいま開いている会議の名前を 1 行で出す（rec-start.sh が呼ぶ）
  meeting-title-watch.sh 録音開始時に会議名が取れなかったとき、録音中に読み直す
  rec-shots.sh          録音中、選んだ対象（既定は手前のウィンドウ）を定期的に撮り、変わったものだけ <BASE>_shots/ に残す
  rec-shots-start.sh    ↑を、いまの録音に対して録音ヘルパーの下で切り離して起こす
  app-run.sh            コマンドを bin/voice-notes.app（権限の付く先）の下で動かす（rec-start.sh などが呼ぶ）
  app-build.sh          app-run.swift から bin/voice-notes.app を作る（install.sh と voice-notes update が呼ぶ）
  menubar.swift         メニューバーのアプリ。menu/recording.sh を 2 秒ごとに実行し、その出力を 🎙️ のメニューとして表示する。bin/voice-notes-menu.app の元
  menubar-build.sh      menubar.swift から bin/voice-notes-menu.app を作る（install.sh、voice-notes update、voice-notes menubar start が呼ぶ）
  win-list.swift        画面のウィンドウ一覧（CGWindowID・タイトル・位置）を出す。bin/win-list のソース
  collect-shots.sh      録音中に ⌘⇧3/4 で撮った macOS 標準のスクショを <BASE>_shots/ に取り込む（process-audio.sh が呼ぶ）
  describe-shots.py     スクショの資料の内容を LLM（画像入力）に書き出させ、desc.tsv に溜める
  speech-ja.swift       macOS の音声認識で文字起こしし whisper と同じ形の JSON を書く。bin/speech-ja のソース
  dedup-bleed.py        スピーカーからマイクに漏れた相手の声（「自分」に出る重複）を落とす
  diarize.py            相手側の文字起こしを声で「相手A」「相手B」…に分ける（pyannote。DIARIZE=1 のとき）。覚えた声には名前を付ける。
                        対面の会議では mic 側にも掛け（--label 話者）、「自分」「話者A」「話者B」…に分ける
  name-speakers.py      ↑に名前を教える。ノートのラベルを実名に書き換え、声を voices.json に溜める
  fix-transcript.py     反復ループの圧縮と幻聴の除去
  summarize.py          テンプレートに沿って要約。完結性を検証して駄目なら作り直す
  polish-summary.py     要約の推敲（POLISH=api / claude-cli）。駄目なら元に戻す
  terms.py              用語集の読み込みと適用（summarize.py が import する）
  tags.py               文字起こしノートに付けるタグを要約から選ぶ（辞書にあるタグだけ）
  build-whisper-prompt.sh  vocab.txt → whisper の初期プロンプト
data/          出荷するデータ（templates/・profiles/・polish-prompt.txt・noise.tsv・辞書の *.example）
docs/          設計ドキュメント
menu/          メニューを出力するスクリプト。bin/voice-notes-menu.app が 2 秒ごとに実行する。出力は SwiftBar の行の書式のまま
tests/         unittest と sh のスモークテスト（tests/run.sh）
```

各スクリプトは自分の位置からリポジトリのルートを割り出す。

```sh
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
```

`readlink -f`（Python 側は `os.path.realpath`）を通すので、symlink 経由で呼ばれても
実体に解決する。リポジトリごと別の場所へ移しても動く。

## 出力先と一時ファイル

```
$VAULT/daily_notes/YYYY-MM-DD.md     要約の追記先（OUTPUT_LAYOUT=daily。録音を開始した日のノート）
$VAULT/meetings/YYYY-MM-DD_HHMM_<タイトル>.md   会議ごとのノート（OUTPUT_LAYOUT=meeting）
$VAULT/transcripts/<日付>_<時刻>_<タイトル>.md   全文文字起こし（フロントマターにタグ。OUTPUT_TRANSCRIPT=0 なら作らない）
$VAULT/media/voice-notes/<録音ID>/              ノートに埋め込む画面のスクショ
~/.config/voice-notes/config.sh                 ユーザー設定
~/.config/voice-notes/last-note                 最後に書いたノートのパス（「最後のノートを開く」用）
~/.config/voice-notes/tag-candidates.tsv        辞書に無いタグの候補（日付・候補・ノート名）
$REC_DIR/YYYYmmdd-HHMMSS_{mic,sys}.wav           録音
$REC_DIR/YYYYmmdd-HHMMSS_out.txt                 録音開始時の出力デバイス名（漏れ込みの除去を掛けるかの判断に使う）
$REC_DIR/YYYYmmdd-HHMMSS_title.txt               録音開始時に Teams から読めた会議名（無ければファイルも無い）

/tmp/rec-pid           録音中のプロセスの PID（mic/sys の2行）
/tmp/rec-audio-*.log   録音プログラムのログ（録れた長さと、無音で埋めた欠落。mic/sys）
/tmp/rec-build.log     録音プログラムのビルドログ
/tmp/rec-tap-build.log rec-tap のビルドログ
/tmp/rec-tap-probe.log rec-tap の権限確認（--probe）の結果
/tmp/rec-asr-build.log 音声認識プログラム（bin/speech-ja）のビルドログ
/tmp/rec-asr.log       音声認識の実行ログ（音声の長さ・処理時間・セグメント数）
/tmp/rec-diarize.log   話者分離の実行ログ（人数・話者ごとの秒数・処理時間。失敗の理由もここ）
/tmp/rec-diarize-mic.log   同じく mic 側（対面の会議で掛けたとき）
~/.config/voice-notes/speakers/<録音ID>.json   その録音の話者ごとの声の特徴と秒数（数 KB）。name-speakers.sh が後から読む
~/.config/voice-notes/speakers/<録音ID>.mic.json   同じく mic 側（対面の会議、または bin/diarize-mic.sh で作ったもの）
/tmp/rec-current       録音中ファイルのベース名
/tmp/rec-prev-output   復帰先の出力デバイス（SYS_CAPTURE=blackhole のときだけ）
/tmp/rec-stop.log      停止処理のログ（メニューバーから裏で走るため、失敗はここに出る。追記式で、停止ごとに日時の区切り行が入る）
/tmp/rec-process.lock  処理中の印（pid）。会議が続けて終わって停止処理が重なったとき、後の処理はこれが消えるまで待つ
/tmp/rec-warned-*      止め忘れ通知を出した印
/tmp/rec-auto          いまの録音を自動で始めた印（call_since/started_at）。自動停止はこれがある時だけ
/tmp/mic-watch-state   監視の状態（present/since/updated/apps/wpid）
/tmp/mic-watch-pid     監視スクリプトの PID（監視が 5 分ごとに touch する。macOS の tmp_cleaner に消されないため）
/tmp/mic-watch.log     監視のログ（マイク使用の変化が1行ずつ残る）
/tmp/auto-rec.log      自動開始・停止の判断ログ（何を根拠に動いたか）
~/.config/voice-notes/auto-rec   自動録音 ON の印（再起動後も残る）
~/.config/voice-notes/cleanup.log    古い録音を消した記録（何をいつ消したか）
~/.config/voice-notes/cleanup-last   前回の片付けの日時と結果。メニューバーのスクリプトが「今日はもう走ったか」の判断に使う

~/.cache/voice-notes/yomiyasu/   推敲（POLISH=claude-cli）の作業場所。summary.md（推敲前）と summary.final.md（推敲後）、
                                 yomiyasu の検査記録(.yomiyasu/)。毎回消してから使う
~/.cache/voice-notes/hf/             話者分離のモデル（pyannote）。bin/setup-diarize.sh が取る。以降は通信しない
~/.cache/voice-notes/pyannote-venv/  話者分離の Python 環境（約 1GB）。同上
```

日付は**処理した日ではなく録音を開始した日**で決まる。日をまたいだ録音も開始日側に入る。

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
`terms.tsv` へ移されずに残ったものと思われる（件数は作者の環境のもの）。

### 3. `REC_DIR` を変えると野良プロセスの検出が外れる

`rec-start.sh` と `rec-stop.sh` が多重録音を防ぐために
`pgrep -f "(rec-audio|rec-tap|ffmpeg.*avfoundation).*recordings/"` というパターンを使っている
（`config.sh` の `REC_PROC_PATTERN`）。
`REC_DIR` をディレクトリ名ごと変える場合は、このパターンも直す必要がある
（`voice-notes config set REC_PROC_PATTERN '…'`）。

### 4. マイク監視（`mic-watch.sh`）が多重に動くことがある（2026-11-10 に直した）

日付が変わる 00:00:01 に新しい監視が起動して古いものが残り、2026-11-10 には 3 本が同時に動いていた
（`/tmp/mic-watch.log` に `mv: rename …: No such file or directory` が 1 万行以上。朝会で Teams が
マイクを使い始めても録音が始まらなかった）。

原因は macOS の `/usr/libexec/tmp_cleaner`（毎日 0:00）。`/tmp` 直下で 3 日より長く触られていない
ファイルを消すが、macOS は読んでも atime を進めないため、起動時に 1 度書くだけだった
`/tmp/mic-watch-pid` が 4 日目の 0:00 に消えていた。メニューバーのスクリプトは監視が死んだと見てもう 1 本起こし、
古い方は PID ファイルに載っていないので止まらなかった。

直し方: 監視が 5 分ごとに PID ファイルを `touch` し、消えていれば書き直し、別の監視が持ち主になって
いれば自分が終了する。状態ファイルの一時名にも PID を付けた。メニューバー側も、状態を書いた監視が
PID ファイルの持ち主と違えば止める。詳しくは `architecture.md` の第 8 節。

**直す前から動いている監視には効かない**ので、修正を取り込んだら一度だけ立て直す
（メニューバーが 2 秒以内に新しい監視を起こす。会議中でも録音は続く）:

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
`voice-notes process ~/recordings/<ID>` で処理し直せる）。
録音の停止直後は数分間、`bin/` と `lib/` のシェルスクリプトを編集しない（`voice-notes update` もしない）。
Python と Swift のプログラムは起動時に読み切るので、この問題は起きない。
