#!/bin/bash
# config.sh の読み込み順のテスト。bash tests/sh/config-layering.sh 単体で合否を出す（失敗があれば終了コード 1）。
#   環境変数 ＞ ユーザー設定ファイル（$VN_CONFIG_DIR/config.sh）＞ config.sh の既定 の順になること、
#   ~ / $HOME の展開、provider ごとの既定、旧 YOMIYASU の読み替え、export されること を確かめる。
# 利用者の設定が混ざらないよう、config.sh と lib/config-lib.sh だけを一時ディレクトリの偽のリポジトリに写し、
# env -i で HOME も一時ディレクトリに向けて走らせる（~/.config には触らない）。
#   KEEP=1 bash tests/sh/config-layering.sh   作業ディレクトリを消さずに残す
SRC="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/vn-config-layering.XXXXXX")
cleanup() { if [ "${KEEP:-0}" = "1" ]; then echo "作業ディレクトリ: $T"; else command rm -rf "$T"; fi; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else ng "$1（期待 [$2] / 実際 [$3]）"; fi; }

R="$T/root"; H="$T/home"
mkdir -p "$R/lib" "$R/data" "$H"
cp "$SRC/config.sh" "$R/config.sh"
cp "$SRC/lib/config-lib.sh" "$R/lib/config-lib.sh"
CFG="$H/.config/voice-notes"
mkdir -p "$CFG"

# 使い方: val [VAR=値 …] -- 'シェルの式'
#   まっさらな環境（env -i）で config.sh を読み、式の出力を返す。
val() {
  local envs=()
  while [ "$1" != "--" ]; do envs[${#envs[@]}]="$1"; shift; done
  shift
  env -i HOME="$H" TMPDIR="${TMPDIR:-/tmp}" ROOT="$R" ${envs[@]+"${envs[@]}"} \
    /bin/bash -c '. "$ROOT/config.sh"; '"$1"
}
user_cfg() { printf '%s\n' "$@" > "$CFG/config.sh"; }

echo "[既定値（ユーザー設定なし）]"
command rm -f "$CFG/config.sh"
eq "VN_CONFIG_DIR の既定は ~/.config/voice-notes" "$CFG" "$(val -- 'echo "$VN_CONFIG_DIR"')"
eq "VN_USER_DATA の既定は VN_CONFIG_DIR" "$CFG" "$(val -- 'echo "$VN_USER_DATA"')"
eq "XDG_CONFIG_HOME があればその下" "$T/xdg/voice-notes" "$(val XDG_CONFIG_HOME="$T/xdg" -- 'echo "$VN_CONFIG_DIR"')"
eq "VAULT の既定は空" "" "$(val -- 'echo "$VAULT"')"
eq "MIC_NAME の既定は空" "" "$(val -- 'echo "$MIC_NAME"')"
eq "SUM_PROVIDER の既定" "ollama" "$(val -- 'echo "$SUM_PROVIDER"')"
eq "SUM_MODEL の既定（ollama）" "gemma4:latest" "$(val -- 'echo "$SUM_MODEL"')"
eq "SUM_BASE_URL の既定（ollama）" "http://localhost:11434" "$(val -- 'echo "$SUM_BASE_URL"')"
eq "SUM_TEMPLATE の既定" "minutes" "$(val -- 'echo "$SUM_TEMPLATE"')"
eq "PROFILE_FILE の既定" "$CFG/profile.txt" "$(val -- 'echo "$PROFILE_FILE"')"
eq "OUTPUT_* の既定" "obsidian daily 1" "$(val -- 'echo "$OUTPUT_TARGET $OUTPUT_LAYOUT $OUTPUT_TRANSCRIPT"')"
eq "NOTES_*_DIR の既定" "daily_notes meetings transcripts" "$(val -- 'echo "$NOTES_DAILY_DIR $NOTES_MEETING_DIR $NOTES_TRANSCRIPT_DIR"')"
eq "POLISH の既定は off（YOMIYASU も 0）" "off 0" "$(val -- 'echo "$POLISH $YOMIYASU"')"
eq "SYS_CAPTURE の既定は tap" "tap" "$(val -- 'echo "$SYS_CAPTURE"')"
eq "REC_PROC_PATTERN に rec-tap が入る" "1" "$(val -- 'case "$REC_PROC_PATTERN" in *rec-tap*) echo 1 ;; esac')"
eq "SHOTS_VAULT_DIR は VAULT が空なら空" "" "$(val -- 'echo "$SHOTS_VAULT_DIR"')"
eq "VOICES_FILE は既定でユーザーデータ側" "$CFG/voices.json" "$(val -- 'echo "$VOICES_FILE"')"
eq "SPEAKERS_DIR は VN_CONFIG_DIR の下" "$CFG/speakers" "$(val -- 'echo "$SPEAKERS_DIR"')"
eq "config.sh は標準出力に何も書かない（SwiftBar が 2 秒ごとに読む）" "" "$(val -- ':')"

echo "[provider ごとの既定]"
eq "anthropic のモデルと URL" "claude-sonnet-5-5 https://api.anthropic.com" "$(val SUM_PROVIDER=anthropic -- 'echo "$SUM_MODEL $SUM_BASE_URL"')"
eq "openai のモデルと URL" "gpt-5.5 https://api.openai.com/v1" "$(val SUM_PROVIDER=openai -- 'echo "$SUM_MODEL $SUM_BASE_URL"')"
eq "POLISH_MODEL の既定は SUM_MODEL" "gpt-5.5" "$(val SUM_PROVIDER=openai -- 'echo "$POLISH_MODEL"')"
eq "SHOT_PROVIDER の既定は SUM_PROVIDER" "anthropic claude-sonnet-5-5" "$(val SUM_PROVIDER=anthropic -- 'echo "$SHOT_PROVIDER $SHOT_MODEL"')"
eq "SHOT_PROVIDER が違えばその provider の既定のモデル" "ollama gemma4:latest http://localhost:11434" \
   "$(val SUM_PROVIDER=anthropic SHOT_PROVIDER=ollama -- 'echo "$SHOT_PROVIDER $SHOT_MODEL $SHOT_BASE_URL"')"

echo "[優先順位: 環境変数 ＞ ユーザー設定 ＞ 既定]"
user_cfg '# コメント' 'SUM_MODEL=user-model' 'export SUM_PROVIDER="anthropic"' 'VAULT=~/vault' 'MIC_NAME="外付け マイク"'
eq "ユーザー設定が既定に勝つ" "user-model" "$(val -- 'echo "$SUM_MODEL"')"
eq "export 付きの行も読む" "anthropic" "$(val -- 'echo "$SUM_PROVIDER"')"
eq "環境変数がユーザー設定に勝つ" "env-model" "$(val SUM_MODEL=env-model -- 'echo "$SUM_MODEL"')"
eq "空の環境変数も設定済みとして扱う（VAULT= で空にできる）" "" "$(val VAULT= -- 'echo "$VAULT"')"
eq "ユーザー設定の provider から SUM_BASE_URL の既定が決まる" "https://api.anthropic.com" "$(val -- 'echo "$SUM_BASE_URL"')"
eq "空白入りの値" "外付け マイク" "$(val -- 'echo "$MIC_NAME"')"
user_cfg 'SUM_MODEL=first' 'SUM_MODEL=second'
eq "同じ KEY はファイルの後の行が勝つ" "second" "$(val -- 'echo "$SUM_MODEL"')"
eq "後の行が勝っても環境変数には負ける" "env" "$(val SUM_MODEL=env -- 'echo "$SUM_MODEL"')"
user_cfg 'VN_CONFIG_DIR=/elsewhere' 'PATH=/nope' 'VN_USER_DATA=~/data'
eq "VN_CONFIG_DIR はユーザー設定では変えない" "$CFG" "$(val -- 'echo "$VN_CONFIG_DIR"')"
eq "PATH はユーザー設定では変えない" "1" "$(val -- 'case "$PATH" in /nope*) ;; *) echo 1 ;; esac')"
eq "VN_USER_DATA はユーザー設定で変えられる" "$H/data" "$(val -- 'echo "$VN_USER_DATA"')"
eq "PROFILE_FILE は VN_USER_DATA に付いていく" "$H/data/profile.txt" "$(val -- 'echo "$PROFILE_FILE"')"

echo "[~ と \$HOME の展開]"
user_cfg 'VAULT=~/notes' 'REC_DIR="$HOME/rec"' 'SHOT_NATIVE_DIR=${HOME}/shots' "SYS_NAME='~/lit \$HOME'" 'NOTES_DAILY_DIR=a~b' 'SUM_TEMPLATE=$OTHER/x' 'DIARIZE_PY=~' 'TAG_BASE=タグ # 説明'
eq "先頭の ~ を展開" "$H/notes" "$(val -- 'echo "$VAULT"')"
eq "\"…\" の中の \$HOME を展開" "$H/rec" "$(val -- 'echo "$REC_DIR"')"
eq "\${HOME} を展開" "$H/shots" "$(val -- 'echo "$SHOT_NATIVE_DIR"')"
eq "'…' はそのまま" "~/lit \$HOME" "$(val -- 'echo "$SYS_NAME"')"
eq "途中の ~ は展開しない" "a~b" "$(val -- 'echo "$NOTES_DAILY_DIR"')"
eq "\$HOME 以外の変数は展開しない" "\$OTHER/x" "$(val OTHER=zzz -- 'echo "$SUM_TEMPLATE"')"
eq "~ だけなら HOME" "$H" "$(val -- 'echo "$DIARIZE_PY"')"
eq "引用符なしの値の「 #」から後はコメント" "タグ" "$(val -- 'echo "$TAG_BASE"')"
user_cfg 'SUM_MODEL=$(touch '"$T"'/pwned)' 'TAG_MAX=`touch '"$T"'/pwned2`'
val -- 'echo "$SUM_MODEL $TAG_MAX"' >/dev/null
eq "\$(…) や \`…\` を実行しない" "no" "$([ -e "$T/pwned" ] || [ -e "$T/pwned2" ] && echo yes || echo no)"

echo "[旧 YOMIYASU の読み替え]"
command rm -f "$CFG/config.sh"
eq "YOMIYASU=1 → POLISH=claude-cli" "claude-cli 1" "$(val YOMIYASU=1 -- 'echo "$POLISH $YOMIYASU"')"
eq "YOMIYASU=0 → POLISH=off" "off 0" "$(val YOMIYASU=0 -- 'echo "$POLISH $YOMIYASU"')"
eq "POLISH があれば YOMIYASU より勝つ" "api 0" "$(val YOMIYASU=1 POLISH=api -- 'echo "$POLISH $YOMIYASU"')"
user_cfg 'YOMIYASU=1'
eq "ユーザー設定の YOMIYASU=1 も読む" "claude-cli" "$(val -- 'echo "$POLISH"')"

echo "[export（Python 側から読める）]"
user_cfg 'SUM_TEMPLATE=sales' 'MY_EXTRA=1'
eq "新しい変数とユーザー設定の変数が export される" "sales obsidian transcripts tap ollama 1" \
   "$(val -- 'python3 -c "import os; e=os.environ; print(e[\"SUM_TEMPLATE\"], e[\"OUTPUT_TARGET\"], e[\"NOTES_TRANSCRIPT_DIR\"], e[\"SYS_CAPTURE\"], e[\"SUM_PROVIDER\"], e[\"MY_EXTRA\"])"')"

echo "[vn_require_vault]"
command rm -f "$CFG/config.sh"
out="$(val -- 'vn_require_vault; echo 通過' 2>&1)"; rc=$?
eq "VAULT が空なら終了コード 1 で止まる" "1" "$rc"
case "$out" in *"voice-notes setup"*) ok "止まるときに voice-notes setup を案内する" ;; *) ng "止まるときに voice-notes setup を案内する（$out）" ;; esac
eq "VAULT があれば通る" "通過" "$(val VAULT="$T/v" -- 'vn_require_vault; echo 通過')"
user_cfg "VAULT=$T/v2"
eq "ユーザー設定の VAULT でも通る" "通過" "$(val -- 'vn_require_vault; echo 通過')"

echo
echo "合計: ok ${PASS} / NG ${FAIL}"
[ "$FAIL" -eq 0 ]
