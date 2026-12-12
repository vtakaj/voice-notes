
if [ -z "${ROOT:-}" ]; then
  ROOT="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi
VN_CONFIG_DIR="${VN_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/voice-notes}"
VN_SECURITY="${VN_SECURITY:-security}"
VN_KEYCHAIN_SERVICE="${VN_KEYCHAIN_SERVICE:-voice-notes}"

vn_config_path() { printf '%s\n' "$VN_CONFIG_DIR/config.sh"; }

_vn_valid_key() {
  case "$1" in
    ''|[0-9]*|*[!A-Za-z0-9_]*) return 1 ;;
  esac
  return 0
}

_vn_expand() {
  _VN_EXP="$1"
  # shellcheck disable=SC2088  # this function expands a literal ~ stored in the config file, so the pattern it matches must stay unexpanded
  case "$_VN_EXP" in
    '~')   _VN_EXP="$HOME" ;;
    '~/'*) _VN_EXP="$HOME/${_VN_EXP#\~/}" ;;
  esac
  _VN_EXP="${_VN_EXP//\$\{HOME\}/$HOME}"
  _VN_EXP="${_VN_EXP//\$HOME/$HOME}"
}

_vn_parse_line() {
  local line="$1" key val q
  line="${line#"${line%%[![:space:]]*}"}"
  line="${line%"${line##*[![:space:]]}"}"
  case "$line" in ''|'#'*) return 1 ;; esac
  case "$line" in
    'export '*|'export	'*)
      line="${line#export}"
      line="${line#"${line%%[![:space:]]*}"}" ;;
  esac
  case "$line" in *=*) ;; *) return 1 ;; esac
  key="${line%%=*}"
  val="${line#*=}"
  _vn_valid_key "$key" || return 1
  case "$val" in
    \"*)
      val="${val#\"}"
      q=""
      while [ -n "$val" ]; do
        case "$val" in
          \\\"*) q="$q\""; val="${val#??}" ;;
          \\\\*) q="$q\\"; val="${val#??}" ;;
          \"*)   break ;;
          *)     q="$q${val%"${val#?}"}"; val="${val#?}" ;;
        esac
      done
      _vn_expand "$q"; val="$_VN_EXP" ;;
    \'*)
      val="${val#\'}"
      val="${val%%\'*}" ;;
    *)
      case "$val" in *' #'*|*'	#'*) val="${val%%[[:space:]]#*}" ;; esac
      val="${val%"${val##*[![:space:]]}"}"
      _vn_expand "$val"; val="$_VN_EXP" ;;
  esac
  _VN_KEY="$key"
  _VN_VAL="$val"
  return 0
}

vn_config_load() {
  local f="${1:-$(vn_config_path)}" line from_file=" "
  [ -f "$f" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    _vn_parse_line "$line" || continue
    case "$_VN_KEY" in
      VN_CONFIG_DIR|ROOT|DATA|LIB|PATH|HOME) continue ;;
    esac
    case "$from_file" in
      *" $_VN_KEY "*) ;;
      *) [ -n "${!_VN_KEY+x}" ] && continue
         from_file="$from_file$_VN_KEY " ;;
    esac
    export "$_VN_KEY=$_VN_VAL"
  done < "$f"
  unset _VN_KEY _VN_VAL _VN_EXP
  return 0
}

vn_app_available() {
  [ "${VN_APP_RUN:-1}" != "0" ] && [ -x "${VN_APP_BUNDLE:-$ROOT/bin/voice-notes.app}/Contents/MacOS/voice-notes" ]
}

vn_swiftbar_links() {
  local dir f want root raw
  dir="$("${VN_DEFAULTS:-defaults}" read com.ameba.SwiftBar PluginDirectory 2>/dev/null)"
  # shellcheck disable=SC2088  # this side expands a literal ~ that SwiftBar stored, so the pattern it matches must stay unexpanded
  case "$dir" in '~') dir="$HOME" ;; '~/'*) dir="$HOME/${dir#\~/}" ;; esac
  [ -n "$dir" ] || dir="$HOME/.config/swiftbar/plugins"
  want="$(/usr/bin/readlink -f "$ROOT/menu/recording.sh" 2>/dev/null)"
  root="$(/usr/bin/readlink -f "$ROOT" 2>/dev/null)"
  [ -n "$want" ] || return 0
  for f in "$dir"/*; do
    [ -L "$f" ] || continue
    if [ "$(/usr/bin/readlink -f "$f" 2>/dev/null)" = "$want" ]; then printf '%s\n' "$f"; continue; fi
    raw="$(/usr/bin/readlink "$f" 2>/dev/null)"
    case "$raw" in
      */swiftbar/recording.2s.sh)
        [ "$(/usr/bin/readlink -f "${raw%/swiftbar/recording.2s.sh}" 2>/dev/null)" = "$root" ] && printf '%s\n' "$f" ;;
    esac
  done
  return 0
}

vn_menubar_label() { printf '%s' "${VN_MENU_ID:-local.voice-notes.menu}"; }

vn_menubar_running() {
  "${VN_LAUNCHCTL:-/bin/launchctl}" print "gui/$(id -u)/$(vn_menubar_label)" 2>/dev/null | grep -q 'state = running'
}

vn_perm_app() {
  if [ "${VN_APP:-}" = "1" ] || { [ "${VN_APP:-}" != "direct" ] && vn_app_available; }; then
    printf 'voice-notes'; return 0
  fi
  case "${TERM_PROGRAM:-}" in
    Apple_Terminal) printf 'ターミナル' ;;
    ghostty) printf 'Ghostty' ;;
    iTerm.app) printf 'iTerm' ;;
    claude-desktop) printf 'Claude' ;;
    vscode) printf 'Visual Studio Code' ;;
    *) printf 'このコマンドを動かしているアプリ' ;;
  esac
}

VN_ENV_KEEP="${VN_ENV_KEEP:-PATH HOME ROOT DATA LIB VN_CONFIG_DIR VN_USER_DATA}"
vn_env_strip_names() {
  local f k keys files
  _VN_STRIP=""
  [ -f "$ROOT/config.sh" ] || return 0
  f="$(vn_config_path)"
  files=("$ROOT/config.sh")
  [ -f "$f" ] && files+=("$f")
  keys="$(/usr/bin/sed -nE 's/^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=.*/\2/p' \
            "${files[@]}" 2>/dev/null | /usr/bin/sort -u)"
  for k in $keys; do
    case " $VN_ENV_KEEP " in *" $k "*) continue ;; esac
    [ -n "${!k+x}" ] || continue
    _VN_STRIP="${_VN_STRIP}${_VN_STRIP:+ }$k"
  done
  return 0
}

vn_config_get() {
  local key="$1" f line found=1 val=""
  f="$(vn_config_path)"
  _vn_valid_key "$key" || return 2
  [ -f "$f" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    _vn_parse_line "$line" || continue
    [ "$_VN_KEY" = "$key" ] || continue
    val="$_VN_VAL"; found=0
  done < "$f"
  unset _VN_KEY _VN_VAL
  [ "$found" -eq 0 ] && printf '%s\n' "$val"
  return "$found"
}

vn_config_set() {
  local key="$1" value="$2" f dir tmp esc
  _vn_valid_key "$key" || { echo "変数名が正しくありません: $key" >&2; return 2; }
  f="$(vn_config_path)"
  dir="$(dirname "$f")"
  mkdir -p "$dir" || return 1
  if [ ! -f "$f" ]; then
    ( umask 077; {
        echo "# voice-notes のユーザー設定。voice-notes config set KEY VALUE が書き換える（手で編集してもよい）。"
        echo "# 書ける変数と既定値は、リポジトリの config.sh を参照。"
      } > "$f" ) || return 1
    chmod 600 "$f"
  fi
  esc="${value//\\/\\\\}"
  esc="${esc//\"/\\\"}"
  tmp="$(mktemp "$dir/.config.sh.XXXXXX")" || return 1
  VN_KEY="$key" VN_LINE="$key=\"$esc\"" awk '
    BEGIN { key = ENVIRON["VN_KEY"]; line = ENVIRON["VN_LINE"]; done = 0 }
    {
      s = $0
      sub(/^[ \t]+/, "", s)
      sub(/^export[ \t]+/, "", s)
      if (index(s, key "=") == 1) {
        if (!done) { print line; done = 1 }
        next
      }
      print
    }
    END { if (!done) print line }
  ' "$f" > "$tmp" || { command rm -f "$tmp"; return 1; }
  chmod 600 "$tmp"
  mv "$tmp" "$f"
}

vn_config_unset() {
  local key="$1" f dir tmp
  _vn_valid_key "$key" || { echo "変数名が正しくありません: $key" >&2; return 2; }
  f="$(vn_config_path)"
  [ -f "$f" ] || return 0
  dir="$(dirname "$f")"
  tmp="$(mktemp "$dir/.config.sh.XXXXXX")" || return 1
  VN_KEY="$key" awk '
    BEGIN { key = ENVIRON["VN_KEY"] }
    {
      s = $0
      sub(/^[ \t]+/, "", s)
      sub(/^export[ \t]+/, "", s)
      if (index(s, key "=") == 1) next
      print
    }
  ' "$f" > "$tmp" || { command rm -f "$tmp"; return 1; }
  chmod 600 "$tmp"
  mv "$tmp" "$f"
}

vn_user_file() {
  local name="$1" ud="${VN_USER_DATA:-$VN_CONFIG_DIR}"
  [ -n "$name" ] || return 1
  if [ -e "$ud/$name" ]; then
    printf '%s\n' "$ud/$name"
  elif [ -e "$ROOT/data/$name" ]; then
    printf '%s\n' "$ROOT/data/$name"
  else
    return 1
  fi
}

vn_lang() {
  local v="${SUM_LANG:-${ASR_LANG:-ja}}"
  v="$(printf '%s' "$v" | tr '[:upper:]' '[:lower:]')"
  v="${v%%[-_]*}"
  case "$v" in
    en) echo en ;;
    *)  echo ja ;;
  esac
}

vn_localized() {
  local path="$1" code stem ext
  [ -n "$path" ] || return 1
  code="$(vn_lang)"
  if [ "$code" != ja ]; then
    stem="${path%.*}"; ext="${path##*.}"
    if [ "$stem" != "$path" ] && [ -e "$stem.$code.$ext" ]; then
      printf '%s\n' "$stem.$code.$ext"; return 0
    fi
  fi
  printf '%s\n' "$path"
}

vn_template_path() {
  local name="$1" ud="${VN_USER_DATA:-$VN_CONFIG_DIR}" code n d
  [ -n "$name" ] || return 1
  case "$name" in
    */*)
      printf '%s\n' "$name"
      [ -f "$name" ]; return ;;
  esac
  name="${name%.md}"
  code="$(vn_lang)"
  for n in "$name.$code.md" "$name.md"; do
    [ "$code" = ja ] && [ "$n" != "$name.md" ] && continue
    for d in "$ud/templates" "$ROOT/data/templates"; do
      if [ -f "$d/$n" ]; then printf '%s\n' "$d/$n"; return 0; fi
    done
  done
  return 1
}

vn_default_model() {
  case "$1" in
    anthropic) echo "claude-sonnet-5-5" ;;
    openai)    echo "gpt-5.5" ;;
    *)         echo "gemma4:latest" ;;
  esac
}
vn_default_base_url() {
  case "$1" in
    anthropic) echo "https://api.anthropic.com" ;;
    openai)    echo "https://api.openai.com/v1" ;;
    *)         echo "http://localhost:11434" ;;
  esac
}

vn_secret_get() {
  [ -n "$1" ] || return 2
  "$VN_SECURITY" find-generic-password -s "$VN_KEYCHAIN_SERVICE" -a "$1" -w 2>/dev/null
}

vn_secret_set() {
  local acct="$1" val=""
  [ -n "$acct" ] && [ $# -eq 1 ] || { echo "使い方: vn_secret_set ACCOUNT（値は標準入力から）" >&2; return 2; }
  _vn_valid_key "${acct//-/_}" || { echo "account の名前が正しくありません: $acct" >&2; return 2; }
  if [ -t 0 ]; then
    printf '%s の API キー（画面には出ません）: ' "$acct" >&2
    IFS= read -r -s val; echo >&2
  else
    IFS= read -r val || [ -n "$val" ]
  fi
  val="${val%$'\r'}"
  [ -n "$val" ] || { echo "API キーが空です" >&2; return 1; }
  case "$val" in
    *[[:space:]]*|*\"*|*\'*|*\\*) echo "API キーに空白・引用符・\\ が含まれています（貼り付けを確かめてください）" >&2; return 1 ;;
  esac
  printf 'add-generic-password -U -s %s -a %s -w %s\n' "$VN_KEYCHAIN_SERVICE" "$acct" "$val" \
    | "$VN_SECURITY" -i >/dev/null 2>&1
  if [ "$(vn_secret_get "$acct")" != "$val" ]; then
    echo "キーチェーンに保存できませんでした（service $VN_KEYCHAIN_SERVICE / account ${acct}）" >&2
    return 1
  fi
  return 0
}

vn_secret_delete() {
  [ -n "$1" ] || return 2
  "$VN_SECURITY" delete-generic-password -s "$VN_KEYCHAIN_SERVICE" -a "$1" >/dev/null 2>&1 || true
}
