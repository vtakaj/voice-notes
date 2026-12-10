#!/bin/bash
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

WIN_BIN="${WIN_BIN:-$ROOT/bin/win-list}"
WIN_SRC="$LIB/win-list.swift"
WIN_OK=1
if [ ! -x "$WIN_BIN" ] || [ "$WIN_SRC" -nt "$WIN_BIN" ]; then
  log "ウィンドウ一覧プログラムをビルド中…"
  if swiftc -O -o "$WIN_BIN.tmp" "$WIN_SRC" >/tmp/rec-winlist-build.log 2>&1 && mv "$WIN_BIN.tmp" "$WIN_BIN"; then
    log "  完了: $WIN_BIN"
  else
    command rm -f "$WIN_BIN.tmp"
    log "⚠ ビルドに失敗（/tmp/rec-winlist-build.log）。ウィンドウは探せないので SHOT_TARGET=screen として動く"
    WIN_OK=0
    case "$SHOT_TARGET" in meeting|front|window) SHOT_TARGET=screen ;; esac
  fi
fi

target_desc() {
  case "$SHOT_TARGET" in
    window) printf 'window [%s]「%s」(id=%s)' "$SHOT_WINDOW_APP" "$SHOT_WINDOW_TITLE" "$SHOT_WINDOW_ID" ;;
    *)      printf '%s' "$SHOT_TARGET" ;;
  esac
}

reload_target() {
  local t a ti id
  t=$(vn_config_get SHOT_TARGET 2>/dev/null) || t="$SHOT_TARGET"
  a=$(vn_config_get SHOT_WINDOW_APP 2>/dev/null) || a="$SHOT_WINDOW_APP"
  ti=$(vn_config_get SHOT_WINDOW_TITLE 2>/dev/null) || ti="$SHOT_WINDOW_TITLE"
  id=$(vn_config_get SHOT_WINDOW_ID 2>/dev/null) || id="$SHOT_WINDOW_ID"
  [ "$WIN_OK" -eq 1 ] || case "$t" in meeting|front|window) t=screen ;; esac
  [ "$t|$a|$ti|$id" = "$SHOT_TARGET|$SHOT_WINDOW_APP|$SHOT_WINDOW_TITLE|$SHOT_WINDOW_ID" ] && return 0
  export SHOT_TARGET="$t" SHOT_WINDOW_APP="$a" SHOT_WINDOW_TITLE="$ti" SHOT_WINDOW_ID="$id"
  TARGET_SEEN=""; NO_WIN_LOGGED=0
  log "対象を変更 → $(target_desc)（設定が変わった）"
}

OLD_PID="$(cat "$SHOTS_PID" 2>/dev/null)"
if [ -n "$OLD_PID" ] && [ "$OLD_PID" != "$$" ] && kill -0 "$OLD_PID" 2>/dev/null \
   && ps -o command= -p "$OLD_PID" 2>/dev/null | grep -q 'rec-shots\.sh'; then
  log "監視は既に動いている (pid $OLD_PID)。こちらは終わる"; exit 0
fi
mkdir -p "$SHOTS_DIR"
echo $$ > "$SHOTS_PID"
cleanup() {
  [ "$(cat "$SHOTS_PID" 2>/dev/null)" = "$$" ] && command rm -f "$SHOTS_PID"
  command rm -f "$SHOTS_DIR/cap-tmp.png" "$SHOTS_DIR/cap-tmp.png.crop.png" "/tmp/rec-shots-started-$REC_ID"
  rmdir "$SHOTS_PID.lock-$REC_ID" 2>/dev/null
}
trap cleanup EXIT

recording() {
  [ "$TEST" != "0" ] && return 0
  pgrep -f "${BASE}_(mic|sys)\.wav" >/dev/null 2>&1
}

app_pids() {
  local bid p
  for bid in $AUTO_REC_APPS; do
    p=$(/usr/bin/lsappinfo info -only pid -app "$bid" 2>/dev/null | sed -nE 's/.*= *([0-9]+).*/\1/p')
    [ -n "$p" ] && echo "$p"
  done
}

window_name() {
  local name="$1" pfx
  [[ "$name" == *" | "*" | "* ]] || { printf '%s' "$name"; return; }
  name="${name% | *}"; name="${name% | *}"
  for pfx in $TEAMS_TITLE_PREFIXES; do
    [[ "$name" == "$pfx | "* ]] && name="${name#"$pfx | "}"
  done
  printf '%s' "$name"
}

MEETING_WID=""; MEETING_TITLE_SEEN=""
meeting_window() {
  local pids wins list name wid title
  pids=$(app_pids | tr '\n' ' ')
  [ -n "$pids" ] || return 1
  wins=$("$WIN_BIN" 2>/dev/null | awk -F'\t' -v pids=" $pids " '$4==0 && $7>=300 && $8>=200 && index(pids, " "$2" ")')
  [ -n "$wins" ] || return 1
  list=$(printf '%s\n' "$wins" | awk -F'\t' '$9!="" { print (NR==1 ? "m" : "-") "\t" $9 }')
  [ -n "$list" ] || return 2
  name=$(MEETING_TITLE_INPUT=<(printf '%s\n' "$list") "$LIB/meeting-title.sh") || return 1
  while IFS=$'\t' read -r wid _ _ _ _ _ _ _ title _; do
    [ "$(window_name "$title")" = "$name" ] || continue
    MEETING_WID="$wid"
    if [ "$MEETING_TITLE_SEEN" != "$title" ]; then log "会議ウィンドウ: id=${wid}「${title}」"; MEETING_TITLE_SEEN="$title"; fi
    return 0
  done <<< "$wins"
  return 1
}

crop_menubar() {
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
  if ffmpeg -y -hide_banner -loglevel error -i "$1" -vf "crop=${px_w}:$((px_h - mb_px)):0:${mb_px}" "$1.crop.png" 2>/dev/null \
     && [ -s "$1.crop.png" ]; then
    mv -f "$1.crop.png" "$1"
  else
    command rm -f "$1.crop.png"
  fi
}

PERM_WARNED=0
perm_warn() {
  [ "$PERM_WARNED" -eq 1 ] && return
  PERM_WARNED=1
  [ "$WIN_OK" -eq 1 ] && "$WIN_BIN" --request-access screen >/dev/null 2>&1
  log "⚠ 画面を撮れない。この監視を動かしているアプリ（$(vn_perm_app)）に「画面収録」の権限が要る（システム設定 > プライバシーとセキュリティ > 画面収録。一覧に載せた）。録音はそのまま続く"
  notify "画面を撮れません。$(vn_perm_app) に「画面収録」の権限を付けてください（録音は続いています）"
}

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

TARGET_WID=""; TARGET_SEEN=""
target_window() {
  local wins line how owner title
  wins=$("$WIN_BIN" 2>/dev/null | awk -F'\t' '$4==0 && $7>=300 && $8>=200 && index($9, "voice-notes 録音")==0')
  [ -n "$wins" ] || return 1
  line=""; how="選んだまま"
  [ -n "$SHOT_WINDOW_ID" ] && line=$(awk -F'\t' \
    '$1==ENVIRON["SHOT_WINDOW_ID"] && (ENVIRON["SHOT_WINDOW_APP"]=="" || $3==ENVIRON["SHOT_WINDOW_APP"])' <<< "$wins" | head -1)
  if [ -z "$line" ] && [ -n "$SHOT_WINDOW_APP" ]; then
    how="同じ名前"
    [ -n "$SHOT_WINDOW_TITLE" ] && line=$(awk -F'\t' \
      '$3==ENVIRON["SHOT_WINDOW_APP"] && $9==ENVIRON["SHOT_WINDOW_TITLE"] { if ($10==1) { print; exit } else if (!b) b=$0 } END { if (b) print b }' <<< "$wins" | head -1)
    if [ -z "$line" ]; then
      how="同じアプリ"
      line=$(awk -F'\t' \
        '$3==ENVIRON["SHOT_WINDOW_APP"] { if ($10==1) { print; exit } else if (!b) b=$0 } END { if (b) print b }' <<< "$wins" | head -1)
    fi
  fi
  [ -n "$line" ] || return 1
  TARGET_WID=$(cut -f1 <<< "$line")
  if [ "$TARGET_SEEN" != "$TARGET_WID" ]; then
    owner=$(cut -f3 <<< "$line"); title=$(cut -f9 <<< "$line")
    log "選んだウィンドウ（${how}）: id=${TARGET_WID} [${owner}]「${title}」"
    TARGET_SEEN="$TARGET_WID"
  fi
  return 0
}

capture() {
  local out="$1" kind="$2" err rc wid
  if [ "$kind" = "meeting" ] || [ "$kind" = "front" ] || [ "$kind" = "window" ]; then
    case "$kind" in
      meeting)
        meeting_window; rc=$?
        case "$rc" in
          1) return 1 ;;
          2) perm_warn; return 2 ;;
        esac
        wid="$MEETING_WID" ;;
      front)
        front_window || return 1
        wid="$FRONT_WID" ;;
      window)
        target_window || return 1
        wid="$TARGET_WID" ;;
    esac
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

similarity() {
  ffmpeg -hide_banner -loglevel error -i "$1" -i "$2" \
    -filter_complex "[0:v]scale=256:144:flags=area,format=gray[a];[1:v]scale=256:144:flags=area,format=gray[b];[a][b]ssim=stats_file=-" \
    -f null - 2>/dev/null | sed -nE 's/.*All:([0-9.]+).*/\1/p' | head -1
}

mmss() { printf '%02d:%02d' $(( $1 / 60 )) $(( $1 % 60 )); }

if [ "$TEST" != "0" ]; then
  log "===== テスト（SHOTS_TEST=${TEST}）: 1 枚撮って終わる。実行したアプリ: $(/usr/bin/lsappinfo info -only name "$(/usr/bin/lsappinfo front 2>/dev/null)" 2>/dev/null | sed -nE 's/.*="(.*)".*/\1/p') ====="
else
  log "===== 監視開始 $REC_ID 対象=$(target_desc) 間隔=${INTERVAL}s 類似度=$SHOT_SIMILAR 上限=$SHOT_MAX ====="
fi
command rm -f "$SHOT_NOW_FLAG"
LAST=""
N_AUTO=0; MAX_WARNED=0; NO_WIN_LOGGED=0
tick=0
sleep 2
while recording; do
  if [ "$TEST" != "0" ]; then
    case "$TEST" in front|meeting|window) manual=0; auto=1; SHOT_TARGET="$TEST" ;; *) manual=1; auto=0 ;; esac
  else
    sleep 1; tick=$((tick + 1))
    manual=0; auto=0
    if [ -f "$SHOT_NOW_FLAG" ]; then command rm -f "$SHOT_NOW_FLAG"; manual=1; fi
    if [ "$INTERVAL" -gt 0 ] 2>/dev/null && { [ "$tick" -eq 10 ] || [ $((tick % INTERVAL)) -eq 0 ]; }; then auto=1; fi
    [ "$manual" -eq 1 ] || [ "$auto" -eq 1 ] || continue
  fi
  now=$(date +%s); el=$((now - START_EPOCH)); [ "$el" -lt 0 ] && el=0
  CAP="$SHOTS_DIR/cap-tmp.png"; command rm -f "$CAP"

  if [ "$manual" -eq 1 ]; then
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

  if [ "$N_AUTO" -ge "$SHOT_MAX" ]; then
    [ "$MAX_WARNED" -eq 0 ] && { log "上限 ${SHOT_MAX} 枚に達したので自動では撮らない（手動は残す）"; MAX_WARNED=1; }
    continue
  fi
  [ "$TEST" = "0" ] && reload_target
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
      command rm -f "$CAP"; continue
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
