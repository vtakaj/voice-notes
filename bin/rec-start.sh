#!/bin/bash
# 自分の位置からリポジトリのルートを割り出し、設定を読み込む。
# （~/bin などからの symlink 経由で呼ばれても readlink -f が実体に解決する）
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
#
# 【方式】RecInput(機器セット)は使わない。マイクとBlackHoleを別々のffmpegで
#   単一デバイス録音し（各々単一クロックで安定）、停止後に process-audio.sh が
#   オフラインで合成する。機器セットの「無音病」を回避できる。
#
# 入力デバイス名(MIC_NAME / SYS_NAME)は config.sh で設定する。

list_audio() { ffmpeg -f avfoundation -list_devices true -i "" 2>&1 | sed -n '/audio devices/,$p'; }
idx_of() { list_audio | grep -F "$1" | sed -E 's/.*\] \[([0-9]+)\].*/\1/' | head -1; }

MIC=$(idx_of "$MIC_NAME"); BH=$(idx_of "$SYS_NAME")
if [ -z "$MIC" ] || [ -z "$BH" ]; then
  echo "エラー: 入力デバイスが見つかりません（MIC='$MIC_NAME'→$MIC / SYS='$SYS_NAME'→$BH）"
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
if pgrep -f "ffmpeg.*avfoundation.*recordings/" >/dev/null 2>&1; then
  echo "⚠ 既存の録音プロセスを停止します"
  pkill -INT -f "ffmpeg.*avfoundation.*recordings/" 2>/dev/null
  sleep 1.5
fi

BASE="$REC_DIR/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$REC_DIR"
echo "$BASE" > /tmp/rec-current

# マイクとBlackHoleを別々に単一デバイス録音（16kHz mono）
#   ffmpeg は Terminal の tty から切り離して（新しいセッションで）起動する。
#   SwiftBar 経由のときは Terminal の録音用ウィンドウ（rec-start-term.sh が使い回す）の中で動く。
#   tty に紐づいたままだと、そのウィンドウを閉じたときに巻き添えで止まる／
#   「プロセスを終了しますか」と聞かれる。切り離しておけば閉じても録音は続く。
#   マイク権限の責任プロセスは Terminal のまま（setsid では変わらない。実測で確認済み）。
#   macOS に setsid コマンドは無いので perl で代用する。停止は rec-stop.sh が PID へ SIGINT を送る。
detach() { /usr/bin/perl -e 'use POSIX qw(setsid); setsid(); exec @ARGV or die "exec: $!"' -- "$@"; }
detach ffmpeg -hide_banner -loglevel warning -nostdin -thread_queue_size 8192 \
  -f avfoundation -i ":$MIC" -ac 1 -ar 16000 "${BASE}_mic.wav" </dev/null >/tmp/rec-ffmpeg-mic.log 2>&1 &
MPID=$!
detach ffmpeg -hide_banner -loglevel warning -nostdin -thread_queue_size 8192 \
  -f avfoundation -i ":$BH" -ac 1 -ar 16000 "${BASE}_sys.wav" </dev/null >/tmp/rec-ffmpeg-sys.log 2>&1 &
SPID=$!

printf '%s\n%s\n' "$MPID" "$SPID" > /tmp/rec-pid
echo "録音開始: ${BASE}_{mic,sys}.wav"
echo "  mic[$MIC] (pid $MPID) + sys[$BH] (pid $SPID)  出力=$OUT_DEV"
