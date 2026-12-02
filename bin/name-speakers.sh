#!/bin/bash
# 「この録音の相手A は河地さん」と教える。ノートのラベルを実名にし、その声を名前付きで覚える。
#   bin/name-speakers.sh 20261110-140049 A=河地 B=ソミ          # 何を変えるかを表示
#   bin/name-speakers.sh --apply 20261110-140049 A=河地 B=ソミ  # 書き込む
#   bin/name-speakers.sh --apply --no-voice 20261119-140300 A=小池 C=自分  # ラベルだけ直し、声は覚えない
#   bin/name-speakers.sh --apply --voice-only 20261119-085936 話者A=自分  # 声だけ覚え、ノートは直さない（bin/diarize-mic.sh の後）
# 中身は lib/name-speakers.py（標準ライブラリだけで動く）。config.sh の置き場所を渡すための入口。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
# ノートの置き場所と形（lib/name-speakers.py が環境変数で読む）。VAULT が空なら setup を促して止める
if type vn_require_vault >/dev/null 2>&1; then vn_require_vault
elif [ -z "$VAULT" ]; then echo "ノートの保存先（VAULT）が設定されていません。voice-notes setup を実行してください" >&2; exit 1; fi
export VAULT OUTPUT_LAYOUT OUTPUT_TARGET NOTES_DAILY_DIR NOTES_MEETING_DIR NOTES_TRANSCRIPT_DIR
exec python3 "$LIB/name-speakers.py" "$@"
