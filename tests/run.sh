#!/bin/bash
# テストをまとめて走らせ、合否を一覧にする。
#   bash tests/run.sh            tests/sh/*.sh を順に走らせ、続けて Python の unittest（tests/test_*.py）を走らせる
#   bash tests/run.sh --sh-only  tests/sh/*.sh だけ
#   bash tests/run.sh -v         各テストの出力を全部出す（既定は失敗したものだけ出す）
#   VN_TEST_SKIP="a.sh b.sh"     その名前の sh テストを飛ばす（CI で環境が足りないものを外すため）
# tests/sh/ のファイルは glob で拾う（担当ごとに足していける）。各ファイルは単体で走り、失敗があれば
# 終了コード 0 以外を返す約束。ここは終了コードだけで合否を決める。
# サンドボックスでも走るように、各テストは VN_CONFIG_DIR / HOME を一時ディレクトリに向けて使う。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
SH_ONLY=0; VERBOSE=0
for a in "$@"; do
  case "$a" in
    --sh-only) SH_ONLY=1 ;;
    -v|--verbose) VERBOSE=1 ;;
    -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "不明な引数: $a" >&2; exit 2 ;;
  esac
done

LOG=$(mktemp "${TMPDIR:-/tmp}/vn-tests.XXXXXX")
trap 'command rm -f "$LOG"' EXIT
pass=0; fail=0; skip=0; failed=""

run_one() { # 表示名 コマンド…
  local name="$1" t0 t1 rc; shift
  t0=$(date +%s)
  "$@" >"$LOG" 2>&1; rc=$?
  t1=$(date +%s)
  if [ "$rc" -eq 0 ]; then
    pass=$((pass + 1)); printf '✅ %-36s %3ds\n' "$name" $((t1 - t0))
    [ "$VERBOSE" -eq 1 ] && sed 's/^/     /' "$LOG"
  else
    fail=$((fail + 1)); failed="$failed $name"
    printf '❌ %-36s %3ds（終了コード %d）\n' "$name" $((t1 - t0)) "$rc"
    sed 's/^/     /' "$LOG"
  fi
}

for f in "$ROOT"/tests/sh/*.sh; do
  [ -f "$f" ] || continue
  b=$(basename "$f")
  # VN_TEST_SKIP に名前が並んでいれば飛ばす（CI で swiftc や macOS の版が足りないものを外す）。
  case " ${VN_TEST_SKIP:-} " in
    *" $b "*) skip=$((skip + 1)); printf '⏭  %-36s （VN_TEST_SKIP で除外）\n' "sh/$b"; continue ;;
  esac
  run_one "sh/$b" /bin/bash "$f"
done

if [ "$SH_ONLY" -eq 0 ] && ls "$ROOT"/tests/test_*.py >/dev/null 2>&1; then
  run_one "python unittest" python3 -m unittest discover -s "$ROOT/tests"
fi

echo
echo "合計: ✅ ${pass}件 / ❌ ${fail}件$([ "$skip" -gt 0 ] && echo " / ⏭ ${skip}件")"
[ "$fail" -eq 0 ] || { echo "失敗:$failed"; exit 1; }
exit 0
