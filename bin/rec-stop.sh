#!/bin/bash
# 自分の位置からリポジトリのルートを割り出し、設定を読み込む。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

# mic/sys 2つの録音プロセスを停止（SIGINTでWAVのヘッダを正しく書かせる）
# sys 側は SYS_CAPTURE により rec-audio（BlackHole）か rec-tap（プロセスタップ）。どちらも REC_PROC_PATTERN で止まる。
if [ -f /tmp/rec-pid ]; then
  while read -r p; do [ -n "$p" ] && kill -INT "$p" 2>/dev/null; done < /tmp/rec-pid
fi
pkill -INT -f "$REC_PROC_PATTERN" 2>/dev/null
sleep 1.5
# rec-audio / rec-tap の終了報告（録れた長さと、無音で埋めた欠落）をログに残す。
# rec-tap のログも /tmp/rec-audio-sys.log に書かれる（rec-start.sh）。
# 欠落が出ているなら、文字起こしがおかしいときの最初の手がかりになる。
for t in mic sys; do
  grep -h "録音終了\|エラー\|⚠" "/tmp/rec-audio-$t.log" 2>/dev/null | sed "s/^/  $t: /"
done

# 出力デバイスを元の実デバイスへ復帰（音量調整を復活）
# SYS_CAPTURE=blackhole のときだけ rec-start.sh が出力を切り替えて /tmp/rec-prev-output を書く。
# tap / off では切り替えておらずファイルも無いので、ここは飛ばされる。
if [ -f /tmp/rec-prev-output ]; then
  PREV="$(cat /tmp/rec-prev-output)"
  if [ -n "$PREV" ]; then
    SwitchAudioSource -s "$PREV" >/dev/null 2>&1 && echo "🔁 出力を復帰: [$PREV]（音量調整が可能に）"
  fi
  rm -f /tmp/rec-prev-output
fi

BASE="$(cat /tmp/rec-current 2>/dev/null)"
if [ ! -f "${BASE}_mic.wav" ] && [ ! -f "${BASE}_sys.wav" ]; then
  echo "エラー: 録音ファイルが見つかりません（${BASE}）"; exit 1
fi
echo "録音停止: $BASE"
echo "→ 合成＋文字起こし処理を開始"
"$ROOT/bin/process-audio.sh" "$BASE"
