# voice-notes process <録音> … 録音を処理し直す（bin/process-audio.sh）
if [ $# -eq 0 ]; then
  echo "使い方: voice-notes process <録音>（例: $REC_DIR/20261120-140034）" >&2
  exit 2
fi
exec "$ROOT/bin/process-audio.sh" "$@"
