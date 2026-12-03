#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/lib/config-lib.sh"
vn_env_strip_names
for k in $_VN_STRIP; do unset "$k"; done
[ $# -eq 0 ] && { echo "使い方: $(basename "$0") <コマンド> [引数…]" >&2; exit 2; }
exec "$@"
