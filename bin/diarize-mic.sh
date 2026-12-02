#!/bin/bash
set -e
# 録音の mic 側を声で分け、話者ごとの声の特徴を $SPEAKERS_DIR/<録音ID>.mic.json に残す。
#   bin/diarize-mic.sh 20261119-085936
# 文字起こしやノートには触らない。自分の声を覚えさせる前段として使う:
#   bin/name-speakers.sh --apply --voice-only 20261119-085936 話者A=自分
# 出力は「話者A 1200秒 / 池田 300秒（声の一致 0.81）…」。覚えている人の声（スピーカーからマイクに
# 漏れた相手の声など）には名前が付くので、名前の付かない中でいちばん長く話した話者が自分。
# Teams の録音なら mic は自分の声が中心。対面の録音なら同席者と並ぶ。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

REC_ID="$1"
if ! [[ "$REC_ID" =~ ^[0-9]{8}-[0-9]{6}$ ]]; then
  echo "使い方: bin/diarize-mic.sh <録音ID（YYYYmmdd-HHMMSS）>" >&2; exit 1
fi
MICF="$REC_DIR/${REC_ID}_mic.wav"
[ -f "$MICF" ] || { echo "mic の録音が無い: $MICF" >&2; exit 1; }
[ -x "$DIARIZE_PY" ] || { echo "pyannote の Python が無い（bin/setup-diarize.sh で用意できます）: $DIARIZE_PY" >&2; exit 1; }

# process-audio.sh と同じ前処理（リミッター、mono 16kHz）。作業ファイルは処理中の録音と取り合わないよう別名にする
CLEAN="${TMPDIR:-/tmp}/rec-diarize-mic-$REC_ID.wav"
ffmpeg -y -hide_banner -loglevel error -i "$MICF" -af "alimiter=limit=0.95,adeclick" -ac 1 -ar 16000 "$CLEAN"
OUT="$SPEAKERS_DIR/$REC_ID.mic.json"
echo "mic を声で分けています（${REC_ID}、$(du -h "$MICF" | cut -f1)）…"
"$DIARIZE_PY" "$LIB/diarize.py" --stats --label 話者 --device "$DIARIZE_DEVICE" --save "$OUT" "$CLEAN" - 2>&1 | grep -E '^(話者分離|diarize:)' || true
rm -f "$CLEAN"
[ -s "$OUT" ] && echo "話者ファイル: $OUT"
