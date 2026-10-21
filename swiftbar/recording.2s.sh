#!/bin/bash
# <bitbar.title>Voice Recorder</bitbar.title>
# <bitbar.desc>録音の状態表示と開始/停止（whisper文字起こし連携）</bitbar.desc>
# SwiftBar: メニューバーに録音状態と経過時間を表示し、開始/停止を操作する。
# 自分の位置からリポジトリのルートを割り出し、設定を読み込む。
# ~/.config/swiftbar/plugins/ からの symlink 経由で呼ばれても実体に解決する。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
BIN="$ROOT/bin"

# --- 止め忘れ警告のしきい値（分）---
#   経過時間がこれを超えると見た目が変わり、通知を1回だけ出す。
WARN_MIN=90     # 会議としては長い。そろそろ確認
ALERT_MIN=180   # 止め忘れの可能性が高い

# rec-pid には mic/sys 2つのPIDが入る。どちらか生きていれば録音中。
REC=0
if [ -f /tmp/rec-pid ]; then
  while read -r p; do
    [ -n "$p" ] && kill -0 "$p" 2>/dev/null && REC=1
  done < /tmp/rec-pid
fi

if [ "$REC" -eq 1 ]; then
  CUR="$(cat /tmp/rec-current 2>/dev/null)"
  REC_ID="$(basename "${CUR:-}")"

  # 録音ファイル名(YYYYmmdd-HHMMSS)から開始時刻を取り、経過時間を出す
  ELAPSED=""; MINS=0; START_HM=""
  if [[ "$REC_ID" =~ ^[0-9]{8}-[0-9]{6}$ ]]; then
    START_EPOCH=$(date -j -f "%Y%m%d-%H%M%S" "$REC_ID" "+%s" 2>/dev/null || true)
    if [ -n "$START_EPOCH" ]; then
      START_HM=$(date -r "$START_EPOCH" "+%H:%M")
      SEC=$(( $(date +%s) - START_EPOCH ))
      [ "$SEC" -lt 0 ] && SEC=0
      MINS=$(( SEC / 60 ))
      if [ "$SEC" -ge 3600 ]; then
        ELAPSED=$(printf '%d:%02d:%02d' $((SEC/3600)) $(((SEC%3600)/60)) $((SEC%60)))
      else
        ELAPSED=$(printf '%d:%02d' $((SEC/60)) $((SEC%60)))
      fi
    fi
  fi

  # 経過時間で見た目を変える。止め忘れに気づけるようにするのが狙い。
  ICON="🔴"; COLOR="red"; NOTE=""
  if [ "$MINS" -ge "$ALERT_MIN" ]; then
    ICON="🚨"
    NOTE="${ALERT_MIN}分以上録音しています。止め忘れていませんか？"
  elif [ "$MINS" -ge "$WARN_MIN" ]; then
    ICON="⚠️"; COLOR="orange"
    NOTE="${WARN_MIN}分以上録音しています。"
  fi

  # しきい値をまたいだ時に1回だけ通知する（毎回出すとうるさいので印を残す）
  for TH in "$WARN_MIN" "$ALERT_MIN"; do
    MARK="/tmp/rec-warned-$TH"
    if [ "$MINS" -ge "$TH" ] && [ ! -f "$MARK" ]; then
      : > "$MARK"
      osascript -e "display notification \"${TH}分経過しました。録音は続いています。\" with title \"🎙 録音中\" sound name \"Basso\"" 2>/dev/null || true
    fi
  done

  if [ -n "$ELAPSED" ]; then
    echo "$ICON $ELAPSED | color=$COLOR font=Menlo"
  else
    echo "$ICON REC | color=$COLOR"
  fi
  echo "---"
  if [ -n "$NOTE" ]; then
    echo "$NOTE | color=$COLOR"
    echo "---"
  fi
  if [ -n "$START_HM" ]; then
    # 全角文字の直前の変数は ${} で閉じる（$ELAPSED） のように書くと変数名が壊れる）
    echo "録音中 ${START_HM}〜 （経過 ${ELAPSED}） | color=red"
  else
    echo "録音中… | color=red"
  fi
  [ -n "$REC_ID" ] && echo "$REC_ID | font=Menlo size=11 color=gray"
  echo "---"
  echo "⏹  停止して文字起こし | bash=\"$BIN/rec-stop-bg.sh\" terminal=false refresh=true"
else
  rm -f /tmp/rec-warned-* 2>/dev/null   # 次の録音のために警告の印を消す
  echo "🎙️ | color=gray"
  echo "---"
  echo "停止中 | color=gray"
  echo "---"
  echo "🔴  録音開始 | bash=\"$BIN/rec-start-term.sh\" terminal=false refresh=true"
fi

echo "---"
echo "📁 録音フォルダを開く | bash=\"/usr/bin/open\" param1=\"$REC_DIR\" terminal=false"
echo "📝 今日のノートを開く | bash=\"/usr/bin/open\" param1=\"$VAULT/daily_notes\" terminal=false"
echo "🔄 表示を更新 | refresh=true"
