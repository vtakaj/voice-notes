#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

if [ -f "$MIC_WATCH_PID" ]; then
  OLD="$(cat "$MIC_WATCH_PID" 2>/dev/null)"
  if [ -n "$OLD" ] && kill -0 "$OLD" 2>/dev/null; then
    echo "既に動いています (pid $OLD)"; exit 0
  fi
fi
echo $$ > "$MIC_WATCH_PID"

cleanup() {
  pkill -P $$ 2>/dev/null
  [ "$(cat "$MIC_WATCH_PID" 2>/dev/null)" = "$$" ] && command rm -f "$MIC_WATCH_PID"
  command rm -f "${FIFO:-}" "$MIC_WATCH_STATE.tmp.$$"
}
trap 'cleanup; exit 0' INT TERM
trap 'cleanup' EXIT

present=0; since=$(date +%s); updated=0; apps=""

write_state() {
  printf 'present=%s\nsince=%s\nupdated=%s\napps=%q\nwpid=%s\n' "$present" "$since" "$updated" "$apps" "$$" > "$MIC_WATCH_STATE.tmp.$$"
  mv -f "$MIC_WATCH_STATE.tmp.$$" "$MIC_WATCH_STATE"
}

keepalive() {
  local cur; cur="$(cat "$MIC_WATCH_PID" 2>/dev/null)"
  if [ "$cur" = "$$" ]; then
    touch "$MIC_WATCH_PID"
  elif [ -n "$cur" ] && kill -0 "$cur" 2>/dev/null; then
    echo "$(date '+%F %T') 別の監視 (pid $cur) が PID ファイルの持ち主なので、こちら (pid $$) は終了する"
    return 1
  else
    echo "$(date '+%F %T') PID ファイルが無い／古い (${cur:-空}) ので書き直す pid=$$"
    echo $$ > "$MIC_WATCH_PID"
  fi
  write_state
  return 0
}

has_target_mic() {
  local list="${1#*update: [}"; list="${list%]*}"
  local item app
  IFS=',' read -r -a items <<< "$list"
  for item in "${items[@]}"; do
    item="${item# }"
    [[ "$item" == "[mic] "* ]] || continue
    for app in $AUTO_REC_APPS; do
      [[ "$item" == *"($app)" ]] && return 0
    done
  done
  return 1
}

PRED='subsystem == "com.apple.controlcenter" AND category == "sensor-indicators" AND eventMessage CONTAINS "Sorted active attributions"'
RESYNC_SEC="${MIC_WATCH_RESYNC_SEC:-300}"

apply_line() {
  local line="$1" now new
  [[ "$line" == *"Sorted active attributions from SystemStatus update: ["* ]] || return 0
  now=$(date +%s)
  apps="${line#*update: }"
  if has_target_mic "$line"; then new=1; else new=0; fi
  if [ "$new" != "$present" ]; then
    present=$new; since=$now
    echo "$(date '+%F %T') present=$present  $apps"
  fi
  updated=$now
  write_state
}

resync() {
  local last
  last=$(/usr/bin/log show --last "$1" --style compact --predicate "$PRED" 2>/dev/null | grep -F 'SystemStatus update: [' | tail -1)
  [ -n "$last" ] && apply_line "$last"
}

watch() {
  local line
  while IFS= read -r line; do
    if [ "$line" = "TICK" ]; then
      keepalive || return 0
      resync "$((RESYNC_SEC * 2))s"
    else
      apply_line "$line"
    fi
  done
}

echo "$(date '+%F %T') 監視開始 apps=[$AUTO_REC_APPS] pid=$$"
if [ -n "${MIC_WATCH_INPUT:-}" ]; then
  write_state
  watch < "$MIC_WATCH_INPUT"
else
  resync 6h
  write_state
  FIFO="${TMPDIR:-/tmp}/mic-watch-fifo.$$"
  command rm -f "$FIFO"; mkfifo "$FIFO"
  /usr/bin/log stream --style compact --predicate "$PRED" > "$FIFO" 2>/dev/null &
  ( while sleep "$RESYNC_SEC"; do echo TICK; done ) > "$FIFO" &
  watch < "$FIFO"
  command rm -f "$FIFO"
fi
echo "$(date '+%F %T') 監視終了"
