#!/bin/bash
# 自分の位置からリポジトリのルートを割り出し、設定を読み込む。
# （~/bin などからの symlink 経由で呼ばれても readlink -f が実体に解決する）
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
#
# 【方式】RecInput(機器セット)は使わない。マイクとBlackHoleを別々のプロセスで
#   単一デバイス録音し（各々単一クロックで安定）、停止後に process-audio.sh が
#   オフラインで合成する。機器セットの「無音病」を回避できる。
#   録るのは bin/rec-audio（lib/rec-audio.swift）。ffmpeg の avfoundation 入力は
#   音声バッファの約1割を取りこぼすので、録音には使わない（REC_ENGINE=ffmpeg で戻せる）。
#
# 入力デバイス名(MIC_NAME / SYS_NAME)は config.sh で設定する。
# 相手の声（Mac が鳴らす音）の録り方は SYS_CAPTURE で選ぶ（tap / blackhole / off。下の「相手の声の録り方」）。
#
#   bin/rec-start.sh            マイクと相手の声の両方を録る
#   bin/rec-start.sh --no-mic   相手の声だけを録る（自分のマイクを開かない。REC_MIC=0 と同じ）
#     聞くだけの会議や、ミュート中の独り言をノートに残したくないとき用。_mic.wav を作らないので
#     process-audio.sh は「自分」の行を書かない（mic が無い録音として処理する）。

for a in "$@"; do
  case "$a" in
    --no-mic) REC_MIC=0 ;;
    --mic)    REC_MIC=1 ;;
    *) echo "使い方: $(basename "$0") [--no-mic]"; exit 2 ;;
  esac
done

list_audio() { ffmpeg -f avfoundation -list_devices true -i "" 2>&1 | sed -n '/audio devices/,$p'; }
idx_of() { list_audio | grep -F "$1" | sed -E 's/.*\] \[([0-9]+)\].*/\1/' | head -1; }
# MIC_NAME が空（未設定）なら、入力一覧から内蔵マイク（Built-in / 内蔵 / MacBook を含む最初の入力）を選ぶ。
# rec-audio はデバイス名で開くので、一覧に出た名前をそのまま MIC_NAME にする。
if [ -z "$MIC_NAME" ] && [ "$REC_MIC" != "0" ]; then
  MIC_NAME=$(list_audio | grep -E '\] \[[0-9]+\] ' | sed -E 's/.*\] \[[0-9]+\] //' \
    | grep -E 'Built-in|内蔵|MacBook' | grep -v BlackHole | head -1)
  [ -n "$MIC_NAME" ] && echo "🎤 マイク: ${MIC_NAME}（MIC_NAME が未設定のため内蔵マイクを選びました）"
fi

notify() { osascript -e "display notification \"$1\" with title \"🎙 録音メモ\"" 2>/dev/null || true; }

# --- 相手の声の録り方（SYS_CAPTURE）---
#   tap       … bin/rec-tap（lib/rec-tap.swift、Core Audio のプロセスタップ）で Mac が鳴らす音を録る。
#                出力デバイスは切り替えない。BlackHole は要らないが「システムオーディオの録音」の権限が要る。
#                タップの権限が無ければ、同じ rec-tap の ScreenCaptureKit 版（REC_TAP_ENGINE=sck、
#                「画面収録」の権限。スクショ機能で Terminal に付けてあればそのまま使える）を試す
#   blackhole … 従来どおり BlackHole を録り、録音中だけ出力を BlackHole 入りの複数出力装置に切り替える
#   off       … 相手の声を録らない（対面の会議だけの人向け）
#   tap が使えない（ビルドできない／権限がない／タップを作れない）ときも録音は止めない。
#   BlackHole が入っていれば blackhole で、無ければマイクだけで録る。
SYS_CAPTURE="${SYS_CAPTURE:-tap}"
case "$SYS_CAPTURE" in
  tap|blackhole|off) ;;
  *) echo "⚠ SYS_CAPTURE='$SYS_CAPTURE' は使えない値です（tap / blackhole / off）。tap で録ります"; SYS_CAPTURE=tap ;;
esac
TAP_BIN="${TAP_BIN:-$ROOT/bin/rec-tap}"
TAP_ENGINE="${REC_TAP_ENGINE:-tap}"   # rec-tap の方式（tap / sck）。下の --probe で決まる
TAP_SRC="$LIB/rec-tap.swift"
tap_fallback() {
  if [ -n "$SYS_NAME" ] && [ -n "$(idx_of "$SYS_NAME")" ]; then   # 空の名前は全行に一致するので引かない
    echo "   → 相手の声は BlackHole（${SYS_NAME}）で録ります"; SYS_CAPTURE=blackhole
  else
    echo "   → 相手の声は録らず、マイクだけで録ります"; SYS_CAPTURE=off
  fi
}
if [ "$SYS_CAPTURE" = tap ] && { [ ! -x "$TAP_BIN" ] || [ "$TAP_SRC" -nt "$TAP_BIN" ]; }; then
  # rec-audio と同じく、無いかソースより古ければ作り直す（初回は30秒ほどかかる）。
  echo "🔨 録音プログラム（rec-tap）をビルド中…"
  if swiftc -O -o "$TAP_BIN.tmp" "$TAP_SRC" >/tmp/rec-tap-build.log 2>&1 && mv "$TAP_BIN.tmp" "$TAP_BIN"; then
    echo "   完了: $TAP_BIN"
  else
    rm -f "$TAP_BIN.tmp"
    echo "⚠ rec-tap のビルドに失敗しました（/tmp/rec-tap-build.log）"
    tap_fallback
  fi
fi
if [ "$SYS_CAPTURE" = tap ]; then
  # 権限を確かめる（録れればすぐ返る。権限が無いと 2 秒待って 2 を返す）。
  # 初回はここで「"ターミナル"がシステムオーディオを録音しようとしています」のダイアログが出る。
  # 許可しても、この録音には間に合わない（次の録音から相手の声が入る）。
  REC_TAP_ENGINE="$TAP_ENGINE" "$TAP_BIN" --probe 2>/tmp/rec-tap-probe.log; TAP_RC=$?
  if [ "$TAP_RC" != 0 ] && [ "$TAP_ENGINE" = tap ]; then
    # タップの権限が無い。画面収録の権限で録れる ScreenCaptureKit 版を試す（初回はここでもダイアログが出る）。
    if REC_TAP_ENGINE=sck "$TAP_BIN" --probe 2>>/tmp/rec-tap-probe.log; then
      TAP_ENGINE=sck; TAP_RC=0
      echo "ℹ システムオーディオの録音が許可されていないため、画面収録の権限（ScreenCaptureKit）で相手の声を録ります"
    fi
  fi
  case "$TAP_RC" in
    0) : ;;
    2) echo "⚠ システムオーディオの録音が許可されていないため、相手の声を録れません"
       echo "   システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音 で ターミナル を許可してください"
       notify "相手の声を録るには、システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音 で ターミナル を許可してください"
       tap_fallback ;;
    *) echo "⚠ rec-tap が使えません（終了コード ${TAP_RC}）"; sed 's/^/   /' /tmp/rec-tap-probe.log
       tap_fallback ;;
  esac
fi
if [ "$SYS_CAPTURE" = off ] && [ "$REC_MIC" = "0" ]; then
  echo "エラー: マイクも相手の声も録らない設定です（--no-mic と SYS_CAPTURE=off、または相手の声を録れなかった）"
  exit 2
fi

BH=""; MIC=""
[ "$SYS_CAPTURE" = blackhole ] && BH=$(idx_of "$SYS_NAME")
[ "$REC_MIC" != "0" ] && [ -n "$MIC_NAME" ] && MIC=$(idx_of "$MIC_NAME")   # 空の名前は全行に一致するので引かない
# 設定のデバイスが見つからないときは、録音を諦めるのではなく、録れるものだけで始める。
# 会議を丸ごと失うほうが、マイク名が違う録音や相手の声の無い録音より困るため。
# （以前はここで exit 1 していた。環境変数で壊れた MIC_NAME が来て 2 日ぶん録れなかった）
if [ "$REC_MIC" != "0" ] && [ -n "$MIC_NAME" ] && [ -z "$MIC" ]; then
  echo "⚠ 設定のマイク「${MIC_NAME}」が入力一覧にありません"
  echo "現在の入力一覧:"; list_audio | grep -E '\[[0-9]+\]'
  ALT=$(list_audio | grep -E '\] \[[0-9]+\] ' | sed -E 's/.*\] \[[0-9]+\] //' \
    | grep -E 'Built-in|内蔵|MacBook' | grep -v BlackHole | head -1)
  if [ -n "$ALT" ]; then
    MIC_NAME="$ALT"; MIC=$(idx_of "$MIC_NAME")
    echo "   → 内蔵マイク（${MIC_NAME}）で録ります。違うときは voice-notes config set MIC_NAME \"名前\""
    notify "設定のマイクが見つからないため、内蔵マイクで録音します"
  fi
fi
if [ "$REC_MIC" != "0" ] && [ -z "$MIC" ]; then
  echo "⚠ 使えるマイクが入力一覧にありません。自分の声は録りません"
  echo "   一覧の名前で指定してください: voice-notes config set MIC_NAME \"名前\""
  REC_MIC=0
fi
if [ "$SYS_CAPTURE" = blackhole ] && [ -z "$BH" ]; then
  echo "⚠ BlackHole（${SYS_NAME}）が入力一覧にありません。相手の声は録りません"
  echo "   brew install --cask blackhole-2ch の後に Mac を再起動するか、voice-notes config set SYS_CAPTURE tap"
  notify "BlackHole が見つからないため、相手の声は録れません"
  SYS_CAPTURE=off
fi
if [ "$REC_MIC" = "0" ] && [ "$SYS_CAPTURE" = off ]; then
  echo "エラー: マイクも相手の声も録れません"
  echo "現在の入力一覧:"; list_audio | grep -E '\[[0-9]+\]'
  exit 1
fi

# --- 出力デバイスの自動切替（録音中だけBlackHole入り複数出力へ／停止で実デバイスに復帰）---
#   これにより普段は通常出力で音量調整でき、録音中だけ相手の声を捕捉できる。
#   デバイス名は grep で厳密取得（複数出力装置名に先頭スペースが入る個体があるため）。
#   SYS_CAPTURE=tap / off では切り替えない（/tmp/rec-prev-output も書かないので、rec-stop.sh も戻さない）。
#   いまの出力デバイス名は、どの方式でも ${BASE}_out.txt に残す（漏れ込みの除去が使う）。
#   SwitchAudioSource が無ければ（tap だけで使う人は入れていないことがある）rec-tap --list から読む。
find_out_real()  { SwitchAudioSource -a -t output 2>/dev/null | grep -F "$1" | grep -v BlackHole | head -1; }
find_out_multi() { SwitchAudioSource -a -t output 2>/dev/null | grep -F "$1" | grep -F BlackHole | head -1; }
CUR_OUT=$(SwitchAudioSource -c -t output 2>/dev/null)
if [ -z "$CUR_OUT" ] && [ -x "$TAP_BIN" ]; then
  CUR_OUT=$("$TAP_BIN" --list 2>/dev/null | sed -n 's/^  \* \(.*\)  \[.*/\1/p' | head -1)
fi
PREV_OUT="$CUR_OUT"; OUT_DEV="$CUR_OUT"
if [ "$SYS_CAPTURE" = blackhole ]; then
case "$CUR_OUT" in
  *Shokz*|*OpenRun*)        RKW="OpenRun";          MKW="ShokzとBlackHole" ;;
  *外部ヘッドフォン*)       RKW="外部ヘッドフォン"; MKW="外部ヘッドフォンとBlackHole" ;;
  *スピーカー*|*Speakers*|*"Mac と"*)  RKW="スピーカー"; MKW="Mac と BlackHole" ;;
  # それ以外（AirPods 等）は lib/make-multi-output.swift が「<出力名>とBlackHole」の名前で作る装置を探す
  *)                        RKW="$CUR_OUT";         MKW="${CUR_OUT}とBlackHole" ;;
esac
if [ -n "$MKW" ]; then
  R=$(find_out_real "$RKW"); M=$(find_out_multi "$MKW")
  [ -n "$R" ] && PREV_OUT="$R"                 # 復帰先は実デバイス（音量調整可）
  if [ -n "$M" ] && [ "$CUR_OUT" != "$M" ]; then
    SwitchAudioSource -s "$M" >/dev/null 2>&1 && OUT_DEV="$M"
    echo "🔀 出力を録音用に切替: [$M]（停止で[$PREV_OUT]へ復帰）"
  else
    OUT_DEV="${M:-$CUR_OUT}"
  fi
fi
printf '%s' "$PREV_OUT" > /tmp/rec-prev-output
case "$OUT_DEV" in
  *BlackHole*) : ;;
  *) echo "⚠ 出力[$OUT_DEV]がBlackHoleを含みません。相手の声が録れない可能性があります。Audio MIDI設定で複数出力装置を確認してください。" ;;
esac
else
  # 前回の blackhole 録音の復帰先が残っていると、この録音の停止時に古い出力へ切り替わってしまう
  command rm -f /tmp/rec-prev-output
fi

# 多重録音・野良プロセス防止
if pgrep -f "$REC_PROC_PATTERN" >/dev/null 2>&1; then
  echo "⚠ 既存の録音プロセスを停止します"
  pkill -INT -f "$REC_PROC_PATTERN" 2>/dev/null
  sleep 1.5
fi

# --- 録音プログラム（bin/rec-audio）を用意する ---
#   無いか、ソースより古ければ作り直す（初回は30秒ほどかかる。Xcode Command Line Tools が要る）。
#   作れなかったら ffmpeg で録る。音は約1割欠けるが、録れないよりはよい。
REC_BIN="${REC_BIN:-$ROOT/bin/rec-audio}"
REC_SRC="$LIB/rec-audio.swift"
if [ "$REC_ENGINE" != "ffmpeg" ] && { [ ! -x "$REC_BIN" ] || [ "$REC_SRC" -nt "$REC_BIN" ]; }; then
  echo "🔨 録音プログラムをビルド中…"
  if swiftc -O -o "$REC_BIN.tmp" "$REC_SRC" >/tmp/rec-build.log 2>&1 && mv "$REC_BIN.tmp" "$REC_BIN"; then
    echo "   完了: $REC_BIN"
  else
    rm -f "$REC_BIN.tmp"
    echo "⚠ ビルドに失敗しました（/tmp/rec-build.log）。ffmpeg で録音します（音が約1割欠けます）"
    REC_ENGINE=ffmpeg
  fi
fi

BASE="$REC_DIR/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$REC_DIR"
echo "$BASE" > /tmp/rec-current
# いま音を聞いているデバイスを録音と一緒に残す。process-audio.sh が、スピーカーで聞いていた
# 録音にだけ「漏れ込みの除去」を掛けるのに使う。後日まとめ直すときにも要るので /tmp には置かない。
printf '%s\n' "$PREV_OUT" > "${BASE}_out.txt"

# マイクとBlackHoleを別々に単一デバイス録音（16kHz mono）
#   録音プロセスは Terminal の tty から切り離して（新しいセッションで）起動する。
#   SwiftBar 経由のときは Terminal の録音用ウィンドウ（rec-start-term.sh が使い回す）の中で動く。
#   tty に紐づいたままだと、そのウィンドウを閉じたときに巻き添えで止まる／
#   「プロセスを終了しますか」と聞かれる。切り離しておけば閉じても録音は続く。
#   マイク権限の責任プロセスは Terminal のまま（setsid では変わらない。実測で確認済み）。
#   macOS に setsid コマンドは無いので perl で代用する。停止は rec-stop.sh が PID へ SIGINT を送る。
detach() { /usr/bin/perl -e 'use POSIX qw(setsid); setsid(); exec @ARGV or die "exec: $!"' -- "$@"; }
start_rec() { # デバイス名 ffmpeg用index 出力wav ログ
  if [ "$REC_ENGINE" = "ffmpeg" ]; then
    detach ffmpeg -hide_banner -loglevel warning -nostdin -thread_queue_size 8192 \
      -f avfoundation -i ":$2" -ac 1 -ar 16000 "$3" </dev/null >"$4" 2>&1 &
  else
    detach "$REC_BIN" "$1" "$3" </dev/null >"$4" 2>&1 &
  fi
}
# マイクなし（--no-mic / REC_MIC=0）のときは mic 側を起こさない。_mic.wav も作らないので、
# process-audio.sh は mic の無い録音として処理し、SwiftBar は _mic.wav の有無で「マイクなし」と表示する。
# 前回の録音の mic ログが rec-stop.sh の終了報告に混ざらないよう消しておく。
# sys 側は SYS_CAPTURE で分ける。rec-tap は REC_ENGINE に関係なく使う（ffmpeg ではタップを録れない）。
# rec-tap のログも /tmp/rec-audio-sys.log に書く（rec-stop.sh が終了報告を同じように拾う）。
start_both() {
  if [ "$REC_MIC" != "0" ]; then
    start_rec "$MIC_NAME" "$MIC" "${BASE}_mic.wav" /tmp/rec-audio-mic.log; MPID=$!
  else
    MPID=""; rm -f /tmp/rec-audio-mic.log
  fi
  case "$SYS_CAPTURE" in
    tap)       detach /usr/bin/env REC_TAP_ENGINE="$TAP_ENGINE" "$TAP_BIN" "${BASE}_sys.wav" </dev/null >/tmp/rec-audio-sys.log 2>&1 & SPID=$! ;;
    blackhole) start_rec "$SYS_NAME" "$BH" "${BASE}_sys.wav" /tmp/rec-audio-sys.log; SPID=$! ;;
    *)         SPID=""; rm -f /tmp/rec-audio-sys.log ;;
  esac
}
alive() { [ -z "$1" ] || kill -0 "$1" 2>/dev/null; }   # PID が空（起こしていない）なら生きている扱い
start_both

{ [ "$REC_ENGINE" != "ffmpeg" ] || [ "$SYS_CAPTURE" = tap ]; } && sleep 1   # 起動直後に落ちていないかを見る前に待つ
# rec-tap が起動直後に落ちたら（--probe は通ったのにタップを作れない等）、相手の声は諦めてマイクだけで続ける。
if [ "$SYS_CAPTURE" = tap ] && ! alive "$SPID"; then
  echo "⚠ rec-tap が起動直後に止まりました。相手の声は録らずに続けます"
  sed 's/^/   /' /tmp/rec-audio-sys.log 2>/dev/null
  notify "相手の声を録れませんでした（rec-tap が止まりました）。マイクだけで録音を続けます"
  rm -f "${BASE}_sys.wav"; SPID=""; SYS_CAPTURE=off
  if [ -z "$MPID" ]; then echo "エラー: 録れるものがありません"; exit 1; fi
fi
# rec-audio が起動直後に落ちたら（権限がない、想定外の音声形式など）ffmpeg でやり直す。
# 会議の録音を丸ごと失うより、1割欠けた録音が残るほうがよい。
# （rec-tap は ffmpeg に置き換えられないので、やり直しでは rec-tap もそのまま起こし直す）
if [ "$REC_ENGINE" != "ffmpeg" ]; then
  if ! alive "$MPID" || { [ "$SYS_CAPTURE" = blackhole ] && ! alive "$SPID"; }; then
    echo "⚠ rec-audio が起動できませんでした。ffmpeg で録音します（音が約1割欠けます）"
    sed 's/^/   /' /tmp/rec-audio-mic.log /tmp/rec-audio-sys.log 2>/dev/null
    # 片方だけ生き残っていることがある。$MPID/$SPID は detach を包むサブシェルの PID で、
    # 録音プロセス本体ではないので、rec-stop.sh と同じくパターンで止める。
    pkill -INT -f "$REC_PROC_PATTERN" 2>/dev/null; sleep 1
    rm -f "${BASE}_mic.wav" "${BASE}_sys.wav"
    REC_ENGINE=ffmpeg
    start_both
  fi
fi

case "$SYS_CAPTURE" in
  tap) [ "$TAP_ENGINE" = sck ] && SYS_LABEL="Mac の音（ScreenCaptureKit）" || SYS_LABEL="Mac の音（プロセスタップ）" ;;
  *)   SYS_LABEL="$SYS_NAME" ;;
esac
if [ -n "$MPID" ] && [ -n "$SPID" ]; then
  printf '%s\n%s\n' "$MPID" "$SPID" > /tmp/rec-pid
  echo "録音開始: ${BASE}_{mic,sys}.wav"
  echo "  mic[$MIC_NAME] (pid $MPID) + sys[$SYS_LABEL] (pid $SPID)  録音=$REC_ENGINE  出力=$OUT_DEV"
elif [ -n "$MPID" ]; then
  printf '%s\n' "$MPID" > /tmp/rec-pid
  echo "録音開始: ${BASE}_mic.wav（相手の声なし）"
  echo "  mic[$MIC_NAME] (pid $MPID)  録音=$REC_ENGINE  出力=$OUT_DEV"
  echo "  🔇 相手の声（Mac が鳴らす音）は録らない（SYS_CAPTURE=off か、録れなかった）"
else
  printf '%s\n' "$SPID" > /tmp/rec-pid
  echo "録音開始: ${BASE}_sys.wav（マイクなし）"
  echo "  sys[$SYS_LABEL] (pid $SPID)  録音=$REC_ENGINE  出力=$OUT_DEV"
  echo "  🎤 自分のマイクは録らない（--no-mic）。「自分」の行はノートに入らない"
fi

# --- 会議名を残す ---
#   通話アプリの「ウィンドウ」メニューから会議名を読み（lib/meeting-title.sh）、<BASE>_title.txt に残す。
#   process-audio.sh がノートの見出しと文字起こしのファイル名に使う。取れなければファイルを作らず、
#   今まで通り要約から作ったタイトルになる。読むのに数秒かかることがあるので、録音を始めてから読む。
#   System Events を使うので Terminal に「アクセシビリティ」の権限が要る（無ければ 2 で返ってくる）。
#   何が読めてどう判断したかは MEETING_TITLE_LOG に残す（この Terminal の出力は保存されないため）。
#   見つからなかったときは、録音が続く間 lib/meeting-title-watch.sh が裏で読み直す
#   （入室前でウィンドウ名がまだ揃っていない、会議ウィンドウが開く途中、などに備える）。
if [ "$MEETING_TITLE" = "1" ]; then
  MT_DBG=$(mktemp "${TMPDIR:-/tmp}/rec-title-dbg.XXXXXX")
  MT=$("$LIB/meeting-title.sh" --debug 2>"$MT_DBG"); MT_RC=$?
  {
    echo "===== $(date '+%F %T') 録音開始 $BASE ====="
    cat "$MT_DBG"
  } >> "$MEETING_TITLE_LOG"
  rm -f "$MT_DBG"
  case "$MT_RC" in
    0) printf '%s\n' "$MT" > "${BASE}_title.txt"; echo "  会議名: $MT"
       echo "結果: 取れた「${MT}」" >> "$MEETING_TITLE_LOG" ;;
    2) echo "  会議名: 読めませんでした（Terminal にアクセシビリティの権限が要ります。要約からタイトルを作ります）"
       echo "結果: 読めない（アクセシビリティの権限）" >> "$MEETING_TITLE_LOG" ;;
    *) echo "  会議名: まだ見つかりません。録音中 ${MEETING_TITLE_RETRY_SEC} 秒おきに読み直します（取れなければ要約から作ります）"
       echo "結果: 見つからない → 録音中に読み直す" >> "$MEETING_TITLE_LOG"
       detach "$LIB/meeting-title-watch.sh" "$BASE" </dev/null >>"$MEETING_TITLE_LOG" 2>&1 & ;;
  esac
fi

# --- 画面のスクショ ---
#   スクショが ON（メニューの「📸 画面のスクショ」、印は SHOTS_FLAG）なら、録音が続く間 lib/rec-shots.sh が
#   手前のウィンドウ（SHOT_TARGET）を SHOT_INTERVAL 秒おきに撮り、見た目が変わったものだけ ${BASE}_shots/ に残す。
#   process-audio.sh がノートに埋め込む。会議名の読み直しと同じく Terminal の中で切り離して動かすので、
#   「画面収録」の権限は Terminal に付ける。権限が無ければ 1 回通知して黙る（録音には影響しない）。
#   OFF のまま録音を始めても、録音中にメニューで ON にすれば SwiftBar がその場で監視を起こす。
"$LIB/rec-shots-start.sh" || true
