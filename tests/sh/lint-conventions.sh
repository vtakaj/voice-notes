#!/bin/bash
# この repo 独自の規約を機械で守る lint。bash tests/sh/lint-conventions.sh 単体で合否を出す
# （失敗があれば終了コード 1）。tests/run.sh が tests/sh/*.sh の glob で拾うので、ふだんのテストにも入る。
#
# ここでは shellcheck が見つけてくれるものは書かない。docs/distribution-design.md で「こうする」と決めたことだけを見る。
#   1. sed -i は BSD 形式          … macOS の sed は -i に引数が要る。GNU 形式を書くと他人の Mac で壊れる（9 節）
#   2. ノートのフォルダ名を直書きしない … daily_notes / transcripts / meetings は NOTES_*_DIR から組む（4 節）
#   3. 作者固有の値を入れない      … 配布物に ~/vtakaj/haru や /Users/takahashi を残さない（1.2 節）
#   4. /tmp を直書きしない（基準値つき） … 0 節で「v1 では据え置き、別タスク」。いまある分は許し、増えたら落とす
#
# 4 は既存の負債なので「増えていないこと」だけを見る（TMP_BASELINE）。$TMPDIR へ移して直したら
# 基準値を下げる。上げてはいけない（上げるのは負債を増やすこと）。
#   VERBOSE=1 bash tests/sh/lint-conventions.sh   許している分（4 の中身）も全部出す

ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
cd "$ROOT" || { echo "リポジトリの場所が分かりません" >&2; exit 2; }

# /tmp の直書きの基準値。2026-12-03 時点の実測値。直したら下げる。
# mktemp "${TMPDIR:-/tmp}/…" は正しい形で、"/tmp/" を含まないのでここには数えない。
TMP_BASELINE=116

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }

# 本体の shell（配布物）。tests は入れない。
prod_files() {
  find bin lib swiftbar -name '*.sh' -type f -print0
  printf '%s\0' install.sh uninstall.sh config.sh
}
# 本体 ＋ テストの shell。この lint 自身は外す（規約の説明文に悪い例が書いてあるため）。
all_files() {
  prod_files
  find tests -name '*.sh' -type f ! -name 'lint-conventions.sh' -print0
}

# コメント行（先頭が #）を落とす。grep -n の「ファイル:行:」の後ろを見る。
drop_comments() { grep -vE ':[0-9]+:[[:space:]]*#'; }

# hits <ファイル群の関数> <パターン> [除外パターン]
#   当たった行を「ファイル:行:中身」で返す。コメント行は除く。
hits() {
  local out
  out=$("$1" | xargs -0 grep -nE "$2" 2>/dev/null | drop_comments)
  [ -n "$3" ] && out=$(printf '%s\n' "$out" | grep -vE "$3")
  printf '%s' "$out"
}
count() { [ -z "$1" ] && echo 0 || printf '%s\n' "$1" | grep -c ''; }
show()  { printf '%s\n' "$1" | sed 's/^/      /'; }

# ---- 1. sed -i は BSD 形式（sed -i ''）----
H=$(hits all_files "sed[^|;&]*-i( |$)" "sed[^|;&]*-i ''")
N=$(count "$H")
if [ "$N" -eq 0 ]; then
  ok "sed -i は BSD 形式（sed -i ''）"
else
  ng "sed -i が BSD 形式でない $N 件（macOS の sed は -i に引数が要る）"; show "$H"
fi

# ---- 2. ノートのフォルダ名を直書きしない（本体のみ。テストは具体のパスを書いてよい）----
H=$(hits prod_files "['\"/](daily_notes|transcripts|meetings)['\"/]" 'NOTES_(DAILY|TRANSCRIPT|MEETING)_DIR')
N=$(count "$H")
if [ "$N" -eq 0 ]; then
  ok "ノートのフォルダ名は NOTES_*_DIR から組む"
else
  ng "フォルダ名の直書き $N 件（NOTES_DAILY_DIR / NOTES_TRANSCRIPT_DIR / NOTES_MEETING_DIR を使う）"; show "$H"
fi

# ---- 3. 作者固有の値を入れない（本体のみ）----
#   vtakaj/voice-notes（リポジトリの URL）は正しいので除く。
H=$(hits prod_files '(vtakaj/haru|/Users/takahashi)' )
N=$(count "$H")
if [ "$N" -eq 0 ]; then
  ok "作者固有の既定値が入っていない"
else
  ng "作者固有の値 $N 件（配布物に残してはいけない）"; show "$H"
fi

# ---- 4. /tmp の直書き（基準値を超えていないか）----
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
