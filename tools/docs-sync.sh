#!/bin/bash
set -u

ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
RECORD="$ROOT/tools/i18n-sync.tsv"
MODE=check
SOURCE=worktree

usage() {
  cat <<'USAGE'
docs-sync.sh — keep each English document and its Japanese twin in step.

  tools/docs-sync.sh              check the working tree
  tools/docs-sync.sh --staged     check what is staged for commit (used by hooks/pre-commit)
  tools/docs-sync.sh --accept     record the current pair as in step, after updating both sides
  tools/docs-sync.sh --list       list the pairs and their recorded state

English is the source of truth. When one side of a pair changes and the other does not,
the check fails and names the file you still have to update.
USAGE
}

for a in "$@"; do
  case "$a" in
    --accept) MODE=accept ;;
    --list)   MODE=list ;;
    --staged) SOURCE=staged ;;
    --check)  MODE=check ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $a" >&2; usage >&2; exit 2 ;;
  esac
done

pairs() {
  ( cd "$ROOT" && git ls-files --cached --others --exclude-standard 'docs/*.md' 'README.md' 'README.ja.md' ) \
    | /usr/bin/sed 's/\.ja\.md$/.md/' \
    | sort -u
}

blob() { # path
  local p="$ROOT/$1"
  if [ "$SOURCE" = staged ]; then
    ( cd "$ROOT" && git show ":$1" 2>/dev/null | git hash-object --stdin ) 2>/dev/null
  elif [ -f "$p" ]; then
    git hash-object "$p" 2>/dev/null
  fi
}

ja_of() { # en path -> ja path
  printf '%s\n' "${1%.md}.ja.md"
}

recorded() { # path -> blob
  [ -f "$RECORD" ] || return 0
  /usr/bin/awk -F'\t' -v k="$1" '$1 == k { print $2; exit }' "$RECORD"
}

FAIL=0
MISSING=0
OUT=""

while read -r en; do
  [ -n "$en" ] || continue
  ja="$(ja_of "$en")"
  en_now="$(blob "$en")"
  ja_now="$(blob "$ja")"

  if [ -z "$en_now" ] || [ -z "$ja_now" ]; then
    if [ "$MODE" != list ]; then
      [ -z "$en_now" ] && echo "✗ ${en} is missing (every ${ja} needs an English twin)"
      [ -z "$ja_now" ] && echo "✗ ${ja} is missing (every ${en} needs a Japanese twin)"
      MISSING=1
    fi
    continue
  fi

  en_was="$(recorded "$en")"
  ja_was="$(recorded "$ja")"
  OUT="${OUT}${en}	${en_now}
${ja}	${ja_now}
"

  case "$MODE" in
    list)
      if [ "$en_now" = "$en_was" ] && [ "$ja_now" = "$ja_was" ]; then
        printf '  in step   %s\n' "$en"
      else
        printf '  changed   %s\n' "$en"
      fi
      ;;
    check)
      if [ -z "$en_was" ] || [ -z "$ja_was" ]; then
        echo "✗ ${en} and ${ja} are not recorded yet — run: tools/docs-sync.sh --accept"
        FAIL=1
      elif [ "$en_now" != "$en_was" ] && [ "$ja_now" = "$ja_was" ]; then
        echo "✗ ${en} changed but ${ja} did not — update the Japanese side, then: tools/docs-sync.sh --accept"
        FAIL=1
      elif [ "$ja_now" != "$ja_was" ] && [ "$en_now" = "$en_was" ]; then
        echo "✗ ${ja} changed but ${en} did not — update the English side, then: tools/docs-sync.sh --accept"
        FAIL=1
      fi
      ;;
  esac
done <<EOF
$(pairs)
EOF

case "$MODE" in
  accept)
    [ "$MISSING" -eq 1 ] && { echo "nothing recorded: fill in the missing files first" >&2; exit 1; }
    printf '%s' "$OUT" | sort > "$RECORD"
    echo "recorded $(( $(wc -l < "$RECORD") / 2 )) pairs in tools/i18n-sync.tsv"
    ;;
  check)
    [ "$MISSING" -eq 1 ] && FAIL=1
    if [ "$FAIL" -eq 0 ]; then
      echo "✓ every document and its Japanese twin are in step"
    else
      echo
      echo "English is the source of truth: write the English side first, then mirror it into *.ja.md."
    fi
    exit "$FAIL"
    ;;
esac
