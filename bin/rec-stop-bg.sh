#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
{ echo; echo "===== $(date '+%F %T') 録音停止 ====="; } >> /tmp/rec-stop.log
nohup "$ROOT/bin/rec-stop.sh" >>/tmp/rec-stop.log 2>&1 &
exit 0
