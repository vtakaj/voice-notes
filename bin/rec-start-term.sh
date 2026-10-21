#!/bin/bash
# SwiftBarメニュー用: 録音の実体(rec-start.sh)を Terminal 経由で起動する。
# 理由: SwiftBarが直接spawnするffmpegは孫プロセスのCLIでマイク権限を取れない。
#   Terminal(マイク許可済み・前面GUIアプリ)に実行させると責任プロセスになり録音できる。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
# パスは Terminal 側のシェルが解釈する。空白を含んでも壊れないよう ' ' で囲む。
osascript -e "tell application \"Terminal\" to do script \"'$ROOT/bin/rec-start.sh'\"" >/dev/null 2>&1
