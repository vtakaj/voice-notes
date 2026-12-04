#!/bin/bash
set -e
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

REC_ID="$1"
if ! [[ "$REC_ID" =~ ^[0-9]{8}-[0-9]{6}$ ]]; then
  echo "使い方: bin/diarize-mic.sh <録音ID（YYYYmmdd-HHMMSS）>" >&2; exit 1
fi
MICF="$REC_DIR/${REC_ID}_mic.wav"
[ -f "$MICF" ] || { echo "mic の録音が無い: $MICF" >&2; exit 1; }
[ -x "$DIARIZE_PY" ] || { echo "pyannote の Python が無い（bin/setup-diarize.sh で用意できます）: $DIARIZE_PY" >&2; exit 1; }

CLEAN="${TMPDIR:-/tmp}/rec-diarize-mic-$REC_ID.wav"
ffmpeg -y -hide_banner -loglevel error -i "$MICF" -af "alimiter=limit=0.95,adeclick" -ac 1 -ar 16000 "$CLEAN"
OUT="$SPEAKERS_DIR/$REC_ID.mic.json"
echo "mic を声で分けています（${REC_ID}、$(du -h "$MICF" | cut -f1)）…"
"$DIARIZE_PY" "$LIB/diarize.py" --stats --label 話者 --device "$DIARIZE_DEVICE" --save "$OUT" "$CLEAN" - 2>&1 | grep -E '^(話者分離|diarize:)' || true
command rm -f "$CLEAN"
[ -s "$OUT" ] && echo "話者ファイル: $OUT"
