#!/bin/bash
set -u
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/vn-app-run.XXXXXX")
cleanup() { if [ "${KEEP:-0}" = "1" ]; then echo "作業ディレクトリ: $T"; else command rm -rf "$T"; fi; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }
has() { if grep -qF -- "$3" "$2"; then ok "$1"; else ng "$1"; sed 's/^/      /' "$2"; fi; }

H="$T/home"; C="$T/cfg"; mkdir -p "$H" "$C"
APP="$T/voice-notes.app"
EXE="$APP/Contents/MacOS/voice-notes"
RUN="$ROOT/lib/app-run.sh"
run() { env -i HOME="$H" TMPDIR="${TMPDIR:-/tmp}" PATH=/usr/bin:/bin LANG=ja_JP.UTF-8 VN_CONFIG_DIR="$C" VN_APP_BUNDLE="$APP" "$@"; }

echo "録音ヘルパー（voice-notes.app）のビルド"
if ! command -v swiftc >/dev/null 2>&1; then
  ng "swiftc がありません（xcode-select --install）"
elif run "$ROOT/lib/app-build.sh" --quiet >"$T/build.out" 2>&1; then
  ok "lib/app-build.sh でビルドできる"
  [ -x "$EXE" ] && ok "Contents/MacOS/voice-notes ができる" || ng "Contents/MacOS/voice-notes ができる"
  has "Info.plist にマイクの用途説明がある" "$APP/Contents/Info.plist" "NSMicrophoneUsageDescription"
  has "Info.plist にシステムオーディオの用途説明がある" "$APP/Contents/Info.plist" "NSAudioCaptureUsageDescription"
  has "Info.plist は背景だけのアプリ（LSBackgroundOnly）" "$APP/Contents/Info.plist" "LSBackgroundOnly"
  if /usr/bin/codesign -dv "$APP" >"$T/cs.txt" 2>&1; then has "ad-hoc 署名が付く" "$T/cs.txt" "Signature=adhoc"; else ng "ad-hoc 署名が付く"; sed 's/^/      /' "$T/cs.txt"; fi
  run "$ROOT/lib/app-build.sh" --if-needed --quiet >"$T/build2.out" 2>&1 && [ ! -s "$T/build2.out" ] \
    && ok "--if-needed は新しければ何もしない" || { ng "--if-needed は新しければ何もしない"; sed 's/^/      /' "$T/build2.out"; }

  echo "ヘルパーの実行ファイル"
  "$EXE" >"$T/usage.txt" 2>&1; rc=$?
  [ "$rc" = 64 ] && grep -qF -- "--pid-file" "$T/usage.txt" && ok "引数なしで使い方を出して 64 で終わる" || ng "引数なしで使い方を出して 64 で終わる（rc=$rc）"
  "$EXE" --pid-file "$T/p" --status-file "$T/s" --out "$T/o" --err "$T/e" --env FOO=bar -- \
    /bin/sh -c 'echo "FOO=$FOO VN_APP=$VN_APP"; echo "BUNDLE=$VN_APP_BUNDLE"; echo err >&2; exit 3'; rc=$?
  [ "$rc" = 3 ] && ok "コマンドの終了コードで終わる" || ng "コマンドの終了コードで終わる（rc=$rc）"
  [ "$(cat "$T/s" 2>/dev/null)" = 3 ] && ok "--status-file に終了コードを書く" || ng "--status-file に終了コードを書く（$(cat "$T/s" 2>/dev/null)）"
  [[ "$(cat "$T/p" 2>/dev/null)" =~ ^[0-9]+$ ]] && ok "--pid-file にコマンドの pid を書く" || ng "--pid-file にコマンドの pid を書く"
  has "--env の変数と VN_APP=1 がコマンドに渡る" "$T/o" "FOO=bar VN_APP=1"
  has "VN_APP_BUNDLE にアプリの場所が入る" "$T/o" "BUNDLE=$APP"
  has "--err に標準エラーが入る" "$T/e" "err"
  ( "$EXE" --status-file "$T/s2" -- /bin/sh -c 'trap "exit 130" INT; sleep 20' & hp=$!; sleep 1; kill -INT "$hp"; wait "$hp" ) >/dev/null 2>&1
  [ "$(cat "$T/s2" 2>/dev/null)" = 130 ] && ok "SIGINT をコマンドに転送する" || ng "SIGINT をコマンドに転送する（$(cat "$T/s2" 2>/dev/null)）"
  "$EXE" --status-file "$T/s3" -- /no/such/command >/dev/null 2>&1; rc=$?
  [ "$rc" = 127 ] && [ "$(cat "$T/s3" 2>/dev/null)" = 127 ] && ok "起動できないコマンドは 127" || ng "起動できないコマンドは 127（rc=$rc）"

  echo "lib/app-run.sh（open の代わりに、ヘルパーを直接呼ぶスタブで）"
  cat > "$T/open" <<EOF
#!/bin/bash
echo "\$*" >> "$T/open.calls"
while [ \$# -gt 0 ] && [ "\$1" != "--args" ]; do shift; done
shift
"$EXE" "\$@"; exit 0
EOF
  chmod +x "$T/open"
  out=$(run VN_APP_OPEN="$T/open" REC_MIC=0 "$RUN" --wait -- /bin/sh -c 'echo "mic=$REC_MIC app=$VN_APP"; exit 5' 2>"$T/err1"); rc=$?
  [ "$rc" = 5 ] && ok "--wait はコマンドの終了コードで終わる" || ng "--wait はコマンドの終了コードで終わる（rc=$rc）"
  [ "$out" = "mic=0 app=1" ] && ok "出力を返し、設定の変数（REC_MIC）と VN_APP=1 を渡す" || { ng "出力を返し、設定の変数（REC_MIC）と VN_APP=1 を渡す"; echo "      $out"; cat "$T/err1"; }
  has "open に -W -n -g -a <app> を渡す" "$T/open.calls" "-W -n -g -a $APP --args"
  run VN_APP_OPEN="$T/open" "$RUN" --wait -- /bin/sh -c 'echo to-stderr >&2' >"$T/o2" 2>"$T/e2"
  has "標準エラーは標準エラーに返す" "$T/e2" "to-stderr"
  run VN_APP_OPEN="$T/open" "$RUN" --wait --log "$T/log3" -- /bin/sh -c 'echo logged'; rc=$?
  has "--log に出力を追記する" "$T/log3" "logged"
else
  ng "lib/app-build.sh でビルドできる"; sed 's/^/      /' "$T/build.out"
fi

echo "lib/app-run.sh（アプリを使わない経路）"
out=$(run VN_APP_RUN=0 "$RUN" --wait -- /bin/sh -c 'echo "direct app=$VN_APP"; exit 7' 2>"$T/err4"); rc=$?
[ "$rc" = 7 ] && [ "$out" = "direct app=direct" ] && [ ! -s "$T/err4" ] && ok "VN_APP_RUN=0 なら黙って直接実行する（VN_APP=direct）" \
  || { ng "VN_APP_RUN=0 なら黙って直接実行する（rc=$rc, out=$out）"; cat "$T/err4"; }
out=$(run VN_APP=1 "$RUN" --wait -- /bin/sh -c 'echo "inside app=$VN_APP"' 2>&1)
[ "$out" = "inside app=1" ] && ok "すでにアプリの下なら直接実行する" || ng "すでにアプリの下なら直接実行する（$out）"
out=$(run VN_APP_BUNDLE="$T/no-such.app" VN_APP_OPEN=/usr/bin/false PATH=/nonexistent "$RUN" --wait -- /bin/sh -c 'echo "fallback app=$VN_APP"' 2>"$T/err5"); rc=$?
[ "$rc" = 0 ] && [ "$out" = "fallback app=direct" ] && ok "アプリを用意できなければ直接実行する" || { ng "アプリを用意できなければ直接実行する（rc=$rc, out=$out）"; cat "$T/err5"; }
has "その旨を 1 行知らせる" "$T/err5" "直接実行します"
run "$RUN" >/dev/null 2>&1; rc=$?
[ "$rc" = 2 ] && ok "コマンドが無ければ 2" || ng "コマンドが無ければ 2（rc=$rc）"
run "$RUN" --tty --log "$T/x" -- /bin/true >/dev/null 2>&1; rc=$?
[ "$rc" = 2 ] && ok "--tty と --log は同時に使えない" || ng "--tty と --log は同時に使えない（rc=$rc）"

echo "結果: ok $PASS / NG $FAIL"
[ "$FAIL" = 0 ]
