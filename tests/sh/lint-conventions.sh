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


sh_sources() { git ls-files -z '*.sh' bin/voice-notes hooks/pre-commit | grep -zv '^tests/sh/lint-conventions.sh$'; }

H=$(hits sh_sources '(^|[;&|(]|[[:space:]])rm[[:space:]]' 'command rm')
N=$(count "$H")
if [ "$N" -eq 0 ]; then
  ok "rm は command rm（rm -i の別名を避ける）"
else
  ng "素の rm $N 件（command rm と書く）"; show "$H"
fi

help_range() { grep -oE "sed -n '[0-9]+,[0-9]+p' \"(\\\$0|\\\$\{BASH_SOURCE\[0\][^\"]*\}|\\\$LIB/[^\"]+)\"" "$1" | head -1 | grep -oE '[0-9]+,[0-9]+' | tr ',' ' '; }

comment_lines() {
  local f="$1" a="${2:-0}" b="${3:-0}"
  awk -v a="$a" -v b="$b" '
    function top() { return substr(st, length(st), 1) }
    function scan(line,   i, c, n) {
      n = length(line)
      for (i = 1; i <= n; i++) {
        c = substr(line, i, 1)
        if (top() == "s") { if (c == "\047") st = substr(st, 1, length(st) - 1); continue }
        if (top() == "d") {
          if (c == "\\") { i++; continue }
          if (c == "\"") { st = substr(st, 1, length(st) - 1); continue }
          if (c == "$" && substr(line, i + 1, 1) == "(") { st = st "p"; i++ }
          continue
        }
        if (c == "\\") { i++; continue }
        if (c == "\047") { st = st "s"; continue }
        if (c == "\"") { st = st "d"; continue }
        if (c == "$" && substr(line, i + 1, 1) == "(") { st = st "p"; i++; continue }
        if (c == ")" && top() == "p") { st = substr(st, 1, length(st) - 1); continue }
        if (c == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[ \t;(]/)) return
      }
    }
    inhd {
      line = $0; if (dash) sub(/^\t+/, "", line)
      if (line == term) { if (pyhd) print "PY\t" FILENAME "\t" pystart "\t" (NR - 1); inhd = 0; pyhd = 0 }
      next
    }
    st == "" && /^[[:space:]]*#/ {
      if (NR == 1 && /^#!/) next
      if (NR >= a && NR <= b) next
      if (/^[[:space:]]*# shellcheck (disable|source)=/) next
      if (/^# <bitbar\./) next
      print "C\t" FILENAME ":" NR ":" $0
      next
    }
    {
      s = $0; gsub(/<<</, "", s)
      if (st == "" && match(s, /<<-?[ \t]*[\047"]?[A-Za-z_][A-Za-z0-9_]*[\047"]?/)) {
        t = substr(s, RSTART, RLENGTH); dash = (t ~ /^<<-/)
        sub(/^<<-?[ \t]*/, "", t); gsub(/[\047"]/, "", t)
        term = t; inhd = 1; pyhd = ($0 ~ /python3? -[ \t]/); pystart = NR + 1
      }
      scan($0)
    }
    END { if (st != "" || inhd) print "C\t" FILENAME ":" NR ":引用符か here-document が閉じていない（この検査はこのファイルを読み切れていない）" }
  ' "$f" | while IFS=$'\t' read -r tag rest; do
      case "$tag" in
        PY) IFS=$'\t' read -r p s e <<< "$rest"; py_comments "$p" "$s" "$e" ;;
        C) printf '%s\n' "$rest" ;;
      esac
    done
}

py_comments() {
  python3 - "$1" "${2:-1}" "${3:-}" <<'PY'
import io, sys, tokenize
path, start, end = sys.argv[1], int(sys.argv[2]), sys.argv[3]
with open(path, "rb") as fh:
    lines = fh.read().splitlines(keepends=True)
body = lines[start - 1:int(end)] if end else lines
try:
    for t in tokenize.tokenize(io.BytesIO(b"".join(body)).readline):
        if t.type != tokenize.COMMENT:
            continue
        if not end and t.start[0] == 1 and t.string.startswith("#!"):
            continue
        print(f"{path}:{t.start[0] + start - 1}:{t.line.rstrip()}")
except (tokenize.TokenError, SyntaxError) as e:
    print(f"{path}:{start}:tokenize failed: {e}")
PY
}

H=$(
  git ls-files '*.sh' bin/voice-notes hooks/pre-commit | while IFS= read -r f; do
    a=0; b=0; r=$(help_range "$f")
    [ -z "$r" ] || { a=${r% *}; b=${r#* }; }
    comment_lines "$f" "$a" "$b"
  done
  git ls-files '*.py' | while IFS= read -r f; do py_comments "$f"; done
  git ls-files '*.swift' | xargs grep -nE '^[[:space:]]*(//|/\*)' 2>/dev/null
)
N=$(count "$H")
if [ "$N" -eq 0 ]; then
  ok "ソースにコメントが無い（shebang・shellcheck 指示・bitbar の行・--help の見出しだけ）"
else
  ng "ソースのコメント $N 件（説明は docs/ に書く。distribution-design.md 19 節）"; show "$H"
fi

HDR_N=0
H=$(
  git ls-files '*.sh' | while IFS= read -r f; do
    r=$(help_range "$f"); [ -n "$r" ] || continue
    a=${r% *}; b=${r#* }
    if [ "$a" -ne 1 ] && ! sed -n '1p' "$f" | grep -q '^#!'; then echo "$f: 見出しが $a 行目からなのに 1 行目が shebang でない"; fi
    if sed -n "${a},${b}p" "$f" | grep -vq '^#'; then echo "$f: $a〜$b 行目に見出し（#）でない行がある"; fi
    if sed -n "$((b + 1))p" "$f" | grep -qE '^[[:space:]]*#'; then echo "$f: 見出しの範囲 $a〜$b の次の $((b + 1)) 行目もコメント（範囲がずれている）"; fi
  done
)
for f in $(git ls-files '*.sh'); do [ -n "$(help_range "$f")" ] && HDR_N=$((HDR_N + 1)); done
N=$(count "$H")
if [ "$N" -eq 0 ]; then
  ok "--help の見出し（sed -n 'a,bp'）の範囲が実際の見出しと一致（$HDR_N 本）"
else
  ng "--help の見出しの範囲がずれている $N 件（行を足した・消したら sed -n の範囲も直す）"; show "$H"
fi

if command -v ruff >/dev/null 2>&1; then
  if out=$(ruff check --quiet . 2>&1); then
    ok "ruff（Python の静的解析。ruff.toml の E9・F）"
  else
    ng "ruff の指摘"; show "$out"
  fi
elif [ "${VN_REQUIRE_RUFF:-0}" = "1" ]; then
  ng "ruff が見つからない（CI では必須。pip install ruff）"
else
  echo "  --  ruff が無いので Python の静的解析は飛ばした（brew bundle --file=Brewfile.dev で入る）"
fi
echo "  ---- 規約: ok ${PASS}件 / NG ${FAIL}件"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
