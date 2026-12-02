# 初期設定ウィザード（lib/setup/main.sh）の共通部品。main.sh が config.sh の後に読む。
#
# 質問は標準入力から読む（install.sh は /dev/tty をつないで呼ぶ）。入力が尽きたら既定で答える。
# --defaults では何も聞かずに既定で答える（テスト用）。質問と既定の答えは画面に出す。
#
# 利用者の環境を変えるコマンドは、テストでスタブに差し替えられるよう変数で呼ぶ
# （キーチェーンの VN_SECURITY は lib/config-lib.sh にある）。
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
# 仕上げの診断。空なら voice-notes doctor
VN_DOCTOR="${VN_DOCTOR:-}"
# 調べる場所（テストで差し替える）
VN_OBSIDIAN_JSON="${VN_OBSIDIAN_JSON:-$HOME/Library/Application Support/obsidian/obsidian.json}"
VN_SWIFTBAR_APP="${VN_SWIFTBAR_APP:-/Applications/SwiftBar.app}"
VN_OLLAMA_APP="${VN_OLLAMA_APP:-/Applications/Ollama.app}"
VN_CLAUDE_SKILLS="${VN_CLAUDE_SKILLS:-$HOME/.claude/skills}"
# BlackHole を入れた後、入力デバイスに現れるまで待つ秒数
VN_BH_WAIT="${VN_BH_WAIT:-30}"

DEFAULTS="${DEFAULTS:-0}"
# 最後に「残っている手作業」として出す行（改行区切り）
TODO_LIST=""

# 時間のかかるコマンドを打ち切る（macOS に timeout は無いので perl の alarm を使う。打ち切ると 142）
_vn_to() { local s="$1"; shift; /usr/bin/perl -e 'alarm shift @ARGV; exec @ARGV or exit 127' "$s" "$@"; }

say()  { printf '%s\n' "$*"; }
note() { printf '   %s\n' "$*"; }
okay() { printf '   ✅ %s\n' "$*"; }
warn() { printf '   ⚠️ %s\n' "$*"; }
todo() { TODO_LIST="$TODO_LIST$*
"; }

# 見出し。STEP_NO / STEP_TOTAL は main.sh が決める
step_header() {
  echo
  echo "━━━ [${STEP_NO:-?}/${STEP_TOTAL:-9}] $1 ━━━"
}

# 標準入力から 1 行読む。入力が尽きたら 1 を返す（ANSWER は空）
_vn_read() {
  ANSWER=""
  IFS= read -r ANSWER && return 0
  [ -n "$ANSWER" ] && return 0
  return 1
}

# ask 質問 [既定] … 答えを ANSWER に入れる。Enter だけなら既定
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
  # 前後の空白を落とす
  ANSWER="${ANSWER#"${ANSWER%%[![:space:]]*}"}"
  ANSWER="${ANSWER%"${ANSWER##*[![:space:]]}"}"
  [ -n "$ANSWER" ] || ANSWER="$def"
}

# ask_yn 質問 Y|N … y なら 0、n なら 1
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

# choose 既定の番号 項目1 項目2 … … 番号の一覧から選ばせ、CHOICE に番号（1 から）を入れる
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

# 画面に出さずに 1 行読む（API キー用）。--defaults では読まない（空）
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

# setv KEY VALUE … ユーザー設定ファイルに書き、このシェルの変数にも入れる
setv() {
  vn_config_set "$1" "$2" || { warn "$1 を書けませんでした（$(vn_config_path)）"; return 1; }
  export "$1=$2"
  note "→ $1=\"$2\""
}

# unsetv KEY … ユーザー設定ファイルから消す（既定値に戻す）。このシェルの変数は VALUE にする
unsetv() {
  if vn_config_get "$1" >/dev/null 2>&1; then
    vn_config_unset "$1" && note "→ $1 は既定値に戻しました"
  fi
  export "$1=${2:-}"
}

# ユーザー設定ファイルに KEY が書かれているか（前回のウィザードで決めたか）
configured() { vn_config_get "$1" >/dev/null 2>&1; }

# 実行するコマンドを見せてから実行する
run_shown() {
  printf '   $ %s\n' "$*"
  "$@"
}

# 保存した設定だけで子プロセスを走らせる（voice-notes doctor など）。
# このシェルは config.sh が既定から決めた値（SHOT_PROVIDER・POLISH_MODEL など、要約 AI を変える前の値）を
# export しているので、そのまま渡すと子が古い値を使う。基本の環境変数と VN_*・API キーの環境変数だけを渡す。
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

# コマンドがあるか（VN_* に絶対パスのスタブを入れても判定できるように）
have() { command -v "$1" >/dev/null 2>&1; }

# 入力デバイスの名前の一覧（1 行 1 つ）。ffmpeg が無ければ空
audio_inputs() {
  have "$VN_FFMPEG" || return 1
  _vn_to 10 "$VN_FFMPEG" -hide_banner -f avfoundation -list_devices true -i "" 2>&1 \
    | sed -n '/audio devices/,$p' | grep -E '\] \[[0-9]+\] ' | sed -E 's/.*\] \[[0-9]+\] //'
}

# ~ で始まるパスを展開する
expand_path() {
  case "$1" in
    '~') printf '%s\n' "$HOME" ;;
    '~/'*) printf '%s\n' "$HOME/${1#\~/}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# 表示用に $HOME を ~ に縮める
short_path() {
  case "$1" in
    "$HOME") printf '~\n' ;;
    "$HOME"/*) printf '~/%s\n' "${1#"$HOME"/}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}
