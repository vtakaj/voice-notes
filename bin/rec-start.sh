#!/bin/bash
# 自分の位置からリポジトリのルートを割り出し、設定を読み込む。
# （~/bin などからの symlink 経由で呼ばれても readlink -f が実体に解決する）
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
#
# 【方式】RecInput(機器セット)は使わない。マイクとBlackHoleを別々のプロセスで
#   単一デバイス録音し（各々単一クロックで安定）、停止後に process-audio.sh が
#   オフラインで合成する。機器セットの「無音病」を回避できる。
#   録るのは bin/rec-audio（lib/rec-audio.swift）。ffmpeg の avfoundation 入力は
#   音声バッファの約1割を取りこぼすので、録音には使わない（REC_ENGINE=ffmpeg で戻せる）。
#
# 入力デバイス名(MIC_NAME / SYS_NAME)は config.sh で設定する。
#
#   bin/rec-start.sh            マイクと BlackHole の両方を録る
#   bin/rec-start.sh --no-mic   BlackHole だけを録る（自分のマイクを開かない。REC_MIC=0 と同じ）
#     聞くだけの会議や、ミュート中の独り言をノートに残したくないとき用。_mic.wav を作らないので
#     process-audio.sh は「自分」の行を書かない（mic が無い録音として処理する）。

for a in "$@"; do
  case "$a" in
    --no-mic) REC_MIC=0 ;;
    --mic)    REC_MIC=1 ;;
    *) echo "使い方: $(basename "$0") [--no-mic]"; exit 2 ;;
  esac
done

list_audio() { ffmpeg -f avfoundation -list_devices true -i "" 2>&1 | sed -n '/audio devices/,$p'; }
idx_of() { list_audio | grep -F "$1" | sed -E 's/.*\] \[([0-9]+)\].*/\1/' | head -1; }

BH=$(idx_of "$SYS_NAME"); MIC=""
[ "$REC_MIC" != "0" ] && MIC=$(idx_of "$MIC_NAME")
if { [ "$REC_MIC" != "0" ] && [ -z "$MIC" ]; } || [ -z "$BH" ]; then
  echo "エラー: 入力デバイスが見つかりません（MIC='$MIC_NAME'→$MIC / SYS='$SYS_NAME'→${BH}）"
  echo "現在の入力一覧:"; list_audio | grep -E '\[[0-9]+\]'
  exit 1
fi

# --- 出力デバイスの自動切替（録音中だけBlackHole入り複数出力へ／停止で実デバイスに復帰）---
#   これにより普段は通常出力で音量調整でき、録音中だけ相手の声を捕捉できる。
#   デバイス名は grep で厳密取得（複数出力装置名に先頭スペースが入る個体があるため）。
find_out_real()  { SwitchAudioSource -a -t output 2>/dev/null | grep -F "$1" | grep -v BlackHole | head -1; }
find_out_multi() { SwitchAudioSource -a -t output 2>/dev/null | grep -F "$1" | grep -F BlackHole | head -1; }
CUR_OUT=$(SwitchAudioSource -c -t output 2>/dev/null)
case "$CUR_OUT" in
  *Shokz*|*OpenRun*)        RKW="OpenRun";          MKW="ShokzとBlackHole" ;;
  *外部ヘッドフォン*)       RKW="外部ヘッドフォン"; MKW="外部ヘッドフォンとBlackHole" ;;
  *スピーカー*|*"Mac と"*)  RKW="スピーカー";       MKW="Mac と BlackHole" ;;
  *)                        RKW="";                 MKW="" ;;
esac
PREV_OUT="$CUR_OUT"; OUT_DEV="$CUR_OUT"
if [ -n "$MKW" ]; then
  R=$(find_out_real "$RKW"); M=$(find_out_multi "$MKW")
  [ -n "$R" ] && PREV_OUT="$R"                 # 復帰先は実デバイス（音量調整可）
  if [ -n "$M" ] && [ "$CUR_OUT" != "$M" ]; then
    SwitchAudioSource -s "$M" >/dev/null 2>&1 && OUT_DEV="$M"
    echo "🔀 出力を録音用に切替: [$M]（停止で[$PREV_OUT]へ復帰）"
  else
    OUT_DEV="${M:-$CUR_OUT}"
  fi
fi
printf '%s' "$PREV_OUT" > /tmp/rec-prev-output
case "$OUT_DEV" in
  *BlackHole*) : ;;
  *) echo "⚠ 出力[$OUT_DEV]がBlackHoleを含みません。相手の声が録れない可能性があります。Audio MIDI設定で複数出力装置を確認してください。" ;;
esac

# 多重録音・野良プロセス防止
if pgrep -f "$REC_PROC_PATTERN" >/dev/null 2>&1; then
  echo "⚠ 既存の録音プロセスを停止します"
  pkill -INT -f "$REC_PROC_PATTERN" 2>/dev/null
  sleep 1.5
fi

# --- 録音プログラム（bin/rec-audio）を用意する ---
#   無いか、ソースより古ければ作り直す（初回は30秒ほどかかる。Xcode Command Line Tools が要る）。
#   作れなかったら ffmpeg で録る。音は約1割欠けるが、録れないよりはよい。
REC_BIN="${REC_BIN:-$ROOT/bin/rec-audio}"
REC_SRC="$LIB/rec-audio.swift"
if [ "$REC_ENGINE" != "ffmpeg" ] && { [ ! -x "$REC_BIN" ] || [ "$REC_SRC" -nt "$REC_BIN" ]; }; then
  echo "🔨 録音プログラムをビルド中…"
  if swiftc -O -o "$REC_BIN.tmp" "$REC_SRC" >/tmp/rec-build.log 2>&1 && mv "$REC_BIN.tmp" "$REC_BIN"; then
    echo "   完了: $REC_BIN"
  else
    rm -f "$REC_BIN.tmp"
    echo "⚠ ビルドに失敗しました（/tmp/rec-build.log）。ffmpeg で録音します（音が約1割欠けます）"
    REC_ENGINE=ffmpeg
  fi
fi

BASE="$REC_DIR/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$REC_DIR"
echo "$BASE" > /tmp/rec-current
# いま音を聞いているデバイスを録音と一緒に残す。process-audio.sh が、スピーカーで聞いていた
# 録音にだけ「漏れ込みの除去」を掛けるのに使う。後日まとめ直すときにも要るので /tmp には置かない。
printf '%s\n' "$PREV_OUT" > "${BASE}_out.txt"

# マイクとBlackHoleを別々に単一デバイス録音（16kHz mono）
#   録音プロセスは Terminal の tty から切り離して（新しいセッションで）起動する。
#   SwiftBar 経由のときは Terminal の録音用ウィンドウ（rec-start-term.sh が使い回す）の中で動く。
#   tty に紐づいたままだと、そのウィンドウを閉じたときに巻き添えで止まる／
#   「プロセスを終了しますか」と聞かれる。切り離しておけば閉じても録音は続く。
#   マイク権限の責任プロセスは Terminal のまま（setsid では変わらない。実測で確認済み）。
#   macOS に setsid コマンドは無いので perl で代用する。停止は rec-stop.sh が PID へ SIGINT を送る。
detach() { /usr/bin/perl -e 'use POSIX qw(setsid); setsid(); exec @ARGV or die "exec: $!"' -- "$@"; }
start_rec() { # デバイス名 ffmpeg用index 出力wav ログ
  if [ "$REC_ENGINE" = "ffmpeg" ]; then
    detach ffmpeg -hide_banner -loglevel warning -nostdin -thread_queue_size 8192 \
      -f avfoundation -i ":$2" -ac 1 -ar 16000 "$3" </dev/null >"$4" 2>&1 &
  else
    detach "$REC_BIN" "$1" "$3" </dev/null >"$4" 2>&1 &
  fi
}
# マイクなし（--no-mic / REC_MIC=0）のときは mic 側を起こさない。_mic.wav も作らないので、
# process-audio.sh は mic の無い録音として処理し、SwiftBar は _mic.wav の有無で「マイクなし」と表示する。
# 前回の録音の mic ログが rec-stop.sh の終了報告に混ざらないよう消しておく。
start_both() {
  if [ "$REC_MIC" != "0" ]; then
    start_rec "$MIC_NAME" "$MIC" "${BASE}_mic.wav" /tmp/rec-audio-mic.log; MPID=$!
  else
    MPID=""; rm -f /tmp/rec-audio-mic.log
  fi
  start_rec "$SYS_NAME" "$BH"  "${BASE}_sys.wav" /tmp/rec-audio-sys.log; SPID=$!
}
alive() { [ -z "$1" ] || kill -0 "$1" 2>/dev/null; }   # PID が空（起こしていない）なら生きている扱い
start_both

# rec-audio が起動直後に落ちたら（権限がない、想定外の音声形式など）ffmpeg でやり直す。
# 会議の録音を丸ごと失うより、1割欠けた録音が残るほうがよい。
if [ "$REC_ENGINE" != "ffmpeg" ]; then
  sleep 1
  if ! alive "$MPID" || ! alive "$SPID"; then
    echo "⚠ rec-audio が起動できませんでした。ffmpeg で録音します（音が約1割欠けます）"
    sed 's/^/   /' /tmp/rec-audio-mic.log /tmp/rec-audio-sys.log 2>/dev/null
    # 片方だけ生き残っていることがある。$MPID/$SPID は detach を包むサブシェルの PID で、
    # 録音プロセス本体ではないので、rec-stop.sh と同じくパターンで止める。
    pkill -INT -f "$REC_PROC_PATTERN" 2>/dev/null; sleep 1
    rm -f "${BASE}_mic.wav" "${BASE}_sys.wav"
    REC_ENGINE=ffmpeg
    start_both
  fi
fi

if [ -n "$MPID" ]; then
  printf '%s\n%s\n' "$MPID" "$SPID" > /tmp/rec-pid
  echo "録音開始: ${BASE}_{mic,sys}.wav"
  echo "  mic[$MIC_NAME] (pid $MPID) + sys[$SYS_NAME] (pid $SPID)  録音=$REC_ENGINE  出力=$OUT_DEV"
else
  printf '%s\n' "$SPID" > /tmp/rec-pid
  echo "録音開始: ${BASE}_sys.wav（マイクなし）"
  echo "  sys[$SYS_NAME] (pid $SPID)  録音=$REC_ENGINE  出力=$OUT_DEV"
  echo "  🎤 自分のマイクは録らない（--no-mic）。「自分」の行はノートに入らない"
fi

# --- 会議名を残す ---
#   通話アプリの「ウィンドウ」メニューから会議名を読み（lib/meeting-title.sh）、<BASE>_title.txt に残す。
#   process-audio.sh がノートの見出しと文字起こしのファイル名に使う。取れなければファイルを作らず、
#   今まで通り要約から作ったタイトルになる。読むのに数秒かかることがあるので、録音を始めてから読む。
#   System Events を使うので Terminal に「アクセシビリティ」の権限が要る（無ければ 2 で返ってくる）。
#   何が読めてどう判断したかは MEETING_TITLE_LOG に残す（この Terminal の出力は保存されないため）。
#   見つからなかったときは、録音が続く間 lib/meeting-title-watch.sh が裏で読み直す
#   （入室前でウィンドウ名がまだ揃っていない、会議ウィンドウが開く途中、などに備える）。
if [ "$MEETING_TITLE" = "1" ]; then
  MT_DBG=$(mktemp "${TMPDIR:-/tmp}/rec-title-dbg.XXXXXX")
  MT=$("$LIB/meeting-title.sh" --debug 2>"$MT_DBG"); MT_RC=$?
  {
    echo "===== $(date '+%F %T') 録音開始 $BASE ====="
    cat "$MT_DBG"
  } >> "$MEETING_TITLE_LOG"
  rm -f "$MT_DBG"
  case "$MT_RC" in
    0) printf '%s\n' "$MT" > "${BASE}_title.txt"; echo "  会議名: $MT"
       echo "結果: 取れた「${MT}」" >> "$MEETING_TITLE_LOG" ;;
    2) echo "  会議名: 読めませんでした（Terminal にアクセシビリティの権限が要ります。要約からタイトルを作ります）"
       echo "結果: 読めない（アクセシビリティの権限）" >> "$MEETING_TITLE_LOG" ;;
    *) echo "  会議名: まだ見つかりません。録音中 ${MEETING_TITLE_RETRY_SEC} 秒おきに読み直します（取れなければ要約から作ります）"
       echo "結果: 見つからない → 録音中に読み直す" >> "$MEETING_TITLE_LOG"
       detach "$LIB/meeting-title-watch.sh" "$BASE" </dev/null >>"$MEETING_TITLE_LOG" 2>&1 & ;;
  esac
fi

# --- 画面のスクショ ---
#   スクショが ON（メニューの「📸 画面のスクショ」、印は SHOTS_FLAG）なら、録音が続く間 lib/rec-shots.sh が
#   手前のウィンドウ（SHOT_TARGET）を SHOT_INTERVAL 秒おきに撮り、見た目が変わったものだけ ${BASE}_shots/ に残す。
#   process-audio.sh がノートに埋め込む。会議名の読み直しと同じく Terminal の中で切り離して動かすので、
#   「画面収録」の権限は Terminal に付ける。権限が無ければ 1 回通知して黙る（録音には影響しない）。
#   OFF のまま録音を始めても、録音中にメニューで ON にすれば SwiftBar がその場で監視を起こす。
"$LIB/rec-shots-start.sh" || true
