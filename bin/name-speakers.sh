#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
if type vn_require_vault >/dev/null 2>&1; then vn_require_vault
elif [ -z "$VAULT" ]; then echo "ノートの保存先（VAULT）が設定されていません。voice-notes setup を実行してください" >&2; exit 1; fi
export VAULT OUTPUT_LAYOUT OUTPUT_TARGET NOTES_DAILY_DIR NOTES_MEETING_DIR NOTES_TRANSCRIPT_DIR
exec python3 "$LIB/name-speakers.py" "$@"
