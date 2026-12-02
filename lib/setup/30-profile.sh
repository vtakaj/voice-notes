# 手順 3: 業種・役割（profile.txt）と、自分の呼ばれ方（me.txt）

step_profile() {
  step_header "業種・役割と、会議での呼ばれ方"
  local names n items=() list=() def=0 i=0 first keep=0 me_file cur_names
  say "要約 AI に「あなたはどんな仕事をしているか」を伝えると、聞き間違いの読み替えが良くなります。"
  names="$("$VN_CLI" profiles list --names 2>/dev/null)"
  for n in $names; do
    i=$((i + 1))
    first="$(grep -v -e '^[[:space:]]*$' -e '^#' "$ROOT/data/profiles/$n.txt" 2>/dev/null | head -1 | LC_CTYPE=UTF-8 cut -c1-48)"
    list[${#list[@]}]="$n"; items[${#items[@]}]="$(printf '%-14s %s' "$n" "$first")"
    if [ -f "$PROFILE_FILE" ] && cmp -s "$ROOT/data/profiles/$n.txt" "$PROFILE_FILE"; then def=$i; fi
  done
  if [ -f "$PROFILE_FILE" ] && [ "$def" -eq 0 ]; then
    # プリセットから直した profile.txt がある … 先頭に「そのまま使う」を出す
    keep=1
    items=("今の内容をそのまま使う（$(short_path "$PROFILE_FILE")）" "${items[@]}")
    def=1
  fi
  if [ "$def" -eq 0 ]; then
    for n in "${list[@]}"; do def=$((def + 1)); [ "$n" = general ] && break; done
  fi
  items[${#items[@]}]="選ばない（あとで voice-notes profiles use 名前 で決める）"
  choose "$def" "${items[@]}"
  i=$((CHOICE - keep))
  if [ "$keep" -eq 1 ] && [ "$CHOICE" -eq 1 ]; then
    okay "今の profile.txt を使います"
  elif [ "$i" -ge 1 ] && [ "$i" -le "${#list[@]}" ]; then
    n="${list[$((i - 1))]}"
    if [ -f "$PROFILE_FILE" ] && cmp -s "$ROOT/data/profiles/$n.txt" "$PROFILE_FILE"; then
      okay "${n}（今と同じ）"
    else
      "$VN_CLI" profiles use "$n" 2>&1 | sed 's/^/   /'
    fi
    ask "仕事の内容を一文で足しますか（例: 物流の倉庫管理システムを担当している。Enter で飛ばす）" ""
    if [ -n "$ANSWER" ] && [ -f "$PROFILE_FILE" ]; then
      printf '%s\n' "$ANSWER" >> "$PROFILE_FILE" && okay "profile.txt に足しました"
    fi
  else
    note "業種・役割は決めずに進みます"
  fi

  # --- 呼ばれ方 ---
  echo
  say "会議で、あなたはどう呼ばれますか（姓・あだ名）。相手の発言に出てきたこの名前を「自分」として扱います。"
  me_file="$VN_USER_DATA/me.txt"
  cur_names="$(f="$(vn_user_file me.txt)" && awk 'NF && $0 !~ /^[[:space:]]*#/ { sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, ""); s = s (s == "" ? "" : "、") $0 } END { print s }' "$f")"
  ask "呼ばれ方（複数は「、」で区切る）" "$cur_names"
  if [ -n "$ANSWER" ] && [ "$ANSWER" != "$cur_names" ]; then
    mkdir -p "$VN_USER_DATA" || return 0
    [ -f "$me_file" ] && cp "$me_file" "$me_file.bak" && note "今の内容は $(short_path "$me_file").bak に退避しました"
    {
      echo "# 会議で自分がどう呼ばれるか。1 行 1 つ。# 以降はコメント（voice-notes setup が書いた。手で直してよい）"
      printf '%s\n' "$ANSWER" | awk '{ gsub(/、|，|,/, "\n"); print }' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | grep -v '^$'
    } > "$me_file"
    okay "書きました: $(short_path "$me_file")"
  elif [ -z "$ANSWER" ]; then
    note "飛ばしました（あとで $(short_path "$me_file") に書けます）"
  fi
  return 0
}
