#!/bin/bash
# SwiftBarメニュー用: 録音中の画面のスクショの ON/OFF を切り替える。
# ON の印は SHOTS_FLAG（既定 ~/.config/voice-notes/shots）の有無。再起動後も残る。
#   ・録音中に ON にしたときは、swiftbar/recording.2s.sh が次の更新で監視を起こす（Terminal 経由。権限のため）
#   ・録音中に OFF にしたときは、ここで監視を止める（撮った分は残り、停止時にノートへ入る）
#   bin/shots-toggle.sh        切り替え
#   bin/shots-toggle.sh on     ON にする
#   bin/shots-toggle.sh off    OFF にする
#   bin/shots-toggle.sh status 状態を表示（終了コード 0=ON 1=OFF）
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

case "${1:-toggle}" in
  on)     mkdir -p "$(dirname "$SHOTS_FLAG")"; : > "$SHOTS_FLAG" ;;
  off)    rm -f "$SHOTS_FLAG" ;;
  toggle) if [ -f "$SHOTS_FLAG" ]; then rm -f "$SHOTS_FLAG"
          else mkdir -p "$(dirname "$SHOTS_FLAG")"; : > "$SHOTS_FLAG"; fi ;;
  status) ;;
  *) echo "使い方: $0 [on|off|toggle|status]"; exit 2 ;;
esac

if [ -f "$SHOTS_FLAG" ]; then
  echo "画面のスクショ: ON（対象 ${SHOT_TARGET}、${SHOT_INTERVAL}秒おき）"; exit 0
else
  PID="$(cat "$SHOTS_PID" 2>/dev/null)"
  if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
    kill "$PID" 2>/dev/null && echo "$(date '+%F %T') メニューで OFF にしたので監視を止めた (pid $PID)" >> "$SHOTS_LOG"
  fi
  echo "画面のスクショ: OFF"; exit 1
fi
