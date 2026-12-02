# voice-notes config … ユーザー設定（$VN_CONFIG_DIR/config.sh）を見る・変える
#   voice-notes config list            主な設定の値と出どころ（環境変数 / ユーザー設定 / 既定）
#   voice-notes config get KEY         ユーザー設定ファイルの値（無ければ終了コード 1）
#   voice-notes config set KEY VALUE   ユーザー設定ファイルに書く（あれば置き換える）
#   voice-notes config unset KEY       ユーザー設定ファイルから消す（既定値に戻る）
#   voice-notes config edit            ${EDITOR}（無ければ vi）で開く
#   voice-notes config path            ユーザー設定ファイルのパス
# API キーはファイルに書かない（voice-notes setup がキーチェーンに保存する）。

# 主な設定（config list で出す順）
VN_MAIN_KEYS="VAULT OUTPUT_TARGET OUTPUT_LAYOUT OUTPUT_TRANSCRIPT NOTES_DAILY_DIR NOTES_MEETING_DIR NOTES_TRANSCRIPT_DIR
REC_DIR MIC_NAME SYS_NAME REC_MIC ASR_ENGINE ASR_LANG
SUM_PROVIDER SUM_MODEL SUM_BASE_URL SUM_TEMPLATE PROFILE_FILE SHOT_PROVIDER SHOT_MODEL POLISH POLISH_MODEL
DIARIZE AUTO_REC_APPS MEETING_TITLE SHOTS REC_KEEP_DAYS VN_CONFIG_DIR VN_USER_DATA"

# 伏せる値（API キー・トークンなど）か
vn_is_secret_key() {
  case "$1" in
    *API_KEY*|*TOKEN*|*SECRET*|*PASSWORD*|*PASSWD*) return 0 ;;
  esac
  return 1
}

# config.sh（リポジトリ）に既定のある変数か
vn_known_key() {
  # 「KEY=」の形のほか、POLISH のように case の中で決める変数（「1) KEY=値 ;;」）も既定ありとみなす
  grep -qE "^[[:space:]]*(export[[:space:]]+)?$1=|^[[:space:]]*[^#)]+\) $1=" "$ROOT/config.sh"
}

vn_config_list() {
  local f k v src
  f="$(vn_config_path)"
  echo "ユーザー設定ファイル: $f$([ -f "$f" ] || echo "（まだありません）")"
  echo
  for k in $VN_MAIN_KEYS; do
    v="${!k}"
    if [ -n "${VN_ENV_BEFORE:-}" ] && case "$VN_ENV_BEFORE" in *" $k "*) true ;; *) false ;; esac; then
      src="環境変数"
    elif vn_config_get "$k" >/dev/null 2>&1; then
      src="ユーザー設定"
    else
      src="既定"
    fi
    printf '  %-22s %s  （%s）\n' "$k" "${v:-（空）}" "$src"
  done
  # ユーザー設定ファイルにだけある変数も出す
  if [ -f "$f" ]; then
    local extra="" line
    while IFS= read -r line || [ -n "$line" ]; do
      _vn_parse_line "$line" || continue
      case " $(echo $VN_MAIN_KEYS) " in *" $_VN_KEY "*) continue ;; esac
      v="$_VN_VAL"; vn_is_secret_key "$_VN_KEY" && v="****（伏せています）"
      extra="$extra$(printf '  %-22s %s' "$_VN_KEY" "$v")
"
    done < "$f"
    if [ -n "$extra" ]; then
      echo
      echo "ユーザー設定ファイルにあるその他の変数:"
      printf '%s' "$extra"
    fi
  fi
  if [ -n "${VN_API_KEY:-}" ]; then
    echo
    echo "  VN_API_KEY             ****（環境変数で設定されています）"
  fi
}

sub="${1:-list}"
[ $# -gt 0 ] && shift
case "$sub" in
  list|ls)
    vn_config_list ;;
  get)
    [ $# -eq 1 ] || { echo "使い方: voice-notes config get KEY" >&2; exit 2; }
    vn_config_get "$1"; exit $? ;;
  set)
    [ $# -eq 2 ] || { echo "使い方: voice-notes config set KEY VALUE（値に空白があれば \"…\" で囲む）" >&2; exit 2; }
    key="$1"; val="$2"
    _vn_valid_key "$key" || { echo "変数名が正しくありません: $key" >&2; exit 2; }
    if vn_is_secret_key "$key"; then
      echo "API キーやトークンはファイルに書きません。voice-notes setup でキーチェーンに保存してください" >&2
      echo "  （一時的に使うなら環境変数で: VN_API_KEY=… voice-notes …）" >&2
      exit 2
    fi
    case "$key" in
      VN_CONFIG_DIR|ROOT|DATA|LIB|PATH|HOME)
        echo "$key はユーザー設定ファイルでは変えられません（環境変数で与えてください）" >&2; exit 2 ;;
    esac
    vn_known_key "$key" || echo "⚠ $key は config.sh に既定の無い変数です（綴りを確かめてください）。そのまま書きます" >&2
    vn_config_set "$key" "$val" || exit 1
    echo "$key=\"$val\" を書きました（$(vn_config_path)）"
    case "$VN_ENV_BEFORE" in
      *" $key "*) echo "⚠ 環境変数 $key が設定されているため、このシェルでは環境変数の値が優先されます" >&2 ;;
    esac ;;
  unset)
    [ $# -eq 1 ] || { echo "使い方: voice-notes config unset KEY" >&2; exit 2; }
    vn_config_unset "$1" || exit 1
    echo "$1 をユーザー設定から消しました（既定値に戻ります）" ;;
  edit)
    f="$(vn_config_path)"
    if [ ! -f "$f" ]; then
      mkdir -p "$(dirname "$f")" || exit 1
      ( umask 077; {
          echo "# voice-notes のユーザー設定。KEY=\"value\" を 1 行に 1 つ書く。"
          echo "# 書ける変数と既定値は $ROOT/config.sh を参照。"
        } > "$f" )
    fi
    exec ${EDITOR:-vi} "$f" ;;
  path)
    vn_config_path ;;
  -h|--help|help)
    sed -n '2,9p' "$LIB/cli/config.sh" | sed 's/^# \{0,1\}//' ;;
  *)
    echo "不明なサブコマンド: config ${sub}（list / get / set / unset / edit / path）" >&2; exit 2 ;;
esac
exit 0
