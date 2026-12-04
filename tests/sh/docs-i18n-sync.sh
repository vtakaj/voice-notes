#!/bin/bash
SRC="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }

bash -n "$SRC/tools/docs-sync.sh" && ok "bash -n docs-sync.sh" || ng "bash -n docs-sync.sh"
bash -n "$SRC/hooks/pre-commit" && ok "bash -n pre-commit" || ng "bash -n pre-commit"
[ -x "$SRC/tools/docs-sync.sh" ] && ok "docs-sync.sh は実行できる" || ng "docs-sync.sh に実行権限がない"
[ -x "$SRC/hooks/pre-commit" ] && ok "pre-commit は実行できる" || ng "pre-commit に実行権限がない"

if OUT=$("$SRC/tools/docs-sync.sh" --check 2>&1); then
  ok "英語版と日本語版が揃っていて、同期の記録と一致する"
else
  ng "英語版と日本語版がずれている"
  printf '%s\n' "$OUT" | sed 's/^/        /'
fi

echo
echo "合計: ok ${PASS} / NG ${FAIL}"
[ "$FAIL" -eq 0 ]
