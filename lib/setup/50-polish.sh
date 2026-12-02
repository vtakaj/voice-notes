# 手順 5: 要約の推敲（POLISH）

step_polish() {
  step_header "要約の推敲"
  local items=() keys=() def=1 i claude_ok=0
  say "要約の文章を、もう一度 AI に読みやすく整えさせるかを選びます（処理の時間は延びます）。"
  if { have claude || [ -x "$HOME/.local/bin/claude" ]; } && [ -d "$VN_CLAUDE_SKILLS/yomiyasu" ]; then
    claude_ok=1
  fi
  keys[0]=off; items[0]="off        … 整えない（おすすめ）"
  keys[1]=api; items[1]="api        … 要約 AI（$SUM_PROVIDER / ${SUM_MODEL}）でもう一度整える"
  if [ "$claude_ok" -eq 1 ]; then
    keys[2]=claude-cli; items[2]="claude-cli … Claude Code の yomiyasu スキルで整える（要約の本文を Anthropic に送る）"
  elif [ "$POLISH" = claude-cli ]; then
    note "（今は POLISH=claude-cli ですが、claude コマンドか yomiyasu スキルが見つかりません）"
  fi
  i=0
  for k in "${keys[@]}"; do i=$((i + 1)); [ "$k" = "$POLISH" ] && def=$i; done
  choose "$def" "${items[@]}"
  setv POLISH "${keys[$((CHOICE - 1))]}"
  return 0
}
