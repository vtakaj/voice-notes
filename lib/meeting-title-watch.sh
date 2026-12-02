#!/bin/bash
# 録音開始時に会議名が見つからなかったとき、録音が続く間、取れるまで読み直す。
#
# 【なぜ】rec-start.sh は録音を始めてすぐ 1 回（5 秒間）しか読まない。Teams は入室前の画面や
#   会議ウィンドウが開く途中だと「組織名 | アカウント」だけの名前を返すことがあり、そこで
#   取れないと要約から作ったタイトルになってしまう。録音は何十分も続くので、その間に読み直せば
#   ほぼ取れる。停止時に読む案は採らない。自動停止は会議から出て 20 秒後で、そのときには
#   会議ウィンドウが閉じている。また停止は SwiftBar から走り、アクセシビリティの権限が無い。
#
# 【権限】rec-start.sh から（Terminal の中で）切り離して起動される。責任プロセスは Terminal の
#   ままなので、録音開始時と同じアクセシビリティの権限で読める。
#
# 【使い方】lib/meeting-title-watch.sh <BASE>     BASE は $REC_DIR/YYYYmmdd-HHMMSS
#   MEETING_TITLE_RETRY_SEC 秒おきに読み、取れたら <BASE>_title.txt に書いて通知し、終わる。
#   録音が止まった（<BASE>_mic.wav / _sys.wav を書くプロセスが無い）か MEETING_TITLE_RETRY_MAX 秒
#   たったら諦める。経過は MEETING_TITLE_LOG に出る（rec-start.sh が stdout/stderr をそこへ向ける）。
#
# 【テスト】MEETING_TITLE_INPUT=<ファイル> を与えると meeting-title.sh がそれを読み、
#   録音プロセスの有無は見ない（MEETING_TITLE_RETRY_MAX で止める）。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

BASE="${1:?使い方: meeting-title-watch.sh <BASE>}"
INTERVAL="${MEETING_TITLE_RETRY_SEC:-15}"
MAX="${MEETING_TITLE_RETRY_MAX:-900}"
deadline=$(( $(date +%s) + MAX ))

# 録音がまだ続いているか（rec-audio / ffmpeg は出力 wav のパスを引数に持つ）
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
