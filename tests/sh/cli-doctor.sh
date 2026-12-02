#!/bin/bash
# voice-notes doctor のテスト。bash tests/sh/cli-doctor.sh 単体で合否を出す（失敗があれば終了コード 1）。
#   ・doctor が終了コード 0 で最後まで出力すること（本物のリポジトリと、llm.py などが無い偽のリポジトリの両方）
#   ・VAULT が空なら ❌、あれば ✅ になること
#   ・--report が許可したもの（診断・設定の一覧・/tmp/rec-*.log の末尾）だけを集め、キーの値を伏せること
# HOME と VN_CONFIG_DIR は一時ディレクトリに向ける（~/.config には触らない）。ログの場所は VN_LOG_DIR で差し替える。
# サンドボックスの中では ffmpeg のデバイス一覧・osascript・localhost が使えないので、その項目は ⚠️ か ❌ になる（合否には使わない）。
#   KEEP=1 bash tests/sh/cli-doctor.sh   作業ディレクトリを消さずに残す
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

# 偽のリポジトリ: CLI と設定の部品だけ（llm.py・テンプレート・swift のバイナリが無い状態）
R="$T/root"
mkdir -p "$R/bin" "$R/lib" "$R/data"
cp "$SRC/bin/voice-notes" "$R/bin/"; cp "$SRC/config.sh" "$R/"; cp "$SRC/lib/config-lib.sh" "$R/lib/"
cp -R "$SRC/lib/cli" "$R/lib/cli"
H="$T/home"; mkdir -p "$H" "$T/logs"

# 使い方: vn ROOT [VAR=値 …] -- サブコマンドと引数…
vn() {
  local root="$1"; shift
  local envs=()
  while [ "$1" != "--" ]; do envs[${#envs[@]}]="$1"; shift; done
  shift
  env -i HOME="$H" TMPDIR="${TMPDIR:-/tmp}" PATH=/usr/bin:/bin VN_CONFIG_DIR="$T/cfg" VN_LOG_DIR="$T/logs" \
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

echo
echo "合計: ok ${PASS} / NG ${FAIL}"
[ "$FAIL" -eq 0 ]
