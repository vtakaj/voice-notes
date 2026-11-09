#!/bin/bash
# 【検証用】通話アプリ（Teams）のウィンドウ名を全部表示する。録音には何も影響しない。
#   会議名を実際に読むのは lib/meeting-title.sh。ここは、それが外したときに
#   「Teams が何という名前のウィンドウを出していたか」を調べるための道具。
#
# 【目的】録音開始のときに会議名を取りたい。Teams は会議ごとに専用のウィンドウを作り、
#   そこにタイトルを付ける（Teams のログで確認済み。ただしログにタイトルの中身は残らない）。
#   実際の会議中にタイトルがどういう書式で、どのウィンドウが会議のものかをこれで確かめる。
#
# 【読み方】2 通りで読んで並べて出す。どちらが使えるかも検証の対象。
#   1) ウィンドウ一覧 … System Events が返す AX のウィンドウ。別のデスクトップ（Space）や
#      フルスクリーンにあるウィンドウは載らないことがある。
#   2) 「ウインドウ」メニューの項目 … Teams はタイトルの付いたウィンドウをここに並べる。
#      Space をまたいでも載るはずなので、1) で漏れるときの代わりになる。
#
# 【権限】Terminal から実行する（rec-start.sh と同じ責任プロセスで確かめるため）。
#   ・システム設定 > プライバシーとセキュリティ > アクセシビリティ で Terminal を ON
#   ・初回は「Terminal が System Events を制御することを許可」のダイアログが出るので許可する
#
# 【使い方】
#   bin/teams-windows.sh           いまの状態を 1 回表示する
#   bin/teams-windows.sh --watch   2 秒ごとに読み、変わったときだけ表示する（Ctrl-C で止める）
#                                  参加前画面 → 入室 → 退出 でタイトルがどう変わるかを見る
#   表示した内容は TEAMS_WINDOWS_LOG（既定 /tmp/teams-windows.log）にも追記する。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
LOG="${TEAMS_WINDOWS_LOG:-/tmp/teams-windows.log}"

# 対象アプリ（AUTO_REC_APPS の bundle id）のウィンドウ名と「ウインドウ」メニューの項目を返す
dump() {
  # shellcheck disable=SC2086  # bundle id を 1 つずつ引数に渡すため、わざと分割させる
  /usr/bin/osascript - $AUTO_REC_APPS <<'APPLESCRIPT'
on run argv
  set out to ""
  tell application "System Events"
    repeat with bid in argv
      set bid to bid as text
      set procs to (every process whose bundle identifier is bid)
      if (count of procs) is 0 then set out to out & "■ " & bid & " は起動していない" & linefeed
      repeat with p in procs
        set out to out & "■ " & (name of p) & " (" & bid & ")" & linefeed

        -- 1) ウィンドウ一覧
        set ws to windows of p
        set out to out & "  ウィンドウ一覧: " & (count of ws) & " 枚" & linefeed
        set i to 0
        repeat with w in ws
          set i to i + 1
          set t to missing value
          try
            set t to name of w
          end try
          if t is missing value then set t to "(名前なし)"
          -- 見分ける手がかり: 種類（AXStandardWindow など）、メインか、最小化されているか
          set sr to "?"
          try
            set sr to subrole of w as text
          end try
          set mainFlag to "?"
          try
            set mainFlag to (value of attribute "AXMain" of w) as text
          end try
          set minFlag to "?"
          try
            set minFlag to (value of attribute "AXMinimized" of w) as text
          end try
          set out to out & "    [" & i & "] 「" & t & "」  subrole=" & sr & " main=" & mainFlag & " minimized=" & minFlag & linefeed
        end repeat

        -- 2) 「ウインドウ」メニューの項目
        set menuNames to ""
        set found to false
        try
          repeat with mb in (menu bar items of menu bar 1 of p)
            set mname to name of mb
            if mname is missing value then set mname to "?"
            set menuNames to menuNames & mname & " / "
            if mname is in {"Window", "ウインドウ", "ウィンドウ"} then
              set found to true
              set out to out & "  「" & mname & "」メニュー:" & linefeed
              repeat with mi in (menu items of menu 1 of mb)
                set n to name of mi
                -- 区切り線は名前が無い
                if n is not missing value and n is not "" then
                  -- チェックの付いた項目がいま手前のウィンドウ
                  set mark to ""
                  try
                    set mc to value of attribute "AXMenuItemMarkChar" of mi
                    if mc is not missing value then set mark to "  ← " & mc
                  end try
                  set out to out & "    - " & n & mark & linefeed
                end if
              end repeat
            end if
          end repeat
        on error errMsg
          set out to out & "  メニューを読めなかった: " & errMsg & linefeed
        end try
        if not found then set out to out & "  「ウインドウ」メニューが見つからない。メニューバー: " & menuNames & linefeed
      end repeat
    end repeat
  end tell
  return out
end run
APPLESCRIPT
}

# 1 回読んで表示する。読めなければ理由と権限の付け方を出して 1 を返す
snapshot() {
  local out
  if ! out=$(dump 2>&1); then
    echo "読めませんでした: $out"
    # 権限は「実行したアプリ」に付く。Terminal.app 以外（エディタや Claude アプリの入力欄など）から
    # 走らせると、Terminal に権限があっても通らない。どこから走ったかを出して切り分ける。
    if [ "${TERM_PROGRAM:-}" != "Apple_Terminal" ]; then
      echo "→ いま macOS の「ターミナル」アプリの外から実行されています（TERM_PROGRAM=${TERM_PROGRAM:-なし}）。"
      echo "  「ターミナル」アプリを開き、そのウィンドウで実行してください。"
      echo "  ここから開くなら: open -a Terminal '$ROOT/bin/teams-windows.sh'"
    else
      echo "→ システム設定 > プライバシーとセキュリティ > アクセシビリティ で「ターミナル」を ON にする。"
      echo "  「オートメーション」で ターミナル → System Events も許可する。"
      echo "  ON にしても変わらなければ、ターミナルを一度終了して開き直す。"
    fi
    return 1
  fi
  printf '%s\n' "$out"
}

# 自動録音の引き金（対象アプリがマイクを使っているか）も添える。録音開始の瞬間に
# タイトルがもう付いているかを突き合わせるため。監視が動いていなければ「不明」。
mic_state() {
  local present="不明"
  # shellcheck disable=SC1090
  [ -f "$MIC_WATCH_STATE" ] && . "$MIC_WATCH_STATE" 2>/dev/null
  echo "マイク使用(present)=$present"
}

if [ "${1:-}" = "--watch" ]; then
  echo "2 秒ごとに読みます。変わったときだけ表示します（Ctrl-C で止める）。記録: $LOG"
  PREV=""
  while :; do
    CUR="$(mic_state)"$'\n'"$(snapshot)" || { printf '%s\n' "$CUR"; exit 1; }
    if [ "$CUR" != "$PREV" ]; then
      printf '===== %s =====\n%s\n\n' "$(date '+%F %T')" "$CUR" | tee -a "$LOG"
      PREV="$CUR"
    fi
    sleep 2
  done
else
  OUT="$(mic_state)"$'\n'"$(snapshot)" || { printf '%s\n' "$OUT"; exit 1; }
  printf '===== %s =====\n%s\n\n' "$(date '+%F %T')" "$OUT" | tee -a "$LOG"
fi
