#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

DEBUG=0; [ "${1:-}" = "--debug" ] && DEBUG=1
dbg() { [ "$DEBUG" -eq 1 ] && echo "$*" >&2; return 0; }
TRIES="${MEETING_TITLE_TRIES:-5}"
WIN_BIN="${WIN_BIN:-$ROOT/bin/win-list}"

read_windows() {
  # shellcheck disable=SC2086  # split on purpose: each bundle id becomes its own argument
  "${VN_OSASCRIPT:-/usr/bin/osascript}" - $AUTO_REC_APPS <<'APPLESCRIPT'
on run argv
  set out to ""
  tell application "System Events"
    repeat with bid in argv
      repeat with p in (every process whose bundle identifier is (bid as text))
        -- 手前のウィンドウ（AX の main）。一覧が空のこともあるので取れたら添えるだけ
        try
          repeat with w in (windows of p)
            if (value of attribute "AXMain" of w) is true then
              set t to name of w
              if t is not missing value then set out to out & "m" & tab & t & linefeed
            end if
          end repeat
        end try
        -- 「ウィンドウ」メニューの項目。チェック印が付いているのが手前のウィンドウ
        repeat with mb in (menu bar items of menu bar 1 of p)
          if (name of mb) is in {"Window", "ウインドウ", "ウィンドウ"} then
            repeat with mi in (menu items of menu 1 of mb)
              set n to name of mi
              if n is not missing value and n is not "" then
                set mark to "-"
                try
                  if (value of attribute "AXMenuItemMarkChar" of mi) is not missing value then set mark to "✓"
                end try
                set out to out & mark & tab & n & linefeed
              end if
            end repeat
          end if
        end repeat
      end repeat
    end repeat
  end tell
  return out
end run
APPLESCRIPT
}

read_win_list() {
  local bid p pids=" " wins
  [ -x "$WIN_BIN" ] || { dbg "  $WIN_BIN が無い"; return 1; }
  for bid in $AUTO_REC_APPS; do
    p=$("${VN_LSAPPINFO:-/usr/bin/lsappinfo}" info -only pid -app "$bid" 2>/dev/null | sed -nE 's/.*= *([0-9]+).*/\1/p')
    [ -n "$p" ] && pids="$pids$p "
  done
  wins=$("$WIN_BIN" 2>/dev/null | awk -F'\t' -v pids="$pids" '$4==0 && $7>=300 && $8>=200 && index(pids, " "$2" ")')
  [ -n "$wins" ] || return 0
  awk -F'\t' '
    { mark = "-"; if ($10==1 && !front) { mark = "m"; front = 1 } }
    $9!="" { print mark "\t" $9; n++ }
    END { exit (n ? 0 : 1) }' <<< "$wins"
}

is_main_page() {
  local page
  for page in $TEAMS_MAIN_PAGES; do [ "$1" = "$page" ] && return 0; done
  return 1
}

strip_prefix() {
  local name="$1" pfx
  for pfx in $TEAMS_TITLE_PREFIXES; do
    [[ "$name" == "$pfx | "* ]] && name="${name#"$pfx | "}"
  done
  printf '%s' "$name"
}

pick() {
  local mark title name first n=0
  local names=() marks=()
  while IFS=$'\t' read -r mark title; do
    [ -n "$title" ] || continue
    if [[ "$title" != *" | "*" | "* ]]; then dbg "  形が違う: $title"; continue; fi
    name="${title% | *}"; name="${name% | *}"
    name="$(strip_prefix "$name")"
    first="${name%% | *}"
    if is_main_page "$first"; then dbg "  メイン画面: $title"; continue; fi
    local i dup=0
    for ((i = 0; i < n; i++)); do
      if [ "${names[$i]}" = "$name" ]; then dup=1; [ "$mark" != "-" ] && marks[$i]="$mark"; fi
    done
    [ "$dup" -eq 1 ] && continue
    dbg "  候補[$mark]: $name"
    names[$n]="$name"; marks[$n]="$mark"; n=$((n + 1))
  done
  [ "$n" -eq 0 ] && { dbg "  候補なし"; return 1; }
  if [ "$n" -eq 1 ]; then printf '%s\n' "${names[0]}"; return 0; fi
  for ((i = 0; i < n; i++)); do
    [ "${marks[$i]}" != "-" ] && { dbg "  複数あるので手前のものを採る"; printf '%s\n' "${names[$i]}"; return 0; }
  done
  dbg "  候補が $n 個あって決められない"
  return 1
}

if [ -n "${MEETING_TITLE_INPUT:-}" ]; then
  pick < "$MEETING_TITLE_INPUT"; exit $?
fi

for ((try = 1; try <= TRIES; try++)); do
  if ! list=$(read_windows 2>&1); then
    dbg "読めない: $list"
    case "$list" in
      *-25211*|*-1719*|*"assistive access"*|*補助アクセス*)
        dbg "→ 実行したアプリ（$(vn_perm_app)）にアクセシビリティの権限が要る" ;;
    esac
    if ! list=$(read_win_list); then
      dbg "→ ウィンドウ一覧（画面収録の権限）でも名前を読めない"
      exit 2
    fi
    dbg "→ ウィンドウ一覧（画面収録の権限）から読む"
  fi
  dbg "試行 $try/$TRIES:"
  if printf '%s\n' "$list" | pick; then exit 0; fi
  [ "$try" -lt "$TRIES" ] && sleep 1
done
exit 1
