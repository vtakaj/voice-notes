# ユーザー設定ファイル（$VN_CONFIG_DIR/config.sh）とユーザーデータの置き場所を扱う関数。
#
# config.sh がこれを読み込む。config.sh を通さずに使うとき（初期設定ウィザードなど）は
#   . "$ROOT/lib/config-lib.sh"
# で読む。$ROOT や $VN_CONFIG_DIR が無ければ、ここで既定を決める。
#
# macOS 標準の /bin/bash（3.2）でも動くように書く（連想配列・${var,,}・mapfile は使わない）。
# SwiftBar が 2 秒ごとに config.sh を読むので、ここでは標準出力に何も書かない（関数の戻り値以外）。
#
# ユーザー設定ファイルの形式（1 行 1 つ）:
#   KEY=value
#   KEY="value"        … \" と \\ だけを戻す
#   KEY='value'        … そのまま（展開しない）
#   export KEY=value
#   # コメント          … 引用符の外の「 #」から後もコメント
# 値の先頭の ~ と、値の中の $HOME / ${HOME} は展開する。それ以外の展開（${VAR}、$(...)、`...`）は行わない。
# ファイルを source しないのは、書かれたものを実行しないため。

# --- 置き場所の既定 ---
if [ -z "${ROOT:-}" ]; then
  ROOT="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi
VN_CONFIG_DIR="${VN_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/voice-notes}"
# キーチェーンを扱うコマンド。テストではスタブに差し替える。
VN_SECURITY="${VN_SECURITY:-security}"
# キーチェーンの項目のサービス名（account は provider 名）
VN_KEYCHAIN_SERVICE="${VN_KEYCHAIN_SERVICE:-voice-notes}"

# ユーザー設定ファイルのパス
vn_config_path() { printf '%s\n' "$VN_CONFIG_DIR/config.sh"; }

# 変数名として正しいか
_vn_valid_key() {
  case "$1" in
    ''|[0-9]*|*[!A-Za-z0-9_]*) return 1 ;;
  esac
  return 0
}

# 値の先頭の ~ と、$HOME / ${HOME} を展開して _VN_EXP に入れる
# （SwiftBar から 2 秒ごとに呼ばれるので、サブシェルを使わない）
_vn_expand() {
  _VN_EXP="$1"
  case "$_VN_EXP" in
    '~')   _VN_EXP="$HOME" ;;
    '~/'*) _VN_EXP="$HOME/${_VN_EXP#\~/}" ;;
  esac
  _VN_EXP="${_VN_EXP//\$\{HOME\}/$HOME}"
  _VN_EXP="${_VN_EXP//\$HOME/$HOME}"
}

# 設定ファイルの 1 行を読み、KEY と値を _VN_KEY / _VN_VAL に入れる。設定の行でなければ 1 を返す。
_vn_parse_line() {
  local line="$1" key val q
  # 前後の空白を落とす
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
      # "…" … 閉じる " までを取る（\" は値の一部）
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
      # 引用符なし … 「 #」から後はコメント。末尾の空白を落とす
      case "$val" in *' #'*|*'	#'*) val="${val%%[[:space:]]#*}" ;; esac
      val="${val%"${val##*[![:space:]]}"}"
      _vn_expand "$val"; val="$_VN_EXP" ;;
  esac
  _VN_KEY="$key"
  _VN_VAL="$val"
  return 0
}

# ユーザー設定ファイルを読み、未設定の変数（${VAR+x} が空）だけに入れて export する。
# 環境変数で与えた値（SUM_MODEL=x bin/rec-stop.sh など）はそのまま勝つ。
# 空の環境変数（VAULT= …）も「設定済み」として扱い、上書きしない（意図的な空を表せるように）。
# 同じファイルの中で同じ KEY が 2 回出たら、後の行が勝つ（シェルで読んだときと同じ）。
vn_config_load() {
  local f="${1:-$(vn_config_path)}" line from_file=" "
  [ -f "$f" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    _vn_parse_line "$line" || continue
    case "$_VN_KEY" in
      VN_CONFIG_DIR|ROOT|DATA|LIB|PATH|HOME) continue ;;   # ここでは変えられないもの
    esac
    case "$from_file" in
      *" $_VN_KEY "*) ;;                                     # このファイルで先に入れた値は上書きしてよい
      *) [ -n "${!_VN_KEY+x}" ] && continue
         from_file="$from_file$_VN_KEY " ;;
    esac
    export "$_VN_KEY=$_VN_VAL"
  done < "$f"
  unset _VN_KEY _VN_VAL _VN_EXP
  return 0
}

# --- メニューから Terminal に渡すときに環境変数を落とす ---
# config.sh は設定を export するので、voice-notes の設定は子プロセスの環境変数として広がる。
# Terminal.app は起動したときの環境変数を持ち続け、あとで開くウィンドウにも渡す。そのため
# voice-notes の設定が入った環境から Terminal.app が起こされると、以後すべてのウィンドウが
# その設定を環境変数として持ってしまう。さらに、途中で日本語の値が UTF-8 として二重に
# 符号化されて壊れる（実測。「MacBook Proのマイク」→「MacBook Proã®ã¤ã¯」）。
# vn_config_load は環境変数を優先するので、壊れた値が設定ファイルに勝ち、
# マイク名が入力一覧と一致せず録音が始まらなくなった（2026-12-02〜03 に実際に起きた）。
# TAG_BASE・TEAMS_TITLE_PREFIXES のような日本語の既定値も同じように壊れていた。
#
# そこで、メニュー（SwiftBar）から Terminal で動かすものは、設定ファイルと既定値だけで動かす。
# 環境変数は引き継がない。落とす変数の名前を _VN_STRIP に（空白区切りで）入れて返す。
# 実際に落として実行するのは lib/run-clean.sh（Terminal に渡すコマンド行は 1000 文字ほどで
# 切られるので、env -u を並べる代わりに小さな前処理スクリプトを通す）。
# 置き場所（ROOT / DATA / LIB / VN_CONFIG_DIR / VN_USER_DATA / PATH / HOME）は落とさない。
# 1 回だけの上書き（SUM_MODEL=x bin/rec-stop.sh など）はこの経路を通らないので影響しない。
VN_ENV_KEEP="${VN_ENV_KEEP:-PATH HOME ROOT DATA LIB VN_CONFIG_DIR VN_USER_DATA}"
vn_env_strip_names() {
  local f k keys
  _VN_STRIP=""
  [ -f "$ROOT/config.sh" ] || return 0
  f="$(vn_config_path)"
  # リポジトリの config.sh（既定値を持つ変数）と、ユーザー設定ファイルに書かれた変数
  keys="$(/usr/bin/sed -nE 's/^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=.*/\2/p' \
            "$ROOT/config.sh" $([ -f "$f" ] && printf '%s' "$f") 2>/dev/null | /usr/bin/sort -u)"
  for k in $keys; do
    case " $VN_ENV_KEEP " in *" $k "*) continue ;; esac
    [ -n "${!k+x}" ] || continue            # その環境変数が無ければ落とす必要もない
    _VN_STRIP="${_VN_STRIP}${_VN_STRIP:+ }$k"
  done
  return 0
}

# ユーザー設定ファイルの値（展開後）。無ければ空を出して 1 を返す。後の行が勝つ。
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

# ユーザー設定ファイルの KEY の行を KEY="VALUE" に置き換える（同じ KEY の 2 行目以降は消す）。
# 無ければ末尾に足す。ファイルが無ければ作る（0600）。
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
  # " と \ を逃がして "…" で囲む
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

# ユーザー設定ファイルから KEY の行を消す（無ければ何もしない）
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

# 辞書などのユーザーデータ。$VN_USER_DATA/NAME があればそのパス、無ければ $ROOT/data/NAME。
# どちらも無ければ空を出して 1 を返す。書き込み先が要るときは "$VN_USER_DATA/NAME" を直接使う。
#   例: TERMS="$(vn_user_file terms.tsv)"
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

# 要約テンプレートのパス。NAME が / を含めばそのまま（無ければ 1 を返す）。
# それ以外は $VN_USER_DATA/templates/NAME.md → $ROOT/data/templates/NAME.md の順。末尾の .md は省いてよい。
vn_template_path() {
  local name="$1" ud="${VN_USER_DATA:-$VN_CONFIG_DIR}"
  [ -n "$name" ] || return 1
  case "$name" in
    */*)
      printf '%s\n' "$name"
      [ -f "$name" ]; return ;;
  esac
  name="${name%.md}"
  if [ -f "$ud/templates/$name.md" ]; then
    printf '%s\n' "$ud/templates/$name.md"
  elif [ -f "$ROOT/data/templates/$name.md" ]; then
    printf '%s\n' "$ROOT/data/templates/$name.md"
  else
    return 1
  fi
}

# provider ごとのモデルと接続先の既定（config.sh と初期設定ウィザードが使う）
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

# キーチェーン（service voice-notes、account = provider 名）の API キー。無ければ 1 を返す。
vn_secret_get() {
  [ -n "$1" ] || return 2
  "$VN_SECURITY" find-generic-password -s "$VN_KEYCHAIN_SERVICE" -a "$1" -w 2>/dev/null
}

# キーチェーンに API キーを保存する（同じ account があれば置き換える）。
# 値は引数に取らず、標準入力から受ける（端末なら read -s で、画面に出さずに聞く）。
#   printf '%s\n' "$KEY" | vn_secret_set anthropic      … ウィザードから
#   vn_secret_set anthropic                              … 端末で直接（入力を聞く）
# キーをプロセスの引数（ps で見える）に載せないよう、security の対話モード（security -i）に
# 標準入力でコマンドを渡す。保存した後に読み戻して一致を確かめる。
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

# キーチェーンから API キーを消す（uninstall などで使う。無ければ何もしない）
vn_secret_delete() {
  [ -n "$1" ] || return 2
  "$VN_SECURITY" delete-generic-password -s "$VN_KEYCHAIN_SERVICE" -a "$1" >/dev/null 2>&1 || true
}
