#!/bin/bash
# 相手側の話者分離（DIARIZE=1）に必要なものを用意する。
#   1. pyannote の入った Python 環境を uv で作る（~/.cache/voice-notes/pyannote-venv、約 1GB）
#   2. モデル pyannote/speaker-diarization-community-1 を ~/.cache/voice-notes/hf に取る
#
# 2 は Hugging Face のアカウントが要る（無料）。モデルのページで利用条件に同意し、
# Read 権限のトークンでログインしてからこのスクリプトを実行する。
#   https://huggingface.co/pyannote/speaker-diarization-community-1   … 「Agree and access repository」
#   https://huggingface.co/settings/tokens                           … トークンを作る
#   ~/.cache/voice-notes/pyannote-venv/bin/hf auth login              … 貼り付けてログイン（1 を済ませた後）
# 取れたらトークンは要らない（hf auth logout してよい）。以降 process-audio.sh は通信しない。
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

# モデルが置き場所にあるか（通信せずに確認）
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
