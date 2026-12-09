# 置き場所・使う機器・使うモデルをまとめて決める。

export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

export ROOT
export DATA="$ROOT/data"
export LIB="$ROOT/lib"

export VN_CONFIG_DIR="${VN_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/voice-notes}"
. "$LIB/config-lib.sh"
vn_config_load
export VN_USER_DATA="${VN_USER_DATA:-$VN_CONFIG_DIR}"

export VAULT="${VAULT:-}"
vn_require_vault() {
  [ -n "$VAULT" ] && return 0
  echo "ノートの保存先（VAULT）が設定されていません。voice-notes setup を実行してください" >&2
  echo "  （すぐ決めるなら: voice-notes config set VAULT ~/Documents/voice-notes）" >&2
  exit 1
}
export OUTPUT_TARGET="${OUTPUT_TARGET:-obsidian}"
export OUTPUT_LAYOUT="${OUTPUT_LAYOUT:-daily}"
export OUTPUT_TRANSCRIPT="${OUTPUT_TRANSCRIPT:-1}"
export NOTES_DAILY_DIR="${NOTES_DAILY_DIR:-daily_notes}"
export NOTES_MEETING_DIR="${NOTES_MEETING_DIR:-meetings}"
export NOTES_TRANSCRIPT_DIR="${NOTES_TRANSCRIPT_DIR:-transcripts}"
export REC_DIR="${REC_DIR:-$HOME/recordings}"
REC_PROC_PATTERN="${REC_PROC_PATTERN:-(rec-audio|rec-tap|ffmpeg.*avfoundation).*recordings/}"

REC_ENGINE="${REC_ENGINE:-rec-audio}"
VN_APP_RUN="${VN_APP_RUN:-1}"

MIC_NAME="${MIC_NAME:-}"
SYS_NAME="${SYS_NAME:-BlackHole 2ch}"
export SYS_CAPTURE="${SYS_CAPTURE:-tap}"
REC_MIC="${REC_MIC:-1}"

ASR_ENGINE="${ASR_ENGINE:-apple}"
export ASR_LANG="${ASR_LANG:-ja}"
export ASR_LANG_EN_TITLES="${ASR_LANG_EN_TITLES-English|英語}"
export ASR_LANG_JA_TITLES="${ASR_LANG_JA_TITLES-日本語|Japanese}"
export ASR_LANG_AUTO_LATIN="${ASR_LANG_AUTO_LATIN:-0.4}"
export SUM_LANG="${SUM_LANG:-$ASR_LANG}"

WHISPER_MODEL="${WHISPER_MODEL:-$HOME/whisper-models/ggml-large-v3-turbo.bin}"
VAD_MODEL="${VAD_MODEL:-$HOME/whisper-models/ggml-silero-v5.1.2.bin}"

export SUM_PROVIDER="${SUM_PROVIDER:-ollama}"
export SUM_MODEL="${SUM_MODEL:-$(vn_default_model "$SUM_PROVIDER")}"
export SUM_BASE_URL="${SUM_BASE_URL:-$(vn_default_base_url "$SUM_PROVIDER")}"
export SUM_TEMPLATE="${SUM_TEMPLATE:-minutes}"
export PROFILE_FILE="${PROFILE_FILE:-$VN_USER_DATA/profile.txt}"

if [ -z "${POLISH:-}" ]; then
  case "${YOMIYASU:-}" in
    1) POLISH=claude-cli ;;
    *) POLISH=off ;;
  esac
fi
case "$POLISH" in
  0|none) POLISH=off ;;
  1|yomiyasu) POLISH=claude-cli ;;
esac
export POLISH
export POLISH_MODEL="${POLISH_MODEL:-$SUM_MODEL}"
if [ "$POLISH" = "claude-cli" ]; then YOMIYASU=1; else YOMIYASU=0; fi
export YOMIYASU
export YOMIYASU_MODEL="${YOMIYASU_MODEL:-sonnet}"

export DIARIZE="${DIARIZE:-1}"
export DIARIZE_PY="${DIARIZE_PY:-$HOME/.cache/voice-notes/pyannote-venv/bin/python}"
export DIARIZE_DEVICE="${DIARIZE_DEVICE:-auto}"
export HF_HUB_CACHE="${HF_HUB_CACHE:-$HOME/.cache/voice-notes/hf}"
export SPEAKERS_DIR="${SPEAKERS_DIR:-$VN_CONFIG_DIR/speakers}"
export VOICES_FILE="${VOICES_FILE:-$(vn_user_file voices.json || echo "$VN_USER_DATA/voices.json")}"
export VOICE_MATCH_MIN="${VOICE_MATCH_MIN:-0.7}"
export VOICE_MATCH_MARGIN="${VOICE_MATCH_MARGIN:-0.1}"
export DIARIZE_MIC="${DIARIZE_MIC:-auto}"

BLEED_DEDUP="${BLEED_DEDUP:-auto}"
BLEED_OUTPUTS="${BLEED_OUTPUTS:-スピーカー|Speakers|Mac と BlackHole}"

export TAG_BASE="${TAG_BASE:-文字起こし}"
export TAG_LLM="${TAG_LLM:-1}"
export TAG_MAX="${TAG_MAX:-3}"

export AUTO_REC_APPS="${AUTO_REC_APPS:-com.microsoft.teams2}"
export AUTO_REC_STOP_GRACE="${AUTO_REC_STOP_GRACE:-20}"
export AUTO_REC_FLAG="${AUTO_REC_FLAG:-$VN_CONFIG_DIR/auto-rec}"
export MIC_WATCH_STATE="${MIC_WATCH_STATE:-/tmp/mic-watch-state}"
export MIC_WATCH_PID="${MIC_WATCH_PID:-/tmp/mic-watch-pid}"
export MIC_WATCH_LOG="${MIC_WATCH_LOG:-/tmp/mic-watch.log}"
export REC_AUTO_MARK="${REC_AUTO_MARK:-/tmp/rec-auto}"

export MEETING_TITLE="${MEETING_TITLE:-1}"
export MEETING_TITLE_RETRY_SEC="${MEETING_TITLE_RETRY_SEC:-15}"
export MEETING_TITLE_RETRY_MAX="${MEETING_TITLE_RETRY_MAX:-900}"
export MEETING_TITLE_LOG="${MEETING_TITLE_LOG:-/tmp/rec-meeting-title.log}"
export TEAMS_TITLE_PREFIXES="${TEAMS_TITLE_PREFIXES:-会議への参加}"
export TEAMS_MAIN_PAGES="${TEAMS_MAIN_PAGES:-アクティビティ チャット チーム チームとチャネル カレンダー 通話 OneDrive Copilot アプリ ファイル Activity Chat Teams Calendar Calls Apps Files}"

export REC_KEEP_DAYS="${REC_KEEP_DAYS:-7}"
export REC_KEEP_DAYS_UNPROCESSED="${REC_KEEP_DAYS_UNPROCESSED:-60}"
export REC_CLEANUP_LOG="${REC_CLEANUP_LOG:-$VN_CONFIG_DIR/cleanup.log}"
export REC_CLEANUP_LAST="${REC_CLEANUP_LAST:-$VN_CONFIG_DIR/cleanup-last}"

export SHOTS="${SHOTS:-auto}"
export SHOTS_FLAG="${SHOTS_FLAG:-$VN_CONFIG_DIR/shots}"
export SHOT_TARGET="${SHOT_TARGET:-front}"
export SHOT_WINDOW_APP="${SHOT_WINDOW_APP:-}"
export SHOT_WINDOW_TITLE="${SHOT_WINDOW_TITLE:-}"
export SHOT_WINDOW_ID="${SHOT_WINDOW_ID:-}"
vn_shot_target_label() {
  case "${1:-$SHOT_TARGET}" in
    meeting) echo "会議ウィンドウ" ;;
    screen)  echo "画面全体" ;;
    window)  if [ -n "$SHOT_WINDOW_APP" ]; then echo "選んだウィンドウ（${SHOT_WINDOW_APP}）"; else echo "選んだウィンドウ"; fi ;;
    *)       echo "手前のウィンドウ" ;;
  esac
}
export SHOT_INTERVAL="${SHOT_INTERVAL:-30}"
export SHOT_SIMILAR="${SHOT_SIMILAR:-0.80}"
export SHOT_MAX="${SHOT_MAX:-60}"
export SHOT_NATIVE_DIR="${SHOT_NATIVE_DIR:-}"
export SHOT_DESCRIBE="${SHOT_DESCRIBE:-0}"
export SHOT_PROVIDER="${SHOT_PROVIDER:-$SUM_PROVIDER}"
if [ "$SHOT_PROVIDER" = "$SUM_PROVIDER" ]; then
  export SHOT_MODEL="${SHOT_MODEL:-$SUM_MODEL}"
  export SHOT_BASE_URL="${SHOT_BASE_URL:-$SUM_BASE_URL}"
else
  export SHOT_MODEL="${SHOT_MODEL:-$(vn_default_model "$SHOT_PROVIDER")}"
  export SHOT_BASE_URL="${SHOT_BASE_URL:-$(vn_default_base_url "$SHOT_PROVIDER")}"
fi
export SHOT_DESCRIBE_PX="${SHOT_DESCRIBE_PX:-1280}"
export SHOTS_VAULT_DIR="${SHOTS_VAULT_DIR:-${VAULT:+$VAULT/media/voice-notes}}"
export SHOT_NOW_FLAG="${SHOT_NOW_FLAG:-/tmp/rec-shot-now}"
export SHOTS_PID="${SHOTS_PID:-/tmp/rec-shots-pid}"
export SHOTS_LOG="${SHOTS_LOG:-/tmp/rec-shots.log}"
