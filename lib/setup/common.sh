# 初期設定ウィザード（lib/setup/main.sh）の共通部品。main.sh が config.sh の後に読む。
VN_BREW="${VN_BREW:-brew}"
VN_OLLAMA="${VN_OLLAMA:-ollama}"
VN_OPEN="${VN_OPEN:-open}"
VN_OSASCRIPT="${VN_OSASCRIPT:-osascript}"
VN_PGREP="${VN_PGREP:-pgrep}"
VN_FFMPEG="${VN_FFMPEG:-ffmpeg}"
VN_SWITCH_AUDIO="${VN_SWITCH_AUDIO:-SwitchAudioSource}"
VN_REC_TAP="${VN_REC_TAP:-$ROOT/bin/rec-tap}"
VN_LLM_PY="${VN_LLM_PY:-$LIB/llm.py}"
VN_CLI="${VN_CLI:-$ROOT/bin/voice-notes}"
VN_DOCTOR="${VN_DOCTOR:-}"
VN_OBSIDIAN_JSON="${VN_OBSIDIAN_JSON:-$HOME/Library/Application Support/obsidian/obsidian.json}"
VN_SWIFTBAR_APP="${VN_SWIFTBAR_APP:-/Applications/SwiftBar.app}"
VN_OLLAMA_APP="${VN_OLLAMA_APP:-/Applications/Ollama.app}"
VN_CLAUDE_SKILLS="${VN_CLAUDE_SKILLS:-$HOME/.claude/skills}"
VN_BH_WAIT="${VN_BH_WAIT:-30}"

DEFAULTS="${DEFAULTS:-0}"
TODO_LIST=""

_vn_to() { local s="$1"; shift; /usr/bin/perl -e 'alarm shift @ARGV; exec @ARGV or exit 127' "$s" "$@"; }

say()  { printf '%s\n' "$*"; }
note() { printf '   %s\n' "$*"; }
okay() { printf '   ✅ %s\n' "$*"; }
warn() { printf '   ⚠️ %s\n' "$*"; }
todo() { TODO_LIST="$TODO_LIST$*
"; }

step_header() {
  echo
  echo "━━━ [${STEP_NO:-?}/${STEP_TOTAL:-9}] $1 ━━━"
}

_vn_read() {
  ANSWER=""
  IFS= read -r ANSWER && return 0
  [ -n "$ANSWER" ] && return 0
  return 1
}

ask() {
  local q="$1" def="${2:-}"
  if [ "$DEFAULTS" -eq 1 ]; then
    ANSWER="$def"
    printf '%s %s\n' "$q" "[既定: ${def:-（空）}]"
    return 0
  fi
  if [ -n "$def" ]; then printf '%s [Enter で %s]: ' "$q" "$def"; else printf '%s [Enter で飛ばす]: ' "$q"; fi
  if ! _vn_read; then echo; ANSWER="$def"; return 0; fi
  ANSWER="${ANSWER%$'\r'}"
  ANSWER="${ANSWER#"${ANSWER%%[![:space:]]*}"}"
  ANSWER="${ANSWER%"${ANSWER##*[![:space:]]}"}"
  [ -n "$ANSWER" ] || ANSWER="$def"
}

ask_yn() {
  local q="$1" def="${2:-N}" hint
  case "$def" in [Yy]*) def=Y; hint="Y/n" ;; *) def=N; hint="y/N" ;; esac
  while :; do
    if [ "$DEFAULTS" -eq 1 ]; then
      printf '%s [%s] %s\n' "$q" "$hint" "（既定: ${def}）"
      ANSWER="$def"
    else
      printf '%s [%s・Enter で %s]: ' "$q" "$hint" "$def"
      if ! _vn_read; then echo; ANSWER="$def"; fi
      ANSWER="${ANSWER%$'\r'}"
      [ -n "$ANSWER" ] || ANSWER="$def"
    fi
    case "$ANSWER" in
      [Yy]|[Yy][Ee][Ss]|はい) return 0 ;;
      [Nn]|[Nn][Oo]|いいえ) return 1 ;;
    esac
    echo "   y か n で答えてください"
  done
}

# shellcheck disable=SC2034  # CHOICE is this function's return value, read by the sourced lib/setup/[0-9][0-9]-*.sh
choose() {
  local def="$1" i n tries=0; shift
  n=$#
  [ "$def" -ge 1 ] 2>/dev/null && [ "$def" -le "$n" ] || def=1
  i=1
  for item in "$@"; do
    if [ "$i" -eq "$def" ]; then printf '  %2d) %s  ← 今の設定・既定\n' "$i" "$item"; else printf '  %2d) %s\n' "$i" "$item"; fi
    i=$((i + 1))
  done
  while :; do
    ask "番号" "$def"
    case "$ANSWER" in
      ''|*[!0-9]*) ;;
      *) if [ "$ANSWER" -ge 1 ] && [ "$ANSWER" -le "$n" ]; then CHOICE="$ANSWER"; return 0; fi ;;
    esac
    tries=$((tries + 1))
    if [ "$tries" -ge 3 ]; then
      echo "   既定の $def にします"; CHOICE="$def"; return 0
    fi
    echo "   1〜$n の番号で答えてください"
  done
}

ask_secret() {
  ANSWER=""
  [ "$DEFAULTS" -eq 1 ] && return 1
  printf '%s: ' "$1"
  if [ -t 0 ]; then
    IFS= read -r -s ANSWER; echo
  else
    IFS= read -r ANSWER
  fi
  ANSWER="${ANSWER%$'\r'}"
  ANSWER="${ANSWER#"${ANSWER%%[![:space:]]*}"}"
  ANSWER="${ANSWER%"${ANSWER##*[![:space:]]}"}"
  [ -n "$ANSWER" ]
}

setv() {
  vn_config_set "$1" "$2" || { warn "$1 を書けませんでした（$(vn_config_path)）"; return 1; }
  export "$1=$2"
  note "→ $1=\"$2\""
}

unsetv() {
  if vn_config_get "$1" >/dev/null 2>&1; then
    vn_config_unset "$1" && note "→ $1 は既定値に戻しました"
  fi
  export "$1=${2:-}"
}

configured() { vn_config_get "$1" >/dev/null 2>&1; }

run_shown() {
  printf '   $ %s\n' "$*"
  "$@"
}

vn_fresh() {
  local envs=() v
  for v in $(compgen -e); do
    case "$v" in
      HOME|USER|LOGNAME|SHELL|TERM|TERM_PROGRAM|LANG|LC_*|TMPDIR|PATH|XDG_CONFIG_HOME|SSH_AUTH_SOCK|__CF_USER_TEXT_ENCODING|VN_*|ANTHROPIC_API_KEY|OPENAI_API_KEY)
        envs[${#envs[@]}]="$v=${!v}" ;;
    esac
  done
  env -i "${envs[@]}" "$@"
}

have() { command -v "$1" >/dev/null 2>&1; }

audio_inputs() {
  have "$VN_FFMPEG" || return 1
  _vn_to 10 "$VN_FFMPEG" -hide_banner -f avfoundation -list_devices true -i "" 2>&1 \
    | sed -n '/audio devices/,$p' | grep -E '\] \[[0-9]+\] ' | sed -E 's/.*\] \[[0-9]+\] //'
}

# shellcheck disable=SC2088  # this function expands a literal ~ from its input, so the pattern it matches must stay unexpanded
expand_path() {
  case "$1" in
    '~') printf '%s\n' "$HOME" ;;
    '~/'*) printf '%s\n' "$HOME/${1#\~/}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# shellcheck disable=SC2088  # this function shortens $HOME to a literal ~ for display, so it must not expand
short_path() {
  case "$1" in
    "$HOME") printf '~\n' ;;
    "$HOME"/*) printf '~/%s\n' "${1#"$HOME"/}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}
