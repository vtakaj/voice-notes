# voice-notes migrate [--dry-run] … リポジトリの data/ に置いていたユーザー辞書を $VN_USER_DATA へ移す。
#   作者の環境（data/ に辞書を置いていた頃）を新しい置き場所に合わせるためのもの。
#   移した後は data/ に残さない（data/ は出荷物だけにする）。コピーして cmp で一致を確かめてから元を消す。
#   移し先に同じ名前のファイルが既にあれば、それを <名前>.bak に退避してから移す（.bak も既にあれば日時を付ける）。
#   移す前でも、各スクリプトは vn_user_file で $VN_USER_DATA → data/ の順に探すので、どちらにあっても動く。
#   業種・役割（PROFILE_FILE、既定 $VN_USER_DATA/profile.txt）が無ければ data/profiles/it-engineer.txt を写して作る。
DRY=0
case "${1:-}" in
  '') ;;
  -n|--dry-run) DRY=1 ;;
  -h|--help) sed -n '2,7p' "$LIB/cli/migrate.sh" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "使い方: voice-notes migrate [--dry-run]" >&2; exit 2 ;;
esac

FILES="terms.tsv me.txt tags.tsv vocab.txt vocab-ignore.txt voices.json tag-candidates.tsv corrections.tsv whisper-prompt.txt"
SRC="$ROOT/data"
DST="$VN_USER_DATA"
[ "$DRY" -eq 1 ] && echo "（dry-run: 何も動かしません）"
echo "移し元: $SRC"
echo "移し先: $DST"
[ "$DRY" -eq 0 ] && { mkdir -p "$DST" || exit 1; }

moved=0; failed=0
for name in $FILES; do
  src="$SRC/$name"; dst="$DST/$name"
  [ -e "$src" ] || continue
  if [ -e "$dst" ]; then
    bak="$dst.bak"
    [ -e "$bak" ] && bak="$dst.bak.$(date +%Y%m%d-%H%M%S)"
    echo "  退避 $dst → $(basename "$bak")"
    if [ "$DRY" -eq 0 ] && ! mv "$dst" "$bak"; then
      echo "  ❌ 退避できませんでした: $dst" >&2; failed=$((failed + 1)); continue
    fi
  fi
  echo "  移動 $name"
  if [ "$DRY" -eq 0 ]; then
    # コピー → 一致を確かめる → 元を消す（途中で失敗しても元は残る）
    if ! cp -p "$src" "$dst" || ! cmp -s "$src" "$dst"; then
      echo "  ❌ 写せませんでした（元は残しています）: $src" >&2; failed=$((failed + 1)); continue
    fi
    chmod go-rwx "$dst" 2>/dev/null   # 顧客名・人名・声の特徴が入るので自分だけが読めるようにする
    if ! command rm -f "$src"; then
      echo "  ⚠ 写しましたが、元を消せませんでした: $src" >&2; failed=$((failed + 1)); continue
    fi
  fi
  moved=$((moved + 1))
done

# 業種・役割（profile.txt）が無ければ it-engineer を写す。以前の要約の指示に埋め込まれていた
# 「自分はソフトウェアエンジニア…」の段落がテンプレートの {{PROFILE}} に移ったので、作者の環境で前提が消えないように。
PROF_SRC="$ROOT/data/profiles/it-engineer.txt"
if [ ! -e "$PROFILE_FILE" ] && [ -f "$PROF_SRC" ]; then
  echo "  作成 $(basename "$PROFILE_FILE")（data/profiles/it-engineer.txt から。voice-notes profiles list で選び直せます）"
  if [ "$DRY" -eq 0 ]; then
    mkdir -p "$(dirname "$PROFILE_FILE")" && cp "$PROF_SRC" "$PROFILE_FILE" \
      || { echo "  ❌ 作れませんでした: $PROFILE_FILE" >&2; failed=$((failed + 1)); }
  fi
  moved=$((moved + 1))
fi

if [ "$moved" -eq 0 ] && [ "$failed" -eq 0 ]; then
  echo "data/ に移すものはありません（移行済み）"
  exit 0
fi
if [ "$DRY" -eq 1 ]; then
  echo "（dry-run）移す予定 ${moved}件"
else
  echo "✅ ${moved}件を移しました"
fi
[ "$failed" -eq 0 ] || { echo "❌ ${failed}件は移せませんでした" >&2; exit 1; }
exit 0
