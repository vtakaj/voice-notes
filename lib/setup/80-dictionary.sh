# 手順 8: 辞書の初期化（terms.tsv・tags.tsv・vocab.txt・vocab-ignore.txt）
#   ユーザーデータ（${VN_USER_DATA}）にもリポジトリの data/ にも無いものだけ、data/*.example から作る。
#   ある辞書には触らない。.example には架空の社名・人名が入っているので、terms / tags / vocab は
#   例の行を「# 」でコメントにして写す（書き方の見本として残す。要約や文字起こしには効かない）。
#   vocab-ignore.txt は一般語（クラウド・サーバー…）の一覧なので、そのまま写す。

step_dictionary() {
  step_header "辞書"
  local n src dst made=0 in_data=""
  mkdir -p "$VN_USER_DATA" || { warn "作れませんでした: $VN_USER_DATA"; return 0; }
  for n in terms.tsv tags.tsv vocab.txt vocab-ignore.txt; do
    if vn_user_file "$n" >/dev/null 2>&1; then
      case "$(vn_user_file "$n")" in "$ROOT/data/"*) in_data="$in_data $n" ;; esac
      continue
    fi
    src="$ROOT/data/$n.example"
    dst="$VN_USER_DATA/$n"
    [ -f "$src" ] || continue
    case "$n" in
      vocab-ignore.txt) cp "$src" "$dst" ;;
      *) awk '/^[[:space:]]*#/ || /^[[:space:]]*$/ { print; next } { print "# " $0 }' "$src" > "$dst" ;;
    esac && { okay "作りました: $(short_path "$dst")（見本の行はコメントになっています）"; made=1; }
  done
  [ "$made" -eq 0 ] && okay "辞書はそろっています（$(short_path "$VN_USER_DATA")）"
  if [ -n "$in_data" ]; then
    note "リポジトリの data/ にある辞書を使っています:$in_data"
    note "（voice-notes migrate で $(short_path "$VN_USER_DATA") へ移せます。今のままでも動きます）"
  fi
  note "用語集（terms.tsv）に社名・製品名・人名を書くと、聞き間違いが直ります。書き方は各ファイルの先頭のコメント。"
  return 0
}
