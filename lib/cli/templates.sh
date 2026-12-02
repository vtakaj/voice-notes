# voice-notes templates … 要約テンプレート
#   voice-notes templates list [--names]      一覧（* が今の SUM_TEMPLATE。--names は名前だけを 1 行ずつ）
#   voice-notes templates show NAME           中身を出す
#   voice-notes templates new NAME [--from BASE]
#                                             BASE（既定は今の SUM_TEMPLATE）を写して $VN_USER_DATA/templates/NAME.md を作る
#   voice-notes templates check NAME          フロントマターを検証する
# 同じ名前なら $VN_USER_DATA/templates/ のものが data/templates/ より優先される。

VN_TPL_USER="$VN_USER_DATA/templates"
VN_TPL_SHIP="$ROOT/data/templates"

# フロントマター（先頭の --- 〜 ---）から key: value を 1 つ取り出す
vn_fm_get() { # ファイル キー
  awk -v k="$2" '
    NR == 1 { if ($0 != "---") exit; next }
    $0 == "---" { exit }
    index($0, k ":") == 1 { v = substr($0, length(k) + 2); sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v); print v; exit }
  ' "$1" 2>/dev/null
}

# テンプレートの名前の一覧（ユーザー → 出荷の順、重複なし）
vn_template_names() {
  local d f n seen=" "
  for d in "$VN_TPL_USER" "$VN_TPL_SHIP"; do
    for f in "$d"/*.md; do
      [ -f "$f" ] || continue
      n="$(basename "$f" .md)"
      case "$seen" in *" $n "*) continue ;; esac
      seen="$seen$n "
      echo "$n"
    done
  done | sort
}

# 簡単な検証（summarize.py に --check-template が無いときの代わり）。問題を 1 行ずつ出し、あれば 1 を返す
vn_template_basic_check() {
  local f="$1" ng=0 secs
  if [ "$(head -1 "$f")" != "---" ]; then
    echo "1 行目が --- ではありません（フロントマターが要ります）"; return 1
  fi
  if ! awk 'NR > 1 && $0 == "---" { found = 1; exit } END { exit !found }' "$f"; then
    echo "フロントマターの終わりの --- がありません"; return 1
  fi
  [ -n "$(vn_fm_get "$f" name)" ] || { echo "name: がありません"; ng=1; }
  secs="$(awk 'NR == 1 { next } $0 == "---" { exit } /^sections:/ { s = 1; next } s && /^[ \t]*- / { n++ ; next } s && /^[^ \t]/ { s = 0 } END { print n + 0 }' "$f")"
  [ "$secs" -gt 0 ] || { echo "sections: に節が 1 つもありません"; ng=1; }
  local tt; tt="$(vn_fm_get "$f" task_table)"
  if [ -n "$tt" ] && ! awk -v t="$tt" 'NR == 1 { next } $0 == "---" { exit } /^sections:/ { s = 1; next } s && /^[ \t]*- / { x = $0; sub(/^[ \t]*- [ \t]*/, "", x); if (x == t) f = 1 } s && /^[^ \t]/ { s = 0 } END { exit !f }' "$f"; then
    echo "task_table: の「${tt}」が sections: にありません"; ng=1
  fi
  return "$ng"
}

# 検証。summarize.py が --check-template に対応していればそれを使う
vn_template_check() {
  local f="$1"
  if grep -q -- '--check-template' "$LIB/summarize.py" 2>/dev/null; then
    python3 "$LIB/summarize.py" --check-template "$f"
  else
    vn_template_basic_check "$f"
  fi
}

sub="${1:-list}"
[ $# -gt 0 ] && shift
case "$sub" in
  list|ls)
    if [ "${1:-}" = "--names" ]; then
      vn_template_names; exit 0
    fi
    # 名前<TAB>表示名<TAB>説明<TAB>user|builtin の行を作る。summarize.py --list-templates があればそれを使う
    if grep -q -- '--list-templates' "$LIB/summarize.py" 2>/dev/null; then
      rows="$(python3 "$LIB/summarize.py" --list-templates 2>/dev/null)"
    else
      rows=""
      for n in $(vn_template_names); do
        p="$(vn_template_path "$n")"
        kind=builtin; case "$p" in "$VN_TPL_USER"/*) kind=user ;; esac
        rows="$rows$n	$(vn_fm_get "$p" name)	$(vn_fm_get "$p" description)	$kind
"
      done
    fi
    if [ -z "$rows" ]; then
      echo "テンプレートがありません（$VN_TPL_SHIP / ${VN_TPL_USER}）"
      exit 0
    fi
    echo "要約テンプレート（* が今の SUM_TEMPLATE=${SUM_TEMPLATE}）"
    # 空の欄があってもずれないよう awk で分ける（IFS にタブを使う read は連続したタブを 1 つに潰す）
    printf '%s\n' "$rows" | awk -F'\t' -v cur="${SUM_TEMPLATE%.md}" '$1 != "" {
      title = ($2 != "") ? $2 : $1
      printf " %s %-12s %s%s%s\n", ($1 == cur ? "*" : " "), $1, title, ($3 != "" ? " … " $3 : ""), ($4 == "user" ? "（ユーザー）" : "")
    }' ;;
  show)
    [ $# -eq 1 ] || { echo "使い方: voice-notes templates show NAME" >&2; exit 2; }
    p="$(vn_template_path "$1")" || { echo "テンプレートが見つかりません: $1（voice-notes templates list で一覧）" >&2; exit 1; }
    echo "# $p" >&2
    cat "$p" ;;
  new)
    [ $# -ge 1 ] || { echo "使い方: voice-notes templates new NAME [--from BASE]" >&2; exit 2; }
    name="${1%.md}"; shift
    base="${SUM_TEMPLATE:-minutes}"
    while [ $# -gt 0 ]; do
      case "$1" in
        --from) base="${2:-}"; shift 2 || { echo "--from の後に元のテンプレート名を書いてください" >&2; exit 2; } ;;
        --from=*) base="${1#--from=}"; shift ;;
        *) echo "不明な引数: $1" >&2; exit 2 ;;
      esac
    done
    case "$name" in ''|*/*|.*) echo "名前に / や先頭の . は使えません: $name" >&2; exit 2 ;; esac
    dst="$VN_TPL_USER/$name.md"
    [ -e "$dst" ] && { echo "既にあります: ${dst}（直すならそのファイルを編集してください）" >&2; exit 1; }
    src="$(vn_template_path "$base")" || { echo "元のテンプレートが見つかりません: $base" >&2; exit 1; }
    mkdir -p "$VN_TPL_USER" || exit 1
    cp "$src" "$dst" || exit 1
    echo "作りました: ${dst}（元: ${src}）"
    echo "編集してから voice-notes templates check $name で確かめ、使うなら voice-notes config set SUM_TEMPLATE $name" ;;
  check)
    [ $# -eq 1 ] || { echo "使い方: voice-notes templates check NAME" >&2; exit 2; }
    p="$(vn_template_path "$1")" || { echo "テンプレートが見つかりません: $1" >&2; exit 1; }
    if out="$(vn_template_check "$p" 2>&1)"; then
      echo "✅ $p"; [ -n "$out" ] && echo "$out"
      exit 0
    else
      echo "❌ $p"; echo "$out" | sed 's/^/   /'
      exit 1
    fi ;;
  -h|--help|help)
    sed -n '2,8p' "$LIB/cli/templates.sh" | sed 's/^# \{0,1\}//' ;;
  *)
    echo "不明なサブコマンド: templates ${sub}（list / show / new / check）" >&2; exit 2 ;;
esac
exit 0
