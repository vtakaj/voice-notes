#!/bin/bash
set -e
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

notify() { osascript -e "display notification \"$1\" with title \"🎙 録音メモ\"" 2>/dev/null || true; }

if [ -z "$VAULT" ]; then
  notify "ノートの保存先が未設定です。voice-notes setup で設定してください"
  echo "録音ファイルは残っています: $1" >&2
fi
if type vn_require_vault >/dev/null 2>&1; then
  vn_require_vault
elif [ -z "$VAULT" ]; then
  echo "ノートの保存先（VAULT）が設定されていません。voice-notes setup を実行してください" >&2
  exit 1
fi

ARG="$1"

LOCK="${REC_PROCESS_LOCK:-/tmp/rec-process.lock}"
LOCK_WAIT_MAX="${LOCK_WAIT_MAX:-5400}"
waited=0
while ! mkdir "$LOCK" 2>/dev/null; do
  owner=$(cat "$LOCK/pid" 2>/dev/null)
  if [ -z "$owner" ] || ! kill -0 "$owner" 2>/dev/null; then
    echo "前の処理の印が残っていた（pid ${owner:-不明}、終了済み）。引き取ります"
    command rm -f "$LOCK/pid"; rmdir "$LOCK" 2>/dev/null; continue
  fi
  if [ "$waited" -eq 0 ]; then echo "⏳ 前の処理（pid ${owner}）が終わるのを待ちます…"; fi
  sleep 5; waited=$((waited + 5))
  if [ "$waited" -ge "$LOCK_WAIT_MAX" ]; then echo "⚠ ${LOCK_WAIT_MAX}秒待っても終わらないため、待たずに進みます"; break; fi
done
echo $$ > "$LOCK/pid" 2>/dev/null || true
trap 'rm -f "$LOCK/pid"; rmdir "$LOCK" 2>/dev/null' EXIT
[ "$waited" -gt 0 ] && echo "   待ち時間 ${waited}秒"
NOTES_DAILY_DIR="${NOTES_DAILY_DIR:-daily_notes}"
NOTES_MEETING_DIR="${NOTES_MEETING_DIR:-meetings}"
NOTES_TRANSCRIPT_DIR="${NOTES_TRANSCRIPT_DIR:-transcripts}"
export NOTES_DAILY_DIR NOTES_MEETING_DIR NOTES_TRANSCRIPT_DIR
export OUTPUT_TARGET="${OUTPUT_TARGET:-obsidian}" OUTPUT_LAYOUT="${OUTPUT_LAYOUT:-daily}" OUTPUT_TRANSCRIPT="${OUTPUT_TRANSCRIPT:-1}"
DAILY_DIR="$VAULT/$NOTES_DAILY_DIR"
REC_ID=$(basename "${ARG%.wav}")
DATE=""
if [[ "$REC_ID" =~ ^[0-9]{8}-[0-9]{6}$ ]]; then
  DATE=$(date -j -f "%Y%m%d-%H%M%S" "$REC_ID" "+%Y-%m-%d" 2>/dev/null || true)
fi
[ -z "$DATE" ] && DATE=$(date +%Y-%m-%d)
TIME=$(date +%H:%M)
if [ "$OUTPUT_LAYOUT" = "meeting" ]; then
  echo "追記先: $VAULT/$NOTES_MEETING_DIR/（会議ごとに 1 ファイル）"
else
  echo "追記先: $DAILY_DIR/$DATE.md"
fi

ADECLICK="${ADECLICK:-1}"
if [ "$ADECLICK" = "1" ]; then DECLICK_F=",adeclick"; else DECLICK_F=""; fi
echo "adeclick(クリック除去): $([ "$ADECLICK" = "1" ] && echo ON || echo OFF)"

VAD="${VAD:-0}"
VAD_ARGS=()
if [ "$VAD" = "1" ] && [ -f "$VAD_MODEL" ]; then
  VAD_ARGS=(--vad --vad-model "$VAD_MODEL")
  echo "VAD(無音スキップ): ON"
elif [ "$VAD" = "1" ]; then
  echo "VAD(無音スキップ): OFF（モデル未検出: ${VAD_MODEL}）"
else
  echo "VAD(無音スキップ): OFF"
fi

strip_ansi() { sed -E $'s/\x1b\\[[0-9;?]*[A-Za-z]//g; s/\r//g'; }

peak_db() {
  ffmpeg -hide_banner -i "$1" -af volumedetect -f null - 2>&1 \
    | grep max_volume | sed -E 's/.*max_volume: *([-0-9.]+).*/\1/'
}
is_silent() {
  local p; p=$(peak_db "$1")
  [ -z "$p" ] && return 0
  awk "BEGIN{exit !($p < -50)}"
}
preprocess() {
  ffmpeg -y -hide_banner -loglevel error -i "$1" -af "alimiter=limit=0.95${DECLICK_F}" -ac 1 -ar 16000 "$2"
}
WPROMPT="${WPROMPT:-0}"
PROMPT_FILE="${VN_USER_DATA:-${VN_CONFIG_DIR:-$HOME/.config/voice-notes}}/whisper-prompt.txt"
[ -s "$PROMPT_FILE" ] || [ ! -s "$DATA/whisper-prompt.txt" ] || PROMPT_FILE="$DATA/whisper-prompt.txt"
if [ "$WPROMPT" = "1" ] && [ -x "$LIB/build-whisper-prompt.sh" ]; then
  "$LIB/build-whisper-prompt.sh" >/dev/null || echo "⚠ 語彙プロンプトの生成に失敗（既存のものを使います）"
fi
WPROMPT_ARGS=()
if [ "$WPROMPT" = "1" ] && [ -s "$PROMPT_FILE" ]; then
  WPROMPT_ARGS=(--prompt "$(cat "$PROMPT_FILE")")
  echo "初期プロンプト(語彙ヒント): 使用"
else
  echo "初期プロンプト(語彙ヒント): 不使用（whisperの暴走を避けるため既定OFF）"
fi

ASR_FAIL_MSG="文字起こしに失敗しました。voice-notes doctor で確認してください（録音は残っています）"
asr_give_up() {
  echo "⚠ ${1}。whisper-cli も無いため、この録音の処理を止めます（macOS 26 以降が必要。録音ファイルは残っています: ${ARG}）"
  echo "   処理し直すとき: bin/process-audio.sh $ARG"
  notify "$ASR_FAIL_MSG"
  exit 1
}
ASR_BIN="${ASR_BIN:-$ROOT/bin/speech-ja}"
ASR_SRC="$LIB/speech-ja.swift"
if [ "$ASR_ENGINE" = "apple" ] && { [ ! -x "$ASR_BIN" ] || [ "$ASR_SRC" -nt "$ASR_BIN" ]; }; then
  echo "🔨 音声認識プログラムをビルド中…"
  if swiftc -O -parse-as-library -o "$ASR_BIN.tmp" "$ASR_SRC" >/tmp/rec-asr-build.log 2>&1 && mv "$ASR_BIN.tmp" "$ASR_BIN"; then
    echo "   完了: $ASR_BIN"
  else
    command rm -f "$ASR_BIN.tmp"
    if command -v whisper-cli >/dev/null 2>&1; then
      echo "⚠ ビルドに失敗しました（/tmp/rec-asr-build.log）。whisper で文字起こしします"
      ASR_ENGINE=whisper
    else
      asr_give_up "音声認識プログラムのビルドに失敗しました（/tmp/rec-asr-build.log）"
    fi
  fi
fi
LANG_LOG="${TMPDIR:-/tmp}/rec-lang.log"
detect_lang() {
  local title f
  DETECTED=""
  title=$(head -1 "${ARG}_title.txt" 2>/dev/null | tr -d '\r\n' || true)
  if DETECTED=$("$LIB/detect-lang.py" --stats --title "$title" 2>"$LANG_LOG"); then
    cat "$LANG_LOG"; return 0
  fi
  cat "$LANG_LOG"
  DETECTED=""
  [ "$ASR_ENGINE" = apple ] || return 0
  for f in "${ARG}_sys.wav" "${ARG}_mic.wav" "$ARG"; do
    [ -f "$f" ] && ! is_silent "$f" && break
    f=""
  done
  if [ -z "$f" ]; then DETECTED=ja; echo "言語: 判定できる音声が無いため ja"; return 0; fi
  if preprocess "$f" "${TMPDIR:-/tmp}/rec-lang.wav" \
     && ASR_LANG=ja "$ASR_BIN" "${TMPDIR:-/tmp}/rec-lang.wav" "${TMPDIR:-/tmp}/rec-lang.json" 2>/dev/null \
     && DETECTED=$("$LIB/detect-lang.py" --stats --json "${TMPDIR:-/tmp}/rec-lang.json" 2>"$LANG_LOG"); then
    cat "$LANG_LOG"
  else
    DETECTED=ja; echo "⚠ 言語の仮認識に失敗したため ja で進めます"
  fi
  return 0
}
if [ "$ASR_LANG" = auto ]; then
  detect_lang
  if [ -n "$DETECTED" ]; then
    export ASR_LANG="$DETECTED"
  else
    echo "言語: whisper の自動判定に任せる（-l auto）"
  fi
fi
if [ "${SUM_LANG:-}" = auto ] && [ "$ASR_LANG" != auto ]; then export SUM_LANG="$ASR_LANG"; fi
case "$ASR_ENGINE" in
  apple) echo "文字起こし: Apple の音声認識（speech-ja）、言語 $ASR_LANG" ;;
  *)     ASR_ENGINE=whisper; echo "文字起こし: whisper.cpp、言語 $ASR_LANG"
         if ! command -v whisper-cli >/dev/null 2>&1; then
           echo "⚠ ASR_ENGINE=whisper ですが whisper-cli が見つかりません（ASR_ENGINE=apple に戻すか、whisper-cpp を入れてください）"
           notify "$ASR_FAIL_MSG"
           exit 1
         fi ;;
esac

transcribe_json() {
  if [ "$ASR_ENGINE" = "apple" ]; then
    if "$ASR_BIN" "$1" "$2.json" 2>/tmp/rec-asr.log; then
      tail -1 /tmp/rec-asr.log | sed 's/^/  /'
      return 0
    fi
    if ! command -v whisper-cli >/dev/null 2>&1; then
      asr_give_up "Apple の音声認識に失敗しました: $(tail -1 /tmp/rec-asr.log)"
    fi
    echo "  ⚠ Apple の音声認識に失敗したため whisper で取り直します: $(tail -1 /tmp/rec-asr.log)"
  fi
  whisper-cli -m "$WHISPER_MODEL" -l "$ASR_LANG" -f "$1" -oj -of "$2" "${VAD_ARGS[@]}" "${WPROMPT_ARGS[@]}" \
    --no-speech-thold 0.6 --logprob-thold -1.0 --entropy-thold 2.4 >/dev/null 2>&1
}

MICF="${ARG}_mic.wav"; SYSF="${ARG}_sys.wav"
TRANSCRIPT=""

if [ -f "$MICF" ] || [ -f "$SYSF" ]; then
  SEG=/tmp/rec-seg.tsv; : > "$SEG"
  : > /tmp/rec-seg-mic.tsv; : > /tmp/rec-seg-sys.tsv
  USED=0
  # shellcheck disable=SC2034  # both are set by process_one's eval "SILENT_$KEY=1"; only SILENT_sys is read
  SILENT_mic=0; SILENT_sys=0

  process_one() {
    local SPK="$1" KEY="$2" F="$3"
    [ -f "$F" ] || { echo "・$SPK: 録音ファイルが無いので飛ばす（マイクなしで録音したとき等）"; return 0; }
    if is_silent "$F"; then echo "・$SPK: ほぼ無音のためスキップ"; eval "SILENT_$KEY=1"; return 0; fi
    echo "・$SPK: 文字起こし中…"
    local CLEAN="/tmp/rec-clean-$KEY.wav" PFX="/tmp/rec-tr-$KEY"
    preprocess "$F" "$CLEAN"
    transcribe_json "$CLEAN" "$PFX"
    if [ "${SUM_LANG:-}" = auto ]; then
      local L; L=$(jq -r '.result.language // empty' "$PFX.json" 2>/dev/null || true)
      if [ -n "$L" ]; then export SUM_LANG="$L"; echo "  言語: whisper の判定は $L（要約もこの言語で）"; fi
    fi
    jq -r --arg spk "$SPK" \
      '.transcription[] | "\(.offsets.from)\t\($spk)\t\(.text|gsub("^\\s+|\\s+$";""))\t\(.offsets.to)"' \
      "$PFX.json" \
      | awk -F'\t' 'NF>=3 && $3!=""' \
      | awk -F'\t' '{ k=$3; gsub(/[ 　、。,.!?！？]/,"",k); if (k!=prev) print; prev=k }' \
      > "/tmp/rec-seg-$KEY.tsv"
    local RAW KEPT
    RAW=$(jq '.transcription|length' "$PFX.json")
    KEPT=$(wc -l < "/tmp/rec-seg-$KEY.tsv" | tr -d ' ')
    if [ "$RAW" -gt 20 ] && [ "$KEPT" -lt $((RAW / 3)) ]; then
      echo "  ⚠ $SPK: ${RAW}→${KEPT} セグメント。同じ文の繰り返しが多く、whisperが暴走した可能性があります"
    fi
    USED=1
  }

  process_one "自分" "mic" "$MICF"
  process_one "相手" "sys" "$SYSF"

  if [ "$USED" -eq 0 ]; then
    echo "⚠ 両方ともほぼ無音のため文字起こしをスキップしました"
    osascript -e 'display notification "録音がほぼ無音でした（スキップ）" with title "🎙 録音メモ"' 2>/dev/null || true
    exit 0
  fi

  OUT_NAME=$(head -1 "${ARG}_out.txt" 2>/dev/null || true)
  case "$BLEED_DEDUP" in
    1) DO_DEDUP=1 ;;
    0) DO_DEDUP=0 ;;
    *) DO_DEDUP=0
       if [ -n "$OUT_NAME" ] && printf '%s' "$OUT_NAME" | grep -Eq "$BLEED_OUTPUTS"; then DO_DEDUP=1; fi ;;
  esac
  if [ "$DO_DEDUP" != "1" ]; then
    echo "漏れ込みの除去: 掛けない（出力: ${OUT_NAME:-不明}）"
  elif [ -s /tmp/rec-seg-mic.tsv ] && [ -s /tmp/rec-seg-sys.tsv ]; then
    if "$LIB/dedup-bleed.py" --stats /tmp/rec-seg-mic.tsv /tmp/rec-seg-sys.tsv > /tmp/rec-seg-mic.kept.tsv; then
      mv /tmp/rec-seg-mic.kept.tsv /tmp/rec-seg-mic.tsv
    else
      echo "⚠ 漏れ込みの除去に失敗したため、除去せずに続行します"
    fi
  fi
  if [ "$DIARIZE" = "1" ] && [ -s /tmp/rec-seg-sys.tsv ]; then
    DIAR_WAV=/tmp/rec-clean-sys.wav; [ -f "$DIAR_WAV" ] || DIAR_WAV="$SYSF"
    if [ ! -x "$DIARIZE_PY" ]; then
      echo "⚠ 話者分離: pyannote の Python が無いため飛ばします（bin/setup-diarize.sh で用意できます）"
    elif "$DIARIZE_PY" "$LIB/diarize.py" --stats --device "$DIARIZE_DEVICE" \
           --save "$SPEAKERS_DIR/$REC_ID.json" "$DIAR_WAV" /tmp/rec-seg-sys.tsv \
           > /tmp/rec-seg-sys.labeled.tsv 2>/tmp/rec-diarize.log; then
      mv /tmp/rec-seg-sys.labeled.tsv /tmp/rec-seg-sys.tsv
      grep -E '^話者分離' /tmp/rec-diarize.log || true
    else
      echo "⚠ 話者分離に失敗したため「相手」のまま続けます: $(grep -E '^diarize:' /tmp/rec-diarize.log | tail -1)"
    fi
  elif [ "$DIARIZE" = "1" ]; then
    echo "話者分離: 掛けない（相手の声が無い）"
  else
    echo "話者分離: 掛けない（DIARIZE=0）"
  fi
  case "$DIARIZE_MIC" in
    1) DO_MIC=1 ;;
    0) DO_MIC=0 ;;
    *) DO_MIC=0
       MIC_CHARS=$(cut -f3 /tmp/rec-seg-mic.tsv | tr -d '[:space:]' | wc -m | tr -d ' ')
       SYS_CHARS=$(cut -f3 /tmp/rec-seg-sys.tsv | tr -d '[:space:]' | wc -m | tr -d ' ')
       if [ "$SILENT_sys" = 1 ] || [ ! -s /tmp/rec-seg-sys.tsv ] || [ $((SYS_CHARS * 20)) -lt "$MIC_CHARS" ]; then
         DO_MIC=1; echo "話者分離(mic): 相手の声が sys にほぼ無い（sys ${SYS_CHARS}字 / mic ${MIC_CHARS}字）ため、対面の会議として mic を分けます"
       fi ;;
  esac
  if [ "$DIARIZE" != "1" ] || [ ! -s /tmp/rec-seg-mic.tsv ]; then
    DO_MIC=0
  fi
  if [ "$DO_MIC" = "1" ]; then
    DIAR_WAV=/tmp/rec-clean-mic.wav; [ -f "$DIAR_WAV" ] || DIAR_WAV="$MICF"
    if [ ! -x "$DIARIZE_PY" ]; then
      echo "⚠ 話者分離(mic): pyannote の Python が無いため飛ばします（bin/setup-diarize.sh で用意できます）"
    elif "$DIARIZE_PY" "$LIB/diarize.py" --stats --label 話者 --device "$DIARIZE_DEVICE" \
           --save "$SPEAKERS_DIR/$REC_ID.mic.json" "$DIAR_WAV" /tmp/rec-seg-mic.tsv \
           > /tmp/rec-seg-mic.labeled.tsv 2>/tmp/rec-diarize-mic.log; then
      mv /tmp/rec-seg-mic.labeled.tsv /tmp/rec-seg-mic.tsv
      grep -E '^話者分離' /tmp/rec-diarize-mic.log | sed 's/^話者分離/話者分離(mic)/' || true
    else
      echo "⚠ 話者分離(mic)に失敗したため「自分」のまま続けます: $(grep -E '^diarize:' /tmp/rec-diarize-mic.log | tail -1)"
    fi
  elif [ "$DIARIZE" = "1" ] && [ "$DIARIZE_MIC" != "0" ]; then
    echo "話者分離(mic): 掛けない（相手の声は sys にある。対面の会議で sys が無音なら自動で掛ける。強制は DIARIZE_MIC=1）"
  fi
  cat /tmp/rec-seg-mic.tsv /tmp/rec-seg-sys.tsv > "$SEG"

  TRANSCRIPT=$(sort -n -k1,1 -t$'\t' "$SEG" | awk -F'\t' '
    function ts(ms,  s){ s=int(ms/1000); return sprintf("%02d:%02d", int(s/60), s%60) }
    {
      spk=$2; txt=$3;
      if (spk==prev) { buf=buf txt }
      else {
        if (prev!="") printf("[%s %s] %s\n", ptime, prev, buf);
        prev=spk; ptime=ts($1); buf=txt
      }
    }
    END{ if (prev!="") printf("[%s %s] %s\n", ptime, prev, buf) }
  ' | strip_ansi)
else
  if [ "$ADECLICK" = "1" ]; then
    WAV="${ARG%.wav}_clean.wav"
    ffmpeg -y -hide_banner -loglevel error -i "$ARG" -af "adeclick" "$WAV"
  else
    WAV="$ARG"
  fi
  if is_silent "$WAV"; then
    echo "⚠ ほぼ無音のため文字起こしをスキップしました"
    osascript -e 'display notification "録音がほぼ無音でした（スキップ）" with title "🎙 録音メモ"' 2>/dev/null || true
    exit 0
  fi
  if ! command -v whisper-cli >/dev/null 2>&1; then
    echo "⚠ 単一 WAV の録音の文字起こしには whisper-cli が要ります（録音ファイルは残っています: ${ARG}）"
    notify "$ASR_FAIL_MSG"
    exit 1
  fi
  whisper-cli -m "$WHISPER_MODEL" -l "$ASR_LANG" -f "$WAV" -otxt -of /tmp/transcript "${VAD_ARGS[@]}" "${WPROMPT_ARGS[@]}" \
    --no-speech-thold 0.6 --logprob-thold -1.0 --entropy-thold 2.4
  TRANSCRIPT=$(cat /tmp/transcript.txt | strip_ansi)
fi

if [ -x "$LIB/fix-transcript.py" ]; then
  FIXED=$(printf '%s\n' "$TRANSCRIPT" | "$LIB/fix-transcript.py" --stats 2>/tmp/rec-fix.log) || FIXED=""
  if [ -n "$FIXED" ]; then
    TRANSCRIPT="$FIXED"
    cat /tmp/rec-fix.log
  else
    echo "⚠ 文字起こしの補正に失敗したため未補正のまま続行します"
  fi
fi

echo "----- 文字起こし -----"
printf '%s\n' "$TRANSCRIPT"
echo "----------------------"

REC_END=0
for f in "$MICF" "$SYSF" "$ARG"; do
  [ -f "$f" ] || continue
  m=$(stat -f %m "$f" 2>/dev/null || echo 0)
  [ "$m" -gt "$REC_END" ] 2>/dev/null && REC_END=$m
done
SHOTS_DIR="${ARG}_shots"
SHOT_TSV=/tmp/rec-shots.tsv; : > "$SHOT_TSV"
if [ -d "$SHOTS_DIR" ] && [[ "$REC_ID" =~ ^[0-9]{8}-[0-9]{6}$ ]]; then
  n_user=$("$LIB/collect-shots.sh" "$ARG" "$REC_END" 2>/tmp/rec-shots-collect.log) || n_user=0
  [ "${n_user:-0}" -gt 0 ] && { echo "画面: 自分で撮ったスクショを ${n_user} 枚取り込んだ"; cat /tmp/rec-shots-collect.log; }
  HAS_SHOTS=0; for f in "$SHOTS_DIR"/*.png "$SHOTS_DIR"/*.jpg; do [ -f "$f" ] && { HAS_SHOTS=1; break; }; done
  if [ "$HAS_SHOTS" -eq 0 ]; then
    echo "画面: スクショなし"
  elif [ "$SHOT_DESCRIBE" = "1" ]; then
    if "$LIB/describe-shots.py" --stats "$SHOTS_DIR" > "$SHOT_TSV" 2>/tmp/rec-shots-desc.log; then
      cat /tmp/rec-shots-desc.log
    else
      echo "⚠ 画面の説明に失敗したため、画像だけをノートに入れます（/tmp/rec-shots-desc.log）"
      "$LIB/describe-shots.py" --no-llm "$SHOTS_DIR" > "$SHOT_TSV" 2>/dev/null || : > "$SHOT_TSV"
    fi
  else
    "$LIB/describe-shots.py" --no-llm "$SHOTS_DIR" > "$SHOT_TSV" 2>/dev/null || : > "$SHOT_TSV"
    echo "画面: $(grep -c . "$SHOT_TSV" || true) 枚（内容の説明は SHOT_DESCRIBE=0 のため省略。画像だけをノートに入れる）"
  fi
fi
SUM_INPUT="$TRANSCRIPT"
if [ -s "$SHOT_TSV" ]; then
  SUM_INPUT=$(printf '%s\n' "$TRANSCRIPT" | SHOT_TSV="$SHOT_TSV" python3 -c '
import os, re, sys
rows = []
for ln in open(os.environ["SHOT_TSV"], encoding="utf-8"):
    f = ln.rstrip("\n").split("\t")
    if len(f) < 4 or not f[3] or f[3] == "資料なし":
        continue
    rows.append((int(f[0]), f[3]))
rows.sort()
ts = re.compile(r"^\[(\d+):(\d+) ")
out = []
for line in sys.stdin.read().split("\n"):
    m = ts.match(line)
    if m:
        t = int(m.group(1)) * 60 + int(m.group(2))
        while rows and rows[0][0] <= t:
            s, d = rows.pop(0)
            out.append("[%02d:%02d 画面] %s" % (s // 60, s % 60, d))
    out.append(line)
for s, d in rows:
    out.append("[%02d:%02d 画面] %s" % (s // 60, s % 60, d))
sys.stdout.write("\n".join(out))
') || SUM_INPUT="$TRANSCRIPT"
  n_screen=$(printf '%s\n' "$SUM_INPUT" | grep -c ' 画面\] ' || true)
  [ "${n_screen:-0}" -gt 0 ] && echo "画面: ${n_screen} 枚ぶんの説明を要約の入力に差し込んだ"
fi

TITLE_FILE=/tmp/rec-title.txt; : > "$TITLE_FILE"
SUMMARY=$(printf '%s\n' "$SUM_INPUT" | "$LIB/summarize.py" --stats --title-file "$TITLE_FILE" | strip_ansi) || true
if [ -z "$SUMMARY" ]; then
  echo "⚠ 要約の生成に失敗しました（SUM_PROVIDER=${SUM_PROVIDER:-ollama} に届くか、voice-notes doctor で確認してください）"
  SUMMARY="（要約の生成に失敗しました）"
else
  POLISHED=$(printf '%s\n' "$SUMMARY" | "$LIB/polish-summary.py" --stats | strip_ansi) || true
  [ -n "$POLISHED" ] && SUMMARY="$POLISHED"
fi
TITLE=$(head -1 "$TITLE_FILE" 2>/dev/null | strip_ansi | tr -d '\n' || true)
[ -z "$TITLE" ] && TITLE="録音メモ"
MEETING=$(head -1 "${ARG}_title.txt" 2>/dev/null | tr -d '\r\n' || true)
if [ -n "$MEETING" ]; then
  echo "会議名: ${MEETING}（要約から作ったタイトル「${TITLE}」より優先）"
  TITLE="$MEETING"
fi

TIME_RANGE="$TIME"
if [[ "$REC_ID" =~ ^[0-9]{8}-[0-9]{6}$ ]]; then
  START=$(date -j -f "%Y%m%d-%H%M%S" "$REC_ID" "+%H:%M" 2>/dev/null || true)
  LAST="$REC_END"
  if [ -n "$START" ] && [ "$LAST" -gt 0 ]; then
    END=$(date -r "$LAST" "+%H:%M" 2>/dev/null || true)
    END_DATE=$(date -r "$LAST" "+%Y-%m-%d" 2>/dev/null || true)
    [ -n "$END_DATE" ] && [ "$END_DATE" != "$DATE" ] && END="翌${END}"
    [ -n "$END" ] && TIME_RANGE="${START}〜${END}"
  fi
fi

START="${START:-$TIME}"

TR_NAME=$(TITLE="$TITLE" DATE="$DATE" START="$START" "$LIB/write-notes.sh" --name)

TAGS=$(printf '%s\n' "$SUMMARY" | "$LIB/tags.py" --pick --stats --title "$TITLE" --source "$TR_NAME" | strip_ansi) || true
[ -z "$TAGS" ] && TAGS="$TAG_BASE"
echo "タグ: $(printf '%s' "$TAGS" | tr '\n' ' ')"

export TITLE TIME_RANGE DATE START SUMMARY TRANSCRIPT TAGS REC_ID SHOT_TSV SHOTS_DIR
"$LIB/write-notes.sh"
