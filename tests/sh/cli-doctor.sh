#!/bin/bash
SRC="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/vn-cli-doctor.XXXXXX")
cleanup() { if [ "${KEEP:-0}" = "1" ]; then echo "作業ディレクトリ: $T"; else command rm -rf "$T"; fi; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else ng "$1（期待 [$2] / 実際 [$3]）"; fi; }
has()   { if grep -qF -- "$3" "$2"; then ok "$1"; else ng "$1（「$3」が無い）"; fi; }
hasnt() { if grep -qF -- "$3" "$2"; then ng "$1（「$3」がある）"; else ok "$1"; fi; }

R="$T/root"
mkdir -p "$R/bin" "$R/lib" "$R/data"
cp "$SRC/bin/voice-notes" "$R/bin/"; cp "$SRC/config.sh" "$R/"; cp "$SRC/lib/config-lib.sh" "$R/lib/"
cp -R "$SRC/lib/cli" "$R/lib/cli"; cp "$SRC/lib/app-run.sh" "$R/lib/"
H="$T/home"; mkdir -p "$H" "$T/logs"

vn() {
  local root="$1"; shift
  local envs=()
  while [ "$1" != "--" ]; do envs[${#envs[@]}]="$1"; shift; done
  shift
  env -i VN_APP_RUN=0 HOME="$H" TMPDIR="${TMPDIR:-/tmp}" PATH=/usr/bin:/bin VN_CONFIG_DIR="$T/cfg" VN_LOG_DIR="$T/logs" \
    DOCTOR_LLM_TIMEOUT=5 ${envs[@]+"${envs[@]}"} /bin/bash "$root/bin/voice-notes" "$@"
}

echo "[本物のリポジトリで doctor]"
vn "$SRC" -- doctor > "$T/real.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
has "最後のまとめまで出る" "$T/real.txt" "まとめ:"
has "macOS の版を見る" "$T/real.txt" "macOS"
has "要約テンプレートを見る" "$T/real.txt" "要約テンプレート"

echo "[偽のリポジトリ（部品が無い）で doctor]"
vn "$R" -- doctor > "$T/fake.txt" 2>&1; rc=$?
eq "部品が無くても終了コード 0" "0" "$rc"
has "最後のまとめまで出る" "$T/fake.txt" "まとめ:"
has "VAULT が空なら ❌" "$T/fake.txt" "❌ ノートの保存先（VAULT）が未設定です"
has "直し方を添える" "$T/fake.txt" "→ voice-notes setup"
has "llm.py が無ければ未確認" "$T/fake.txt" "⚠️ 要約 AI への接続: 未確認"
has "rec-tap が無ければ未確認（SYS_CAPTURE=tap が既定）" "$T/fake.txt" "相手の声の録音（プロセスタップ）: 未確認"
has "テンプレートが無ければ ❌" "$T/fake.txt" "❌ 要約テンプレートが見つかりません: minutes"
has "権限の節がある" "$T/fake.txt" "[権限"
hasnt "SYS_CAPTURE=tap では複数出力装置を見ない" "$T/fake.txt" "複数出力装置"
n_lines=$(grep -cE '^(✅|⚠️|❌) ' "$T/fake.txt")
[ "$n_lines" -ge 15 ] && ok "検査の行が 15 行以上（$n_lines 行）" || ng "検査の行が少ない（$n_lines 行）"

echo "[VAULT と設定を与えたとき]"
mkdir -p "$T/vault"
vn "$R" VAULT="$T/vault" OUTPUT_TARGET=folder SYS_CAPTURE=blackhole POLISH=bogus -- doctor > "$T/vault.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
has "VAULT があれば ✅" "$T/vault.txt" "✅ ノートの保存先（$T/vault）"
hasnt "folder なら .obsidian を求めない" "$T/vault.txt" ".obsidian が無い"
has "SYS_CAPTURE=blackhole なら複数出力装置を見る" "$T/vault.txt" "複数出力装置"
has "使えない値（POLISH=bogus）は ❌" "$T/vault.txt" "❌ POLISH=bogus は使えません"
vn "$R" VAULT="$T/nowhere" -- doctor > "$T/nowhere.txt" 2>&1
has "VAULT のフォルダが無ければ ❌" "$T/nowhere.txt" "❌ ノートの保存先がありません: $T/nowhere"

echo "[doctor --report]"
mkdir -p "$T/cfg"
printf '%s\n' 'VAULT=~/v' 'MY_TOKEN="tok-SECRET-1"' '# メモ: 個人的なメモ' > "$T/cfg/config.sh"
printf '%s\n' '開始' 'key=sk-abcdefghijklmnopqrstu を使用' > "$T/logs/rec-audio-sys.log"
seq 1 300 | sed 's/^/行 /' > "$T/logs/rec-long.log"
echo '集めてはいけない' > "$T/logs/other.log"
vn "$R" VN_API_KEY=sk-envSECRET-999999999 -- doctor --report "$T/out/report.txt" > "$T/report-stdout.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
if [ -f "$T/out/report.txt" ]; then ok "指定したパスに書く（フォルダも作る）"; else ng "指定したパスに書く"; fi
has "書いたパスを表示する" "$T/report-stdout.txt" "レポートを書きました: $T/out/report.txt"
has "共有前に中身を確かめるよう促す" "$T/report-stdout.txt" "共有する前に中身を確かめてください"
has "診断の結果が入る" "$T/out/report.txt" "まとめ:"
has "設定の一覧が入る" "$T/out/report.txt" "SUM_PROVIDER"
has "/tmp/rec-*.log が入る" "$T/out/report.txt" "rec-audio-sys.log"
hasnt "ログの API キーは伏せる" "$T/out/report.txt" "sk-abcdefghijklmnopqrstu"
hasnt "環境変数の API キーは出さない" "$T/out/report.txt" "envSECRET"
hasnt "ユーザー設定のトークンは伏せる" "$T/out/report.txt" "tok-SECRET-1"
has "伏せた印が出る" "$T/out/report.txt" "****"
hasnt "rec-*.log 以外のログは集めない" "$T/out/report.txt" "集めてはいけない"
hasnt "設定ファイルの生のコメントは集めない（許可リスト）" "$T/out/report.txt" "個人的なメモ"
has "ログは末尾 200 行" "$T/out/report.txt" "行 300"
grep -qx '行 100' "$T/out/report.txt" && ng "ログの 200 行より前は入れない（行 100 がある）" || ok "ログの 200 行より前は入れない（行 100 が無い）"
eq "レポートは 0600" "600" "$(stat -f %Lp "$T/out/report.txt" 2>/dev/null)"

echo "[権限が無いとき、ヘルパー経由で許可を要求して一覧に載せる]"
WLOG="$T/win-list.calls"
cat > "$R/bin/win-list" <<EOF
#!/bin/bash
echo "\$*" >> "$WLOG"
case "\${1:-}" in --request-access) printf '%s\\t0\\n' "\$2"; exit 0 ;; esac
printf '1\\t2\\tApp\\t0\\t0\\t0\\t10\\t10\\t\\t1\\n'
EOF
printf '%s\n' '#!/bin/bash' 'echo "execution error: System Events got an error: osascript is not allowed assistive access. (-25211)" >&2' 'exit 1' > "$T/osascript"
chmod +x "$R/bin/win-list" "$T/osascript"
vn "$R" VN_APP=1 VN_OSASCRIPT="$T/osascript" -- doctor > "$T/perm.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
has "アクセシビリティは ❌" "$T/perm.txt" "❌ アクセシビリティ: 許可されていません"
has "アクセシビリティを要求する" "$WLOG" "--request-access accessibility"
has "一覧に載せたと伝える" "$T/perm.txt" "一覧に voice-notes を載せました"
has "画面収録は ❌（タイトルが読めない）" "$T/perm.txt" "❌ 画面収録: 許可されていないようです"
has "画面収録を要求する" "$WLOG" "--request-access screen"

echo
echo "合計: ok ${PASS} / NG ${FAIL}"
[ "$FAIL" -eq 0 ]
