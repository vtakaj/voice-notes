#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
[ -n "${VN_APP:-}" ] || exec "$ROOT/lib/app-run.sh" --wait --tty -- "$ROOT/bin/rec-start.sh" "$@"
. "$ROOT/config.sh"

for a in "$@"; do
  case "$a" in
    --no-mic) REC_MIC=0 ;;
    --mic)    REC_MIC=1 ;;
    *) echo "使い方: $(basename "$0") [--no-mic]"; exit 2 ;;
  esac
done

list_audio() { ffmpeg -f avfoundation -list_devices true -i "" 2>&1 | sed -n '/audio devices/,$p'; }
idx_of() { list_audio | grep -F "$1" | sed -E 's/.*\] \[([0-9]+)\].*/\1/' | head -1; }
if [ -z "$MIC_NAME" ] && [ "$REC_MIC" != "0" ]; then
  MIC_NAME=$(list_audio | grep -E '\] \[[0-9]+\] ' | sed -E 's/.*\] \[[0-9]+\] //' \
    | grep -E 'Built-in|内蔵|MacBook' | grep -v BlackHole | head -1)
  [ -n "$MIC_NAME" ] && echo "🎤 マイク: ${MIC_NAME}（MIC_NAME が未設定のため内蔵マイクを選びました）"
fi

notify() { osascript -e "display notification \"$1\" with title \"🎙 録音メモ\"" 2>/dev/null || true; }

SYS_CAPTURE="${SYS_CAPTURE:-tap}"
case "$SYS_CAPTURE" in
  tap|blackhole|off) ;;
  *) echo "⚠ SYS_CAPTURE='$SYS_CAPTURE' は使えない値です（tap / blackhole / off）。tap で録ります"; SYS_CAPTURE=tap ;;
esac
TAP_BIN="${TAP_BIN:-$ROOT/bin/rec-tap}"
TAP_ENGINE="${REC_TAP_ENGINE:-tap}"
TAP_SRC="$LIB/rec-tap.swift"
tap_fallback() {
  if [ -n "$SYS_NAME" ] && [ -n "$(idx_of "$SYS_NAME")" ]; then
    echo "   → 相手の声は BlackHole（${SYS_NAME}）で録ります"; SYS_CAPTURE=blackhole
  else
    echo "   → 相手の声は録らず、マイクだけで録ります"; SYS_CAPTURE=off
  fi
}
if [ "$SYS_CAPTURE" = tap ] && { [ ! -x "$TAP_BIN" ] || [ "$TAP_SRC" -nt "$TAP_BIN" ]; }; then
  echo "🔨 録音プログラム（rec-tap）をビルド中…"
  if swiftc -O -o "$TAP_BIN.tmp" "$TAP_SRC" >/tmp/rec-tap-build.log 2>&1 && mv "$TAP_BIN.tmp" "$TAP_BIN"; then
    echo "   完了: $TAP_BIN"
  else
    command rm -f "$TAP_BIN.tmp"
    echo "⚠ rec-tap のビルドに失敗しました（/tmp/rec-tap-build.log）"
    tap_fallback
  fi
fi
if [ "$SYS_CAPTURE" = tap ]; then
  REC_TAP_ENGINE="$TAP_ENGINE" "$TAP_BIN" --probe 2>/tmp/rec-tap-probe.log; TAP_RC=$?
  if [ "$TAP_RC" != 0 ] && [ "$TAP_ENGINE" = tap ]; then
    if REC_TAP_ENGINE=sck "$TAP_BIN" --probe 2>>/tmp/rec-tap-probe.log; then
      TAP_ENGINE=sck; TAP_RC=0
      echo "ℹ システムオーディオの録音が許可されていないため、画面収録の権限（ScreenCaptureKit）で相手の声を録ります"
    fi
  fi
  case "$TAP_RC" in
    0) : ;;
    2) echo "⚠ システムオーディオの録音が許可されていないため、相手の声を録れません"
       echo "   システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音 で $(vn_perm_app) を許可してください"
       notify "相手の声を録るには、システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音 で $(vn_perm_app) を許可してください"
       tap_fallback ;;
    *) echo "⚠ rec-tap が使えません（終了コード ${TAP_RC}）"; sed 's/^/   /' /tmp/rec-tap-probe.log
       tap_fallback ;;
  esac
fi
if [ "$SYS_CAPTURE" = off ] && [ "$REC_MIC" = "0" ]; then
  echo "エラー: マイクも相手の声も録らない設定です（--no-mic と SYS_CAPTURE=off、または相手の声を録れなかった）"
  exit 2
fi

BH=""; MIC=""
[ "$SYS_CAPTURE" = blackhole ] && BH=$(idx_of "$SYS_NAME")
[ "$REC_MIC" != "0" ] && [ -n "$MIC_NAME" ] && MIC=$(idx_of "$MIC_NAME")
if [ "$REC_MIC" != "0" ] && [ -n "$MIC_NAME" ] && [ -z "$MIC" ]; then
  echo "⚠ 設定のマイク「${MIC_NAME}」が入力一覧にありません"
  echo "現在の入力一覧:"; list_audio | grep -E '\[[0-9]+\]'
  ALT=$(list_audio | grep -E '\] \[[0-9]+\] ' | sed -E 's/.*\] \[[0-9]+\] //' \
    | grep -E 'Built-in|内蔵|MacBook' | grep -v BlackHole | head -1)
  if [ -n "$ALT" ]; then
    MIC_NAME="$ALT"; MIC=$(idx_of "$MIC_NAME")
    echo "   → 内蔵マイク（${MIC_NAME}）で録ります。違うときは voice-notes config set MIC_NAME \"名前\""
    notify "設定のマイクが見つからないため、内蔵マイクで録音します"
  fi
fi
if [ "$REC_MIC" != "0" ] && [ -z "$MIC" ]; then
  echo "⚠ 使えるマイクが入力一覧にありません。自分の声は録りません"
  echo "   一覧の名前で指定してください: voice-notes config set MIC_NAME \"名前\""
  REC_MIC=0
fi
if [ "$SYS_CAPTURE" = blackhole ] && [ -z "$BH" ]; then
  echo "⚠ BlackHole（${SYS_NAME}）が入力一覧にありません。相手の声は録りません"
  echo "   brew install --cask blackhole-2ch の後に Mac を再起動するか、voice-notes config set SYS_CAPTURE tap"
  notify "BlackHole が見つからないため、相手の声は録れません"
  SYS_CAPTURE=off
fi
if [ "$REC_MIC" = "0" ] && [ "$SYS_CAPTURE" = off ]; then
  echo "エラー: マイクも相手の声も録れません"
  echo "現在の入力一覧:"; list_audio | grep -E '\[[0-9]+\]'
  exit 1
fi

find_out_real()  { SwitchAudioSource -a -t output 2>/dev/null | grep -F "$1" | grep -v BlackHole | head -1; }
find_out_multi() { SwitchAudioSource -a -t output 2>/dev/null | grep -F "$1" | grep -F BlackHole | head -1; }
CUR_OUT=$(SwitchAudioSource -c -t output 2>/dev/null)
if [ -z "$CUR_OUT" ] && [ -x "$TAP_BIN" ]; then
  CUR_OUT=$("$TAP_BIN" --list 2>/dev/null | sed -n 's/^  \* \(.*\)  \[.*/\1/p' | head -1)
fi
PREV_OUT="$CUR_OUT"; OUT_DEV="$CUR_OUT"
if [ "$SYS_CAPTURE" = blackhole ]; then
case "$CUR_OUT" in
  *Shokz*|*OpenRun*)        RKW="OpenRun";          MKW="ShokzとBlackHole" ;;
  *外部ヘッドフォン*)       RKW="外部ヘッドフォン"; MKW="外部ヘッドフォンとBlackHole" ;;
  *スピーカー*|*Speakers*|*"Mac と"*)  RKW="スピーカー"; MKW="Mac と BlackHole" ;;
  *)                        RKW="$CUR_OUT";         MKW="${CUR_OUT}とBlackHole" ;;
esac
if [ -n "$MKW" ]; then
  R=$(find_out_real "$RKW"); M=$(find_out_multi "$MKW")
  [ -n "$R" ] && PREV_OUT="$R"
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
else
  command rm -f /tmp/rec-prev-output
fi

if pgrep -f "$REC_PROC_PATTERN" >/dev/null 2>&1; then
  echo "⚠ 既存の録音プロセスを停止します"
  pkill -INT -f "$REC_PROC_PATTERN" 2>/dev/null
  sleep 1.5
fi

REC_BIN="${REC_BIN:-$ROOT/bin/rec-audio}"
REC_SRC="$LIB/rec-audio.swift"
if [ "$REC_ENGINE" != "ffmpeg" ] && { [ ! -x "$REC_BIN" ] || [ "$REC_SRC" -nt "$REC_BIN" ]; }; then
  echo "🔨 録音プログラムをビルド中…"
  if swiftc -O -o "$REC_BIN.tmp" "$REC_SRC" >/tmp/rec-build.log 2>&1 && mv "$REC_BIN.tmp" "$REC_BIN"; then
    echo "   完了: $REC_BIN"
  else
    command rm -f "$REC_BIN.tmp"
    echo "⚠ ビルドに失敗しました（/tmp/rec-build.log）。ffmpeg で録音します（音が約1割欠けます）"
    REC_ENGINE=ffmpeg
  fi
fi

BASE="$REC_DIR/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$REC_DIR"
echo "$BASE" > /tmp/rec-current
printf '%s\n' "$PREV_OUT" > "${BASE}_out.txt"

detach() { /usr/bin/perl -e 'use POSIX qw(setsid); setsid(); exec @ARGV or die "exec: $!"' -- "$@"; }
start_rec() {
  if [ "$REC_ENGINE" = "ffmpeg" ]; then
    detach ffmpeg -hide_banner -loglevel warning -nostdin -thread_queue_size 8192 \
      -f avfoundation -i ":$2" -ac 1 -ar 16000 "$3" </dev/null >"$4" 2>&1 &
  else
    detach "$REC_BIN" "$1" "$3" </dev/null >"$4" 2>&1 &
  fi
}
start_both() {
  if [ "$REC_MIC" != "0" ]; then
    start_rec "$MIC_NAME" "$MIC" "${BASE}_mic.wav" /tmp/rec-audio-mic.log; MPID=$!
  else
    MPID=""; command rm -f /tmp/rec-audio-mic.log
  fi
  case "$SYS_CAPTURE" in
    tap)       detach /usr/bin/env REC_TAP_ENGINE="$TAP_ENGINE" "$TAP_BIN" "${BASE}_sys.wav" </dev/null >/tmp/rec-audio-sys.log 2>&1 & SPID=$! ;;
    blackhole) start_rec "$SYS_NAME" "$BH" "${BASE}_sys.wav" /tmp/rec-audio-sys.log; SPID=$! ;;
    *)         SPID=""; command rm -f /tmp/rec-audio-sys.log ;;
  esac
}
alive() { [ -z "$1" ] || kill -0 "$1" 2>/dev/null; }
start_both

{ [ "$REC_ENGINE" != "ffmpeg" ] || [ "$SYS_CAPTURE" = tap ]; } && sleep 1
if [ "$SYS_CAPTURE" = tap ] && ! alive "$SPID"; then
  echo "⚠ rec-tap が起動直後に止まりました。相手の声は録らずに続けます"
  sed 's/^/   /' /tmp/rec-audio-sys.log 2>/dev/null
  notify "相手の声を録れませんでした（rec-tap が止まりました）。マイクだけで録音を続けます"
  command rm -f "${BASE}_sys.wav"; SPID=""; SYS_CAPTURE=off
  if [ -z "$MPID" ]; then echo "エラー: 録れるものがありません"; exit 1; fi
fi
if [ "$REC_ENGINE" != "ffmpeg" ]; then
  if ! alive "$MPID" || { [ "$SYS_CAPTURE" = blackhole ] && ! alive "$SPID"; }; then
    echo "⚠ rec-audio が起動できませんでした。ffmpeg で録音します（音が約1割欠けます）"
    sed 's/^/   /' /tmp/rec-audio-mic.log /tmp/rec-audio-sys.log 2>/dev/null
    pkill -INT -f "$REC_PROC_PATTERN" 2>/dev/null; sleep 1
    command rm -f "${BASE}_mic.wav" "${BASE}_sys.wav"
    REC_ENGINE=ffmpeg
    start_both
  fi
fi

case "$SYS_CAPTURE" in
  tap) [ "$TAP_ENGINE" = sck ] && SYS_LABEL="Mac の音（ScreenCaptureKit）" || SYS_LABEL="Mac の音（プロセスタップ）" ;;
  *)   SYS_LABEL="$SYS_NAME" ;;
esac
if [ -n "$MPID" ] && [ -n "$SPID" ]; then
  printf '%s\n%s\n' "$MPID" "$SPID" > /tmp/rec-pid
  echo "録音開始: ${BASE}_{mic,sys}.wav"
  echo "  mic[$MIC_NAME] (pid $MPID) + sys[$SYS_LABEL] (pid $SPID)  録音=$REC_ENGINE  出力=$OUT_DEV"
elif [ -n "$MPID" ]; then
  printf '%s\n' "$MPID" > /tmp/rec-pid
  echo "録音開始: ${BASE}_mic.wav（相手の声なし）"
  echo "  mic[$MIC_NAME] (pid $MPID)  録音=$REC_ENGINE  出力=$OUT_DEV"
  echo "  🔇 相手の声（Mac が鳴らす音）は録らない（SYS_CAPTURE=off か、録れなかった）"
else
  printf '%s\n' "$SPID" > /tmp/rec-pid
  echo "録音開始: ${BASE}_sys.wav（マイクなし）"
  echo "  sys[$SYS_LABEL] (pid $SPID)  録音=$REC_ENGINE  出力=$OUT_DEV"
  echo "  🎤 自分のマイクは録らない（--no-mic）。「自分」の行はノートに入らない"
fi

if [ "$MEETING_TITLE" = "1" ]; then
  MT_DBG=$(mktemp "${TMPDIR:-/tmp}/rec-title-dbg.XXXXXX")
  MT=$("$LIB/meeting-title.sh" --debug 2>"$MT_DBG"); MT_RC=$?
  {
    echo "===== $(date '+%F %T') 録音開始 $BASE ====="
    cat "$MT_DBG"
  } >> "$MEETING_TITLE_LOG"
  command rm -f "$MT_DBG"
  case "$MT_RC" in
    0) printf '%s\n' "$MT" > "${BASE}_title.txt"; echo "  会議名: $MT"
       echo "結果: 取れた「${MT}」" >> "$MEETING_TITLE_LOG" ;;
    2) echo "  会議名: 読めませんでした（$(vn_perm_app) にアクセシビリティの権限が要ります。録音中に許可すれば読み直します。取れなければ要約から作ります）"
       echo "結果: 読めない（アクセシビリティの権限）→ 権限を要求し、録音中に読み直す" >> "$MEETING_TITLE_LOG"
       [ -x "$ROOT/bin/win-list" ] && "$ROOT/bin/win-list" --request-access accessibility >/dev/null 2>&1
       notify "会議名を読めません。システム設定 > プライバシーとセキュリティ > アクセシビリティ で $(vn_perm_app) を ON にしてください（録音は続いています）"
       detach "$LIB/meeting-title-watch.sh" "$BASE" </dev/null >>"$MEETING_TITLE_LOG" 2>&1 & ;;
    *) echo "  会議名: まだ見つかりません。録音中 ${MEETING_TITLE_RETRY_SEC} 秒おきに読み直します（取れなければ要約から作ります）"
       echo "結果: 見つからない → 録音中に読み直す" >> "$MEETING_TITLE_LOG"
       detach "$LIB/meeting-title-watch.sh" "$BASE" </dev/null >>"$MEETING_TITLE_LOG" 2>&1 & ;;
  esac
fi

"$LIB/rec-shots-start.sh" || true
