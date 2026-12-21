#!/bin/bash
SRC="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/vn-meeting-title.XXXXXX")
cleanup() { if [ "${KEEP:-0}" = "1" ]; then echo "作業ディレクトリ: $T"; else command rm -rf "$T"; fi; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else ng "$1（期待 [$2] / 実際 [$3]）"; fi; }
has() { if grep -qF -- "$3" "$2"; then ok "$1"; else ng "$1（「$3」が無い）"; fi; }

mkdir -p "$T/home/.local/bin" "$T/cfg"
cat > "$T/denied" <<'STUB'
#!/bin/bash
echo "execution error: System Eventsでエラーが起きました: voice-notesには補助アクセスは許可されません。 (-1719)" >&2
exit 1
STUB
cat > "$T/allowed" <<'STUB'
#!/bin/bash
printf '%s\t%s\n' - "閉じる" - "チャット | 会社 | user" ✓ "メニューの会議 | 会社 | user"
STUB
cat > "$T/lsappinfo" <<'STUB'
#!/bin/bash
echo '"pid"=600'
STUB
cat > "$T/win-list" <<STUB
#!/bin/bash
cat "$T/windows.tsv"
STUB
printf '%s\n' '#!/bin/bash' 'exit 0' > "$T/home/.local/bin/osascript"
printf '%s\n' '#!/bin/bash' 'exit 0' > "$T/home/.local/bin/pgrep"
chmod +x "$T/denied" "$T/allowed" "$T/lsappinfo" "$T/win-list" "$T/home/.local/bin/osascript" "$T/home/.local/bin/pgrep"

win() { printf '%s\t%s\tApp\t%s\t0\t0\t%s\t%s\t%s\t%s\n' "$@" >> "$T/windows.tsv"; }
clear_windows() { : > "$T/windows.tsv"; }
run() {
  local osa="$1" script="$2"; shift 2
  env -i VN_APP=1 HOME="$T/home" TMPDIR="${TMPDIR:-/tmp}" PATH=/usr/bin:/bin LANG=ja_JP.UTF-8 VN_CONFIG_DIR="$T/cfg" \
    MEETING_TITLE_TRIES=1 VN_OSASCRIPT="$osa" VN_LSAPPINFO="$T/lsappinfo" WIN_BIN="${WL:-$T/win-list}" \
    MEETING_TITLE_RETRY_SEC=1 MEETING_TITLE_RETRY_MAX=30 /bin/bash "$SRC/lib/$script" "$@"
}
title() { OUT=$(run "$1" meeting-title.sh --debug 2>"$T/err"); RC=$?; }

echo "[アクセシビリティがあるとき]"
clear_windows
win 1 600 0 1200 800 "一覧の会議 | 会社 | user" 1
title "$T/allowed"
eq "ウィンドウメニューから読む" "0 メニューの会議" "$RC $OUT"

echo "[アクセシビリティが無いとき]"
clear_windows
win 1 500 0 1200 800 "別アプリ | 会社 | user" 1
win 2 600 0 1200 800 "会議への参加 | 週次定例 | 会社 | user" 1
win 3 600 0 1200 800 "チャット | 会社 | user" 1
win 4 600 0 100 80 "小さい | 会社 | user" 1
title "$T/denied"
eq "ウィンドウ一覧から読む" "0 週次定例" "$RC $OUT"
has "どちらで読んだかを残す" "$T/err" "ウィンドウ一覧（画面収録の権限）から読む"

clear_windows
win 1 600 0 1200 800 "開発 | 一般 | 会社 | user" 0
win 2 600 0 1200 800 "週次定例 | 会社 | user" 1
win 3 600 0 1200 800 "企画 | 一般 | 会社 | user" 1
title "$T/denied"
eq "複数あれば表示中のいちばん手前" "0 週次定例" "$RC $OUT"

clear_windows
win 1 600 0 1200 800 "Calendar | 会社 | user" 1
win 2 600 0 1200 800 "開発 | 一般 | 会社 | user" 1
win 3 600 0 1200 800 "企画 | 一般 | 会社 | user" 1
title "$T/denied"
eq "手前がメイン画面なら決めない" "1 " "$RC $OUT"

clear_windows
win 1 600 0 1200 800 "" 1
title "$T/denied"
eq "名前が読めなければ権限なし" "2 " "$RC $OUT"

clear_windows
title "$T/denied"
eq "Teams のウィンドウが無ければ見つからない" "1 " "$RC $OUT"

WL="$T/no-win-list" title "$T/denied"
eq "win-list が無ければ権限なし" "2 " "$RC $OUT"

echo "[録音中の読み直し]"
BASE="$T/20261221-100000"
clear_windows
win 1 600 0 1200 800 "" 1
run "$T/denied" meeting-title-watch.sh "$BASE" > "$T/watch.txt" 2>&1 & W=$!
sleep 4
kill -0 "$W" 2>/dev/null && ok "権限が無くても諦めない" || ng "権限が無くても諦めない"
printf '1\t600\tApp\t0\t0\t0\t1200\t800\t週次定例 | 会社 | user\t1\n' > "$T/windows.new"
mv "$T/windows.new" "$T/windows.tsv"
wait "$W"; eq "許可されたら終了コード 0" "0" "$?"
eq "会議名を書く" "週次定例" "$(cat "${BASE}_title.txt" 2>/dev/null)"
eq "権限なしの記録は 1 回だけ" "1" "$(grep -c '許可されるまで読み直す' "$T/watch.txt")"

echo
echo "合計: ok ${PASS} / NG ${FAIL}"
[ "$FAIL" -eq 0 ]
