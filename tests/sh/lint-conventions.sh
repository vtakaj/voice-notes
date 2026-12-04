#!/bin/bash

ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
cd "$ROOT" || { echo "リポジトリの場所が分かりません" >&2; exit 2; }

TMP_BASELINE=116

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }

prod_files() {
  find bin lib swiftbar -name '*.sh' -type f -print0
  printf '%s\0' install.sh uninstall.sh config.sh
}
all_files() {
  prod_files
  find tests -name '*.sh' -type f ! -name 'lint-conventions.sh' -print0
}

drop_comments() { grep -vE ':[0-9]+:[[:space:]]*#'; }

hits() {
  local out
  out=$("$1" | xargs -0 grep -nE "$2" 2>/dev/null | drop_comments)
  [ -n "$3" ] && out=$(printf '%s\n' "$out" | grep -vE "$3")
  printf '%s' "$out"
}
count() { [ -z "$1" ] && echo 0 || printf '%s\n' "$1" | grep -c ''; }
show()  { printf '%s\n' "$1" | sed 's/^/      /'; }

H=$(hits all_files "sed[^|;&]*-i( |$)" "sed[^|;&]*-i ''")
N=$(count "$H")
if [ "$N" -eq 0 ]; then
  ok "sed -i は BSD 形式（sed -i ''）"
else
  ng "sed -i が BSD 形式でない $N 件（macOS の sed は -i に引数が要る）"; show "$H"
fi

H=$(hits prod_files "['\"/](daily_notes|transcripts|meetings)['\"/]" 'NOTES_(DAILY|TRANSCRIPT|MEETING)_DIR')
N=$(count "$H")
if [ "$N" -eq 0 ]; then
  ok "ノートのフォルダ名は NOTES_*_DIR から組む"
else
  ng "フォルダ名の直書き $N 件（NOTES_DAILY_DIR / NOTES_TRANSCRIPT_DIR / NOTES_MEETING_DIR を使う）"; show "$H"
fi

H=$(hits prod_files '(vtakaj/haru|/Users/takahashi)' )
N=$(count "$H")
if [ "$N" -eq 0 ]; then
  ok "作者固有の既定値が入っていない"
else
  ng "作者固有の値 $N 件（配布物に残してはいけない）"; show "$H"
fi

H=$(hits all_files '/tmp/' '/private/tmp')
N=$(count "$H")
if [ "$N" -le "$TMP_BASELINE" ]; then
  if [ "$N" -lt "$TMP_BASELINE" ]; then
    ok "/tmp の直書き $N 件（基準 $TMP_BASELINE から減った。TMP_BASELINE を $N に下げてください）"
  else
    ok "/tmp の直書き $N 件（基準どおり。\$TMPDIR へ移すのは別タスク）"
  fi
  [ "${VERBOSE:-0}" = "1" ] && show "$H"
else
  ng "/tmp の直書きが $N 件に増えた（基準 $TMP_BASELINE）。新しい状態ファイルは \$TMPDIR に置いてください"
  echo "      増えた分を探す: VERBOSE=1 bash tests/sh/lint-conventions.sh"
fi

echo "  ---- 規約: ok ${PASS}件 / NG ${FAIL}件"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
