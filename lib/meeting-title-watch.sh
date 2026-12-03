#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

BASE="${1:?使い方: meeting-title-watch.sh <BASE>}"
INTERVAL="${MEETING_TITLE_RETRY_SEC:-15}"
MAX="${MEETING_TITLE_RETRY_MAX:-900}"
deadline=$(( $(date +%s) + MAX ))

recording() {
  [ -n "${MEETING_TITLE_INPUT:-}" ] && return 0
  pgrep -f "${BASE}_(mic|sys)\.wav" >/dev/null 2>&1
}

n=0
while :; do
  sleep "$INTERVAL"
  n=$((n + 1))
  [ -f "${BASE}_title.txt" ] && { echo "読み直し: 会議名は別の経路で付いていた。終わる"; exit 0; }
  recording || { echo "読み直し $n: 録音が止まっているので諦める"; exit 1; }
  [ "$(date +%s)" -lt "$deadline" ] || { echo "読み直し $n: ${MAX} 秒たったので諦める"; exit 1; }
  echo "読み直し $n ($(date '+%T')):"
  MT=$(MEETING_TITLE_TRIES=1 "$LIB/meeting-title.sh" --debug); rc=$?
  case "$rc" in
    0)
      printf '%s\n' "$MT" > "${BASE}_title.txt"
      echo "結果: 取れた「${MT}」（読み直し $n 回目）"
      osascript -e "display notification \"会議名: $MT\" with title \"🎙 録音メモ\"" 2>/dev/null || true
      exit 0 ;;
    2) echo "結果: 読めない（アクセシビリティの権限）。諦める"; exit 2 ;;
  esac
done
