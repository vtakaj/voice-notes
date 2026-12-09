#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

case "${1:-toggle}" in
  on)     mkdir -p "$(dirname "$SHOTS_FLAG")"; : > "$SHOTS_FLAG" ;;
  off)    command rm -f "$SHOTS_FLAG" ;;
  toggle) if [ -f "$SHOTS_FLAG" ]; then command rm -f "$SHOTS_FLAG"
          else mkdir -p "$(dirname "$SHOTS_FLAG")"; : > "$SHOTS_FLAG"; fi ;;
  status) ;;
  *) echo "使い方: $0 [on|off|toggle|status]"; exit 2 ;;
esac

if [ -f "$SHOTS_FLAG" ]; then
  echo "画面のスクショ: ON（対象 $(vn_shot_target_label)、${SHOT_INTERVAL}秒おき）"; exit 0
else
  PID="$(cat "$SHOTS_PID" 2>/dev/null)"
  if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
    kill "$PID" 2>/dev/null && echo "$(date '+%F %T') メニューで OFF にしたので監視を止めた (pid $PID)" >> "$SHOTS_LOG"
  fi
  echo "画面のスクショ: OFF"; exit 1
fi
