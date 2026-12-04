#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
LOG="${TEAMS_WINDOWS_LOG:-/tmp/teams-windows.log}"

dump() {
  # shellcheck disable=SC2086  # split on purpose: each bundle id becomes its own argument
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

snapshot() {
  local out
  if ! out=$(dump 2>&1); then
    echo "読めませんでした: $out"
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

mic_state() {
  local present="不明"
  # shellcheck source=/dev/null  # a state file that bin/mic-watch.sh writes at run time; nothing to follow statically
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
