#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
WIN_ID_FILE="${REC_TERM_WINDOW:-/tmp/rec-term-window}"
FRONT=0
case "${1:-}" in
  --front)    FRONT=1; shift ;;
  --no-front) shift ;;
esac
[ $# -eq 0 ] && set -- "$ROOT/bin/rec-start.sh"
set -- "$ROOT/lib/run-clean.sh" "$@"
CMD=""
for a in "$@"; do CMD="$CMD '$(printf '%s' "$a" | sed "s/'/'\\\\''/g")'"; done
/usr/bin/osascript - "${CMD# }" "$WIN_ID_FILE" "$FRONT" >/dev/null 2>&1 <<'APPLESCRIPT'
on run argv
  set cmd to item 1 of argv
  set id_file to item 2 of argv
  set to_front to (item 3 of argv) is "1"
  set wid to do shell script "cat " & quoted form of id_file & " 2>/dev/null || echo 0"
  tell application "Terminal"
    set reused to false
    try
      set w to window id (wid as integer)
      -- 閉じたウィンドウも id の一覧にしばらく残る（visible が false になる）ので、表示中のものだけ使う
      if (visible of w) and not (busy of selected tab of w) then
        do script cmd in w
        set reused to true
        if to_front then
          try
            set index of w to 1
          end try
        end if
      end if
    end try
    if not reused then
      -- 新しく開いたウィンドウを id の差分で見つける（front window は新しいものを指さないことがある）
      set known to id of windows
      do script cmd
      -- 開いた直後は一覧に出ていないことがあるので、現れるまで少し待つ
      set found to false
      repeat 20 times
        set ids to id of windows
        repeat with i in ids
          set i to contents of i
          if i is not in known then
            set custom title of selected tab of window id i to "🎙 voice-notes 録音"
            do shell script "echo " & i & " > " & quoted form of id_file
            if to_front then
              try
                set index of window id i to 1
              end try
            end if
            set found to true
            exit repeat
          end if
        end repeat
        if found then exit repeat
        delay 0.1
      end repeat
    end if
  end tell
  -- activate は tell の外で行う（ウィンドウを探している間に前面に出ると、利用者の操作を奪う）
  if to_front then
    tell application "Terminal" to activate
  end if
end run
APPLESCRIPT
