#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
WIN_BIN="${WIN_BIN:-$ROOT/bin/win-list}"
WIN_SRC="$LIB/win-list.swift"

usage() {
  echo "使い方: $0 [status | front | screen | meeting | window <ウィンドウID> | --list | --pick]"
  echo "  front / screen / meeting  撮る対象を変える（録音中なら次の撮影から）"
  echo "  window <ID>               いま開いているウィンドウを 1 枚選ぶ（ID は --list か bin/win-list の 1 列目）"
  echo "  --list                    選べるウィンドウを「ID<TAB>表示名」で出す（SwiftBar のメニュー用）"
  echo "  --pick                    一覧から番号で選ぶ（ウィンドウ名が読める）"
}

windows() {
  [ -x "$WIN_BIN" ] || return 1
  "$LIB/app-run.sh" --wait -- "$WIN_BIN" 2>/dev/null | awk -F'\t' '
    $4==0 && $7>=300 && $8>=200 && index($9, "voice-notes 録音")==0 && $3 !~ /Service$/ && $3 !~ /^(自動入力|AutoFill)$/ {
      if ($10==1) print; else later[++n]=$0 }
    END { for (i = 1; i <= n; i++) print later[i] }'
}

LABEL_AWK='{
  t = $9; gsub(/\|/, "｜", t)
  l = (t != "") ? "[" $3 "] " t : "[" $3 "] " $7 "×" $8 "（タイトルは読めない）"
  if (with_id) print $1 "\t" l; else print l
}'
label() { awk -F'\t' -v with_id=0 "$LABEL_AWK" <<< "$1"; }
list()  { windows | head -20 | awk -F'\t' -v with_id=1 "$LABEL_AWK"; }

set_target() {
  local what where
  vn_config_set SHOT_TARGET "$1" || exit 1
  export SHOT_TARGET="$1"
  what="$(vn_shot_target_label)"; where="$(vn_config_path)"
  echo "撮る対象: ${what}（${where}）"
}

set_window() {
  local wid="$1" line owner title
  line=$(windows | awk -F'\t' -v id="$wid" '$1==id' | head -1)
  if [ -z "$line" ]; then
    echo "ウィンドウ id=${wid} が見つかりません（bin/shots-target.sh --list で確かめてください）" >&2
    exit 1
  fi
  owner=$(cut -f3 <<< "$line"); title=$(cut -f9 <<< "$line")
  vn_config_set SHOT_TARGET window && vn_config_set SHOT_WINDOW_APP "$owner" \
    && vn_config_set SHOT_WINDOW_TITLE "$title" && vn_config_set SHOT_WINDOW_ID "$wid" || exit 1
  echo "撮る対象: $(label "$line")（id=${wid}）"
  echo "  このウィンドウが閉じたら、同じ名前のウィンドウ → 同じアプリの手前のウィンドウ の順に探します"
}

pick() {
  local lines=() ids=() line i ans n
  if [ ! -x "$WIN_BIN" ] || [ "$WIN_SRC" -nt "$WIN_BIN" ]; then
    echo "ウィンドウ一覧プログラムをビルド中…"
    if swiftc -O -o "$WIN_BIN.tmp" "$WIN_SRC" >"${TMPDIR:-/tmp}/rec-winlist-build.log" 2>&1 && mv "$WIN_BIN.tmp" "$WIN_BIN"; then
      echo "  完了: $WIN_BIN"
    else
      command rm -f "$WIN_BIN.tmp"
      echo "ビルドに失敗しました（${TMPDIR:-/tmp}/rec-winlist-build.log）" >&2; exit 1
    fi
  fi
  while IFS= read -r line; do lines[${#lines[@]}]="$line"; done < <(windows)
  if [ "${#lines[@]}" -eq 0 ]; then
    echo "ウィンドウの一覧を取れませんでした。$(vn_perm_app) に「画面収録」の権限が要ります（システム設定 > プライバシーとセキュリティ）" >&2
    exit 1
  fi
  echo "いま開いているウィンドウ（いまの対象: $(vn_shot_target_label)）:"
  i=1
  for line in "${lines[@]}"; do
    ids[$i]="$(cut -f1 <<< "$line")"
    printf '  %2d) %s\n' "$i" "$(label "$line")"
    i=$((i + 1))
  done
  echo "   f) 手前のウィンドウ（既定）   s) 画面全体   m) Teams の会議ウィンドウ"
  printf '番号 [Enter で変えない]: '
  IFS= read -r ans || ans=""
  ans="${ans%$'\r'}"
  case "$ans" in
    '') echo "変えませんでした" ;;
    f|F) set_target front ;;
    s|S) set_target screen ;;
    m|M) set_target meeting ;;
    *[!0-9]*) echo "番号か f / s / m で答えてください" >&2; exit 2 ;;
    *) if [ "$ans" -ge 1 ] && [ "$ans" -lt "$i" ]; then set_window "${ids[$ans]}"
       else n=$((i - 1)); echo "1〜${n} の番号で答えてください" >&2; exit 2; fi ;;
  esac
}

case "${1:-status}" in
  status)  echo "撮る対象: $(vn_shot_target_label)" ;;
  front|screen|meeting) set_target "$1" ;;
  window)  [ -n "${2:-}" ] || { usage >&2; exit 2; }; set_window "$2" ;;
  --list)  list ;;
  --pick)  pick ;;
  -h|--help) usage ;;
  *) usage >&2; exit 2 ;;
esac
exit 0
