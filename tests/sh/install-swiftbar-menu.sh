#!/bin/bash
# SwiftBar のプラグイン（swiftbar/recording.2s.sh）のテスト。bash tests/sh/install-swiftbar-menu.sh 単体で合否を出す。
#   ・bash -n が通ること
#   ・VAULT が空なら「⚙️ まず初期設定を行ってください」を出し、録音開始を出さないこと
#   ・設定済みなら録音開始・要約テンプレートのサブメニュー・要約 AI・設定・診断を出すこと
#   ・テンプレートの名前は [A-Za-z0-9_-] だけ。ユーザーのテンプレートが同名の出荷物に勝つこと
#   ・「今日のノートを開く」は OUTPUT_LAYOUT=daily のときだけ。「最後のノートを開く」は last-note があるときだけ
#   ・どの行も SwiftBar の書式（「文字 | key=value …」か ---）を崩さないこと。2 秒ごとに Python を起こさないこと
# 状態ファイル（監視の PID・自動録音の印など）は一時ディレクトリに向け、片付け（REC_KEEP_DAYS）は止める。
# 録音中（/tmp/rec-pid が生きている）はメニューが変わるので、実行のテストは飛ばす。
SRC="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/vn-menu.XXXXXX")
cleanup() { if [ "${KEEP:-0}" = "1" ]; then echo "作業ディレクトリ: $T"; else command rm -rf "$T"; fi; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }
has()   { if grep -qF -- "$3" "$2"; then ok "$1"; else ng "$1（「$3」が無い）"; fi; }
hasnt() { if grep -qF -- "$3" "$2"; then ng "$1（「$3」がある）"; else ok "$1"; fi; }

PLUGIN="$SRC/swiftbar/recording.2s.sh"
bash -n "$PLUGIN" && ok "bash -n" || ng "bash -n"

REC_ALIVE=0
if [ -f /tmp/rec-pid ]; then while read -r p; do [ -n "$p" ] && kill -0 "$p" 2>/dev/null && REC_ALIVE=1; done < /tmp/rec-pid; fi
if [ "$REC_ALIVE" -eq 1 ]; then
  echo "  （録音中なので、メニューの出力のテストは飛ばします）"
  echo; echo "合計: ok ${PASS} / NG ${FAIL}"; [ "$FAIL" -eq 0 ]; exit
fi

H="$T/home"; mkdir -p "$H/.local/bin" "$T/state"
# config.sh は PATH の先頭に ~/.local/bin を置くので、ここに python3 のスタブを置いて呼ばれないことを確かめる
printf '#!/bin/bash\necho "python3 $*" >> "%s"\nexec /usr/bin/python3 "$@"\n' "$T/python.log" > "$H/.local/bin/python3"
chmod +x "$H/.local/bin/python3"

menu() { # 設定ディレクトリ [VAR=値 …]
  local cfg="$1"; shift
  env -i HOME="$H" TMPDIR="${TMPDIR:-/tmp}" PATH=/usr/bin:/bin LANG=ja_JP.UTF-8 VN_CONFIG_DIR="$cfg" \
    REC_DIR="$T/rec" REC_KEEP_DAYS=0 MIC_WATCH_STATE="$T/state/mw-state" MIC_WATCH_PID="$T/state/mw-pid" \
    MIC_WATCH_LOG="$T/state/mw.log" REC_AUTO_MARK="$T/state/auto-mark" AUTO_REC_LOG="$T/state/auto.log" \
    SHOTS_PID="$T/state/shots-pid" SHOTS_LOG="$T/state/shots.log" "$@" /bin/bash "$PLUGIN"
}
# どの行も「---」か「文字（| の後は key=value の並び）」
wellformed() {
  local bad
  bad="$(perl -CSD -ne 'chomp; next if $_ eq "---"; next if /^[^|]+$/; next if /^[^|]+ \| (?:[A-Za-z0-9]+=(?:"[^"]*"|[^ "]+)(?: |$))+$/; print "$.: $_\n"' "$1")"
  if [ -z "$bad" ]; then ok "$2"; else ng "$2"; printf '%s\n' "$bad" | sed 's/^/        /'; fi
}

echo "[VAULT が空]"
C1="$T/cfg1"; mkdir -p "$C1"
menu "$C1" > "$T/m1.txt" 2>"$T/m1.err"; rc=$?
[ "$rc" -eq 0 ] && ok "終了コード 0" || ng "終了コード 0（$rc）"
has "初期設定へ案内する（--front で Terminal を前面に）" "$T/m1.txt" "⚙️  まず初期設定を行ってください | bash=\"$SRC/bin/rec-start-term.sh\" param1=--front param2=\"$SRC/bin/voice-notes\" param3=\"setup\""
hasnt "録音開始を出さない" "$T/m1.txt" "🔴  録音開始"
hasnt "保存先が無ければ今日のノートを出さない" "$T/m1.txt" "今日のノートを開く"
hasnt "last-note が無ければ最後のノートを出さない" "$T/m1.txt" "最後のノートを開く"
wellformed "$T/m1.txt" "行の書式が崩れない"
[ -s "$T/m1.err" ] && { ng "標準エラーに何も出さない"; sed 's/^/        /' "$T/m1.err"; } || ok "標準エラーに何も出さない"

echo "[設定済み（daily、ユーザーのテンプレートあり）]"
C2="$T/cfg2"; mkdir -p "$C2/templates" "$T/vault"
printf '%s\n' "VAULT=\"$T/vault\"" 'SUM_TEMPLATE="sales"' 'SUM_PROVIDER="anthropic"' > "$C2/config.sh"
printf '%s\n' '---' 'name: 自分用の議事録' 'sections:' '  - 概要' '---' '本文' > "$C2/templates/minutes.md"
printf '%s\n' '---' 'name: 悪い | 名前' '---' > "$C2/templates/bad name.md"
printf '%s\n' '---' 'name: 縦棒 | 入り' '---' > "$C2/templates/pipe.md"
printf '%s\n' '本文だけ' > "$C2/templates/nofm.md"
echo "$T/vault/daily_notes/2026-12-02.md" > "$C2/last-note"
: > "$T/python.log"
menu "$C2" > "$T/m2.txt" 2>"$T/m2.err"; rc=$?
[ "$rc" -eq 0 ] && ok "終了コード 0" || ng "終了コード 0（$rc）"
has "録音開始を出す" "$T/m2.txt" "🔴  録音開始 | bash="
hasnt "初期設定の案内を出さない" "$T/m2.txt" "まず初期設定"
has "今のテンプレートの表示名" "$T/m2.txt" "📝 要約テンプレート: 商談"
has "今のテンプレートに印" "$T/m2.txt" "--商談（sales） | bash=\"$SRC/bin/voice-notes\" param1=config param2=set param3=SUM_TEMPLATE param4=sales terminal=false refresh=true checked=true"
has "ユーザーのテンプレートが出荷物に勝つ" "$T/m2.txt" "--自分用の議事録（minutes） |"
hasnt "同じ名前は 1 回だけ" "$T/m2.txt" "--議事録（minutes）"
has "出荷物も出す" "$T/m2.txt" "--1on1（oneonone） |"
hasnt "名前に空白があれば出さない" "$T/m2.txt" "bad name"
has "表示名の | は全角にする" "$T/m2.txt" "--縦棒 ｜ 入り（pipe） |"
has "フロントマターが無ければファイル名" "$T/m2.txt" "--nofm（nofm） |"
has "要約 AI を出す" "$T/m2.txt" "🤖 要約 AI: anthropic / claude-sonnet-5-5"
has "要約 AI の変更はウィザード（llm だけ）" "$T/m2.txt" "param3=setup param4=--only param5=llm"
has "設定…（Terminal で setup）" "$T/m2.txt" "⚙️ 設定… | bash=\"$SRC/bin/rec-start-term.sh\" param1=--front param2=\"$SRC/bin/voice-notes\" param3=setup terminal=false"
has "診断（Terminal で doctor）" "$T/m2.txt" "🩺 診断 | bash=\"$SRC/bin/rec-start-term.sh\" param1=--front param2=\"$SRC/bin/voice-notes\" param3=doctor terminal=false"
# 録音開始には --front を付けない（自動録音が会議中に Terminal を前へ出さないため）
hasnt "録音開始は前面に出さない" "$T/m2.txt" "録音開始 | bash=\"$SRC/bin/rec-start-term.sh\" param1=--front"
has "最後のノートを開く" "$T/m2.txt" "📝 最後のノートを開く | bash=\"$SRC/bin/open-note.sh\" terminal=false"
has "今日のノートを開く（daily）" "$T/m2.txt" "📝 今日のノートを開く | bash=\"$SRC/bin/open-note.sh\" param1=--today terminal=false"
hasnt "文言から Obsidian を外す" "$T/m2.txt" "（Obsidian）"
wellformed "$T/m2.txt" "行の書式が崩れない"
[ -s "$T/python.log" ] && ng "Python を起こさない" || ok "Python を起こさない"
[ -s "$T/m2.err" ] && { ng "標準エラーに何も出さない"; sed 's/^/        /' "$T/m2.err"; } || ok "標準エラーに何も出さない"

echo "[設定済み（meeting）]"
echo 'OUTPUT_LAYOUT="meeting"' >> "$C2/config.sh"
menu "$C2" > "$T/m3.txt" 2>&1
hasnt "meeting では今日のノートを出さない" "$T/m3.txt" "今日のノートを開く"
has "meeting でも最後のノートは出す" "$T/m3.txt" "📝 最後のノートを開く"
wellformed "$T/m3.txt" "行の書式が崩れない"

echo
echo "合計: ok ${PASS} / NG ${FAIL}"
[ "$FAIL" -eq 0 ]
