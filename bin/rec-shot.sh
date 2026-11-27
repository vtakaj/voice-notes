#!/bin/bash
# SwiftBar メニュー用: 「📸 画面を撮る」。いま見ている画面を 1 枚、まとめに入れる画面として残す。
#
# 自分では撮らない。録音中に動いているスクショの監視（lib/rec-shots.sh）に合図（SHOT_NOW_FLAG）を送り、
# 監視が撮る。理由は 2 つ。
#   ・権限 … screencapture は呼び出し元に「画面収録」の権限が要る。監視は Terminal の中で動いていて
#     権限はそこに付いている。SwiftBar に別の権限を付けさせない（録音のマイク権限と同じ考え）。
#   ・SwiftBar が写らない … 合図を受けて撮るまでに 1 秒ほど空くので、クリックで閉じたメニューは残らない。
#     メニューバー自体は監視側が切り落とす。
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
