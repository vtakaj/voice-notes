#!/bin/bash
set -u
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/vn-menubar.XXXXXX")
T="$(cd "$T" && pwd -P)"
cleanup() { if [ "${KEEP:-0}" = "1" ]; then echo "作業ディレクトリ: $T"; else command rm -rf "$T"; fi; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else ng "$1（期待 [$2] / 実際 [$3]）"; fi; }
has()   { if grep -qF -- "$3" "$2"; then ok "$1"; else ng "$1（「$3」が無い）"; sed 's/^/      /' "$2"; fi; }
hasnt() { if grep -qF -- "$3" "$2"; then ng "$1（「$3」がある）"; else ok "$1"; fi; }

H="$T/home"; C="$T/cfg"; S="$T/stubs"; mkdir -p "$H" "$C" "$S"
APP="$T/voice-notes-menu.app"
EXE="$APP/Contents/MacOS/voice-notes-menu"
AGENTS="$H/Library/LaunchAgents"
PLIST="$AGENTS/local.voice-notes.menu.plist"
CALLS="$T/calls.log"; : > "$CALLS"
cat > "$S/launchctl" <<EOF
#!/bin/bash
echo "launchctl \$*" >> "$CALLS"
case "\$1" in
  print) [ -f "$T/loaded" ] || exit 113; echo "	state = running" ;;
  bootstrap) [ "\${STUB_BOOTSTRAP_RC:-0}" = 0 ] || { echo "Bootstrap failed: 5: Input/output error" >&2; exit 5; }; : > "$T/loaded" ;;
  bootout) command rm -f "$T/loaded" ;;
esac
exit 0
EOF
printf '#!/bin/bash\nexit 1\n' > "$S/defaults"
chmod +x "$S/launchctl" "$S/defaults"
run() {
  env -i HOME="$H" TMPDIR="${TMPDIR:-/tmp}" PATH=/usr/bin:/bin LANG=ja_JP.UTF-8 VN_CONFIG_DIR="$C" VN_APP_RUN=0 \
    VN_MENU_BUNDLE="$APP" VN_LAUNCHCTL="$S/launchctl" VN_DEFAULTS="$S/defaults" "$@"
}
vn() { run "$ROOT/bin/voice-notes" "$@"; }

echo "メニューバーのアプリ（voice-notes-menu.app）のビルド"
if ! command -v swiftc >/dev/null 2>&1; then
  ng "swiftc がありません（xcode-select --install）"
  echo "結果: ok $PASS / NG $FAIL"; exit 1
fi
if ! run "$ROOT/lib/menubar-build.sh" --quiet >"$T/build.out" 2>&1; then
  ng "lib/menubar-build.sh でビルドできる"; sed 's/^/      /' "$T/build.out"
  cat "${TMPDIR:-/tmp}/rec-menubar-build.log" 2>/dev/null | sed 's/^/      /'
  echo "結果: ok $PASS / NG $FAIL"; exit 1
fi
ok "lib/menubar-build.sh でビルドできる"
[ -x "$EXE" ] && ok "Contents/MacOS/voice-notes-menu ができる" || ng "Contents/MacOS/voice-notes-menu ができる"
has "Info.plist は Dock に出ないアプリ（LSUIElement）" "$APP/Contents/Info.plist" "LSUIElement"
has "Info.plist に Apple Events の用途説明がある" "$APP/Contents/Info.plist" "NSAppleEventsUsageDescription"
hasnt "マイクの用途説明は持たない（権限は録音ヘルパーのもの）" "$APP/Contents/Info.plist" "NSMicrophoneUsageDescription"
has "録音ヘルパーとは別の bundle id" "$APP/Contents/Info.plist" "local.voice-notes.menu"
if /usr/bin/codesign -dv "$APP" >"$T/cs.txt" 2>&1; then has "ad-hoc 署名が付く" "$T/cs.txt" "Signature=adhoc"; else ng "ad-hoc 署名が付く"; sed 's/^/      /' "$T/cs.txt"; fi
run "$ROOT/lib/menubar-build.sh" --if-needed --quiet >"$T/build2.out" 2>&1 && [ ! -s "$T/build2.out" ] \
  && ok "--if-needed は新しければ何もしない" || { ng "--if-needed は新しければ何もしない"; sed 's/^/      /' "$T/build2.out"; }

echo "メニューの書式の解釈（--dump）"
"$EXE" --bogus >"$T/usage.txt" 2>&1; rc=$?
[ "$rc" = 64 ] && grep -qF -- "--plugin" "$T/usage.txt" && ok "不明な引数は使い方を出して 64 で終わる" || ng "不明な引数は使い方を出して 64 で終わる（rc=$rc）"
"$EXE" --plugin "$T/no-such.sh" >"$T/noplugin.txt" 2>&1; rc=$?
eq "メニューのスクリプトが無ければ 66" "66" "$rc"
TAB="$(printf '\t')"
cat > "$T/in.txt" <<'EOF'
🔴 1:02 | color=red font=Menlo
---
録音中 12:00〜 | color=red
⏹  停止して文字起こし | bash="/a b/rec-stop-bg.sh" terminal=false refresh=true
---
📸 画面のスクショ: ON | bash="/x/shots-toggle.sh" terminal=false refresh=true checked=true
--撮る対象: 手前のウィンドウ | bash=/usr/bin/true terminal=false
----手前のウィンドウ | bash="/x/shots-target.sh" param1=front terminal=false refresh=true checked=true
----[Google Chrome] 見積 ｜ 営業 | bash="/x/shots-target.sh" param1=window param2=101 terminal=false refresh=true
----録音中に変えると、次の撮影から効く | size=11 color=gray
--説明 | size=11 color=gray
📝 要約テンプレート: 商談
--商談（sales） | bash="/x/voice-notes" param1=config param2=set param3=SUM_TEMPLATE param4=sales terminal=false refresh=true checked=true
⚙️ 設定… | bash="/x/rec-start-term.sh" param1=--front param2="/x/voice-notes" param3=setup terminal=false
🔄 表示を更新 | refresh=true
EOF
"$EXE" --dump < "$T/in.txt" > "$T/dump.txt" 2>"$T/dump.err"; rc=$?
eq "--dump は終了コード 0" "0" "$rc"
has "1 行目はメニューバーの表示（色とフォント）" "$T/dump.txt" "title${TAB}🔴 1:02${TAB}color=red;font=Menlo"
has "動作のない行は押せない（色は残す）" "$T/dump.txt" "item${TAB}0${TAB}録音中 12:00〜${TAB}off${TAB}-${TAB}-${TAB}color=red"
has "bash= の空白入りのパスを 1 つの引数にする" "$T/dump.txt" "item${TAB}0${TAB}⏹  停止して文字起こし${TAB}on${TAB}-${TAB}refresh${TAB}-${TAB}/a b/rec-stop-bg.sh"
has "--- は区切り線" "$T/dump.txt" "sep${TAB}0"
has "checked=true は印" "$T/dump.txt" "item${TAB}0${TAB}📸 画面のスクショ: ON${TAB}on${TAB}checked${TAB}refresh${TAB}-${TAB}/x/shots-toggle.sh"
has "-- は 1 段目の子" "$T/dump.txt" "item${TAB}1${TAB}撮る対象: 手前のウィンドウ${TAB}on${TAB}-${TAB}-${TAB}-${TAB}/usr/bin/true"
has "---- は 2 段目の子（param を順に渡す）" "$T/dump.txt" "item${TAB}2${TAB}[Google Chrome] 見積 ｜ 営業${TAB}on${TAB}-${TAB}refresh${TAB}-${TAB}/x/shots-target.sh${TAB}window${TAB}101"
has "size と color" "$T/dump.txt" "item${TAB}2${TAB}録音中に変えると、次の撮影から効く${TAB}off${TAB}-${TAB}-${TAB}color=gray;size=11"
has "| の無い行は題だけ" "$T/dump.txt" "item${TAB}0${TAB}📝 要約テンプレート: 商談${TAB}off${TAB}-${TAB}-${TAB}-"
has "param は 5 つまで順に" "$T/dump.txt" "/x/voice-notes${TAB}config${TAB}set${TAB}SUM_TEMPLATE${TAB}sales"
has "引用符つきの param" "$T/dump.txt" "/x/rec-start-term.sh${TAB}--front${TAB}/x/voice-notes${TAB}setup"
has "refresh=true だけの行も押せる" "$T/dump.txt" "item${TAB}0${TAB}🔄 表示を更新${TAB}on${TAB}-${TAB}refresh${TAB}-"
[ -s "$T/dump.err" ] && ng "標準エラーに何も出さない" || ok "標準エラーに何も出さない"

echo "実際のメニュー（swiftbar/recording.2s.sh）を解釈できる"
mkdir -p "$T/vault" "$T/state"
printf '%s\n' "VAULT=\"$T/vault\"" 'SUM_PROVIDER="anthropic"' > "$C/config.sh"
run REC_DIR="$T/rec" REC_KEEP_DAYS=0 MIC_WATCH_STATE="$T/state/mw-state" MIC_WATCH_PID="$T/state/mw-pid" \
  MIC_WATCH_LOG="$T/state/mw.log" REC_AUTO_MARK="$T/state/auto-mark" AUTO_REC_LOG="$T/state/auto.log" \
  SHOTS_PID="$T/state/shots-pid" SHOTS_LOG="$T/state/shots.log" WIN_BIN="$T/no-win-list" \
  /bin/bash "$ROOT/swiftbar/recording.2s.sh" > "$T/real.txt" 2>/dev/null
"$EXE" --dump < "$T/real.txt" > "$T/real-dump.txt" 2>&1
eq "メニューバーの表示は 1 行" "1" "$(grep -c "^title${TAB}" "$T/real-dump.txt")"
eq "行を落とさない（区切り線と項目の数が元の行数と合う）" "$(($(grep -c '' "$T/real.txt") - 1))" "$(grep -c '' "$T/real-dump.txt")"
hasnt "深さは 2 段目まで" "$T/real-dump.txt" "item${TAB}3${TAB}"
has "撮る対象は 2 段目まで開く" "$T/real-dump.txt" "item${TAB}2${TAB}Teams の会議ウィンドウ${TAB}on${TAB}-${TAB}refresh${TAB}-${TAB}$ROOT/bin/shots-target.sh${TAB}meeting"
if grep -qF "停止して文字起こし" "$T/real.txt"; then
  echo "  （録音中なので、録音開始の項目は確かめません）"
else
  has "録音開始が押せる" "$T/real-dump.txt" "item${TAB}0${TAB}🔴  録音開始${TAB}on${TAB}-${TAB}refresh${TAB}-${TAB}$ROOT/bin/rec-start-term.sh"
fi

echo "voice-notes menubar（launchctl はスタブ）"
vn menubar > "$T/u.txt" 2>&1; rc=$?
eq "引数なしは使い方を出して 2" "2" "$rc"
has "使い方に start がある" "$T/u.txt" "start"
vn menubar status > "$T/st0.txt" 2>&1; rc=$?
eq "出ていなければ status は 1" "1" "$rc"
mkdir -p "$H/.config/swiftbar/plugins" "$T/other"
ln -s "$ROOT/swiftbar/recording.2s.sh" "$H/.config/swiftbar/plugins/recording.2s.sh"
ln -s "$T/other/x.sh" "$H/.config/swiftbar/plugins/other.2s.sh"
: > "$CALLS"
vn menubar start > "$T/start.txt" 2>&1; rc=$?
eq "start は終了コード 0" "0" "$rc"
[ -f "$PLIST" ] && ok "LaunchAgent の plist を書く" || ng "LaunchAgent の plist を書く"
if /usr/bin/plutil -lint "$PLIST" >"$T/lint.txt" 2>&1; then ok "plist として正しい"; else ng "plist として正しい"; sed 's/^/      /' "$T/lint.txt"; fi
has "実行ファイルを直接起こす" "$PLIST" "<string>$EXE</string>"
has "メニューのスクリプトを渡す" "$PLIST" "<string>$ROOT/swiftbar/recording.2s.sh</string>"
has "ログイン時に起こす" "$PLIST" "<key>RunAtLoad</key><true/>"
has "launchctl bootstrap を呼ぶ" "$CALLS" "launchctl bootstrap gui/$(id -u) $PLIST"
[ -e "$H/.config/swiftbar/plugins/recording.2s.sh" ] && ng "以前の SwiftBar のプラグインを外す（二重に動かさない）" || ok "以前の SwiftBar のプラグインを外す（二重に動かさない）"
[ -L "$H/.config/swiftbar/plugins/other.2s.sh" ] && ok "別の場所を指すプラグインは残す" || ng "別の場所を指すプラグインは残す"
has "外したことを知らせる" "$T/start.txt" "SwiftBar のプラグインを外しました"
vn menubar status > "$T/st1.txt" 2>&1; rc=$?
eq "出ていれば status は 0" "0" "$rc"
: > "$CALLS"
vn menubar restart > "$T/restart.txt" 2>&1; rc=$?
eq "restart は終了コード 0" "0" "$rc"
has "動いていれば止めてから起こす" "$CALLS" "launchctl bootout gui/$(id -u)/local.voice-notes.menu"
hasnt "プラグインが無ければ何も言わない" "$T/restart.txt" "SwiftBar"
vn menubar stop > "$T/stop.txt" 2>&1; rc=$?
eq "stop は終了コード 0" "0" "$rc"
[ -e "$PLIST" ] && ng "stop は plist を消す" || ok "stop は plist を消す"
[ -e "$T/loaded" ] && ng "stop は止める" || ok "stop は止める"
run STUB_BOOTSTRAP_RC=5 "$ROOT/bin/voice-notes" menubar start > "$T/fail.txt" 2>&1; rc=$?
eq "起動できなければ 1" "1" "$rc"
has "launchctl の言い分を出す" "$T/fail.txt" "Bootstrap failed"

echo "結果: ok $PASS / NG $FAIL"
[ "$FAIL" = 0 ]
