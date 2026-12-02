# 置き場所・使う機器・使うモデルをまとめて決める。
#
# bin/ と lib/ のシェルスクリプトが、自分の位置からリポジトリのルートを
# 割り出した上でこれを読み込む。読み込む側が $ROOT を決めてから
#   . "$ROOT/config.sh"
# と呼ぶ約束になっている。
#
# 値の決まり方（強い順）:
#   1. 環境変数              … 一時的な上書き。VAULT=~/別のvault bin/rec-stop.sh
#   2. ユーザー設定ファイル  … $VN_CONFIG_DIR/config.sh（既定 ~/.config/voice-notes/config.sh）。
#                              voice-notes config set KEY VALUE が書く。手で編集してもよい
#   3. このファイルの既定値  … 下の ${VAR:-既定}
# このファイル（リポジトリの config.sh）は直さず、変えたい値はユーザー設定ファイルに書く。

# GUI(SwiftBar)から呼ばれると PATH が最小になるため明示する。
# このファイルより前に走るのはルート解決だけで、そこでは
# /usr/bin/readlink と /usr/bin/dirname を絶対パスで呼んでいる。
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

# リポジトリ内の置き場所。Python 側（ヒアドキュメント）にも渡すので export する。
export ROOT
export DATA="$ROOT/data"     # 出荷するデータ（テンプレート・プロファイル・辞書の *.example）。ユーザーの辞書は VN_USER_DATA
export LIB="$ROOT/lib"       # 文字起こしの後処理と要約

# --- ユーザー設定の読み込み ---
# ユーザー設定・辞書・テンプレートの置き場所。環境変数でだけ変えられる（ユーザー設定ファイルには書けない）。
export VN_CONFIG_DIR="${VN_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/voice-notes}"
# vn_config_get / vn_config_set / vn_user_file / vn_template_path / vn_secret_get などの関数
. "$LIB/config-lib.sh"
# ユーザー設定ファイルの KEY=value を、まだ設定されていない変数にだけ入れる（空文字で設定された環境変数は「設定済み」として尊重する）。
# 値の先頭の ~ と $HOME は展開する。それ以外の展開はしない（書き方は lib/config-lib.sh の冒頭）。
vn_config_load
# 辞書（terms.tsv など）・profile.txt・templates/ の置き場所。既定は VN_CONFIG_DIR と同じ。
# 読むときは vn_user_file NAME（ここ → リポジトリの data/ の順に探す）。voice-notes migrate で data/ から移せる。
export VN_USER_DATA="${VN_USER_DATA:-$VN_CONFIG_DIR}"

# --- 置き場所 ---
# ノートの置き場所（OUTPUT_TARGET=obsidian なら Obsidian の vault、folder ならただのフォルダ）。
# 日付ノート（NOTES_DAILY_DIR）と全文文字起こし（NOTES_TRANSCRIPT_DIR）はこの下に作る。
# 既定は空。空のままだと録音の処理は「voice-notes setup を実行してください」と言って止まる（vn_require_vault）。
export VAULT="${VAULT:-}"
# VAULT が空なら説明を出して止める。ノートを書くスクリプトが最初に呼ぶ（呼ぶ側は 1 行書くだけ）。
vn_require_vault() {
  [ -n "$VAULT" ] && return 0
  echo "ノートの保存先（VAULT）が設定されていません。voice-notes setup を実行してください" >&2
  echo "  （すぐ決めるなら: voice-notes config set VAULT ~/Documents/voice-notes）" >&2
  exit 1
}
# ノートの書き方（lib/write-notes.sh）。
#   OUTPUT_TARGET … obsidian（[[リンク]]、obsidian:// で開く）/ folder（相対リンク、open で開く）
#   OUTPUT_LAYOUT … daily（日付ノートに節を追記）/ meeting（会議ごとに 1 ファイル）
#   OUTPUT_TRANSCRIPT … 1 なら全文文字起こしを別ファイルに残す。0 なら要約だけ
export OUTPUT_TARGET="${OUTPUT_TARGET:-obsidian}"
export OUTPUT_LAYOUT="${OUTPUT_LAYOUT:-daily}"
export OUTPUT_TRANSCRIPT="${OUTPUT_TRANSCRIPT:-1}"
# $VAULT の下のフォルダ名。
export NOTES_DAILY_DIR="${NOTES_DAILY_DIR:-daily_notes}"        # 日付ノート（OUTPUT_LAYOUT=daily）
export NOTES_MEETING_DIR="${NOTES_MEETING_DIR:-meetings}"       # 会議ごとのノート（OUTPUT_LAYOUT=meeting）
export NOTES_TRANSCRIPT_DIR="${NOTES_TRANSCRIPT_DIR:-transcripts}"   # 全文文字起こし
# 録音した wav の置き場所。
# ※ ディレクトリ名を変えるなら、下の REC_PROC_PATTERN も合わせて直すこと。
export REC_DIR="${REC_DIR:-$HOME/recordings}"
# rec-start.sh / rec-stop.sh が、止め損ねた録音プロセスを探すのに使うパターン（pgrep -f）。
REC_PROC_PATTERN="${REC_PROC_PATTERN:-(rec-audio|rec-tap|ffmpeg.*avfoundation).*recordings/}"

# --- 録音に使うプログラム ---
# rec-audio … bin/rec-audio（lib/rec-audio.swift を rec-start.sh が初回にビルドする）。既定。
# ffmpeg    … ffmpeg の avfoundation 入力。音声バッファの約1割を取りこぼす（実測で録音の
#             10〜12% が欠落）ので、rec-audio が使えないときの保険。
# rec-audio のビルドや起動に失敗したときは、rec-start.sh が自動で ffmpeg に切り替える。
REC_ENGINE="${REC_ENGINE:-rec-audio}"

# --- 録音に使う入力デバイス ---
# ffmpeg -f avfoundation -list_devices true -i "" で出る名前と一致させる。
# MIC_NAME が空なら、rec-start.sh が入力一覧から Built-in / 内蔵 / MacBook を含む最初の入力（内蔵マイク）を使う。
MIC_NAME="${MIC_NAME:-}"                       # 自分の声
SYS_NAME="${SYS_NAME:-BlackHole 2ch}"          # 相手の声/PC音（SYS_CAPTURE=blackhole のとき）
# 相手の声（Mac が鳴らす音）の録り方。
#   tap       … Core Audio のプロセスタップ（bin/rec-tap、lib/rec-tap.swift）で、出力デバイスの手前の音を直接録る（既定）。
#               BlackHole も複数出力装置も要らず、出力デバイスも切り替えない。Terminal に
#               「画面収録とシステムオーディオ録音」の許可が要る（初回にダイアログが出る）
#   blackhole … 従来の方法。BlackHole（SYS_NAME）と、BlackHole 入りの複数出力装置が要る。録音中だけ出力を切り替える
#   off       … 録らない（対面の会議だけの人向け。--no-mic の逆）
export SYS_CAPTURE="${SYS_CAPTURE:-tap}"
# 自分のマイクを録るか。0 にすると BlackHole（相手の声/PC音）だけを録り、_mic.wav を作らない。
#   聞くだけの会議やウェビナー、ミュート中の独り言をノートに残したくないときに使う。
#   Teams のミュートは Teams が送らなくするだけで、この録音はマイクを直接開いているので、
#   ミュート中の声もふだんは「自分」として文字起こしされる。
#   ふだんは 1。1 回だけ切るならメニューの「🔴 録音開始（マイクなし）」か bin/rec-start.sh --no-mic。
REC_MIC="${REC_MIC:-1}"

# --- 文字起こしに使うプログラム ---
# apple   … macOS 26 以降の音声認識（lib/speech-ja.swift を process-audio.sh が初回にビルドする）。既定。
#           Mac の中だけで処理し、幻聴と暴走が起きず、20 分の録音を数秒で処理する。
#           句読点付きで読みやすいが、発言を落とすことがある（朝会で whisper より 2 割少なかった）。
# whisper … whisper.cpp（whisper-cli）。語彙と数字は正確だが、無音部で幻聴と
#           同じ文の繰り返し（暴走）を起こし、本当の発言まで失うことがある。
# apple のビルドや実行に失敗したときは whisper に切り替える。
ASR_ENGINE="${ASR_ENGINE:-apple}"
# 文字起こしの言語。既定は日本語（ja）。英語中心の会議は ASR_LANG=en で処理し直せる。
#   apple   … ロケールに変換して渡す（ja→ja-JP、en→en-US。en-GB のように完全な形でも書ける）。
#             1 つの言語しか指定できないので、日英が混ざる会議では指定しなかった側の言葉が崩れる。
#   whisper … -l にそのまま渡す（ja / en / auto）。
#   例: ASR_LANG=en bin/process-audio.sh ~/recordings/20261120-140034
export ASR_LANG="${ASR_LANG:-ja}"

# --- モデル ---
# whisper.cpp のモデル。
WHISPER_MODEL="${WHISPER_MODEL:-$HOME/whisper-models/ggml-large-v3-turbo.bin}"
# VAD（無音スキップ）用。既定では使わない。理由は process-audio.sh の該当箇所に書いてある。
VAD_MODEL="${VAD_MODEL:-$HOME/whisper-models/ggml-silero-v5.1.2.bin}"

# --- 要約 AI（lib/llm.py） ---
# 要約・タグ選び・画像説明・推敲（POLISH=api）に使う LLM。
#   ollama    … この Mac の Ollama（既定）。文字起こしは外へ出ない
#   anthropic … Anthropic の API（Claude）。文字起こしの全文が API へ送られる
#   openai    … OpenAI の API か、OpenAI 互換のサーバ（LM Studio など。SUM_BASE_URL を変える）
export SUM_PROVIDER="${SUM_PROVIDER:-ollama}"
# モデル。既定は provider ごと（ollama gemma4:latest / anthropic claude-sonnet-5-5 / openai gpt-5.5）。
export SUM_MODEL="${SUM_MODEL:-$(vn_default_model "$SUM_PROVIDER")}"
# 接続先。既定は provider ごと（ollama http://localhost:11434 / anthropic https://api.anthropic.com /
#   openai https://api.openai.com/v1）。OpenAI 互換のサービスはここを変える。
export SUM_BASE_URL="${SUM_BASE_URL:-$(vn_default_base_url "$SUM_PROVIDER")}"
# API キー（anthropic / openai）はファイルに書かない。探す順は
#   1. 環境変数 VN_API_KEY（どの provider にも使う）
#   2. 環境変数 ANTHROPIC_API_KEY / OPENAI_API_KEY
#   3. macOS のキーチェーン（service voice-notes、account = provider 名。voice-notes setup が保存する）
# 要約テンプレート。名前（data/templates/<名前>.md か $VN_USER_DATA/templates/<名前>.md）か、.md へのパス。
#   一覧は voice-notes templates list。
export SUM_TEMPLATE="${SUM_TEMPLATE:-minutes}"
# 業種・役割の文（自由文）。要約の指示の {{PROFILE}} に入る。voice-notes profiles use <名前> で作れる。
export PROFILE_FILE="${PROFILE_FILE:-$VN_USER_DATA/profile.txt}"

# --- 要約の推敲 ---
#   off        … 推敲しない（既定）
#   api        … SUM_PROVIDER の LLM で data/polish-prompt.txt の指示に沿って整える（モデルは POLISH_MODEL）
#   claude-cli … Claude Code（~/.local/bin/claude）をヘッドレスで動かし、/yomiyasu スキルで整える。
#                Claude Code と yomiyasu スキルが要る。要約の本文を Anthropic の API に送る（音声と文字起こしは送らない）
# claude が無い・失敗したときは推敲前の要約をそのまま使う。
# 旧設定の YOMIYASU も読む: POLISH が無ければ YOMIYASU=1 → claude-cli、YOMIYASU=0 → off。POLISH があればそちらが勝つ。
if [ -z "${POLISH:-}" ]; then
  case "${YOMIYASU:-}" in
    1) POLISH=claude-cli ;;
    *) POLISH=off ;;
  esac
fi
# 別名も受け付ける（0/none → off、1/yomiyasu → claude-cli）。ここで正規化し、読む側は off/api/claude-cli だけを見る。
case "$POLISH" in
  0|none) POLISH=off ;;
  1|yomiyasu) POLISH=claude-cli ;;
esac
export POLISH
export POLISH_MODEL="${POLISH_MODEL:-$SUM_MODEL}"
# YOMIYASU は POLISH から決め直す（YOMIYASU だけを見る古いスクリプトと食い違わないように）。
if [ "$POLISH" = "claude-cli" ]; then YOMIYASU=1; else YOMIYASU=0; fi
export YOMIYASU
export YOMIYASU_MODEL="${YOMIYASU_MODEL:-sonnet}"   # POLISH=claude-cli のモデル。推敲は定型作業。高いモデルは要らない

# --- 相手側の話者分離（相手A・相手B…）---
# 相手の音声に pyannote をかけ、声で区別した参加者ごとに「相手A」「相手B」…と書く（lib/diarize.py）。
# 誰が A かは録音ごとに決まり、人の特定はしない。1 人しかいなければ「相手」のまま。
#   既定で有効（1）。DIARIZE=0 で止めると従来どおり全員「相手」になる。
# 必要なもの（無ければ飛ばして「相手」のまま書く）:
#   ・pyannote の入った Python … DIARIZE_PY。bin/setup-diarize.sh が uv で作る（PyTorch 込みで約 1GB）
#   ・モデル … ~/.cache/voice-notes/hf。初回だけ Hugging Face から取る（bin/setup-diarize.sh を参照）。
#     以降は通信しない。pyannote の利用統計の送信も止めている
# 処理時間は Mac の GPU（MPS）で音声の 6% ほど（12 分の会議で 46 秒、20 分で 72 秒）。CPU だと 45%。
export DIARIZE="${DIARIZE:-1}"
export DIARIZE_PY="${DIARIZE_PY:-$HOME/.cache/voice-notes/pyannote-venv/bin/python}"
export DIARIZE_DEVICE="${DIARIZE_DEVICE:-auto}"   # auto（MPS があれば使う）/ mps / cpu
export HF_HUB_CACHE="${HF_HUB_CACHE:-$HOME/.cache/voice-notes/hf}"
# 声を覚えて名前を付ける（lib/diarize.py + bin/name-speakers.sh）。
#   処理のたびに話者ごとの声の特徴を SPEAKERS_DIR/<録音ID>.json に残し、
#   bin/name-speakers.sh で「相手A は河地さん」と教えると VOICES_FILE に名前付きで溜まる。
#   以後は似た声に最初から名前を書く。類似度が VOICE_MATCH_MIN 以上で、2 番目に似た人との差が
#   VOICE_MATCH_MARGIN 以上のときだけ。声の特徴は個人の生体情報なので、どちらも git に入れない。
export SPEAKERS_DIR="${SPEAKERS_DIR:-$VN_CONFIG_DIR/speakers}"
# 既定は $VN_USER_DATA/voices.json。voice-notes migrate 前で data/voices.json しか無ければそれを使う。
export VOICES_FILE="${VOICES_FILE:-$(vn_user_file voices.json || echo "$VN_USER_DATA/voices.json")}"
export VOICE_MATCH_MIN="${VOICE_MATCH_MIN:-0.7}"
export VOICE_MATCH_MARGIN="${VOICE_MATCH_MARGIN:-0.1}"
# 対面の会議（同席者の声も mic に入り、sys がほぼ無音）では mic 側にも掛け、「話者A」「話者B」…と書く。
#   auto … sys が無音で飛ばされた（か空だった）録音にだけ掛ける（既定）
#   1    … Teams の会議でも掛ける / 0 … 掛けない。DIARIZE=0 ならどちらも掛けない
# 自分の声を覚えさせてあれば、一致した話者は「自分」になる（残りが 話者A・B…）。覚えさせ方:
#   bin/diarize-mic.sh <自分だけが mic に入っている録音ID>    → 話者ごとの秒数を表示し <録音ID>.mic.json を残す
#   bin/name-speakers.sh --apply --voice-only <録音ID> 話者A=自分
# 覚えさせていなければ、自分も 話者A・B… のどれかになる（1 人しか居なければ「自分」のまま）。
export DIARIZE_MIC="${DIARIZE_MIC:-auto}"

# --- 相手の声の漏れ込みの除去 ---
# スピーカーで聞いていると相手の声がマイクにも入り、同じ発言が「自分」としても文字起こしされる。
# lib/dedup-bleed.py が、同じ時間帯の「相手」と同じ文を「自分」から落とす。
#   auto … 録音開始時の出力デバイス名が BLEED_OUTPUTS（grep -E）に合う録音にだけ掛ける（既定）
#   1    … 出力に関係なく掛ける / 0 … 掛けない
# ヘッドホンでは漏れないので掛けない（実測: mic と sys の相関がスピーカー 0.5、Shokz 0.02）。
BLEED_DEDUP="${BLEED_DEDUP:-auto}"
BLEED_OUTPUTS="${BLEED_OUTPUTS:-スピーカー|Speakers|Mac と BlackHole}"

# --- 文字起こしノートのタグ ---
# 文字起こしノート（$NOTES_TRANSCRIPT_DIR/）のフロントマターに付けるタグ。lib/tags.py が要約から選ぶ。
# 付けてよいタグは辞書 $VN_USER_DATA/tags.tsv に書く（書き方は data/tags.tsv.example）。
export TAG_BASE="${TAG_BASE:-文字起こし}"   # すべてのノートに付けるタグ
export TAG_LLM="${TAG_LLM:-1}"              # 0 にすると LLM に選ばせず、キーワードが出てきたタグだけ付ける
export TAG_MAX="${TAG_MAX:-3}"              # LLM が選べる上限。キーワードで付く分は数えない

# --- 通話アプリに合わせた自動録音 ---
# macOS が「どのアプリがマイクを使っているか」を統合ログに書くのを bin/mic-watch.sh が
# 監視し、ここに挙げたアプリ（bundle id、空白区切り）がマイクを使い始めたら録音を開始、
# 使い終えたら停止する。ON/OFF はメニューバーから（印は AUTO_REC_FLAG の有無）。
#   bundle id の調べ方: osascript -e 'id of app "Microsoft Teams"'
export AUTO_REC_APPS="${AUTO_REC_APPS:-com.microsoft.teams2}"
# マイクを手放してから停止するまでの猶予（秒）。デバイス切替などで一瞬途切れても録音を割らない。
export AUTO_REC_STOP_GRACE="${AUTO_REC_STOP_GRACE:-20}"
# ON の印。再起動後も残るよう /tmp ではなく ~/.config に置く。
export AUTO_REC_FLAG="${AUTO_REC_FLAG:-$VN_CONFIG_DIR/auto-rec}"
# 監視スクリプトが書く状態ファイル（present/since/updated）と PID、ログ。
export MIC_WATCH_STATE="${MIC_WATCH_STATE:-/tmp/mic-watch-state}"
export MIC_WATCH_PID="${MIC_WATCH_PID:-/tmp/mic-watch-pid}"
export MIC_WATCH_LOG="${MIC_WATCH_LOG:-/tmp/mic-watch.log}"
# 「いまの録音は自動で始めた」という印。自動停止はこの印がある録音にだけ働く。
export REC_AUTO_MARK="${REC_AUTO_MARK:-/tmp/rec-auto}"

# --- 会議名の取得 ---
# 録音開始時に、通話アプリ（AUTO_REC_APPS）の「ウィンドウ」メニューから会議名を読み、
# ノートの見出しと文字起こしのファイル名に使う（lib/meeting-title.sh）。取れなければ要約から作る。
# Terminal に「アクセシビリティ」の権限が要る（システム設定 > プライバシーとセキュリティ）。
# 権限を付けたくないときは MEETING_TITLE=0。
export MEETING_TITLE="${MEETING_TITLE:-1}"
# 録音開始時に見つからなかったら（入室前でウィンドウ名が揃っていない等）、録音が続く間
# lib/meeting-title-watch.sh が MEETING_TITLE_RETRY_SEC 秒おきに読み直す。MEETING_TITLE_RETRY_MAX 秒で諦める。
export MEETING_TITLE_RETRY_SEC="${MEETING_TITLE_RETRY_SEC:-15}"
export MEETING_TITLE_RETRY_MAX="${MEETING_TITLE_RETRY_MAX:-900}"
# 何が読めてどう判断したかの記録。録音開始は Terminal の中で動き、その出力は残らないのでここに書く。
export MEETING_TITLE_LOG="${MEETING_TITLE_LOG:-/tmp/rec-meeting-title.log}"
# Teams のメイン画面のウィンドウも「チャット | 組織名 | アカウント」と会議と同じ形で並ぶので、
# 先頭がこれらの画面名なら会議ではないと見なす（空白区切り。表示言語に合わせて足す）。
# 会議に入る前の画面では会議名の前に「会議への参加 | 」が付く。ここにある前置きは落とす（空白区切り。
# 英語表示の Teams なら、その表示に合わせて足す）。
export TEAMS_TITLE_PREFIXES="${TEAMS_TITLE_PREFIXES:-会議への参加}"
export TEAMS_MAIN_PAGES="${TEAMS_MAIN_PAGES:-アクティビティ チャット チーム チームとチャネル カレンダー 通話 OneDrive Copilot アプリ ファイル Activity Chat Teams Calendar Calls Apps Files}"

# --- 古い録音の片付け ---
# 録音(wav)は 16kHz mono でも 1 時間あたり mic+sys で 230MB ほどになり、放っておくと
# ディスクを食いつぶす。文字起こし（$VAULT/$NOTES_TRANSCRIPT_DIR/）が残っていれば wav は
# 処理し直すときにしか要らないので、bin/cleanup-recordings.sh が古いものを消す。
# SwiftBar が 1 日 1 回それを裏で呼ぶ（手でも bin/cleanup-recordings.sh --dry-run で確認できる）。
#   文字起こし済みの録音 … REC_KEEP_DAYS 日より前のものを消す（0 で片付けを止める）
#   文字起こしが無い録音 … 処理に失敗したか無音で飛ばしたもの。REC_KEEP_DAYS_UNPROCESSED 日より前なら消す
export REC_KEEP_DAYS="${REC_KEEP_DAYS:-7}"
export REC_KEEP_DAYS_UNPROCESSED="${REC_KEEP_DAYS_UNPROCESSED:-60}"
# 何をいつ消したかの記録。消した後で「あの録音どこ？」となったときに辿れるよう、/tmp ではなく残す。
export REC_CLEANUP_LOG="${REC_CLEANUP_LOG:-$VN_CONFIG_DIR/cleanup.log}"
# 前回いつ走ったかと、その結果の 1 行。SwiftBar が「今日はもう走ったか」の判断とメニュー表示に使う。
export REC_CLEANUP_LAST="${REC_CLEANUP_LAST:-$VN_CONFIG_DIR/cleanup-last}"

# --- 録音中のスクリーンショット ---
# 会議で画面に出た資料（共有されたスライド・文書）をスクショに残し、文字起こしノートに埋め込む（lib/rec-shots.sh）。
# 録音開始時に監視を起こし、録音が続く間 SHOT_INTERVAL 秒おきに撮って、前回残したものと見た目が変わった
# ときだけ <BASE>_shots/ に残す。手動（SwiftBar の「📸 画面を撮る」）と、録音中に ⌘⇧3/4 で撮った
# macOS 標準のスクショは、変化の有無に関わらず残す。
# 【ON/OFF】ふだんは OFF。要る会議だけメニューの「📸 画面のスクショ」で ON にする（印は SHOTS_FLAG の有無。
#   自動録音の ON/OFF と同じ仕組みで、再起動後も残る。録音中に ON にすれば、その場から撮り始める）。
#   SHOTS=1 / SHOTS=0 を環境変数で与えると、印に関係なく強制できる（既定 auto=印に従う）。
export SHOTS="${SHOTS:-auto}"
export SHOTS_FLAG="${SHOTS_FLAG:-$VN_CONFIG_DIR/shots}"
# 何を撮るか。
#   front   … いちばん手前にあるウィンドウ 1 枚を撮る（既定）。自分が資料を共有しているときは、その資料のウィンドウが
#             手前にあり、Teams の会議ウィンドウには資料が出ない。Zoom や Meet、対面でも同じ理屈で使える。
#             ウィンドウ単位で撮るので、メニューバー（SwiftBar）は写らない。
#   meeting … 通話アプリ（AUTO_REC_APPS）の会議ウィンドウだけを撮る。相手の共有を見ている会議向け。
#             自分が共有しているときは資料が写らない（2026-11-30 の会議で実際に撮れなかった）。
#   screen  … メインディスプレイ全体（メニューバーを切り落としたもの）を撮る。front で足りないとき。
export SHOT_TARGET="${SHOT_TARGET:-front}"
# 自動で撮る間隔（秒）。0 にすると自動では撮らず、手動と macOS 標準のスクショだけを集める。
export SHOT_INTERVAL="${SHOT_INTERVAL:-30}"
# 「前回と同じ画面」と見なす類似度（SSIM、0〜1）。これ以上似ていれば残さない。
# 実測: 参加者の映像だけの Teams ウィンドウは、映像の揺れで 0.84〜0.90（0.90 では 30 分で 33 枚残った）。
#       資料が切り替わると 0.65〜0.76。0.80 で分ける。
export SHOT_SIMILAR="${SHOT_SIMILAR:-0.80}"
# 1 回の録音で残す枚数の上限（自動撮影ぶん。手動と macOS 標準のスクショは数えない）。
# ノートに全部埋め込むので、増えすぎると読みにくい。SHOT_DESCRIBE=1 なら LLM の時間も比例して増える。
export SHOT_MAX="${SHOT_MAX:-60}"
# macOS 標準のスクショ（⌘⇧3/4/5）の保存先。空なら defaults read com.apple.screencapture location から読む（既定 ~/Desktop）。
export SHOT_NATIVE_DIR="${SHOT_NATIVE_DIR:-}"
# スクショの内容を LLM に書き出させて要約に混ぜるか（lib/describe-shots.py）。既定は 0（画像と時刻だけをノートに埋め込む）。
#   1 にすると 1 枚ずつ LLM の画像入力（SHOT_PROVIDER）で資料の内容を書き出し、[mm:ss 画面] の行として要約に渡す。
#   実画面で 1 枚 10〜30 秒かかるので、停止後の処理が長くなる。参加者の映像だけの画面は「資料なし」として捨てる。
export SHOT_DESCRIBE="${SHOT_DESCRIBE:-0}"
# 説明に使うプロバイダ（ollama / anthropic / openai）。既定は要約と同じ SUM_PROVIDER。
export SHOT_PROVIDER="${SHOT_PROVIDER:-$SUM_PROVIDER}"
# 説明に使うモデル（画像入力に対応したもの）。既定は、SHOT_PROVIDER が要約と同じなら SUM_MODEL、
# 違えばその provider の既定のモデル。
if [ "$SHOT_PROVIDER" = "$SUM_PROVIDER" ]; then
  export SHOT_MODEL="${SHOT_MODEL:-$SUM_MODEL}"
  export SHOT_BASE_URL="${SHOT_BASE_URL:-$SUM_BASE_URL}"
else
  export SHOT_MODEL="${SHOT_MODEL:-$(vn_default_model "$SHOT_PROVIDER")}"
  export SHOT_BASE_URL="${SHOT_BASE_URL:-$(vn_default_base_url "$SHOT_PROVIDER")}"
fi
# 説明に渡す前に縮める長辺のピクセル数（大きいほど細かい字が読めるが遅い）。
export SHOT_DESCRIBE_PX="${SHOT_DESCRIBE_PX:-1280}"
# 画像を Obsidian vault のどこに置くか（attachmentFolderPath は ./media）。<録音ID>/ の下に入る。
# VAULT が空（未設定）なら空のまま。
export SHOTS_VAULT_DIR="${SHOTS_VAULT_DIR:-${VAULT:+$VAULT/media/voice-notes}}"
# 手動撮影の合図（SwiftBar の「📸 画面を撮る」が触る。監視がこれを見て撮る）と、監視の PID・ログ。
export SHOT_NOW_FLAG="${SHOT_NOW_FLAG:-/tmp/rec-shot-now}"
export SHOTS_PID="${SHOTS_PID:-/tmp/rec-shots-pid}"
export SHOTS_LOG="${SHOTS_LOG:-/tmp/rec-shots.log}"
