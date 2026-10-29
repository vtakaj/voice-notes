#!/bin/bash
# SwiftBarメニュー用: 通話アプリに合わせた自動録音の ON/OFF を切り替える。
# ON の印は AUTO_REC_FLAG（既定 ~/.config/voice-notes/auto-rec）の有無。
# 監視スクリプトの起動・停止は swiftbar/recording.2s.sh が次の更新で行う。
#   bin/auto-rec-toggle.sh        切り替え
#   bin/auto-rec-toggle.sh on     ON にする
#   bin/auto-rec-toggle.sh off    OFF にする
#   bin/auto-rec-toggle.sh status 状態を表示（終了コード 0=ON 1=OFF）
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

case "${1:-toggle}" in
  on)     mkdir -p "$(dirname "$AUTO_REC_FLAG")"; : > "$AUTO_REC_FLAG" ;;
  off)    rm -f "$AUTO_REC_FLAG" ;;
  toggle) if [ -f "$AUTO_REC_FLAG" ]; then rm -f "$AUTO_REC_FLAG"
          else mkdir -p "$(dirname "$AUTO_REC_FLAG")"; : > "$AUTO_REC_FLAG"; fi ;;
  status) ;;
  *) echo "使い方: $0 [on|off|toggle|status]"; exit 2 ;;
esac

if [ -f "$AUTO_REC_FLAG" ]; then echo "自動録音: ON  ($AUTO_REC_APPS)"; exit 0
else echo "自動録音: OFF"; rm -f "$REC_AUTO_MARK"; exit 1; fi
