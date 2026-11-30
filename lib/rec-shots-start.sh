#!/bin/bash
# いま録音中の録音（/tmp/rec-current）に対して、画面のスクショの監視（lib/rec-shots.sh）を起こす。
#
# 呼び出し元は 2 つ。どちらも Terminal の中で動くので、screencapture の「画面収録」権限は Terminal のものが使われる。
#   ・bin/rec-start.sh … 録音開始時。スクショが ON（SHOTS=1、または SHOTS=auto で SHOTS_FLAG がある）なら起こす
#   ・swiftbar/recording.2s.sh → bin/rec-start-term.sh … 録音中にメニューで ON にしたとき
# 監視は tty から切り離して（新しいセッションで）起こすので、呼び出し元の Terminal ウィンドウを閉じても続く。
# 既に同じ録音の監視が動いていれば何もしない（rec-shots.sh 側でも二重起動を防ぐ）。
#
#   lib/rec-shots-start.sh            ON/OFF を見て、ON なら起こす。終了コード 0=起こした 1=OFF 2=録音中でない 3=既に動いている
#   lib/rec-shots-start.sh --force    ON/OFF を見ずに起こす
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

shots_on() {
  case "$SHOTS" in 1) return 0 ;; 0) return 1 ;; *) [ -f "$SHOTS_FLAG" ] ;; esac
}
if [ "${1:-}" != "--force" ] && ! shots_on; then
  echo "  画面: スクショは OFF（メニューの「📸 画面のスクショ」で ON にできる）"; exit 1
fi
BASE="$(cat /tmp/rec-current 2>/dev/null)"
# /tmp/rec-current は録音が終わっても残るので、録音プロセス（出力 wav のパスを引数に持つ）が生きているかで見る
if [ -z "$BASE" ] || ! pgrep -f "${BASE}_(mic|sys)\.wav" >/dev/null 2>&1; then
  echo "  画面: 録音中ではないので起こさない"; exit 2
fi
PID="$(cat "$SHOTS_PID" 2>/dev/null)"
if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then echo "  画面: 監視は既に動いている (pid $PID)"; exit 3; fi

# 起こそうとした印（録音 ID 付き）。SwiftBar が「まだ動いていない」と見て二重に起こさないため
: > "/tmp/rec-shots-started-$(basename "$BASE")"
detach() { /usr/bin/perl -e 'use POSIX qw(setsid); setsid(); exec @ARGV or die "exec: $!"' -- "$@"; }
{ echo; echo "===== $(date '+%F %T') 監視を起こす $BASE ====="; } >> "$SHOTS_LOG"
detach "$LIB/rec-shots.sh" "$BASE" </dev/null >>"$SHOTS_LOG" 2>&1 &
echo "  画面: ${SHOT_INTERVAL}秒おきに $SHOT_TARGET を撮り、変わったものだけ残す（SwiftBar の 📸 でいつでも 1 枚。記録 ${SHOTS_LOG}）"
exit 0
