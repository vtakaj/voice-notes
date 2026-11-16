#!/bin/bash
# SwiftBarメニュー用: 録音停止＋文字起こしをバックグラウンドで実行し即座に戻る。
# （文字起こし/要約は時間がかかるため、メニュー操作をブロックしない）
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
# ログは上書きではなく追記する。会議が続けて終わると停止処理が 2 つ走り（process-audio.sh が
# 順番待ちする）、上書きだと先の処理のログが消えるため。
{ echo; echo "===== $(date '+%F %T') 録音停止 ====="; } >> /tmp/rec-stop.log
nohup "$ROOT/bin/rec-stop.sh" >>/tmp/rec-stop.log 2>&1 &
exit 0
