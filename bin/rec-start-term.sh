#!/bin/bash
# SwiftBarメニュー用: 録音の実体(rec-start.sh)を Terminal 経由で起動する。
# 理由: SwiftBarが直接spawnするffmpegは孫プロセスのCLIでマイク権限を取れない。
#   Terminal(マイク許可済み・前面GUIアプリ)に実行させると責任プロセスになり録音できる。
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
osascript -e 'tell application "Terminal" to do script "~/bin/rec-start.sh"' >/dev/null 2>&1
