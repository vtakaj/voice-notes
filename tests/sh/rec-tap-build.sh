#!/bin/bash
# lib/rec-tap.swift のビルドテスト。bash tests/sh/rec-tap-build.sh 単体で合否を出す（失敗があれば終了コード 1）。
#
# 一時ディレクトリに swiftc でビルドし、使い方の表示（引数なしで 64 を返す）までを確かめる。
# Core Audio の HAL には触らないので、サンドボックスの中でも動く。
# 実際に録れるかは実機で確かめる（bin/rec-tap --probe、docs/architecture.md の 2 節「BlackHole を使わない録音」）。
#   KEEP=1 bash tests/sh/rec-tap-build.sh   作業ディレクトリを消さずに残す
set -u
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
SRC="$ROOT/lib/rec-tap.swift"
T=$(mktemp -d "${TMPDIR:-/tmp}/vn-rec-tap.XXXXXX")
cleanup() { if [ "${KEEP:-0}" = "1" ]; then echo "作業ディレクトリ: $T"; else command rm -rf "$T"; fi; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }

echo "rec-tap のビルド"
if ! command -v swiftc >/dev/null 2>&1; then
  ng "swiftc がありません（xcode-select --install）"
else
  # モジュールキャッシュは作業ディレクトリに置く（サンドボックスの中では既定の場所に書けないため）
  if swiftc -O -module-cache-path "$T/mc" -o "$T/rec-tap" "$SRC" >"$T/build.log" 2>&1; then
    ok "swiftc でビルドできる"
    if grep -q 'warning:' "$T/build.log"; then ng "警告が出ない"; sed 's/^/      /' "$T/build.log"; else ok "警告が出ない"; fi
    "$T/rec-tap" >"$T/usage.log" 2>&1; rc=$?
    if [ "$rc" = 64 ] && grep -qF -- "--probe" "$T/usage.log"; then ok "引数なしで使い方を出して 64 で終わる"
    else ng "引数なしで使い方を出して 64 で終わる（rc=$rc）"; fi
    "$T/rec-tap" --bogus >/dev/null 2>&1; rc=$?
    if [ "$rc" = 64 ]; then ok "知らないオプションは 64"; else ng "知らないオプションは 64（rc=$rc）"; fi
    REC_TAP_ENGINE=bogus "$T/rec-tap" --probe >/dev/null 2>&1; rc=$?
    if [ "$rc" = 64 ]; then ok "知らない REC_TAP_ENGINE は 64"; else ng "知らない REC_TAP_ENGINE は 64（rc=$rc）"; fi
  else
    ng "swiftc でビルドできる"; sed 's/^/      /' "$T/build.log"
  fi
fi

echo "結果: ok $PASS / NG $FAIL"
[ "$FAIL" = 0 ]
