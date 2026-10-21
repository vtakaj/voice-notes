#!/bin/bash
# SwiftBarメニュー用: 録音停止＋文字起こしをバックグラウンドで実行し即座に戻る。
# （文字起こし/要約は時間がかかるため、メニュー操作をブロックしない）
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
nohup "$ROOT/bin/rec-stop.sh" >/tmp/rec-stop.log 2>&1 &
exit 0
