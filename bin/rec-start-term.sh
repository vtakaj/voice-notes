#!/bin/bash
# SwiftBarメニュー用: 録音の実体(rec-start.sh)を Terminal 経由で起動する。
#   bin/rec-start-term.sh                          rec-start.sh を動かす
#   bin/rec-start-term.sh <スクリプトのパス> [引数…]  別のスクリプトを同じ Terminal ウィンドウで動かす
#                                                 （録音中にスクショを ON にしたときの lib/rec-shots-start.sh、
#                                                  マイクなしで始める rec-start.sh --no-mic 等）
#   bin/rec-start-term.sh --front <コマンド> [引数…]  Terminal を前面に出し、そのウィンドウを一番手前にする
#   パスも引数も 1 つずつ ' ' で囲んで Terminal のシェルに渡すので、空白や記号を含んでも壊れない。
#
# --front が要る理由: ウィンドウを使い回すと do script はそのウィンドウに流すだけで、Terminal は
#   前面に出てこない。録音のように画面を見なくてよいものはそれでよいが、設定ウィザードや診断は
#   利用者が見て入力するものなので、黙って裏のウィンドウで動くと「押しても何も開かない」になる。
#   自動録音が会議中に Teams の前へ Terminal を出さないよう、既定は前面に出さないままにしてある。
# 理由: SwiftBarが直接spawnする録音プロセスは孫プロセスのCLIでマイク権限を取れない。
#   Terminal(マイク許可済み・前面GUIアプリ)に実行させると責任プロセスになり録音できる。
#
# ウィンドウは 1 枚を使い回す。毎回 do script で新しく開くと録音のたびに 1 枚ずつ溜まるため、
# 開いたウィンドウの id を覚えておき、次回はそこに流す。閉じられていたり別の作業で
# 塞がっていたりしたら新しく開いて覚え直す。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
WIN_ID_FILE="${REC_TERM_WINDOW:-/tmp/rec-term-window}"
FRONT=0
case "${1:-}" in
  --front)    FRONT=1; shift ;;
  --no-front) shift ;;
esac
[ $# -eq 0 ] && set -- "$ROOT/bin/rec-start.sh"
# 設定は環境変数として引き継がず、設定ファイルと既定値だけで動かす。
# lib/run-clean.sh が環境変数を落としてから本体を exec する（理由は lib/config-lib.sh の
# vn_env_strip_names の説明。Terminal.app が持ち続ける壊れた値に負けないため）。
set -- "$ROOT/lib/run-clean.sh" "$@"
# Terminal 側のシェルが解釈する 1 行のコマンドを組む。各語を ' ' で囲み、中の ' は '\'' に逃がす。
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
