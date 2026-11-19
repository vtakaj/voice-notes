#!/bin/bash
# 「この録音の相手A は河地さん」と教える。ノートのラベルを実名にし、その声を名前付きで覚える。
#   bin/name-speakers.sh 20261110-140049 A=河地 B=ソミ          # 何を変えるかを表示
#   bin/name-speakers.sh --apply 20261110-140049 A=河地 B=ソミ  # 書き込む
#   bin/name-speakers.sh --apply --no-voice 20261119-140300 A=小池 C=自分  # ラベルだけ直し、声は覚えない
# 中身は lib/name-speakers.py（標準ライブラリだけで動く）。config.sh の置き場所を渡すための入口。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
exec python3 "$LIB/name-speakers.py" "$@"
