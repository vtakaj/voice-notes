#!/bin/bash
# 通話アプリ（Teams）でいま開いている会議の名前を 1 行で出す。取れなければ何も出さない。
#
# 【仕組み】Teams は会議ごとに専用のウィンドウを作り、タイトルを
#     会議名 | 組織名 | アカウント
#   の形で付ける。これを System Events 経由で読む。読むのは AX のウィンドウ一覧ではなく
#   Teams の「ウィンドウ」メニューの項目。一覧は Teams が別の Space にあると 0 枚になり、
#   開いた直後は会議名の無いタイトルを返すことがあった（bin/teams-windows.sh で実測）が、
#   メニューにはどちらの場合も正しい名前が載っていた。
#   メイン画面のウィンドウも「チャット | 組織名 | アカウント」と同じ形で並ぶので、
#   先頭が TEAMS_MAIN_PAGES（画面の名前）のものは除く。残りが 1 つならそれが会議。
#   会議に入る前の画面は「会議への参加 | 会議名 | 組織名 | アカウント」と、会議名の前に
#   画面の名前が付く。TEAMS_TITLE_PREFIXES にある先頭は落とす（入る前と後で同じ会議名になる）。
#   複数残ったら（会議を 2 つ開いている等）、手前にあるもの（メニューのチェック印か
#   AX の main）を採る。それでも決まらなければ諦める（要約から作るタイトルに任せる）。
#
# 【権限】System Events を使うので、呼び出し元のアプリに「アクセシビリティ」が要る。
#   録音開始（rec-start.sh）は Terminal の中で動くので、Terminal に付ける。
#   権限が無いときは何も出さず、終了コード 2 で返す。
#
# 【使い方】
#   lib/meeting-title.sh            会議名を 1 行出す。終了コード 0=取れた 1=無い 2=読めない
#   lib/meeting-title.sh --debug    見た項目と、どう判断したかを stderr に出す
#   MEETING_TITLE_TRIES=5           取れるまで 1 秒おきに試す回数（会議ウィンドウが開く途中に備える）
#
# 【テスト】MEETING_TITLE_INPUT=<ファイル> を与えると System Events の代わりにそれを読む。
#   1 行 1 項目で「印<TAB>タイトル」。印は ✓=メニューのチェック m=AX の main -=それ以外。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

DEBUG=0; [ "${1:-}" = "--debug" ] && DEBUG=1
dbg() { [ "$DEBUG" -eq 1 ] && echo "$*" >&2; return 0; }
TRIES="${MEETING_TITLE_TRIES:-5}"

# 対象アプリの「ウィンドウ」メニューの項目と AX の main ウィンドウ名を「印<TAB>タイトル」で出す
read_windows() {
  # shellcheck disable=SC2086  # bundle id を 1 つずつ引数に渡すため、わざと分割させる
  /usr/bin/osascript - $AUTO_REC_APPS <<'APPLESCRIPT'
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

# 画面の名前（メイン画面のウィンドウの先頭に出る）か
is_main_page() {
  local page
  for page in $TEAMS_MAIN_PAGES; do [ "$1" = "$page" ] && return 0; done
  return 1
}

# 会議に入る前の画面に付く「会議への参加 | 」のような前置きを落とす
strip_prefix() {
  local name="$1" pfx
  for pfx in $TEAMS_TITLE_PREFIXES; do
    [[ "$name" == "$pfx | "* ]] && name="${name#"$pfx | "}"
  done
  printf '%s' "$name"
}

# 項目の一覧から会議名を選ぶ。選べたら出力して 0、選べなければ 1
pick() {
  local mark title name first n=0 best="" best_mark=""
  local names=() marks=()
  while IFS=$'\t' read -r mark title; do
    [ -n "$title" ] || continue
    # 「会議名 | 組織名 | アカウント」の形（区切りが 2 つ以上）だけを見る。
    # 開いた直後は「組織名 | アカウント」だけのことがあり、それは待つ
    if [[ "$title" != *" | "*" | "* ]]; then dbg "  形が違う: $title"; continue; fi
    name="${title% | *}"; name="${name% | *}"      # 後ろ 2 つ（組織名・アカウント）を落とす
    name="$(strip_prefix "$name")"                 # 「会議への参加 | 」のような前置きを落とす
    first="${name%% | *}"
    if is_main_page "$first"; then dbg "  メイン画面: $title"; continue; fi
    # 同じウィンドウが m と ✓ の両方で出ることがあるのでまとめる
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
  # 複数あるときは手前のものを採る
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
        dbg "→ 実行したアプリ（Terminal）にアクセシビリティの権限が要る" ;;
    esac
    exit 2
  fi
  dbg "試行 $try/$TRIES:"
  if printf '%s\n' "$list" | pick; then exit 0; fi
  [ "$try" -lt "$TRIES" ] && sleep 1
done
exit 1
