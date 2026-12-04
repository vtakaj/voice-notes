#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
notify() { osascript -e "display notification \"$1\" with title \"📸 録音メモ\"" 2>/dev/null || true; }

PID="$(cat "$SHOTS_PID" 2>/dev/null)"
if [ -z "$PID" ] || ! kill -0 "$PID" 2>/dev/null; then
  if [ "$SHOTS" = "0" ]; then notify "スクショは SHOTS=0 で止めています（config.sh）"
  else notify "録音中ではないか、スクショの監視が動いていません（$SHOTS_LOG を参照）"; fi
  exit 1
fi
: > "$SHOT_NOW_FLAG"
exit 0
