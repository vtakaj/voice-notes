#!/bin/bash
# 初期設定ウィザード（lib/setup/main.sh）のテスト。bash tests/sh/setup-defaults.sh 単体で合否を出す（失敗があれば終了コード 1）。
#   ・--defaults が対話なしで通り、ユーザー設定ファイルに VAULT OUTPUT_TARGET SYS_CAPTURE SUM_PROVIDER SUM_TEMPLATE が書かれること
#   ・既存の値を既定にすること（2 回目の --defaults で値が変わらない）
#   ・RAM に合わせたモデルの提案、Ollama が無ければ brew install --cask ollama、ollama pull
#   ・試し録り（rec-tap --probe）が権限なしを返したときに、手作業の一覧へ載せること
#   ・標準入力で答えたとき（anthropic を選び、API キーをキーチェーンへ。キーはファイルにも引数にも出さない）
#   ・規程の確認に n と答えたら ollama に戻ること
# brew / ollama / security / open / osascript / ffmpeg / SwitchAudioSource / rec-tap / llm.py / doctor は
# すべてスタブ（呼ばれた引数を calls.log に書くだけ）。HOME と VN_CONFIG_DIR は一時ディレクトリ。
#   KEEP=1 bash tests/sh/setup-defaults.sh   作業ディレクトリを消さずに残す
SRC="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/vn-setup.XXXXXX")
cleanup() { if [ "${KEEP:-0}" = "1" ]; then echo "作業ディレクトリ: $T"; else command rm -rf "$T"; fi; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else ng "$1（期待 [$2] / 実際 [$3]）"; fi; }
has()   { if grep -qF -- "$3" "$2"; then ok "$1"; else ng "$1（「$3」が無い）"; fi; }
hasnt() { if grep -qF -- "$3" "$2"; then ng "$1（「$3」がある）"; else ok "$1"; fi; }

# --- スタブ ---
S="$T/stubs"; mkdir -p "$S" "$T/keychain"
CALLS="$T/calls.log"
mkstub() { # 名前 本体
  printf '#!/bin/bash\necho "%s $*" >> "%s"\n%s\n' "$1" "$CALLS" "$2" > "$S/$1"
  chmod +x "$S/$1"
}
mkstub brew 'case "$*" in *"install --cask ollama"*) [ -n "${STUB_OLLAMA_LATE:-}" ] && cp "'"$S"'/ollama" "$STUB_OLLAMA_LATE" ;; esac; exit 0'
mkstub ollama 'case "$1" in list) echo "NAME ID SIZE MODIFIED"; [ -n "${STUB_OLLAMA_HAS:-}" ] && echo "$STUB_OLLAMA_HAS abc 9GB now" ;; esac; exit 0'
mkstub open 'exit 0'
mkstub osascript 'exit 0'
mkstub pgrep 'exit 1'
mkstub doctor 'echo "（doctor のスタブ）"; exit 0'
mkstub rec-tap 'exit "${STUB_PROBE_RC:-0}"'
mkstub SwitchAudioSource 'echo "MacBook Proのスピーカー"; exit 0'
mkstub ffmpeg 'cat >&2 <<EOT
[AVFoundation indev @ 0x1] AVFoundation video devices:
[AVFoundation indev @ 0x1] [0] FaceTime HDカメラ
[AVFoundation indev @ 0x1] AVFoundation audio devices:
[AVFoundation indev @ 0x1] [0] MacBook Proのマイク
[AVFoundation indev @ 0x1] [1] BlackHole 2ch
[AVFoundation indev @ 0x1] [2] USB マイク
EOT
exit 1'
# キーチェーン: security -i（標準入力のコマンド）と find-generic-password を、$T/keychain/<account> で真似る
cat > "$S/security" <<EOF
#!/bin/bash
echo "security \$1" >> "$CALLS"
kc="$T/keychain"
case "\$1" in
  -i) read -r line; set -- \$line
      acct=""; val=""
      while [ \$# -gt 0 ]; do case "\$1" in -a) acct="\$2"; shift ;; -w) val="\$2"; shift ;; esac; shift; done
      printf '%s' "\$val" > "\$kc/\$acct" ;;
  find-generic-password)
      while [ \$# -gt 0 ]; do case "\$1" in -a) acct="\$2"; shift ;; esac; shift; done
      [ -f "\$kc/\$acct" ] || exit 44
      cat "\$kc/\$acct"; echo ;;
  delete-generic-password)
      while [ \$# -gt 0 ]; do case "\$1" in -a) acct="\$2"; shift ;; esac; shift; done
      command rm -f "\$kc/\$acct" ;;
esac
exit 0
EOF
chmod +x "$S/security"
# llm.py --ping のスタブ（引数を記録し、STUB_PING_RC で終わる）
cat > "$S/llm.py" <<EOF
import sys, os
with open("$CALLS", "a") as f:
    f.write("llm.py " + " ".join(sys.argv[1:]) + "\n")
rc = int(os.environ.get("STUB_PING_RC", "0"))
print("✅ スタブ: 接続できました" if rc == 0 else "❌ スタブ: 接続できません", file=sys.stdout if rc == 0 else sys.stderr)
sys.exit(rc)
EOF
mkdir -p "$T/SwiftBar.app" "$T/home"

# 使い方: wiz 設定ディレクトリ [VAR=値 …] -- ウィザードの引数…（標準入力はそのまま渡す）
wiz() {
  local cfg="$1"; shift
  local envs=()
  while [ "$1" != "--" ]; do envs[${#envs[@]}]="$1"; shift; done
  shift
  env -i HOME="$T/home" TMPDIR="${TMPDIR:-/tmp}" PATH="/usr/bin:/bin:/usr/sbin:/sbin" LANG=ja_JP.UTF-8 \
    VN_CONFIG_DIR="$cfg" REC_DIR="$T/rec" \
    VN_BREW="$S/brew" VN_OLLAMA="$S/ollama" VN_SECURITY="$S/security" VN_OPEN="$S/open" VN_OSASCRIPT="$S/osascript" \
    VN_PGREP="$S/pgrep" VN_FFMPEG="$S/ffmpeg" VN_SWITCH_AUDIO="$S/SwitchAudioSource" VN_REC_TAP="$S/rec-tap" \
    VN_LLM_PY="$S/llm.py" VN_DOCTOR="$S/doctor" VN_SWIFTBAR_APP="$T/SwiftBar.app" VN_OLLAMA_APP="$T/no-ollama.app" \
    VN_OBSIDIAN_JSON="$T/obsidian.json" VN_MEMSIZE=34359738368 VN_BH_WAIT=0 \
    ${envs[@]+"${envs[@]}"} /bin/bash "$SRC/lib/setup/main.sh" "$@"
}
# ユーザー設定ファイルの値（config-lib.sh の vn_config_get で読む）
cget() { env -i HOME="$T/home" VN_CONFIG_DIR="$1" ROOT="$SRC" /bin/bash -c '. "$ROOT/lib/config-lib.sh"; vn_config_get "$1"' _ "$2"; }

echo "[--defaults（初回）]"
C1="$T/cfg1"
: > "$CALLS"
wiz "$C1" VN_SETUP_VAULT="$T/vault" -- --defaults < /dev/null > "$T/out1.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
for k in VAULT OUTPUT_TARGET SYS_CAPTURE SUM_PROVIDER SUM_TEMPLATE; do
  if cget "$C1" "$k" >/dev/null; then ok "$k を書く"; else ng "$k を書く"; fi
done
eq "VAULT は VN_SETUP_VAULT" "$T/vault" "$(cget "$C1" VAULT)"
if [ -d "$T/vault" ]; then ok "保存先のフォルダを作る"; else ng "保存先のフォルダを作る"; fi
eq "Obsidian の vault でなければ folder" "folder" "$(cget "$C1" OUTPUT_TARGET)"
eq "OUTPUT_LAYOUT は既定の daily" "daily" "$(cget "$C1" OUTPUT_LAYOUT)"
eq "SYS_CAPTURE は既定の tap" "tap" "$(cget "$C1" SYS_CAPTURE)"
eq "SUM_PROVIDER は既定の ollama" "ollama" "$(cget "$C1" SUM_PROVIDER)"
eq "RAM 32GB なら gemma4:latest" "gemma4:latest" "$(cget "$C1" SUM_MODEL)"
eq "SUM_TEMPLATE は既定の minutes" "minutes" "$(cget "$C1" SUM_TEMPLATE)"
eq "POLISH は既定の off" "off" "$(cget "$C1" POLISH)"
eq "話者分離を用意しなければ DIARIZE=0" "0" "$(cget "$C1" DIARIZE)"
cget "$C1" MIC_NAME >/dev/null && ng "マイクは自動（MIC_NAME を書かない）" || ok "マイクは自動（MIC_NAME を書かない）"
eq "設定ファイルは 0600" "600" "$(stat -f %Lp "$C1/config.sh" 2>/dev/null)"
has "試し録りをする" "$CALLS" "rec-tap --probe"
has "モデルを取得する" "$CALLS" "ollama pull gemma4:latest"
has "接続を確かめる" "$CALLS" "llm.py --ping --provider ollama --model gemma4:latest"
has "doctor を走らせる" "$CALLS" "doctor"
has "ログイン項目に足す（スタブ）" "$CALLS" "make login item"
has "SwiftBar を起こす（スタブ）" "$CALLS" "open -a $T/SwiftBar.app"
hasnt "BlackHole は入れない" "$CALLS" "blackhole-2ch"
hasnt "Ollama があれば入れない" "$CALLS" "install --cask ollama"
hasnt "キーチェーンは使わない" "$CALLS" "security -i"
if cmp -s "$SRC/data/profiles/general.txt" "$C1/profile.txt"; then ok "業種は既定の general を写す"; else ng "業種は既定の general を写す"; fi
for n in terms.tsv tags.tsv vocab.txt vocab-ignore.txt; do
  if [ -f "$C1/$n" ]; then ok "辞書 $n を作る"; else ng "辞書 $n を作る"; fi
done
if grep -v -e '^#' -e '^[[:space:]]*$' "$C1/terms.tsv" | grep -q .; then ng "terms.tsv の見本の行はコメントにする"; else ok "terms.tsv の見本の行はコメントにする"; fi
cmp -s "$SRC/data/vocab-ignore.txt.example" "$C1/vocab-ignore.txt" && ok "vocab-ignore.txt はそのまま写す" || ng "vocab-ignore.txt はそのまま写す"
has "所要時間の目安を出す" "$T/out1.txt" "10〜30 分"
has "残っている手作業を出す" "$T/out1.txt" "残っている手作業"
has "手作業に許可のダイアログ" "$T/out1.txt" "システムオーディオの録音"

echo "[--defaults（2 回目は今の値を既定にする）]"
cp "$C1/config.sh" "$T/before.sh"
wiz "$C1" VN_SETUP_VAULT= -- --defaults < /dev/null > "$T/out1b.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
eq "VN_SETUP_VAULT が無ければ今の VAULT" "$T/vault" "$(cget "$C1" VAULT)"
printf '%s\n' 'OUTPUT_LAYOUT="meeting"' 'SYS_CAPTURE="off"' 'SUM_TEMPLATE="sales"' 'POLISH="api"' 'MEETING_TITLE="0"' >> "$C1/config.sh"
wiz "$C1" -- --defaults < /dev/null > "$T/out1c.txt" 2>&1
eq "OUTPUT_LAYOUT を保つ" "meeting" "$(cget "$C1" OUTPUT_LAYOUT)"
eq "SYS_CAPTURE を保つ" "off" "$(cget "$C1" SYS_CAPTURE)"
eq "SUM_TEMPLATE を保つ" "sales" "$(cget "$C1" SUM_TEMPLATE)"
eq "POLISH を保つ" "api" "$(cget "$C1" POLISH)"
eq "MEETING_TITLE を保つ" "0" "$(cget "$C1" MEETING_TITLE)"
eq "同じ KEY の行は 1 つ" "1" "$(grep -c '^SUM_TEMPLATE=' "$C1/config.sh")"

echo "[--defaults（メモリ 8GB、Ollama なし、試し録りは権限なし）]"
C2="$T/cfg2"; : > "$CALLS"; mkdir -p "$S/late"
wiz "$C2" VN_SETUP_VAULT="$T/vault2" VN_MEMSIZE=8589934592 VN_OLLAMA="$S/late/ollama" STUB_OLLAMA_LATE="$S/late/ollama" STUB_PROBE_RC=2 \
  -- --defaults < /dev/null > "$T/out2.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
eq "RAM 16GB 未満なら qwen2.5:7b" "qwen2.5:7b" "$(cget "$C2" SUM_MODEL)"
has "Ollama が無ければ brew で入れる" "$CALLS" "brew install --cask ollama"
has "権限なしを手作業に載せる" "$T/out2.txt" "画面収録とシステムオーディオ録音"
eq "権限なしでも tap のまま" "tap" "$(cget "$C2" SYS_CAPTURE)"

echo "[--defaults（Obsidian の vault）と --only]"
C3="$T/cfg3"; mkdir -p "$T/ovault/.obsidian"
printf '{"vaults":{"a1":{"path":"%s","ts":1,"open":true}}}\n' "$T/ovault" > "$T/obsidian.json"
wiz "$C3" VN_SETUP_VAULT="$T/ovault" -- --defaults --only output < /dev/null > "$T/out3.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
eq "vault なら obsidian" "obsidian" "$(cget "$C3" OUTPUT_TARGET)"
cget "$C3" SUM_PROVIDER >/dev/null && ng "--only output は他の手順を走らせない" || ok "--only output は他の手順を走らせない"
wiz "$C3" -- --only nosuch < /dev/null > "$T/out3b.txt" 2>&1; eq "不明な手順は 2" "2" "$?"

echo "[標準入力で答える（vault を番号で選び、anthropic と API キー）]"
C4="$T/cfg4"; : > "$CALLS"
KEY="sk-ant-test-SECRET-1234567890"
# 1 保存先: 1（vault）/ レイアウト: 2（meeting）/ フォルダ名: n
# 2 マイク: 3（USB マイク）/ 相手の声: Enter（tap）
# 3 業種: 1（一覧の先頭）/ 一文: Enter / 呼ばれ方: 山本、やまもん
# 4 要約 AI: 2（anthropic）/ 規程: y / モデル: Enter / キー
# 5 推敲: Enter / 6 テンプレート: Enter / 7 自動録音 n, Zoom y, 会議名 n, 話者分離 n
# 9 SwiftBar 起動 n / ログイン項目 n
printf '%s\n' 1 2 n  3 ''  1 '' '山本、やまもん'  2 y '' "$KEY"  '' ''  n y n n  n n \
  | wiz "$C4" VN_CLAUDE_SKILLS="$T/none" -- > "$T/out4.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
eq "番号で vault を選ぶ" "$T/ovault" "$(cget "$C4" VAULT)"
eq "OUTPUT_LAYOUT=meeting" "meeting" "$(cget "$C4" OUTPUT_LAYOUT)"
eq "マイクを番号で選ぶ（BlackHole は一覧に出さない）" "USB マイク" "$(cget "$C4" MIC_NAME)"
eq "SUM_PROVIDER=anthropic" "anthropic" "$(cget "$C4" SUM_PROVIDER)"
eq "モデルは provider の既定" "claude-sonnet-5-5" "$(cget "$C4" SUM_MODEL)"
cget "$C4" SUM_BASE_URL >/dev/null && ng "本家の API なら SUM_BASE_URL は書かない" || ok "本家の API なら SUM_BASE_URL は書かない"
eq "キーはキーチェーン（スタブ）へ" "$KEY" "$(cat "$T/keychain/anthropic" 2>/dev/null)"
hasnt "キーは設定ファイルに書かない" "$C4/config.sh" "SECRET"
hasnt "キーはコマンドの引数に出さない" "$CALLS" "SECRET"
hasnt "キーは画面に出さない" "$T/out4.txt" "SECRET"
has "送られるデータを示す" "$T/out4.txt" "文字起こしの全文"
has "anthropic で接続を確かめる" "$CALLS" "llm.py --ping --provider anthropic --model claude-sonnet-5-5 --base-url https://api.anthropic.com"
has "呼ばれ方を me.txt に書く" "$C4/me.txt" "やまもん"
eq "呼ばれ方は 1 行 1 つ" "2" "$(grep -cv '^#' "$C4/me.txt")"
has "Zoom を足す" "$C4/config.sh" "us.zoom.xos"
eq "会議名を取らない" "0" "$(cget "$C4" MEETING_TITLE)"
hasnt "yomiyasu が無ければ claude-cli を出さない" "$T/out4.txt" "claude-cli …"
hasnt "SwiftBar を起こさない（n）" "$CALLS" "open -a"
hasnt "ログイン項目に足さない（n）" "$CALLS" "make login item"

echo "[規程の確認に n と答えたら ollama に戻る]"
C5="$T/cfg5"; : > "$CALLS"
printf '%s\n' 3 n '' y | wiz "$C5" -- --only llm > "$T/out5.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
eq "ollama に戻る" "ollama" "$(cget "$C5" SUM_PROVIDER)"
hasnt "キーを聞かない" "$CALLS" "security -i"

echo "[入力が尽きても止まらない（Enter だけと同じ）]"
C6="$T/cfg6"
wiz "$C6" VN_SETUP_VAULT="$T/vault6" -- < /dev/null > "$T/out6.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
eq "既定の tap" "tap" "$(cget "$C6" SYS_CAPTURE)"

echo
echo "合計: ok ${PASS} / NG ${FAIL}"
[ "$FAIL" -eq 0 ]
