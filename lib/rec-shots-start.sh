#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
[ -n "${VN_APP:-}" ] || exec "$ROOT/lib/app-run.sh" --wait --tty -- "$ROOT/lib/rec-shots-start.sh" "$@"
. "$ROOT/config.sh"

shots_on() {
  case "$SHOTS" in 1) return 0 ;; 0) return 1 ;; *) [ -f "$SHOTS_FLAG" ] ;; esac
}
if [ "${1:-}" != "--force" ] && ! shots_on; then
  echo "  画面: スクショは OFF（メニューの「📸 画面のスクショ」で ON にできる）"; exit 1
fi
BASE="$(cat /tmp/rec-current 2>/dev/null)"
if [ -z "$BASE" ] || ! pgrep -f "${BASE}_(mic|sys)\.wav" >/dev/null 2>&1; then
  echo "  画面: 録音中ではないので起こさない"; exit 2
fi
PID="$(cat "$SHOTS_PID" 2>/dev/null)"
if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then echo "  画面: 監視は既に動いている (pid $PID)"; exit 3; fi
LOCK="$SHOTS_PID.lock-$(basename "$BASE")"
[ -d "$LOCK" ] && [ -n "$(find "$LOCK" -maxdepth 0 -mmin +1 2>/dev/null)" ] && rmdir "$LOCK" 2>/dev/null
mkdir "$LOCK" 2>/dev/null || { echo "  画面: 監視は起こしている途中（別の呼び出しが先に起こした）"; exit 3; }

: > "/tmp/rec-shots-started-$(basename "$BASE")"
detach() { /usr/bin/perl -e 'use POSIX qw(setsid); setsid(); exec @ARGV or die "exec: $!"' -- "$@"; }
{ echo; echo "===== $(date '+%F %T') 監視を起こす $BASE ====="; } >> "$SHOTS_LOG"
detach "$LIB/rec-shots.sh" "$BASE" </dev/null >>"$SHOTS_LOG" 2>&1 &
WHAT="$(vn_shot_target_label)"
echo "  画面: ${SHOT_INTERVAL}秒おきに${WHAT}を撮り、変わったものだけ残す（SwiftBar の 📸 でいつでも 1 枚。記録 ${SHOTS_LOG}）"
exit 0
