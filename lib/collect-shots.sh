#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

BASE="${1:?使い方: collect-shots.sh <BASE> <終了エポック秒>}"
END="${2:?使い方: collect-shots.sh <BASE> <終了エポック秒>}"
REC_ID=$(basename "$BASE")
START=$(date -j -f "%Y%m%d-%H%M%S" "$REC_ID" "+%s" 2>/dev/null) || { echo 0; exit 0; }

DIR="$SHOT_NATIVE_DIR"
if [ -z "$DIR" ]; then
  DIR=$(defaults read com.apple.screencapture location 2>/dev/null || true)
  DIR="${DIR/#\~/$HOME}"
  [ -n "$DIR" ] || DIR="$HOME/Desktop"
fi
[ -d "$DIR" ] || { echo 0; exit 0; }

is_screenshot() {
  local v; v=$(mdls -raw -name kMDItemIsScreenCapture "$1" 2>/dev/null)
  [ "$v" = "1" ] && return 0
  case "$(basename "$1")" in スクリーンショット*|Screenshot*|"Screen Shot"*) return 0 ;; esac
  return 1
}

n=0
for f in "$DIR"/*.png "$DIR"/*.jpg "$DIR"/*.jpeg; do
  [ -f "$f" ] || continue
  m=$(stat -f %m "$f" 2>/dev/null || echo 0)
  [ "$m" -ge $((START - 3)) ] && [ "$m" -le $((END + 3)) ] || continue
  is_screenshot "$f" || continue
  el=$((m - START)); [ "$el" -lt 0 ] && el=0
  ext="${f##*.}"; [ "$ext" = "jpeg" ] && ext=jpg
  dst="${BASE}_shots/$(printf '%05du' "$el").$ext"
  [ -e "$dst" ] && continue
  mkdir -p "${BASE}_shots"
  cp -p "$f" "$dst" && n=$((n + 1)) && echo "  取り込み: $(basename "$f") → $(basename "$dst")" >&2
done
echo "$n"
