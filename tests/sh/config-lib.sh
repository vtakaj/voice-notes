#!/bin/bash
# lib/config-lib.sh の関数のテスト。bash tests/sh/config-lib.sh 単体で合否を出す（失敗があれば終了コード 1）。
#   vn_config_get / set / unset / path、vn_user_file、vn_template_path、vn_secret_get / set（security はスタブ）。
# 偽のリポジトリ（data/ が空）と一時ディレクトリの VN_CONFIG_DIR を使う。本物のキーチェーンには触らない。
#   KEEP=1 bash tests/sh/config-lib.sh   作業ディレクトリを消さずに残す
SRC="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/vn-config-lib.XXXXXX")
cleanup() { if [ "${KEEP:-0}" = "1" ]; then echo "作業ディレクトリ: $T"; else command rm -rf "$T"; fi; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else ng "$1（期待 [$2] / 実際 [$3]）"; fi; }
check() { local d="$1"; shift; if "$@"; then ok "$d"; else ng "$d"; fi; }
not() { ! "$@"; }

R="$T/root"
mkdir -p "$R/lib" "$R/data/templates"
cp "$SRC/lib/config-lib.sh" "$R/lib/config-lib.sh"
unset VN_USER_DATA XDG_CONFIG_HOME VN_SECURITY VN_KEYCHAIN_SERVICE
export HOME="$T/home"; mkdir -p "$HOME"
ROOT="$R"
VN_CONFIG_DIR="$T/cfg"
. "$R/lib/config-lib.sh"
F="$T/cfg/config.sh"

echo "[vn_config_path / set / get / unset]"
eq "vn_config_path" "$F" "$(vn_config_path)"
vn_config_get VAULT >/dev/null 2>&1; eq "ファイルが無ければ get は 1" "1" "$?"
vn_config_set VAULT '~/notes'
check "set でファイルを作る" [ -f "$F" ]
eq "新しく作ったファイルは 0600" "600" "$(stat -f %Lp "$F")"
eq "get は展開した値を返す" "$HOME/notes" "$(vn_config_get VAULT)"
check "値は \"…\" で囲んで書く" grep -qx 'VAULT="~/notes"' "$F"
vn_config_set SUM_MODEL a
vn_config_set SUM_MODEL b
eq "同じ KEY は置き換える（行は 1 つ）" "1" "$(grep -c '^SUM_MODEL=' "$F")"
eq "置き換えた値" "b" "$(vn_config_get SUM_MODEL)"
vn_config_set OUTPUT_LAYOUT meeting
eq "無い KEY は末尾に足す" 'OUTPUT_LAYOUT="meeting"' "$(tail -1 "$F")"

# 手で書いたファイル（コメント・export・重複・別の書き方）
printf '%s\n' '# 手書きのコメント' 'export SUM_PROVIDER=openai   # 説明' 'SUM_PROVIDERX=keep' '  SUM_PROVIDER="old"' 'TAG_MAX=3' > "$F"
chmod 644 "$F"
vn_config_set SUM_PROVIDER anthropic
eq "export 付き・字下げの行も置き換え、2 行目以降は消す" "1" "$(grep -c 'SUM_PROVIDER=' "$F")"
eq "置き換えた行は最初の位置" 'SUM_PROVIDER="anthropic"' "$(sed -n '2p' "$F")"
check "似た名前の KEY（SUM_PROVIDERX）は触らない" grep -qx 'SUM_PROVIDERX=keep' "$F"
check "コメント行は残す" grep -qx '# 手書きのコメント' "$F"
eq "書き換えたファイルは 0600" "600" "$(stat -f %Lp "$F")"
vn_config_set MIC_NAME 'He said "hi" \ # x'
eq "\" と \\ と # を含む値を書いて読み戻せる" 'He said "hi" \ # x' "$(vn_config_get MIC_NAME)"
vn_config_set SYS_NAME '外付け マイク'
eq "空白と日本語の値" "外付け マイク" "$(vn_config_get SYS_NAME)"
vn_config_unset TAG_MAX
check "unset で行が消える" not grep -q '^TAG_MAX=' "$F"
vn_config_get TAG_MAX >/dev/null; eq "消した KEY の get は 1" "1" "$?"
vn_config_unset NOT_THERE; eq "無い KEY の unset は 0" "0" "$?"
vn_config_set 'BAD-KEY' x 2>/dev/null; eq "変数名でない KEY は 2" "2" "$?"
vn_config_set '1ABC' x 2>/dev/null; eq "数字で始まる KEY は 2" "2" "$?"
check "一時ファイルを残さない" [ -z "$(ls -A "$T/cfg" | grep '^\.config\.sh\.')" ]

echo "[vn_config_load]"
printf '%s\n' 'LOADED_A=1' 'LOADED_B=~/b' 'PRESET=file' > "$F"
unset LOADED_A LOADED_B; PRESET=env
vn_config_load
eq "未設定の変数に入る" "1" "$LOADED_A"
eq "~ を展開する" "$HOME/b" "$LOADED_B"
eq "設定済みの変数は上書きしない" "env" "$PRESET"
eq "取り込んだ変数は export される" "1" "$(/bin/bash -c 'echo "$LOADED_A"')"

echo "[vn_user_file]"
export VN_USER_DATA="$T/ud"; mkdir -p "$VN_USER_DATA"
vn_user_file terms.tsv >/dev/null; eq "どこにも無ければ 1" "1" "$?"
eq "どこにも無ければ空" "" "$(vn_user_file terms.tsv)"
echo old > "$R/data/terms.tsv"
eq "ユーザーに無ければ data/（migrate 前の作者の環境）" "$R/data/terms.tsv" "$(vn_user_file terms.tsv)"
echo new > "$VN_USER_DATA/terms.tsv"
eq "ユーザーにあればそちら" "$VN_USER_DATA/terms.tsv" "$(vn_user_file terms.tsv)"
unset VN_USER_DATA
mkdir -p "$T/cfg"; echo x > "$T/cfg/me.txt"
eq "VN_USER_DATA が無ければ VN_CONFIG_DIR を見る" "$T/cfg/me.txt" "$(vn_user_file me.txt)"

echo "[vn_template_path]"
export VN_USER_DATA="$T/ud"
vn_template_path minutes >/dev/null; eq "無ければ 1" "1" "$?"
printf -- '---\nname: 議事録\n---\n' > "$R/data/templates/minutes.md"
eq "出荷のテンプレート" "$R/data/templates/minutes.md" "$(vn_template_path minutes)"
eq "末尾の .md は省いてよい" "$R/data/templates/minutes.md" "$(vn_template_path minutes.md)"
mkdir -p "$VN_USER_DATA/templates"; printf -- '---\nname: 自分用\n---\n' > "$VN_USER_DATA/templates/minutes.md"
eq "同じ名前ならユーザーのものが勝つ" "$VN_USER_DATA/templates/minutes.md" "$(vn_template_path minutes)"
eq "/ を含めばそのまま" "$T/x/my.md" "$(vn_template_path "$T/x/my.md")"
vn_template_path "$T/x/my.md" >/dev/null; eq "/ を含むパスが無ければ 1" "1" "$?"

echo "[vn_default_model / vn_default_base_url]"
eq "ollama" "gemma4:latest http://localhost:11434" "$(vn_default_model ollama) $(vn_default_base_url ollama)"
eq "anthropic" "claude-sonnet-5-5 https://api.anthropic.com" "$(vn_default_model anthropic) $(vn_default_base_url anthropic)"
eq "openai" "gpt-5.5 https://api.openai.com/v1" "$(vn_default_model openai) $(vn_default_base_url openai)"

echo "[vn_secret_get / vn_secret_set（security はスタブ）]"
STORE="$T/keychain.txt"; ARGV="$T/security-argv.txt"
cat > "$T/security" <<STUB
#!/bin/bash
# security のスタブ。項目を $STORE に「service<TAB>account<TAB>値」で溜める。引数は $ARGV に残す。
echo "\$*" >> "$ARGV"
store="$STORE"
add() { # 引数: add-generic-password の引数
  local s="" a="" w="" u=0
  while [ \$# -gt 0 ]; do
    case "\$1" in -s) s="\$2"; shift ;; -a) a="\$2"; shift ;; -w) w="\$2"; shift ;; -U) u=1 ;; esac
    shift
  done
  touch "\$store"; grep -v "^\$s	\$a	" "\$store" > "\$store.tmp"; mv "\$store.tmp" "\$store"
  printf '%s\t%s\t%s\n' "\$s" "\$a" "\$w" >> "\$store"
}
case "\$1" in
  -i) while read -r cmd rest; do [ "\$cmd" = add-generic-password ] && add \$rest; done ;;
  add-generic-password) shift; add "\$@" ;;
  find-generic-password)
    shift; s=""; a=""
    while [ \$# -gt 0 ]; do case "\$1" in -s) s="\$2"; shift ;; -a) a="\$2"; shift ;; esac; shift; done
    line=\$(grep "^\$s	\$a	" "\$store" 2>/dev/null | head -1)
    [ -n "\$line" ] || { echo "security: The specified item could not be found in the keychain." >&2; exit 44; }
    printf '%s\n' "\${line##*	}" ;;
esac
STUB
chmod +x "$T/security"
VN_SECURITY="$T/security"
vn_secret_get anthropic >/dev/null 2>&1; eq "無ければ get は 0 以外" "1" "$([ $? -ne 0 ] && echo 1)"
printf '%s\n' 'sk-ant-TESTKEY123456' | vn_secret_set anthropic; eq "標準入力から set" "0" "$?"
eq "set した値を get で読める" "sk-ant-TESTKEY123456" "$(vn_secret_get anthropic)"
check "キーはプロセスの引数に出ない" not grep -q 'TESTKEY' "$ARGV"
check "service は voice-notes" grep -q "^voice-notes	anthropic	" "$STORE"
printf '%s\n' 'sk-ant-NEWKEY' | vn_secret_set anthropic
eq "同じ account は置き換える" "sk-ant-NEWKEY" "$(vn_secret_get anthropic)"
eq "置き換えても項目は 1 つ" "1" "$(grep -c "	anthropic	" "$STORE")"
printf '%s\n' 'sk-openai-1' | vn_secret_set openai
eq "account ごとに別に持つ" "sk-ant-NEWKEY sk-openai-1" "$(vn_secret_get anthropic) $(vn_secret_get openai)"
vn_secret_set anthropic VALUE 2>/dev/null </dev/null; eq "値を引数で渡すと 2（引数に載せない）" "2" "$?"
printf '\n' | vn_secret_set anthropic 2>/dev/null; eq "空のキーは 1" "1" "$?"
printf '%s\n' 'sk bad' | vn_secret_set anthropic 2>/dev/null; eq "空白入りのキーは 1" "1" "$?"
eq "失敗しても前の値は残る" "sk-ant-NEWKEY" "$(vn_secret_get anthropic)"
printf '%s' 'sk-no-newline' | vn_secret_set openai; eq "末尾に改行が無くても読む" "sk-no-newline" "$(vn_secret_get openai)"
printf '%s\r\n' 'sk-crlf' | vn_secret_set openai; eq "末尾の CR を落とす" "sk-crlf" "$(vn_secret_get openai)"

echo "[vn_env_strip_names / lib/run-clean.sh]"
# メニューから Terminal に渡すときに落とす環境変数（壊れた値が設定ファイルに勝たないようにする）
printf '%s\n' 'SUM_MODEL="${SUM_MODEL:-x}"' 'export TAG_BASE="${TAG_BASE:-文字起こし}"' \
  'MIC_NAME="${MIC_NAME:-}"' '  1) POLISH=claude-cli ;;' > "$R/config.sh"
printf '%s\n' 'ONLY_IN_FILE=1' > "$F"
unset SUM_MODEL TAG_BASE MIC_NAME ONLY_IN_FILE
export SUM_MODEL=env-model TAG_BASE=env-tag ONLY_IN_FILE=env
vn_env_strip_names
eq "環境にある設定変数を並べる" "ONLY_IN_FILE SUM_MODEL TAG_BASE" "$_VN_STRIP"
check "環境に無い変数は並べない" not sh -c "case ' $_VN_STRIP ' in *' MIC_NAME '*) exit 0 ;; *) exit 1 ;; esac"
check "置き場所（PATH / HOME）は落とさない" not sh -c "case ' $_VN_STRIP ' in *' PATH '*|*' HOME '*) exit 0 ;; *) exit 1 ;; esac"
# run-clean.sh は落としてから exec する（偽のリポジトリに置いて本物と同じ構成で動かす）
cp "$SRC/lib/run-clean.sh" "$R/lib/run-clean.sh"; chmod +x "$R/lib/run-clean.sh"
eq "run-clean.sh が環境変数を落とす" "[]" \
  "$(VN_CONFIG_DIR="$VN_CONFIG_DIR" "$R/lib/run-clean.sh" /bin/sh -c 'echo "[$SUM_MODEL]"')"
eq "run-clean.sh は落とさない変数を残す" "[$HOME]" \
  "$("$R/lib/run-clean.sh" /bin/sh -c 'echo "[$HOME]"')"
"$R/lib/run-clean.sh" >/dev/null 2>&1; eq "コマンドが無ければ 2" "2" "$?"
unset SUM_MODEL TAG_BASE ONLY_IN_FILE
vn_env_strip_names
eq "環境変数が無ければ空" "" "$_VN_STRIP"
command rm -f "$R/config.sh" "$R/lib/run-clean.sh"

echo
echo "合計: ok ${PASS} / NG ${FAIL}"
[ "$FAIL" -eq 0 ]
