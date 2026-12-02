# 手順 1: ノートの保存先（VAULT・OUTPUT_TARGET・OUTPUT_LAYOUT・NOTES_*_DIR）

# Obsidian に登録された vault のパス（存在するものだけ、最近開いた順）
obsidian_vaults() {
  [ -f "$VN_OBSIDIAN_JSON" ] || return 0
  python3 - "$VN_OBSIDIAN_JSON" 2>/dev/null <<'PY'
import json, os, sys
try:
    with open(sys.argv[1], encoding='utf-8') as f:
        vaults = (json.load(f) or {}).get('vaults') or {}
except Exception:
    sys.exit(0)
rows = [v for v in vaults.values() if isinstance(v, dict) and v.get('path')]
rows.sort(key=lambda v: -(v.get('ts') or 0))
for v in rows:
    if os.path.isdir(v['path']):
        print(v['path'])
PY
}

step_output() {
  step_header "ノートの保存先"
  local vaults="" items=() n=0 def=0 cur="$VAULT" path target v i
  vaults="$(obsidian_vaults)"

  if [ "$DEFAULTS" -eq 1 ]; then
    path="${VN_SETUP_VAULT:-${VAULT:-$HOME/Documents/voice-notes}}"
    path="$(expand_path "$path")"
    target=folder
    if [ -d "$path/.obsidian" ] || printf '%s\n' "$vaults" | grep -qxF "$path"; then target=obsidian; fi
    say "保存先: ${path}（--defaults）"
  else
    say "要約と文字起こしを書くフォルダを決めます。"
    while IFS= read -r v; do
      [ -n "$v" ] || continue
      n=$((n + 1)); items[${#items[@]}]="Obsidian の vault: $(short_path "$v")"
      [ "$v" = "$cur" ] && def=$n
    done <<EOF
$vaults
EOF
    items[${#items[@]}]="フォルダを指定する（Obsidian を使わない人はこちら）"
    [ "$def" -eq 0 ] && { if [ -n "$cur" ] || [ "$n" -eq 0 ]; then def=$((n + 1)); else def=1; fi; }
    [ "$n" -eq 0 ] && note "（Obsidian の vault は見つかりませんでした: $(short_path "$VN_OBSIDIAN_JSON")）"
    choose "$def" "${items[@]}"
    if [ "$CHOICE" -le "$n" ]; then
      path="$(printf '%s\n' "$vaults" | sed -n "${CHOICE}p")"
      target=obsidian
    else
      ask "フォルダのパス" "$(short_path "${cur:-$HOME/Documents/voice-notes}")"
      path="$(expand_path "$ANSWER")"
      case "$path" in /*) ;; *) path="$PWD/$path" ;; esac
      target=folder
      if [ -d "$path/.obsidian" ]; then
        ask_yn "このフォルダは Obsidian の vault のようです。Obsidian の形式（[[リンク]]）で書きますか" Y && target=obsidian
      fi
    fi
  fi

  if [ ! -d "$path" ]; then
    if ask_yn "$(short_path "$path") はまだありません。作りますか" Y; then
      mkdir -p "$path" || { warn "作れませんでした: $path"; todo "ノートの保存先 $path を作る（voice-notes setup --only output）"; }
    else
      todo "ノートの保存先 $path を作る"
    fi
  fi
  setv VAULT "$path"
  setv OUTPUT_TARGET "$target"

  echo
  say "ノートの書き方:"
  case "$OUTPUT_LAYOUT" in meeting) def=2 ;; *) def=1 ;; esac
  choose "$def" \
    "daily   … 日付ノート（$NOTES_DAILY_DIR/YYYY-MM-DD.md）に、会議ごとの節を追記する" \
    "meeting … 会議ごとに 1 ファイル作る（$NOTES_MEETING_DIR/YYYY-MM-DD_HHMM_会議名.md）"
  case "$CHOICE" in 2) setv OUTPUT_LAYOUT meeting ;; *) setv OUTPUT_LAYOUT daily ;; esac

  if ask_yn "フォルダ名（日付ノート $NOTES_DAILY_DIR / 会議 $NOTES_MEETING_DIR / 全文 ${NOTES_TRANSCRIPT_DIR}）を変えますか" N; then
    if [ "$OUTPUT_LAYOUT" = daily ]; then
      ask "日付ノートのフォルダ名" "$NOTES_DAILY_DIR"; [ "$ANSWER" != "$NOTES_DAILY_DIR" ] && setv NOTES_DAILY_DIR "$ANSWER"
    else
      ask "会議ノートのフォルダ名" "$NOTES_MEETING_DIR"; [ "$ANSWER" != "$NOTES_MEETING_DIR" ] && setv NOTES_MEETING_DIR "$ANSWER"
    fi
    ask "全文の文字起こしのフォルダ名" "$NOTES_TRANSCRIPT_DIR"; [ "$ANSWER" != "$NOTES_TRANSCRIPT_DIR" ] && setv NOTES_TRANSCRIPT_DIR "$ANSWER"
  fi
  return 0
}
