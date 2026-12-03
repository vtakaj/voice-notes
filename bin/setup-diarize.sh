#!/bin/bash
set -e
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

VENV="$(dirname "$(dirname "$DIARIZE_PY")")"
MODEL=pyannote/speaker-diarization-community-1

command -v uv >/dev/null || { echo "uv が見つかりません（brew install uv）"; exit 1; }

if [ ! -x "$DIARIZE_PY" ]; then
  echo "🔨 pyannote の Python 環境を作成中… ($VENV)"
  uv venv --python 3.12 "$VENV"
  uv pip install --python "$DIARIZE_PY" pyannote.audio soundfile
else
  echo "Python 環境: あり ($VENV)"
fi

if HF_HUB_OFFLINE=1 "$DIARIZE_PY" - <<PY 2>/dev/null
import os, sys
os.environ.setdefault("PYANNOTE_METRICS_ENABLED", "0")
from huggingface_hub import snapshot_download
snapshot_download("$MODEL", local_files_only=True)
PY
then
  echo "モデル: あり ($HF_HUB_CACHE)"
else
  echo "⬇ モデルをダウンロード中… ($HF_HUB_CACHE)"
  echo "   失敗したら、上のコメントの手順で利用条件への同意とログインを済ませてから再実行してください"
  HF_HUB_DISABLE_XET=1 "$DIARIZE_PY" - <<PY
import os
os.environ.setdefault("PYANNOTE_METRICS_ENABLED", "0")
from huggingface_hub import snapshot_download
print(snapshot_download("$MODEL"))
PY
fi

echo "✅ 準備完了。DIARIZE=1 で話者分離が働きます（既定で 1。止めていたなら voice-notes config set DIARIZE 1）"
