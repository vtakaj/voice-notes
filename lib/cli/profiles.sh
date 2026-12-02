# voice-notes profiles … 業種・役割のプリセット（data/profiles/*.txt）
#   voice-notes profiles list [--names]   一覧（--names は名前だけを 1 行ずつ）
#   voice-notes profiles show NAME        中身を出す
#   voice-notes profiles use NAME         PROFILE_FILE（既定 ~/.config/voice-notes/profile.txt）に写す。
#                                         既にあれば <名前>.bak に退避する。写した後は自分の言葉に直す
# PROFILE_FILE の中身は、要約の指示の {{PROFILE}} に入る。

VN_PROF_DIR="$ROOT/data/profiles"

vn_profile_names() {
  local f
  for f in "$VN_PROF_DIR"/*.txt; do
    [ -f "$f" ] && basename "$f" .txt
  done
}

sub="${1:-list}"
[ $# -gt 0 ] && shift
case "$sub" in
  list|ls)
    if [ "${1:-}" = "--names" ]; then
      vn_profile_names; exit 0
    fi
    names="$(vn_profile_names)"
    if [ -z "$names" ]; then
      echo "プリセットがありません（${VN_PROF_DIR}）"
      exit 0
    fi
    echo "業種・役割のプリセット（使うのは voice-notes profiles use 名前）"
    for n in $names; do
      # 先頭の、空でなくコメントでもない 1 行を説明として出す
      first="$(grep -v -e '^[[:space:]]*$' -e '^#' "$VN_PROF_DIR/$n.txt" | head -1 | cut -c1-60)"
      printf '   %-16s %s\n' "$n" "$first"
    done
    echo
    if [ -f "$PROFILE_FILE" ]; then
      echo "今の設定: $PROFILE_FILE"
    else
      echo "今の設定: なし（$PROFILE_FILE が無い）"
    fi ;;
  show)
    [ $# -eq 1 ] || { echo "使い方: voice-notes profiles show NAME" >&2; exit 2; }
    p="$VN_PROF_DIR/${1%.txt}.txt"
    [ -f "$p" ] || { echo "プリセットが見つかりません: $1（voice-notes profiles list で一覧）" >&2; exit 1; }
    cat "$p" ;;
  use)
    [ $# -eq 1 ] || { echo "使い方: voice-notes profiles use NAME" >&2; exit 2; }
    p="$VN_PROF_DIR/${1%.txt}.txt"
    [ -f "$p" ] || { echo "プリセットが見つかりません: $1（voice-notes profiles list で一覧）" >&2; exit 1; }
    mkdir -p "$(dirname "$PROFILE_FILE")" || exit 1
    if [ -f "$PROFILE_FILE" ] && ! cmp -s "$p" "$PROFILE_FILE"; then
      mv "$PROFILE_FILE" "$PROFILE_FILE.bak" && echo "今の内容は $PROFILE_FILE.bak に退避しました"
    fi
    cp "$p" "$PROFILE_FILE" || exit 1
    echo "写しました: ${PROFILE_FILE}（元: ${p}）"
    echo "自分の仕事に合わせて書き足すと、要約の言葉選びが良くなります: ${EDITOR:-vi} \"$PROFILE_FILE\"" ;;
  -h|--help|help)
    sed -n '2,7p' "$LIB/cli/profiles.sh" | sed 's/^# \{0,1\}//' ;;
  *)
    echo "不明なサブコマンド: profiles ${sub}（list / show / use）" >&2; exit 2 ;;
esac
exit 0
