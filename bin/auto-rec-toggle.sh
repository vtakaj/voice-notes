#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

case "${1:-toggle}" in
  on)     mkdir -p "$(dirname "$AUTO_REC_FLAG")"; : > "$AUTO_REC_FLAG" ;;
  off)    command rm -f "$AUTO_REC_FLAG" ;;
  toggle) if [ -f "$AUTO_REC_FLAG" ]; then command rm -f "$AUTO_REC_FLAG"
          else mkdir -p "$(dirname "$AUTO_REC_FLAG")"; : > "$AUTO_REC_FLAG"; fi ;;
  status) ;;
  *) echo "使い方: $0 [on|off|toggle|status]"; exit 2 ;;
esac

if [ -f "$AUTO_REC_FLAG" ]; then echo "自動録音: ON  ($AUTO_REC_APPS)"; exit 0
else echo "自動録音: OFF"; command rm -f "$REC_AUTO_MARK"; exit 1; fi
