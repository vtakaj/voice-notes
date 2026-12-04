#!/bin/bash
# 古い録音(wav)を消してディスクを空ける。
#
#   bin/cleanup-recordings.sh             消す
#   bin/cleanup-recordings.sh --dry-run   何を消すかを出すだけ（何も消さない）
#
# 消す基準（日数は config.sh）:
#   ・文字起こし済み（$VAULT/$NOTES_TRANSCRIPT_DIR/ に同じ日時のファイルがある）なら REC_KEEP_DAYS 日より前
#   ・文字起こしが無い（失敗した／無音で飛ばした）なら REC_KEEP_DAYS_UNPROCESSED 日より前
# 「いつの録音か」はファイル名(YYYYmmdd-HHMMSS)で見る。更新時刻だとコピーや処理し直しでずれるため。
# 対象は $REC_DIR 直下の YYYYmmdd-HHMMSS{,_mic,_sys,_clean}.wav と、その録音に付いた
# _out.txt / _title.txt / _shots/（録音中の画面のスクショ）だけ。
# ほかのサブフォルダや別名のファイル（手で置いた実験用など）には触らない。録音中のファイルも触らない。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

DRY=0
for a in "$@"; do
  case "$a" in
    -n|--dry-run) DRY=1 ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "不明な引数: ${a}（--dry-run / --help）" >&2; exit 2 ;;
  esac
done

if ! [ "$REC_KEEP_DAYS" -gt 0 ] 2>/dev/null; then
  echo "REC_KEEP_DAYS=$REC_KEEP_DAYS のため片付けはしません"; exit 0
fi
if [ ! -d "$REC_DIR" ]; then
  msg="$(date '+%-m/%-d %H:%M') 片付けせず（録音フォルダがまだ無い: ${REC_DIR}）"
  echo "$msg"; [ "$DRY" -eq 1 ] || { mkdir -p "$(dirname "$REC_CLEANUP_LAST")" 2>/dev/null; echo "$msg" > "$REC_CLEANUP_LAST" 2>/dev/null; }
  exit 0
fi
if [ -z "$VAULT" ]; then
  msg="$(date '+%-m/%-d %H:%M') 片付けせず（VAULT が未設定。voice-notes setup を実行してください）"
  echo "$msg"
  if [ "$DRY" -eq 0 ]; then
    mkdir -p "$(dirname "$REC_CLEANUP_LAST")" && printf '%s\n' "$msg" > "$REC_CLEANUP_LAST"
  fi
  exit 0
fi
[ "$REC_KEEP_DAYS_UNPROCESSED" -ge "$REC_KEEP_DAYS" ] 2>/dev/null || REC_KEEP_DAYS_UNPROCESSED="$REC_KEEP_DAYS"

NOW=$(date +%s)
LIMIT_DONE=$((NOW - REC_KEEP_DAYS * 86400))
LIMIT_UNPROC=$((NOW - REC_KEEP_DAYS_UNPROCESSED * 86400))
TR_DIR="$VAULT/$NOTES_TRANSCRIPT_DIR"
CURRENT="$(cat /tmp/rec-current 2>/dev/null)"

mkdir -p "$(dirname "$REC_CLEANUP_LOG")" "$(dirname "$REC_CLEANUP_LAST")"
[ "$DRY" -eq 0 ] && : > "$REC_CLEANUP_LAST"

log() { [ "$DRY" -eq 0 ] && echo "$(date '+%F %T') $*" >> "$REC_CLEANUP_LOG"; echo "$*"; }
mb()  { awk -v b="$1" 'BEGIN{ if (b>=1073741824) printf "%.1fGB", b/1073741824; else printf "%dMB", b/1048576 }'; }

[ "$DRY" -eq 1 ] && echo "（dry-run: 何も消しません）"
n_del=0; b_del=0; n_hold=0
for f in "$REC_DIR"/*.wav; do
  [ -f "$f" ] || continue
  name=$(basename "$f")
  [[ "$name" =~ ^([0-9]{8}-[0-9]{6})(_mic|_sys|_clean)?\.wav$ ]] || continue
  id="${BASH_REMATCH[1]}"
  [ -n "$CURRENT" ] && [ "$(basename "$CURRENT")" = "$id" ] && continue
  rec=$(date -j -f "%Y%m%d-%H%M%S" "$id" "+%s" 2>/dev/null) || continue
  key=$(date -r "$rec" "+%Y-%m-%d_%H%M")
  done=0; for t in "$TR_DIR/${key}"_*.md; do [ -e "$t" ] && { done=1; break; }; done
  [ "$done" -eq 0 ] && grep -q "^${id}	" "$VN_CONFIG_DIR/processed.tsv" 2>/dev/null && done=1
  if [ "$done" -eq 1 ]; then
    limit=$LIMIT_DONE; why="文字起こし済み・${REC_KEEP_DAYS}日より前"
  else
    limit=$LIMIT_UNPROC; why="文字起こし無し・${REC_KEEP_DAYS_UNPROCESSED}日より前"
    if [ "$rec" -lt "$LIMIT_DONE" ]; then
      n_hold=$((n_hold + 1)); echo "保留 ${name}（文字起こしが見当たらない。${REC_KEEP_DAYS_UNPROCESSED}日まで残す）"
    fi
  fi
  [ "$rec" -lt "$limit" ] || continue
  size=$(stat -f %z "$f" 2>/dev/null || echo 0)
  if [ "$DRY" -eq 0 ]; then
    command rm -f "$f" || { log "失敗 $name を消せませんでした"; continue; }
    command rm -f "$REC_DIR/${id}_out.txt"
    command rm -f "$REC_DIR/${id}_title.txt"
    [ -d "$REC_DIR/${id}_shots" ] && command rm -rf "$REC_DIR/${id}_shots"
  fi
  log "削除 $name $(mb "$size")（${why}）"
  n_del=$((n_del + 1)); b_del=$((b_del + size))
done

left_b=$(du -sk "$REC_DIR" 2>/dev/null | awk '{print $1*1024}')
left_n=$(ls "$REC_DIR"/*.wav 2>/dev/null | wc -l | tr -d ' ')
SUMMARY="$(date '+%-m/%-d %H:%M') 削除 ${n_del}件($(mb "$b_del")) → 残り ${left_n}本($(mb "${left_b:-0}"))"
[ "$n_hold" -gt 0 ] && SUMMARY="$SUMMARY 保留 ${n_hold}件"
if [ "$DRY" -eq 1 ]; then
  echo "（dry-run）消す予定 ${n_del}件($(mb "$b_del"))。いま ${left_n}本($(mb "${left_b:-0}"))"
else
  echo "$SUMMARY"
  [ "$n_del" -gt 0 ] && echo "$(date '+%F %T') $SUMMARY" >> "$REC_CLEANUP_LOG"
  printf '%s\n' "$SUMMARY" > "$REC_CLEANUP_LAST"
fi
