#!/bin/bash
SRC="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/vn-cli-commands.XXXXXX")
cleanup() { if [ "${KEEP:-0}" = "1" ]; then echo "作業ディレクトリ: $T"; else command rm -rf "$T"; fi; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else ng "$1（期待 [$2] / 実際 [$3]）"; fi; }
contains() { case "$3" in *"$2"*) ok "$1" ;; *) ng "$1（「$2」が無い: $3）" ;; esac; }

R="$T/root"
mkdir -p "$R/bin" "$R/lib" "$R/data"
cp "$SRC/bin/voice-notes" "$R/bin/"; cp "$SRC/config.sh" "$R/"; cp "$SRC/lib/config-lib.sh" "$R/lib/"
cp -R "$SRC/lib/cli" "$R/lib/cli"
H="$T/home"; C="$T/cfg"; mkdir -p "$H"

vn() {
  local envs=()
  while [ "$1" != "--" ]; do envs[${#envs[@]}]="$1"; shift; done
  shift
  env -i VN_APP_RUN=0 HOME="$H" TMPDIR="${TMPDIR:-/tmp}" PATH=/usr/bin:/bin VN_CONFIG_DIR="$C" ${envs[@]+"${envs[@]}"} \
    /bin/bash "$R/bin/voice-notes" "$@"
}

echo "[入口]"
out="$(vn -- help)"; eq "help は 0" "0" "$?"
contains "help にコマンドの一覧" "doctor" "$out"
out="$(vn -- 2>&1)"; eq "引数なしは help（0）" "0" "$?"
out="$(vn -- nosuch 2>&1)"; eq "不明なコマンドは 2" "2" "$?"
contains "不明なコマンドを知らせる" "不明なコマンド: nosuch" "$out"
out="$(vn -- '../x' 2>&1)"; eq "パスのようなコマンド名は受け付けない" "2" "$?"
out="$(vn -- version)"; eq "version は 0" "0" "$?"
contains "version に voice-notes" "voice-notes" "$out"
out="$(vn -- setup 2>&1)"; eq "ウィザードが無ければ setup は 1" "1" "$?"
contains "ウィザードが無いことを知らせる" "初期設定ウィザードはまだ入っていません" "$out"
mkdir -p "$R/lib/setup"; printf '%s\n' 'echo "wizard $*"' > "$R/lib/setup/main.sh"
eq "ウィザードがあれば引数ごと渡す" "wizard --defaults" "$(vn -- setup --defaults)"
command rm -rf "$R/lib/setup"

echo "[config set / get / unset]"
# shellcheck disable=SC2088  # the test stores a literal ~ and checks that get expands it, so it must not expand here
out="$(vn -- config set VAULT '~/notes')"; eq "set は 0" "0" "$?"
eq "set でファイルを作る（0600）" "600" "$(stat -f %Lp "$C/config.sh" 2>/dev/null)"
eq "get は展開した値" "$H/notes" "$(vn -- config get VAULT)"
eq "set した値が設定として効く" "$H/notes" "$(env -i VN_APP_RUN=0 HOME="$H" VN_CONFIG_DIR="$C" ROOT="$R" /bin/bash -c '. "$ROOT/config.sh"; echo "$VAULT"')"
vn -- config set SUM_MODEL a >/dev/null; vn -- config set SUM_MODEL b >/dev/null
eq "set を繰り返しても行は 1 つ" "1" "$(grep -c '^SUM_MODEL=' "$C/config.sh")"
eq "置き換えた値" "b" "$(vn -- config get SUM_MODEL)"
vn -- config get NOPE >/dev/null; eq "無い KEY の get は 1" "1" "$?"
vn -- config unset SUM_MODEL >/dev/null; eq "unset は 0" "0" "$?"
vn -- config get SUM_MODEL >/dev/null; eq "unset した KEY の get は 1" "1" "$?"
out="$(vn -- config set ANTHROPIC_API_KEY sk-x 2>&1)"; eq "API キーは書かない（2）" "2" "$?"
if grep -q 'sk-x' "$C/config.sh"; then ng "API キーがファイルに無い"; else ok "API キーがファイルに無い"; fi
out="$(vn -- config set VN_CONFIG_DIR /x 2>&1)"; eq "VN_CONFIG_DIR は書かない（2）" "2" "$?"
out="$(vn -- config set 'A-B' 1 2>&1)"; eq "変数名でない KEY は 2" "2" "$?"
out="$(vn -- config set TYPO_VAR 1 2>&1)"; eq "既定の無い変数も書ける（0）" "0" "$?"
contains "既定の無い変数は警告する" "既定の無い変数" "$out"
out="$(vn -- config set ONLYKEY 2>&1)"; eq "値が無ければ 2" "2" "$?"
eq "config path" "$C/config.sh" "$(vn -- config path)"
out="$(vn SUM_PROVIDER=openai -- config list)"; eq "config list は 0" "0" "$?"
contains "list に出どころ（ユーザー設定）" "ユーザー設定" "$out"
contains "list に出どころ（環境変数）" "openai  （環境変数）" "$out"
contains "list に出どころ（既定）" "（既定）" "$out"
contains "list にユーザー設定だけの変数" "TYPO_VAR" "$out"
contains "list に SUM_LANG" "SUM_LANG" "$out"
out="$(vn VN_API_KEY=sk-envSECRET -- config list)"
case "$out" in *envSECRET*) ng "list は環境変数の API キーを出さない" ;; *) ok "list は環境変数の API キーを出さない" ;; esac

echo "[templates（無いとき・あるとき）]"
out="$(vn -- templates list)"; eq "テンプレートが無くても list は 0" "0" "$?"
contains "無いことを知らせる" "テンプレートがありません" "$out"
eq "--names は空" "" "$(vn -- templates list --names)"
mkdir -p "$R/data/templates"
printf '%s\n' '---' 'name: 議事録' 'description: 会議の議事録' 'sections:' '  - 概要' '  - タスク' 'task_table: タスク' 'title: true' '---' '本文' > "$R/data/templates/minutes.md"
out="$(vn -- templates list)"
contains "list に名前と説明" "minutes      議事録 … 会議の議事録" "$out"
contains "今の SUM_TEMPLATE に *" "* minutes" "$out"
eq "--names は名前だけ" "minutes" "$(vn -- templates list --names)"
out="$(vn -- templates show minutes 2>/dev/null)"; contains "show で中身" "本文" "$out"
vn -- templates show nosuch >/dev/null 2>&1; eq "無いテンプレートの show は 1" "1" "$?"
out="$(vn -- templates check minutes)"; eq "check（合格）は 0" "0" "$?"
out="$(vn -- templates new mine --from minutes)"; eq "new は 0" "0" "$?"
[ -f "$C/templates/mine.md" ] && ok "new で \$VN_USER_DATA/templates/ に作る" || ng "new で \$VN_USER_DATA/templates/ に作る"
vn -- templates new mine >/dev/null 2>&1; eq "同じ名前の new は 1" "1" "$?"
vn -- templates new '../evil' >/dev/null 2>&1; eq "/ を含む名前の new は 2" "2" "$?"
printf '%s\n' '---' 'name: 壊れ' '---' > "$C/templates/broken.md"
out="$(vn -- templates check broken)"; eq "sections の無いテンプレートの check は 1" "1" "$?"
out="$(vn -- templates list)"; contains "ユーザーのテンプレートに印" "（ユーザー）" "$out"

echo "[templates（言語版 <名前>.en.md）]"
printf '%s\n' '---' 'name: Minutes' 'sections:' '  - Overview' '---' 'English body' > "$R/data/templates/minutes.en.md"
eq "--names に言語版は出ない" "broken mine minutes" "$(vn -- templates list --names | tr '\n' ' ' | sed 's/ $//')"
out="$(vn -- templates show minutes 2>/dev/null)"; contains "SUM_LANG 無しは日本語版" "本文" "$out"
out="$(vn SUM_LANG=en -- templates show minutes 2>/dev/null)"; contains "SUM_LANG=en は英語版" "English body" "$out"
out="$(vn ASR_LANG=en -- templates show minutes 2>/dev/null)"; contains "ASR_LANG=en でも英語版" "English body" "$out"
out="$(vn SUM_LANG=fr -- templates show minutes 2>/dev/null)"; contains "知らない言語は日本語版" "本文" "$out"
out="$(vn SUM_LANG=en -- templates show mine 2>/dev/null)"; contains "英語版の無いテンプレートはそのまま" "本文" "$out"
printf '%s\n' '---' 'name: My minutes' 'sections:' '  - Points' '---' 'User English body' > "$C/templates/minutes.en.md"
out="$(vn SUM_LANG=en -- templates show minutes 2>/dev/null)"; contains "ユーザーの英語版が同梱の英語版に勝つ" "User English body" "$out"
out="$(vn SUM_LANG=en -- templates list)"; contains "SUM_LANG=en の list は英語版の表示名" "minutes      My minutes" "$out"
case "$out" in *minutes.en*) ng "list に言語版は別項目として出ない" ;; *) ok "list に言語版は別項目として出ない" ;; esac

echo "[profiles（無いとき・あるとき）]"
out="$(vn -- profiles list)"; eq "プリセットが無くても list は 0" "0" "$?"
contains "無いことを知らせる" "プリセットがありません" "$out"
mkdir -p "$R/data/profiles"
printf '%s\n' '「自分」はソフトウェアエンジニア。' > "$R/data/profiles/it-engineer.txt"
printf '%s\n' '「自分」は営業。' > "$R/data/profiles/sales.txt"
eq "--names" "it-engineer sales" "$(vn -- profiles list --names | tr '\n' ' ' | sed 's/ $//')"
out="$(vn -- profiles use sales)"; eq "use は 0" "0" "$?"
eq "use で profile.txt に写す" "「自分」は営業。" "$(cat "$C/profile.txt")"
echo "自分で書き足した" >> "$C/profile.txt"
vn -- profiles use it-engineer >/dev/null
eq "既にあれば .bak に退避" "自分で書き足した" "$(tail -1 "$C/profile.txt.bak")"
eq "新しい内容" "「自分」はソフトウェアエンジニア。" "$(cat "$C/profile.txt")"
vn -- profiles use nosuch >/dev/null 2>&1; eq "無いプリセットの use は 1" "1" "$?"
printf '%s\n' 'You are in sales.' > "$R/data/profiles/sales.en.txt"
eq "--names に言語版は出ない" "it-engineer sales" "$(vn -- profiles list --names | tr '\n' ' ' | sed 's/ $//')"
eq "SUM_LANG=en の show は英語版" "You are in sales." "$(vn SUM_LANG=en -- profiles show sales)"
eq "英語版の無いプリセットの show はそのまま" "「自分」はソフトウェアエンジニア。" "$(vn SUM_LANG=en -- profiles show it-engineer)"
out="$(vn SUM_LANG=en -- profiles use sales)"; eq "SUM_LANG=en の use は 0" "0" "$?"
eq "SUM_LANG=en は profile.en.txt に写す" "You are in sales." "$(cat "$C/profile.en.txt")"
eq "profile.txt は触らない" "「自分」はソフトウェアエンジニア。" "$(cat "$C/profile.txt")"

echo "[migrate]"
command rm -f "$C/profile.txt" "$C/profile.txt.bak"
echo "data の terms" > "$R/data/terms.tsv"
echo "data の me" > "$R/data/me.txt"
echo "data の voices" > "$R/data/voices.json"
echo "既存の terms" > "$C/terms.tsv"
out="$(vn -- migrate --dry-run)"; eq "dry-run は 0" "0" "$?"
[ -f "$R/data/terms.tsv" ] && [ "$(cat "$C/terms.tsv")" = "既存の terms" ] && [ ! -e "$C/profile.txt" ] \
  && ok "dry-run は何も動かさない" || ng "dry-run は何も動かさない"
eq "migrate 前: vn_user_file は data/ を返す" "$R/data/me.txt" \
   "$(env -i VN_APP_RUN=0 HOME="$H" VN_CONFIG_DIR="$C" ROOT="$R" /bin/bash -c '. "$ROOT/config.sh"; vn_user_file me.txt')"
eq "migrate 前: VOICES_FILE は data/voices.json" "$R/data/voices.json" \
   "$(env -i VN_APP_RUN=0 HOME="$H" VN_CONFIG_DIR="$C" ROOT="$R" /bin/bash -c '. "$ROOT/config.sh"; echo "$VOICES_FILE"')"
out="$(vn -- migrate)"; eq "migrate は 0" "0" "$?"
[ ! -e "$R/data/terms.tsv" ] && [ ! -e "$R/data/me.txt" ] && [ ! -e "$R/data/voices.json" ] \
  && ok "data/ には残さない" || ng "data/ には残さない"
eq "移した内容" "data の terms" "$(cat "$C/terms.tsv")"
eq "宛先にあったものは .bak に退避" "既存の terms" "$(cat "$C/terms.tsv.bak")"
eq "me.txt も移す" "data の me" "$(cat "$C/me.txt")"
eq "profile.txt が無ければ it-engineer から作る" "「自分」はソフトウェアエンジニア。" "$(cat "$C/profile.txt" 2>/dev/null)"
eq "移したファイルは自分だけが読める" "600" "$(stat -f %Lp "$C/me.txt")"
eq "migrate 後: VOICES_FILE はユーザーデータ側" "$C/voices.json" \
   "$(env -i VN_APP_RUN=0 HOME="$H" VN_CONFIG_DIR="$C" ROOT="$R" /bin/bash -c '. "$ROOT/config.sh"; echo "$VOICES_FILE"')"
echo "2 回目の terms" > "$R/data/terms.tsv"
vn -- migrate >/dev/null
[ -n "$(find "$C" -mindepth 1 -maxdepth 1 -name 'terms.tsv.bak.*' -print -quit)" ] && ok ".bak が既にあれば日時を付けて退避" || ng ".bak が既にあれば日時を付けて退避"
eq "既にある profile.txt は上書きしない" "「自分」はソフトウェアエンジニア。" "$(cat "$C/profile.txt")"
out="$(vn -- migrate)"; contains "移すものが無ければそう言う" "移すものはありません" "$out"

echo
echo "合計: ok ${PASS} / NG ${FAIL}"
[ "$FAIL" -eq 0 ]
