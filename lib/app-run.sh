#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
LIB="$ROOT/lib"

usage() {
  cat <<EOF
使い方: $(basename "$0") [--wait] [--tty] [--log FILE] [--pid-file FILE] [--env K=V]... -- コマンド [引数…]
  コマンドを録音ヘルパー（bin/voice-notes.app）の下で動かす。macOS の権限（マイク・システムオーディオ・画面収録・
  アクセシビリティ）は、このアプリに対して判定される。
  --wait      終わるまで待ち、コマンドの終了コードで終わる（省略すると起動だけして 0 で終わる）
  --tty       いまの端末に入出力をつなぐ（端末でないときは終了後にまとめて出力する）
  --log FILE  入出力を FILE に追記する（--tty と同時には使えない）
  --pid-file FILE  コマンドの pid を FILE に書く
  --env K=V   環境変数を渡す（設定の変数で環境にあるものは自動で渡す）
  VN_APP_RUN=0 か、アプリを用意できないときは、そのまま直接実行する。
EOF
}

WAIT=0; TTY=0; LOG=""; PID_FILE=""; ENVS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --wait) WAIT=1 ;;
    --tty) TTY=1 ;;
    --log) shift; LOG="${1:-}" ;;
    --pid-file) shift; PID_FILE="${1:-}" ;;
    --env) shift; ENVS+=("${1:-}") ;;
    --) shift; break ;;
    -h|--help) usage; exit 0 ;;
    *) echo "不明な引数: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done
[ $# -gt 0 ] || { usage >&2; exit 2; }
[ "$TTY" -eq 1 ] && [ -n "$LOG" ] && { echo "エラー: --tty と --log は同時に使えません" >&2; exit 2; }

export VN_CONFIG_DIR="${VN_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/voice-notes}"
. "$LIB/config-lib.sh"
vn_env_strip_names
PASS=()
for k in $_VN_STRIP HOME USER LOGNAME LANG LC_ALL TMPDIR PATH TERM VN_CONFIG_DIR VN_USER_DATA XDG_CONFIG_HOME; do
  [ -n "${!k+x}" ] && PASS+=(--env "$k=${!k}")
done
. "$ROOT/config.sh"

run_direct() {
  if [ -n "$1" ]; then echo "ℹ 録音ヘルパー（voice-notes.app）を使わずに直接実行します: $1" >&2; fi
  [ "${VN_APP:-}" = "1" ] || export VN_APP=direct
  if [ "$WAIT" -eq 1 ]; then
    if [ -n "$LOG" ]; then exec "${@:2}" </dev/null >>"$LOG" 2>&1; else exec "${@:2}"; fi
  fi
  if [ -n "$LOG" ]; then "${@:2}" </dev/null >>"$LOG" 2>&1 & else "${@:2}" </dev/null >/dev/null 2>&1 & fi
  [ -n "$PID_FILE" ] && echo $! > "$PID_FILE"
  exit 0
}

[ "${VN_APP:-}" = "1" ] && run_direct "" "$@"
[ "${VN_APP_RUN:-1}" = "0" ] && run_direct "" "$@"
APP="${VN_APP_BUNDLE:-$ROOT/bin/voice-notes.app}"
"$LIB/app-build.sh" --if-needed >&2 || run_direct "ビルドできなかった" "$@"
OPEN="${VN_APP_OPEN:-/usr/bin/open}"
[ -x "$OPEN" ] || run_direct "open コマンドが無い" "$@"

ARGS=("${PASS[@]}")
for e in "${ENVS[@]}"; do ARGS+=(--env "$e"); done
[ -n "$PID_FILE" ] && ARGS+=(--pid-file "$PID_FILE")
STATUS=""; SPOOL_OUT=""; SPOOL_ERR=""; DEV=""
if [ "$WAIT" -eq 1 ]; then
  STATUS=$(mktemp "${TMPDIR:-/tmp}/vn-app-status.XXXXXX")
  ARGS+=(--status-file "$STATUS")
fi
[ "$TTY" -eq 1 ] && DEV=$(tty 2>/dev/null)
if [ -n "$DEV" ] && [ -w "$DEV" ]; then
  ARGS+=(--tty "$DEV")
elif [ -n "$LOG" ]; then
  ARGS+=(--log "$LOG")
elif [ "$WAIT" -eq 1 ]; then
  SPOOL_OUT=$(mktemp "${TMPDIR:-/tmp}/vn-app-out.XXXXXX")
  SPOOL_ERR=$(mktemp "${TMPDIR:-/tmp}/vn-app-err.XXXXXX")
  ARGS+=(--out "$SPOOL_OUT" --err "$SPOOL_ERR")
fi

OPEN_FLAGS=(-n -g -a "$APP")
[ "$WAIT" -eq 1 ] && OPEN_FLAGS=(-W "${OPEN_FLAGS[@]}")
OPEN_LOG="${TMPDIR:-/tmp}/vn-app-open.log"
if ! "$OPEN" "${OPEN_FLAGS[@]}" --args "${ARGS[@]}" -- "$@" 2>"$OPEN_LOG"; then
  command rm -f "$STATUS" "$SPOOL_OUT" "$SPOOL_ERR"
  run_direct "open が失敗した: $(tail -1 "$OPEN_LOG" 2>/dev/null)" "$@"
fi
[ "$WAIT" -eq 1 ] || exit 0
[ -n "$SPOOL_OUT" ] && { cat "$SPOOL_OUT"; cat "$SPOOL_ERR" >&2; command rm -f "$SPOOL_OUT" "$SPOOL_ERR"; }
RC=$(cat "$STATUS" 2>/dev/null)
command rm -f "$STATUS"
[ -n "$RC" ] || { echo "⚠ 録音ヘルパーが終了コードを残しませんでした（起動できなかった可能性）" >&2; exit 1; }
exit "$RC"
