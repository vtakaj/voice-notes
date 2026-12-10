#!/bin/bash
SRC="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/vn-shots-target.XXXXXX")
cleanup() { if [ "${KEEP:-0}" = "1" ]; then echo "作業ディレクトリ: $T"; else command rm -rf "$T"; fi; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else ng "$1（期待 [$2] / 実際 [$3]）"; fi; }
has()   { if grep -qF -- "$3" "$2"; then ok "$1"; else ng "$1（「$3」が無い）"; fi; }
hasnt() { if grep -qF -- "$3" "$2"; then ng "$1（「$3」がある）"; else ok "$1"; fi; }

H="$T/home"; mkdir -p "$H/.local/bin" "$T/rec"
WL="$T/win-list"
cat > "$WL" <<'EOF'
#!/bin/bash
printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
  101 500 "Google Chrome"   0 0   25  1512 944 "見積の説明 | 営業"        1 \
  102 600 "Microsoft Teams" 0 100 100 1200 800 "週次定例 | 会社 | user"   1 \
  103 600 "Microsoft Teams" 0 100 100 1200 800 "チャット | 会社 | user"   0 \
  104 700 "Terminal"        0 0   0   800  600 "🎙 voice-notes 録音"      1 \
  105 800 "Finder"          0 0   0   200  100 "小さい"                   1 \
  106 900 "Dock"            20 0  0   1512 80  ""                         1 \
  107 950 "Preview"         0 0   0   1000 700 ""                         0 \
  108 960 "Keynote"         0 0   0   1200 800 ""                         1 \
  109 970 "Open and Save Panel Service" 0 0 0 500 500 ""                 1 \
  110 980 "自動入力"         0 0   0   312  237 ""                         1
EOF
chmod +x "$WL"
cat > "$H/.local/bin/screencapture" <<EOF
#!/bin/bash
echo "screencapture \$*" >> "$T/capture.log"
printf 'shot %s\n' "\$6" > "\$7"
EOF
chmod +x "$H/.local/bin/screencapture"

C="$T/cfg"; mkdir -p "$C"
tgt() {
  env -i VN_APP_RUN=0 HOME="$H" TMPDIR="${TMPDIR:-/tmp}" PATH=/usr/bin:/bin LANG=ja_JP.UTF-8 VN_CONFIG_DIR="$C" WIN_BIN="$WL" \
    /bin/bash "$SRC/bin/shots-target.sh" "$@"
}
cget() { env -i VN_APP_RUN=0 HOME="$H" VN_CONFIG_DIR="$C" ROOT="$SRC" /bin/bash -c '. "$ROOT/lib/config-lib.sh"; vn_config_get "$1"' _ "$1"; }

echo "[shots-target.sh]"
eq "既定は手前のウィンドウ" "撮る対象: 手前のウィンドウ" "$(tgt status)"
tgt screen > "$T/o.txt"; rc=$?
[ "$rc" -eq 0 ] && ok "screen の終了コード 0" || ng "screen の終了コード 0（${rc}）"
eq "screen を書く" "screen" "$(cget SHOT_TARGET)"
eq "screen のラベル" "撮る対象: 画面全体" "$(tgt status)"
tgt --list > "$T/list.txt"
eq "一覧は 5 枚（Terminal の録音ウィンドウ・小さいもの・layer 0 以外・XPC サービスのパネルは除く）" "5" "$(grep -c . "$T/list.txt")"
has "タイトルが読めなければアプリ名と大きさ" "$T/list.txt" "$(printf '107\t[Preview] 1000×700（タイトルは読めない）')"
eq "表示中のウィンドウを先に、他の Space や最小化中のものを後に" "101 102 108 103 107" "$(cut -f1 "$T/list.txt" | tr '\n' ' ' | sed 's/ $//')"
has "一覧は ID<TAB>表示名、| は全角に" "$T/list.txt" "$(printf '101\t[Google Chrome] 見積の説明 ｜ 営業')"
has "一覧に Teams" "$T/list.txt" "$(printf '102\t[Microsoft Teams] 週次定例 ｜ 会社 ｜ user')"
hasnt "録音用の Terminal は出さない" "$T/list.txt" "104"
tgt window 102 > "$T/o.txt"; rc=$?
[ "$rc" -eq 0 ] && ok "window 102 の終了コード 0" || ng "window 102 の終了コード 0（${rc}）"
eq "window を書く" "window" "$(cget SHOT_TARGET)"
eq "アプリ名を書く" "Microsoft Teams" "$(cget SHOT_WINDOW_APP)"
eq "タイトルをそのまま書く" "週次定例 | 会社 | user" "$(cget SHOT_WINDOW_TITLE)"
eq "ID を書く" "102" "$(cget SHOT_WINDOW_ID)"
eq "window のラベルにアプリ名" "撮る対象: 選んだウィンドウ（Microsoft Teams）" "$(tgt status)"
has "選んだウィンドウを表示" "$T/o.txt" "[Microsoft Teams] 週次定例 ｜ 会社 ｜ user（id=102）"
tgt window 999 > "$T/o.txt" 2>&1; rc=$?
[ "$rc" -eq 1 ] && ok "無い ID は終了コード 1" || ng "無い ID は終了コード 1（${rc}）"
eq "無い ID では設定を変えない" "102" "$(cget SHOT_WINDOW_ID)"
printf '1\n' | tgt --pick > "$T/o.txt" 2>&1; rc=$?
[ "$rc" -eq 0 ] && ok "--pick の終了コード 0" || ng "--pick の終了コード 0（${rc}）"
has "--pick は番号付きで一覧を出す" "$T/o.txt" "   1) [Google Chrome] 見積の説明 ｜ 営業"
has "--pick は f/s/m も出す" "$T/o.txt" "f) 手前のウィンドウ"
eq "--pick の 1 は Chrome" "101" "$(cget SHOT_WINDOW_ID)"
eq "--pick の 1 はアプリ名も書く" "Google Chrome" "$(cget SHOT_WINDOW_APP)"
printf 'm\n' | tgt --pick > "$T/o.txt" 2>&1
eq "--pick の m は meeting" "meeting" "$(cget SHOT_TARGET)"
printf '\n' | tgt --pick > "$T/o.txt" 2>&1; rc=$?
[ "$rc" -eq 0 ] && ok "--pick の Enter は終了コード 0" || ng "--pick の Enter は終了コード 0（${rc}）"
eq "--pick の Enter は変えない" "meeting" "$(cget SHOT_TARGET)"
has "変えなかったと言う" "$T/o.txt" "変えませんでした"
printf '9\n' | tgt --pick > "$T/o.txt" 2>&1; rc=$?
[ "$rc" -eq 2 ] && ok "--pick の範囲外は終了コード 2" || ng "--pick の範囲外は終了コード 2（${rc}）"
tgt bogus > /dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && ok "不明な引数は終了コード 2" || ng "不明な引数は終了コード 2（${rc}）"
tgt_nowl() {
  env -i VN_APP_RUN=0 HOME="$H" TMPDIR="${TMPDIR:-/tmp}" PATH=/usr/bin:/bin LANG=ja_JP.UTF-8 VN_CONFIG_DIR="$C" WIN_BIN="$T/no-such" \
    /bin/bash "$SRC/bin/shots-target.sh" "$@"
}
tgt_nowl --list > "$T/empty.txt" 2>&1; rc=$?
[ "$rc" -eq 0 ] && [ ! -s "$T/empty.txt" ] && ok "win-list が無ければ --list は空で終了コード 0" || ng "win-list が無ければ --list は空で終了コード 0（rc=$rc）"

echo "[rec-shots.sh SHOTS_TEST=window]"
watch() {
  local base="$1"; shift
  command rm -rf "${base}_shots" "$T/capture.log"
  env -i VN_APP_RUN=0 HOME="$H" TMPDIR="${TMPDIR:-/tmp}" PATH=/usr/bin:/bin LANG=ja_JP.UTF-8 VN_CONFIG_DIR="$T/cfg-empty" WIN_BIN="$WL" \
    SHOTS_TEST=window SHOTS_PID="$T/shots-pid" SHOTS_LOG="$T/shots.log" SHOT_NOW_FLAG="$T/shot-now" VN_NOTIFY=0 \
    "$@" /bin/bash "$SRC/lib/rec-shots.sh" "$base"
}
B="$T/rec/$(date +%Y%m%d-%H%M%S)"
watch "$B" SHOT_WINDOW_ID=101 SHOT_WINDOW_APP="Google Chrome" SHOT_WINDOW_TITLE="見積の説明 | 営業" > "$T/w1.txt" 2>&1; rc=$?
[ "$rc" -eq 0 ] && ok "終了コード 0" || ng "終了コード 0（${rc}）"
has "ID が生きていればそのまま" "$T/w1.txt" "選んだウィンドウ（選んだまま）: id=101 [Google Chrome]「見積の説明 | 営業」"
has "-l <id> で撮る" "$T/capture.log" "screencapture -x -o -t png -l 101 "
eq "撮った画像を残す" "shot 101" "$(cat "${B}_shots"/*.png 2>/dev/null)"
has "自動 1 枚目のログ" "$T/w1.txt" "、1枚目）"
watch "$B" SHOT_WINDOW_ID=999 SHOT_WINDOW_APP="Microsoft Teams" SHOT_WINDOW_TITLE="チャット | 会社 | user" > "$T/w2.txt" 2>&1
has "ID が消えたら同じ名前を探す（画面外でも）" "$T/w2.txt" "選んだウィンドウ（同じ名前）: id=103 [Microsoft Teams]「チャット | 会社 | user」"
eq "同じ名前のウィンドウを撮る" "shot 103" "$(cat "${B}_shots"/*.png 2>/dev/null)"
watch "$B" SHOT_WINDOW_ID=999 SHOT_WINDOW_APP="Microsoft Teams" SHOT_WINDOW_TITLE="もう無いタイトル" > "$T/w3.txt" 2>&1
has "名前も無ければ同じアプリの表示中のウィンドウ" "$T/w3.txt" "選んだウィンドウ（同じアプリ）: id=102 [Microsoft Teams]「週次定例 | 会社 | user」"
eq "同じアプリのウィンドウを撮る" "shot 102" "$(cat "${B}_shots"/*.png 2>/dev/null)"
watch "$B" SHOT_WINDOW_ID=999 SHOT_WINDOW_APP="Safari" SHOT_WINDOW_TITLE="x" > "$T/w4.txt" 2>&1; rc=$?
[ "$rc" -eq 0 ] && ok "対象が無くても終了コード 0" || ng "対象が無くても終了コード 0（${rc}）"
has "アプリも無ければ撮らない" "$T/w4.txt" "撮る対象のウィンドウが無い"
[ -f "$T/capture.log" ] && ng "撮らないときは screencapture を呼ばない" || ok "撮らないときは screencapture を呼ばない"

echo
echo "合計: ok ${PASS} / NG ${FAIL}"
[ "$FAIL" -eq 0 ]
