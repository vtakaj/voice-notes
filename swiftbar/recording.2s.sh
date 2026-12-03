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

# --- 通話アプリに合わせた自動録音 ---
#   bin/mic-watch.sh が「対象アプリがマイクを使っているか」を MIC_WATCH_STATE に書く。
#   判断と操作はここで行う。SwiftBar は Terminal への操作権限を既に持っているので、
#   手動の「録音開始」と同じ経路（rec-start-term.sh）を使えば新しい権限は要らない。
#   自動停止は、自動で始めた録音（REC_AUTO_MARK がある）にだけ働く。手で始めた録音は手で止める。
NOW=$(date +%s)
AUTO=0; [ -f "$AUTO_REC_FLAG" ] && AUTO=1
WATCH=0; WPID="$(cat "$MIC_WATCH_PID" 2>/dev/null)"
[ -n "$WPID" ] && kill -0 "$WPID" 2>/dev/null && WATCH=1
present=0; since=0; updated=0; apps=""; wpid=""
[ -f "$MIC_WATCH_STATE" ] && . "$MIC_WATCH_STATE"
# 状態は「いま生きている監視が書いたもの」だけ信用する。起動直後（過去ログの読み込み中）や
# 死んだ監視が残した古いファイルで開始・停止を判断すると、通話中の録音を止めてしまう。
KNOWN=0; [ "$WATCH" -eq 1 ] && [ -n "$wpid" ] && [ "$wpid" = "$WPID" ] && KNOWN=1
# 状態を書いた監視が生きているのに PID ファイルの持ち主と違うなら、それは野良（PID ファイルが
# tmp_cleaner に消された後で起きた 2 本目、など）。残すと状態を書き合って KNOWN が立たず自動録音が
# 黙って止まるので、ここで止める。PID が別のプロセスに再利用されていないか、コマンド名で確かめてから。
if [ "$WATCH" -eq 1 ] && [ -n "$wpid" ] && [ "$wpid" != "$WPID" ] && kill -0 "$wpid" 2>/dev/null \
   && ps -o command= -p "$wpid" 2>/dev/null | grep -q 'mic-watch\.sh'; then
  echo "$(date '+%F %T') 野良の監視 (pid $wpid) を止める。持ち主は pid $WPID" >> "$MIC_WATCH_LOG"
  kill "$wpid" 2>/dev/null
fi
# ※ 一覧は「変化があったときだけ」出る。定期的には出ないので、
#   「しばらく行が無い＝使っていない」とは判断してはいけない（初版でそう判断して、
#   会議中に約80秒ごとに停止→再開を繰り返した）。取りこぼしの保険は監視側が持つ。
call_since=""; started_at=0
[ -f "$REC_AUTO_MARK" ] && . "$REC_AUTO_MARK"
notify() { osascript -e "display notification \"$1\" with title \"$2\" sound name \"Glass\"" 2>/dev/null || true; }
# 自動開始・停止の判断は後から追えるよう残す（何を根拠に動いたかが分かる）
AUTO_LOG="${AUTO_REC_LOG:-/tmp/auto-rec.log}"
alog() { echo "$(date '+%F %T') $* (present=$present since=$since updated=$updated rec=$REC)" >> "$AUTO_LOG"; }
AUTO_NOTE=""
if [ "$AUTO" -eq 1 ]; then
  if [ "$WATCH" -eq 0 ]; then
    alog "監視を起動"
    nohup "$BIN/mic-watch.sh" >>"$MIC_WATCH_LOG" 2>&1 &
    disown 2>/dev/null || true
  fi
  if [ "$KNOWN" -eq 0 ]; then
    :                             # 監視の状態がまだ信用できない。判断は次回以降
  elif [ "$present" = 1 ]; then
    # 通話中。録音していなければ始める。ただし同じ通話で既に始めた（＝手で止めた／失敗した）なら再開しない
    # 保存先（VAULT）が未設定なら始めない（止めた後の処理が「voice-notes setup を実行してください」で止まるため）
    if [ "$REC" -eq 0 ] && [ -n "$VAULT" ] && [ "$call_since" != "$since" ] && [ $((NOW - started_at)) -ge 30 ]; then
      printf 'call_since=%s\nstarted_at=%s\n' "$since" "$NOW" > "$REC_AUTO_MARK"
      alog "開始: 対象アプリがマイクを使い始めた"
      "$BIN/rec-start-term.sh"
      notify "通話アプリがマイクを使い始めたので録音を開始します" "🎙 自動録音"
      AUTO_NOTE="録音を開始しています…"
    fi
  elif [ -f "$REC_AUTO_MARK" ]; then
    if [ "$REC" -eq 1 ]; then
      # 通話が終わった。猶予を過ぎたら止めて文字起こしへ
      if [ $((NOW - since)) -ge "$AUTO_REC_STOP_GRACE" ]; then
        rm -f "$REC_AUTO_MARK"
        alog "停止: マイクを手放して${AUTO_REC_STOP_GRACE}秒経過"
        "$BIN/rec-stop-bg.sh"
        notify "通話が終わったので録音を停止し、文字起こしを始めます" "⏹ 自動録音"
        REC=0
      else
        AUTO_NOTE="通話終了を検知。$((AUTO_REC_STOP_GRACE - (NOW - since)))秒後に停止"
      fi
    elif [ $((NOW - started_at)) -ge 30 ]; then
      rm -f "$REC_AUTO_MARK"      # 録音は既に終わっている（手で止めた等）。印だけ片付ける
      alog "印を片付け: 録音は既に終わっていた"
    fi
  fi
else
  [ "$WATCH" -eq 1 ] && kill "$WPID" 2>/dev/null
fi

# --- 古い録音の片付け（1日1回）---
#   bin/cleanup-recordings.sh が「文字起こし済みで REC_KEEP_DAYS 日より前」の wav を消す。
#   launchd を足さず、すでに動いているこのプラグインから裏に投げる（監視の起動と同じ流儀）。
#   前回いつ走ったかは REC_CLEANUP_LAST の更新時刻。片付け側が走り始めに触るので、
#   途中で落ちても 2 秒ごとに呼び直すことはない。
if [ "${REC_KEEP_DAYS:-0}" -gt 0 ] 2>/dev/null && [ -d "$REC_DIR" ]; then
  CLEAN_AT=$(stat -f %m "$REC_CLEANUP_LAST" 2>/dev/null || echo 0)
  if [ $((NOW - CLEAN_AT)) -ge 86400 ]; then
    nohup "$BIN/cleanup-recordings.sh" >/dev/null 2>&1 &
    disown 2>/dev/null || true
  fi
fi

# 画面のスクショの ON/OFF（印は SHOTS_FLAG。SHOTS=1/0 の環境変数があればそちらが勝つ）
case "${SHOTS:-auto}" in 1) SHOTS_ON=1 ;; 0) SHOTS_ON=0 ;; *) SHOTS_ON=0; [ -f "$SHOTS_FLAG" ] && SHOTS_ON=1 ;; esac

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
    # 全角文字の直前の変数は ${} で閉じる（${ELAPSED}） のように書くと変数名が壊れる）
    echo "録音中 ${START_HM}〜 （経過 ${ELAPSED}） | color=red"
  else
    echo "録音中… | color=red"
  fi
  [ -n "$REC_ID" ] && echo "$REC_ID | font=Menlo size=11 color=gray"
  [ -f "$REC_AUTO_MARK" ] && echo "通話アプリに合わせて自動で開始。通話が終われば自動で止まる | size=11 color=gray"
  # マイクなしで始めた録音（rec-start.sh --no-mic）は _mic.wav を作らない。rec-audio は起動時にファイルを作るので、
  # 録音中に無ければマイクを録っていない。
  [ -n "$CUR" ] && [ ! -f "${CUR}_mic.wav" ] && echo "🎤 マイクなし（相手の声/PC音だけを録音中。「自分」の行は入らない） | size=11 color=orange"
  echo "---"
  echo "⏹  停止して文字起こし | bash=\"$BIN/rec-stop-bg.sh\" terminal=false refresh=true"
  # --- 画面のスクショ ---
  #   撮るのは lib/rec-shots.sh（Terminal の中で動く監視）。ここは合図を送るだけ（bin/rec-shot.sh）。
  #   SwiftBar 自身が撮らないのは、画面収録の権限を SwiftBar に付けさせないためと、
  #   メニューを閉じてから撮るため。メニューバーは監視側が切り落とす。
  #   録音中にメニューで ON にされたら、ここから Terminal 経由で監視を起こす（自動録音の開始と同じ経路）。
  #   起こすのは録音ごとに 1 回だけ（印 /tmp/rec-shots-started-<録音ID>）。権限が無くて撮れないときに
  #   Terminal のウィンドウを増やし続けないため。
  SPID="$(cat "$SHOTS_PID" 2>/dev/null)"
  SWATCH=0; [ -n "$SPID" ] && kill -0 "$SPID" 2>/dev/null && SWATCH=1
  N_SHOT=$(ls "${CUR}_shots"/*.png 2>/dev/null | wc -l | tr -d ' ')
  N_MAN=$(ls "${CUR}_shots"/*m.png 2>/dev/null | wc -l | tr -d ' ')
  if [ "$SHOTS_ON" -eq 1 ]; then
    if [ "$SWATCH" -eq 1 ]; then
      echo "📸  画面を撮る（まとめに入れる） | bash=\"$BIN/rec-shot.sh\" terminal=false refresh=true"
      case "$SHOT_TARGET" in
        meeting) WHAT="会議ウィンドウ" ;;
        front)   WHAT="手前のウィンドウ" ;;
        *)       WHAT="画面全体" ;;
      esac
      if [ "${SHOT_INTERVAL:-0}" -gt 0 ] 2>/dev/null; then
        echo "--${WHAT}を ${SHOT_INTERVAL} 秒おきに撮り、変わったものだけ残す。いま ${N_SHOT} 枚（手動 ${N_MAN}） | size=11 color=gray"
      else
        echo "--自動では撮らない（SHOT_INTERVAL=0）。残した画面 ${N_SHOT} 枚 | size=11 color=gray"
      fi
      echo "--⌘⇧3/4 で撮ったスクショも、停止時に取り込まれる | size=11 color=gray"
      echo "--記録を開く | bash=\"/usr/bin/open\" param1=\"$SHOTS_LOG\" terminal=false"
      [ "$N_SHOT" -gt 0 ] && echo "--撮った画面を開く | bash=\"/usr/bin/open\" param1=\"${CUR}_shots\" terminal=false"
    elif [ -n "$REC_ID" ] && [ ! -f "/tmp/rec-shots-started-$REC_ID" ]; then
      : > "/tmp/rec-shots-started-$REC_ID"
      echo "$(date '+%F %T') メニューで ON になったので監視を起こす（Terminal 経由）" >> "$SHOTS_LOG"
      "$BIN/rec-start-term.sh" "$ROOT/lib/rec-shots-start.sh"
      echo "📸  画面のスクショ: 起動中… | color=orange"
    else
      echo "📸  画面のスクショ: 監視が動いていない | color=orange"
      echo "--起動から数秒は待つ。それでも出なければ記録を見る（Terminal に「画面収録」の権限が要る） | size=11 color=gray"
      echo "--記録を開く | bash=\"/usr/bin/open\" param1=\"$SHOTS_LOG\" terminal=false"
    fi
  elif [ "$N_SHOT" -gt 0 ]; then
    echo "📸  画面のスクショ: OFF（この録音で撮った ${N_SHOT} 枚は停止時にノートへ入る） | size=11 color=gray"
  fi
else
  rm -f /tmp/rec-warned-* 2>/dev/null   # 次の録音のために警告の印を消す
  echo "🎙️ | color=gray"
  echo "---"
  echo "停止中 | color=gray"
  echo "---"
  if [ -z "$VAULT" ]; then
    # 保存先が未設定のまま録ると、止めた後の処理が止まる。先に初期設定（Terminal で voice-notes setup）へ案内する
    echo "⚙️  まず初期設定を行ってください | bash=\"$BIN/rec-start-term.sh\" param1=--front param2=\"$BIN/voice-notes\" param3=\"setup\" terminal=false"
    echo "--ノートの保存先・マイク・要約 AI を決めます（Terminal で voice-notes setup が開きます） | size=11 color=gray"
  else
    echo "🔴  録音開始 | bash=\"$BIN/rec-start-term.sh\" terminal=false refresh=true"
    # 自分のマイクを開かず、相手の声/PC音だけを録る。聞くだけの会議や、ミュート中の独り言を残したくないとき。
    # Teams のミュートはこの録音には効かない（マイクを直接開いているため）ので、要るときはこちらで始める。
    echo "🔴  録音開始（マイクなし） | bash=\"$BIN/rec-start-term.sh\" param1=\"$BIN/rec-start.sh\" param2=\"--no-mic\" terminal=false refresh=true"
  fi
fi

# --- 自動録音の ON/OFF と監視の様子 ---
echo "---"
if [ "$AUTO" -eq 1 ]; then
  echo "🤖 Teams 会議の自動録音: ON | bash=\"$BIN/auto-rec-toggle.sh\" terminal=false refresh=true checked=true"
  if [ "$WATCH" -eq 1 ] && [ "$KNOWN" -eq 1 ]; then
    if [ "$updated" -gt 0 ]; then AGE="（最終信号 $((NOW - updated))秒前）"; else AGE="（信号待ち）"; fi
    echo "--監視: 稼働中 $AGE | size=11 color=gray"
  elif [ "$WATCH" -eq 1 ]; then
    echo "--監視: 起動中（過去ログを読み込み中）… | size=11 color=orange"
  else
    echo "--監視: 起動中… | size=11 color=orange"
  fi
  if [ "$present" = 1 ]; then echo "--通話アプリ: マイク使用中 | size=11 color=green"
  else echo "--通話アプリ: 未使用 | size=11 color=gray"; fi
  [ -n "$AUTO_NOTE" ] && echo "--$AUTO_NOTE | size=11 color=orange"
  echo "--対象: $AUTO_REC_APPS | size=11 color=gray font=Menlo"
  echo "--監視ログを開く | bash=\"/usr/bin/open\" param1=\"$MIC_WATCH_LOG\" terminal=false"
  echo "--判断ログを開く | bash=\"/usr/bin/open\" param1=\"$AUTO_LOG\" terminal=false"
else
  echo "🤖 Teams 会議の自動録音: OFF | bash=\"$BIN/auto-rec-toggle.sh\" terminal=false refresh=true"
  echo "--ON にすると、Teams がマイクを使い始めたら録音を開始し、終われば停止する | size=11 color=gray"
fi

# --- 画面のスクショの ON/OFF ---
#   ON にすると、録音中に手前のウィンドウ（SHOT_TARGET）を SHOT_INTERVAL 秒おきに撮り、変わったものだけ残して
#   文字起こしノートに埋め込む。ふだんは OFF にしておき、資料を見ながら話す会議だけ ON にする想定。
echo "---"
case "$SHOT_TARGET" in meeting) WHAT="会議ウィンドウ" ;; front) WHAT="手前のウィンドウ" ;; *) WHAT="画面全体" ;; esac
if [ "$SHOTS_ON" -eq 1 ]; then
  echo "📸 画面のスクショ: ON | bash=\"$BIN/shots-toggle.sh\" terminal=false refresh=true checked=true"
  echo "--録音中、${WHAT}を ${SHOT_INTERVAL} 秒おきに撮り、変わったものだけノートに埋め込む | size=11 color=gray"
  echo "--Terminal に「画面収録」の権限が要る（システム設定 > プライバシーとセキュリティ） | size=11 color=gray"
else
  echo "📸 画面のスクショ: OFF | bash=\"$BIN/shots-toggle.sh\" terminal=false refresh=true"
  echo "--ON にすると、録音中に${WHAT}を撮って文字起こしノートに埋め込む。録音中に ON にしてもよい | size=11 color=gray"
fi

# --- 要約テンプレート・要約 AI・設定・診断（停止中だけ）---
#   テンプレートの一覧は 2 秒ごとに作るので、Python を起こさず bash の glob と sed でフロントマターの name: を読む。
#   選ぶと voice-notes config set SUM_TEMPLATE <ファイル名の語幹>。メニューの行に載せる名前は [A-Za-z0-9_-] だけを許す
#   （SwiftBar の行の書式とシェルの引数を壊さないため）。同じ名前はユーザーのもの（$VN_USER_DATA/templates）が勝つ。
#   設定と診断は対話や長い出力があるので、録音開始と同じ経路（rec-start-term.sh）で Terminal に出す。
#   こちらは利用者が見て入力するものなので --front を付ける（付けないと、使い回しているウィンドウの
#   中で黙って動き、「押しても何も開かない」ように見える）。録音開始には付けない（自動録音が
#   会議中に Terminal を前へ出さないため）。
if [ "$REC" -eq 0 ]; then
  echo "---"
  CUR_TPL="${SUM_TEMPLATE%.md}"; CUR_TPL="${CUR_TPL##*/}"
  TPL_ITEMS=""; TPL_SEEN=" "; CUR_TPL_LABEL="$CUR_TPL"
  for f in "${VN_USER_DATA:-$VN_CONFIG_DIR}"/templates/*.md "$ROOT"/data/templates/*.md; do
    [ -f "$f" ] || continue
    t="${f##*/}"; t="${t%.md}"
    case "$t" in ''|*[!A-Za-z0-9_-]*) continue ;; esac
    case "$TPL_SEEN" in *" $t "*) continue ;; esac
    TPL_SEEN="$TPL_SEEN$t "
    # フロントマター（先頭の --- から次の --- まで）の name: の値（1 ファイルに sed 1 回）。| は SwiftBar の区切りなので全角にする
    label="$(sed -n '1{/^---$/!q;};2,/^---$/{/^name:/{s/^name:[[:space:]]*//;s/[[:space:]]*$//;s/|/｜/g;s/^["'\'']//;s/["'\'']$//;p;q;};}' "$f")"
    [ -n "$label" ] || label="$t"
    if [ "$t" = "$CUR_TPL" ]; then
      CUR_TPL_LABEL="$label"
      TPL_ITEMS="$TPL_ITEMS--${label}（${t}） | bash=\"$BIN/voice-notes\" param1=config param2=set param3=SUM_TEMPLATE param4=$t terminal=false refresh=true checked=true
"
    else
      TPL_ITEMS="$TPL_ITEMS--${label}（${t}） | bash=\"$BIN/voice-notes\" param1=config param2=set param3=SUM_TEMPLATE param4=$t terminal=false refresh=true
"
    fi
  done
  echo "📝 要約テンプレート: ${CUR_TPL_LABEL:-（未設定）}"
  printf '%s' "$TPL_ITEMS"
  echo "--自分用のテンプレートは Terminal で voice-notes templates new 名前 | size=11 color=gray"
  echo "🤖 要約 AI: $SUM_PROVIDER / ${SUM_MODEL}"
  echo "--変更する（設定ウィザード） | bash=\"$BIN/rec-start-term.sh\" param1=--front param2=\"$BIN/voice-notes\" param3=setup param4=--only param5=llm terminal=false"
  echo "⚙️ 設定… | bash=\"$BIN/rec-start-term.sh\" param1=--front param2=\"$BIN/voice-notes\" param3=setup terminal=false"
  echo "🩺 診断 | bash=\"$BIN/rec-start-term.sh\" param1=--front param2=\"$BIN/voice-notes\" param3=doctor terminal=false"
fi

echo "---"
echo "📁 録音フォルダを開く | bash=\"/usr/bin/open\" param1=\"$REC_DIR\" terminal=false"
if [ "${REC_KEEP_DAYS:-0}" -gt 0 ] 2>/dev/null; then
  echo "🧹 古い録音を片付ける（文字起こし済み・${REC_KEEP_DAYS}日より前） | bash=\"$BIN/cleanup-recordings.sh\" terminal=false refresh=true"
  if [ -s "$REC_CLEANUP_LAST" ]; then echo "--前回: $(head -1 "$REC_CLEANUP_LAST") | size=11 color=gray"
  else echo "--まだ走っていない | size=11 color=gray"; fi
  echo "--記録を開く | bash=\"/usr/bin/open\" param1=\"$REC_CLEANUP_LOG\" terminal=false"
fi
# 最後に書いたノート（lib/write-notes.sh が $VN_CONFIG_DIR/last-note に残す）と、今日の日付ノート（daily のときだけ）
[ -s "$VN_CONFIG_DIR/last-note" ] && echo "📝 最後のノートを開く | bash=\"$BIN/open-note.sh\" terminal=false"
[ "$OUTPUT_LAYOUT" = daily ] && [ -n "$VAULT" ] && echo "📝 今日のノートを開く | bash=\"$BIN/open-note.sh\" param1=--today terminal=false"
echo "🔄 表示を更新 | refresh=true"
