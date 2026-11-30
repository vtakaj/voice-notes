#!/bin/bash
# 録音中、画面に出た資料（スライド・画面共有）をスクショに残す監視。
#
# 【なぜ】文字起こしだけでは「このスライドのこの数値」のような、画面を見ながら話した中身が落ちる。
#   録音と一緒に画面も残し、process-audio.sh が画像の内容を LLM に説明させて要約に混ぜる。
#
# 【何を撮るか】SHOT_TARGET（config.sh）
#   meeting … 通話アプリ（AUTO_REC_APPS）の会議ウィンドウ 1 枚だけ（screencapture -l <CGWindowID>）。
#             ウィンドウ単位で撮るので、メニューバー（SwiftBar の 🔴 表示）も他のアプリも写らない。
#             画面共有された資料は会議ウィンドウの中に出るので、これで足りる。会議ウィンドウが無ければ撮らない。
#   front   … いちばん手前にある普通のウィンドウ 1 枚（screencapture -l）。Zoom や Meet など Teams 以外の会議や、
#             対面で自分の画面の資料を見せているとき用。アプリごとのウィンドウ名の規則に依存しない。
#             メニューバーは写らない。この録音用の Terminal ウィンドウだけは除く。
#   screen  … メインディスプレイ全体を撮り、メニューバーを切り落とす（front で足りないとき）。
#   手動（SHOT_NOW_FLAG が触られたとき＝SwiftBar の「📸 画面を撮る」）は、いま見ている画面を撮る
#   （screen と同じ。メニューバーは切り落とす）。
#
# 【いつ残すか】SHOT_INTERVAL 秒おきに撮り、前回残したものと見た目が変わったときだけ残す
#   （ffmpeg の ssim で比べ、SHOT_SIMILAR 以上似ていれば捨てる）。人の映像だけが動いても残らない。
#   手動は必ず残す。残す枚数は SHOT_MAX まで（自動ぶん。説明に回す LLM の時間を抑えるため）。
#
# 【どこに】<BASE>_shots/<録音開始からの秒数 5 桁>[m].png（m=手動）。例: 00754.png は 12:34 の画面。
#   process-audio.sh が、同じ時刻の文字起こしの間に [12:34 画面] として差し込む。
#
# 【権限】screencapture と、ウィンドウのタイトルを読む bin/win-list は「画面収録」の権限が要る
#   （システム設定 > プライバシーとセキュリティ > 画面収録 で「ターミナル」を ON）。
#   rec-start.sh から（Terminal の中で）切り離して起動されるので、責任プロセスは Terminal。
#   権限が無いと screencapture が「could not create image」で失敗し、タイトルは全部空になる。
#   その場合は 1 回だけ通知して、録音が終わるまで静かに待つ（録音には影響しない）。
#
# 【使い方】lib/rec-shots.sh <BASE>     BASE は $REC_DIR/YYYYmmdd-HHMMSS
#   録音が止まる（<BASE>_mic.wav / _sys.wav を書くプロセスが無くなる）と終わる。
#   経過は SHOTS_LOG に出る（rec-start.sh が stdout/stderr をそこへ向ける）。
#   試すだけなら（録音の有無を見ず 1 枚撮って終わる。権限と切り抜きの確認用）:
#     SHOTS_TEST=screen  lib/rec-shots.sh /tmp/test/20260101-000000   手動と同じ（画面全体、メニューバーを落とす）。1 でも同じ
#     SHOTS_TEST=front   lib/rec-shots.sh /tmp/test/20260101-000000   手前のウィンドウ
#     SHOTS_TEST=meeting lib/rec-shots.sh /tmp/test/20260101-000000   会議ウィンドウ
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

BASE="${1:?使い方: rec-shots.sh <BASE>}"
REC_ID=$(basename "$BASE")
SHOTS_DIR="${BASE}_shots"
INTERVAL="${SHOT_INTERVAL:-30}"
TEST="${SHOTS_TEST:-0}"

log() { echo "$(date '+%F %T') $*"; }
notify() { osascript -e "display notification \"$1\" with title \"📸 録音メモ\"" 2>/dev/null || true; }

START_EPOCH=$(date -j -f "%Y%m%d-%H%M%S" "$REC_ID" "+%s" 2>/dev/null) || START_EPOCH=$(date +%s)

# --- ウィンドウ一覧を出す補助プログラム（bin/win-list）を用意する ---
#   無いか、ソースより古ければ作り直す（rec-audio / speech-ja と同じ流儀）。
WIN_BIN="${WIN_BIN:-$ROOT/bin/win-list}"
WIN_SRC="$LIB/win-list.swift"
if [ ! -x "$WIN_BIN" ] || [ "$WIN_SRC" -nt "$WIN_BIN" ]; then
  log "ウィンドウ一覧プログラムをビルド中…"
  if swiftc -O -o "$WIN_BIN.tmp" "$WIN_SRC" >/tmp/rec-winlist-build.log 2>&1 && mv "$WIN_BIN.tmp" "$WIN_BIN"; then
    log "  完了: $WIN_BIN"
  else
    rm -f "$WIN_BIN.tmp"
    log "⚠ ビルドに失敗（/tmp/rec-winlist-build.log）。ウィンドウは探せないので SHOT_TARGET=screen として動く"
    case "$SHOT_TARGET" in meeting|front) SHOT_TARGET=screen ;; esac
  fi
fi

# 同じ録音の監視が既に動いていれば引き下がる（録音開始時と、メニューで ON にしたときの起動が重なることがある）
OLD_PID="$(cat "$SHOTS_PID" 2>/dev/null)"
if [ -n "$OLD_PID" ] && [ "$OLD_PID" != "$$" ] && kill -0 "$OLD_PID" 2>/dev/null \
   && ps -o command= -p "$OLD_PID" 2>/dev/null | grep -q 'rec-shots\.sh'; then
  log "監視は既に動いている (pid $OLD_PID)。こちらは終わる"; exit 0
fi
mkdir -p "$SHOTS_DIR"
echo $$ > "$SHOTS_PID"
# 終わるとき、PID ファイルが自分のものなら消す。起こそうとした印（rec-shots-start.sh）も消す
cleanup() {
  [ "$(cat "$SHOTS_PID" 2>/dev/null)" = "$$" ] && rm -f "$SHOTS_PID"
  rm -f "$SHOTS_DIR/cap-tmp.png" "$SHOTS_DIR/cap-tmp.png.crop.png" "/tmp/rec-shots-started-$REC_ID"
}
trap cleanup EXIT

# 録音がまだ続いているか（rec-audio / ffmpeg は出力 wav のパスを引数に持つ）
recording() {
  [ "$TEST" != "0" ] && return 0
  pgrep -f "${BASE}_(mic|sys)\.wav" >/dev/null 2>&1
}

# 通話アプリの pid（bundle id から）。複数のアプリが対象なら、動いているものを全部
app_pids() {
  local bid p
  for bid in $AUTO_REC_APPS; do
    p=$(/usr/bin/lsappinfo info -only pid -app "$bid" 2>/dev/null | sed -nE 's/.*= *([0-9]+).*/\1/p')
    [ -n "$p" ] && echo "$p"
  done
}

# 会議に入る前の「会議への参加 | 」のような前置きを落とし、後ろ 2 つ（組織名・アカウント）も落として会議名にする
# （lib/meeting-title.sh と同じ規則）
window_name() {
  local name="$1" pfx
  [[ "$name" == *" | "*" | "* ]] || { printf '%s' "$name"; return; }
  name="${name% | *}"; name="${name% | *}"
  for pfx in $TEAMS_TITLE_PREFIXES; do
    [[ "$name" == "$pfx | "* ]] && name="${name#"$pfx | "}"
  done
  printf '%s' "$name"
}

# 会議ウィンドウの CGWindowID を 1 つ出す。無ければ 1、タイトルが読めなければ 2 で返す。
#   どれが会議ウィンドウかの判断は lib/meeting-title.sh の pick（メイン画面を除き、手前を採る）に任せる。
#   win-list の出力は手前から順なので、先頭を「手前（m）」の印で渡す。
MEETING_WID=""; MEETING_TITLE_SEEN=""
meeting_window() {
  local pids wins list name wid title
  pids=$(app_pids | tr '\n' ' ')
  [ -n "$pids" ] || return 1
  wins=$("$WIN_BIN" 2>/dev/null | awk -F'\t' -v pids=" $pids " '$4==0 && $7>=300 && $8>=200 && index(pids, " "$2" ")')
  [ -n "$wins" ] || return 1
  list=$(printf '%s\n' "$wins" | awk -F'\t' '$9!="" { print (NR==1 ? "m" : "-") "\t" $9 }')
  [ -n "$list" ] || return 2            # ウィンドウはあるのにタイトルが全部空＝画面収録の権限が無い
  name=$(MEETING_TITLE_INPUT=<(printf '%s\n' "$list") "$LIB/meeting-title.sh") || return 1
  while IFS=$'\t' read -r wid _ _ _ _ _ _ _ title _; do
    [ "$(window_name "$title")" = "$name" ] || continue
    MEETING_WID="$wid"
    if [ "$MEETING_TITLE_SEEN" != "$title" ]; then log "会議ウィンドウ: id=${wid}「${title}」"; MEETING_TITLE_SEEN="$title"; fi
    return 0
  done <<< "$wins"
  return 1
}

# メインディスプレイの上端からメニューバー（ノッチ込み）を切り落とす。画像はピクセル、画面はポイントなので倍率を掛ける
crop_menubar() { # png
  local line mb_pt scr_w px_w px_h scale mb_px
  line=$("$WIN_BIN" --screens 2>/dev/null | awk -F'\t' '$7==1' | head -1)
  [ -n "$line" ] || return 0
  scr_w=$(cut -f4 <<< "$line"); mb_pt=$(cut -f6 <<< "$line")
  px_w=$(sips -g pixelWidth "$1" 2>/dev/null | awk '/pixelWidth/{print $2}')
  px_h=$(sips -g pixelHeight "$1" 2>/dev/null | awk '/pixelHeight/{print $2}')
  [ -n "$px_w" ] && [ -n "$px_h" ] && [ "$scr_w" -gt 0 ] || return 0
  scale=$(( px_w / scr_w )); [ "$scale" -lt 1 ] && scale=1
  mb_px=$(( mb_pt * scale ))
  [ "$mb_px" -gt 0 ] && [ "$mb_px" -lt "$px_h" ] || return 0
  # 切り抜きは ffmpeg で行う。sips の -c/--cropOffset は試した限り何も切らずに返ってきた（macOS 26.6）
  if ffmpeg -y -hide_banner -loglevel error -i "$1" -vf "crop=${px_w}:$((px_h - mb_px)):0:${mb_px}" "$1.crop.png" 2>/dev/null \
     && [ -s "$1.crop.png" ]; then
    mv -f "$1.crop.png" "$1"
  else
    rm -f "$1.crop.png"
  fi
}

PERM_WARNED=0
perm_warn() {
  [ "$PERM_WARNED" -eq 1 ] && return
  PERM_WARNED=1
  log "⚠ 画面を撮れない。この監視を動かしているアプリ（ふだんは Terminal）に「画面収録」の権限が要る（システム設定 > プライバシーとセキュリティ > 画面収録）。録音はそのまま続く"
  notify "画面を撮れません。Terminal に「画面収録」の権限を付けてください（録音は続いています）"
}

# いちばん手前のウィンドウの CGWindowID を 1 つ出す。無ければ 1。
#   手前のアプリは lsappinfo front（LaunchServices が見ている最前面のアプリ）で決め、そのアプリのウィンドウのうち
#   win-list で先頭（手前）にある layer 0・ある程度の大きさのものを採る。win-list の並び順だけで決めないのは、
#   別の Space にあるウィンドウが混ざると「表示中」の印が当てにならなかったため（実測: Chrome が最前面なのに
#   Finder が先頭に来た）。録音用の Terminal ウィンドウ（rec-start-term.sh が「🎙 voice-notes 録音」と名付ける）は、
#   録音開始の直後に手前に居るだけなので除く。
FRONT_WID=""; FRONT_SEEN=""
front_window() {
  local asn pid line wid owner title
  asn=$(/usr/bin/lsappinfo front 2>/dev/null); [ -n "$asn" ] || return 1
  pid=$(/usr/bin/lsappinfo info -only pid "$asn" 2>/dev/null | sed -nE 's/.*= *([0-9]+).*/\1/p')
  [ -n "$pid" ] || return 1
  line=$("$WIN_BIN" 2>/dev/null | awk -F'\t' -v pid="$pid" \
    '$2==pid && $4==0 && $7>=300 && $8>=200 && index($9, "voice-notes 録音")==0 { if ($10==1) { print; exit } else if (!b) b=$0 } END { if (b) print b }' | head -1)
  [ -n "$line" ] || return 1
  wid=$(cut -f1 <<< "$line"); owner=$(cut -f3 <<< "$line"); title=$(cut -f9 <<< "$line")
  FRONT_WID="$wid"
  if [ "$FRONT_SEEN" != "$wid" ]; then log "手前のウィンドウ: id=$wid [$owner]「${title}」"; FRONT_SEEN="$wid"; fi
  return 0
}

# 1 枚撮って $1 に書く。0=撮れた 1=対象が無い（会議ウィンドウが無い） 2=権限が無い
capture() { # out.png 種類(meeting|front|screen)
  local out="$1" kind="$2" err rc wid
  if [ "$kind" = "meeting" ] || [ "$kind" = "front" ]; then
    if [ "$kind" = "meeting" ]; then
      meeting_window; rc=$?
      case "$rc" in
        1) return 1 ;;
        2) perm_warn; return 2 ;;
      esac
      wid="$MEETING_WID"
    else
      front_window || return 1
      wid="$FRONT_WID"
    fi
    err=$(screencapture -x -o -t png -l "$wid" "$out" 2>&1); rc=$?
  else
    err=$(screencapture -x -m -t png "$out" 2>&1); rc=$?
    [ "$rc" -eq 0 ] && [ -s "$out" ] && crop_menubar "$out"
  fi
  if [ "$rc" -ne 0 ] || [ ! -s "$out" ]; then
    case "$err" in *"could not create image"*) perm_warn; return 2 ;; esac
    log "⚠ screencapture が失敗 (rc=$rc): $err"
    return 2
  fi
  return 0
}

# 2 枚の見た目の近さ（SSIM、0〜1）。大きさが違っても比べられるよう、同じ小さな絵に縮めてから比べる
similarity() { # a.png b.png
  ffmpeg -hide_banner -loglevel error -i "$1" -i "$2" \
    -filter_complex "[0:v]scale=256:144:flags=area,format=gray[a];[1:v]scale=256:144:flags=area,format=gray[b];[a][b]ssim=stats_file=-" \
    -f null - 2>/dev/null | sed -nE 's/.*All:([0-9.]+).*/\1/p' | head -1
}

mmss() { printf '%02d:%02d' $(( $1 / 60 )) $(( $1 % 60 )); }

if [ "$TEST" != "0" ]; then
  log "===== テスト（SHOTS_TEST=${TEST}）: 1 枚撮って終わる。実行したアプリ: $(/usr/bin/lsappinfo info -only name "$(/usr/bin/lsappinfo front 2>/dev/null)" 2>/dev/null | sed -nE 's/.*="(.*)".*/\1/p') ====="
else
  log "===== 監視開始 $REC_ID 対象=$SHOT_TARGET 間隔=${INTERVAL}s 類似度=$SHOT_SIMILAR 上限=$SHOT_MAX ====="
fi
rm -f "$SHOT_NOW_FLAG"
LAST=""                 # 最後に残した画像（自動の比較相手）
N_AUTO=0; MAX_WARNED=0; NO_WIN_LOGGED=0
tick=0
sleep 2
while recording; do
  if [ "$TEST" != "0" ]; then
    case "$TEST" in front|meeting) manual=0; auto=1; SHOT_TARGET="$TEST" ;; *) manual=1; auto=0 ;; esac
  else
    sleep 1; tick=$((tick + 1))
    manual=0; auto=0
    if [ -f "$SHOT_NOW_FLAG" ]; then rm -f "$SHOT_NOW_FLAG"; manual=1; fi
    if [ "$INTERVAL" -gt 0 ] 2>/dev/null && { [ "$tick" -eq 10 ] || [ $((tick % INTERVAL)) -eq 0 ]; }; then auto=1; fi
    [ "$manual" -eq 1 ] || [ "$auto" -eq 1 ] || continue
  fi
  now=$(date +%s); el=$((now - START_EPOCH)); [ "$el" -lt 0 ] && el=0
  CAP="$SHOTS_DIR/cap-tmp.png"; rm -f "$CAP"

  if [ "$manual" -eq 1 ]; then
    # 手動＝いま見ている画面。メニューバーは落とす
    if capture "$CAP" screen; then
      name=$(printf '%05dm.png' "$el"); mv "$CAP" "$SHOTS_DIR/$name"; LAST="$SHOTS_DIR/$name"
      log "手動 $(mmss "$el") → $name"
      notify "$(mmss "$el") の画面を残しました"
    else
      notify "画面を撮れませんでした（$SHOTS_LOG を参照）"
    fi
    [ "$TEST" != "0" ] && break
    continue
  fi

  # 自動
  if [ "$N_AUTO" -ge "$SHOT_MAX" ]; then
    [ "$MAX_WARNED" -eq 0 ] && { log "上限 ${SHOT_MAX} 枚に達したので自動では撮らない（手動は残す）"; MAX_WARNED=1; }
    continue
  fi
  capture "$CAP" "$SHOT_TARGET"; rc=$?
  if [ "$rc" -eq 1 ]; then
    [ "$NO_WIN_LOGGED" -eq 0 ] && { log "撮る対象のウィンドウが無い（見つかるまで ${INTERVAL}s おきに探す）"; NO_WIN_LOGGED=1; }
    [ "$TEST" != "0" ] && break
    continue
  fi
  [ "$rc" -eq 0 ] || { [ "$TEST" != "0" ] && break; continue; }
  NO_WIN_LOGGED=0
  if [ -n "$LAST" ] && [ -f "$LAST" ]; then
    sim=$(similarity "$LAST" "$CAP")
    if [ -n "$sim" ] && awk "BEGIN{exit !($sim >= $SHOT_SIMILAR)}"; then
      rm -f "$CAP"; continue              # 前回と同じ画面
    fi
  else
    sim="-"
  fi
  name=$(printf '%05d.png' "$el"); mv "$CAP" "$SHOTS_DIR/$name"; LAST="$SHOTS_DIR/$name"
  N_AUTO=$((N_AUTO + 1))
  log "自動 $(mmss "$el") → ${name}（前回との類似度 ${sim}、${N_AUTO}枚目）"
  [ "$TEST" != "0" ] && break
done
n=$(ls "$SHOTS_DIR"/*.png 2>/dev/null | wc -l | tr -d ' ')
if [ "$TEST" != "0" ]; then log "テスト終了。撮れた画面 ${n} 枚 → $SHOTS_DIR"
else log "録音が止まったので終わる。残した画面 ${n} 枚（自動 ${N_AUTO}）"; fi
