# 手順 6: 要約テンプレート（SUM_TEMPLATE）

step_template() {
  step_header "要約テンプレート"
  local rows names n items=() list=() def=1 i=0 title desc cur
  say "要約の形（節の並び）を選びます。録音ごとに変えたいときは、メニューバーの「📝 要約テンプレート」から変えられます。"
  names="$("$VN_CLI" templates list --names 2>/dev/null)"
  if [ -z "$names" ]; then
    warn "テンプレートが見つかりません（$ROOT/data/templates）"
    return 0
  fi
  # 名前<TAB>表示名<TAB>説明<TAB>場所（summarize.py が無ければ名前だけ）
  rows="$(python3 "$LIB/summarize.py" --list-templates 2>/dev/null)"
  cur="${SUM_TEMPLATE%.md}"; cur="${cur##*/}"
  for n in $names; do
    i=$((i + 1))
    title="$(printf '%s\n' "$rows" | awk -F'\t' -v n="$n" '$1 == n { print $2; exit }')"
    desc="$(printf '%s\n' "$rows" | awk -F'\t' -v n="$n" '$1 == n { print $3; exit }')"
    list[${#list[@]}]="$n"
    items[${#items[@]}]="$(printf '%-10s %s%s' "$n" "${title:-$n}" "${desc:+ … $desc}")"
    [ "$n" = "$cur" ] && def=$i
  done
  choose "$def" "${items[@]}"
  setv SUM_TEMPLATE "${list[$((CHOICE - 1))]}"
  note "自分用のテンプレートは voice-notes templates new 名前 で作れます"
  return 0
}
