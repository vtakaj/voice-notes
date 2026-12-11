#   1. 手で直した変更（git status --porcelain が空でない）があれば、何もせずに止まる
#   2. git pull --ff-only
#   3. bin/rec-audio（録音）、bin/rec-tap（Mac が鳴らす音の録音）、bin/speech-ja（音声認識）、
#      bin/win-list（ウィンドウ一覧）とメニューバーのアプリをビルドする。メニューバーは出ていれば出し直す。
#   失敗したら、更新前の版（SHA）と戻し方を表示する。
case "${1:-}" in
  '') ;;
  -h|--help) sed -n '1,5p' "$LIB/cli/update.sh" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "使い方: voice-notes update" >&2; exit 2 ;;
esac

if ! git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  echo "❌ $ROOT は git のリポジトリではありません（install.sh で入れ直してください）" >&2
  exit 1
fi
changes="$(git -C "$ROOT" status --porcelain 2>/dev/null)"
if [ -n "$changes" ]; then
  echo "❌ 手で直した変更があります。更新すると混ざるので止めます:" >&2
  printf '%s\n' "$changes" | head -20 | sed 's/^/   /' >&2
  echo "   変更を残すなら別の場所に写してから git -C \"$ROOT\" stash、要らなければ git -C \"$ROOT\" checkout -- <ファイル>" >&2
  exit 1
fi

BEFORE="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null)"
how_back() {
  echo "   更新前の版: $BEFORE" >&2
  echo "   戻すなら: git -C \"$ROOT\" reset --hard ${BEFORE}（補助プログラムは次の録音・処理のときに作り直されます）" >&2
}

echo "⬇ 更新を取得中…（${ROOT}、いまの版 ${BEFORE}）"
if ! git -C "$ROOT" pull --ff-only; then
  echo "❌ 更新を取り込めませんでした（ネットワークか、手元の履歴が分かれています）" >&2
  if [ "$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null)" != "$BEFORE" ]; then
    how_back
  else
    echo "   手元は更新前（${BEFORE}）のままです" >&2
  fi
  exit 1
fi
AFTER="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null)"
[ "$AFTER" = "$BEFORE" ] && echo "   すでに最新です（${AFTER}）" || echo "   $BEFORE → $AFTER"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "❌ swiftc が見つかりません。Xcode Command Line Tools を入れてください（xcode-select --install）" >&2
  exit 1
fi

fail=0
build() {
  local name="$1" src="$2" log="$3"; shift 3
  local bin="$ROOT/bin/$name"
  if [ ! -f "$src" ]; then
    echo "   （$name のソース $src が無いので飛ばします）"
    return 0
  fi
  echo "🔨 $name をビルド中…"
  if swiftc "$@" -o "$bin.tmp" "$src" >"$log" 2>&1 && mv "$bin.tmp" "$bin"; then
    echo "   完了: $bin"
  else
    command rm -f "$bin.tmp"
    echo "   ❌ 失敗しました（${log}）" >&2
    fail=1
  fi
}
build rec-audio "$LIB/rec-audio.swift" /tmp/rec-build.log         -O
build rec-tap   "$LIB/rec-tap.swift"   /tmp/rec-tap-build.log     -O
build speech-ja "$LIB/speech-ja.swift" /tmp/rec-asr-build.log     -O -parse-as-library
build win-list  "$LIB/win-list.swift"  /tmp/rec-winlist-build.log -O
"$LIB/app-build.sh" --if-needed || fail=1
MB_EXE="${VN_MENU_BUNDLE:-$ROOT/bin/voice-notes-menu.app}/Contents/MacOS/voice-notes-menu"
MB_OLD=0; [ -x "$MB_EXE" ] && [ ! "$LIB/menubar.swift" -nt "$MB_EXE" ] && MB_OLD=1
if "$LIB/menubar-build.sh" --if-needed; then
  if [ "$MB_OLD" -eq 0 ] && vn_menubar_running; then
    "$ROOT/bin/voice-notes" menubar restart || fail=1
  elif [ -n "$(vn_swiftbar_links)" ]; then
    echo "ℹ メニューバーは SwiftBar を使わなくなりました。切り替えるには voice-notes menubar start"
  fi
else
  fail=1
fi

if [ "$fail" -eq 0 ]; then
  echo "✅ 更新しました: $(git -C "$ROOT" describe --tags --always 2>/dev/null)"
  echo "   設定の確認は voice-notes doctor"
  exit 0
fi
echo "❌ 補助プログラムのビルドに失敗しました。ログを確かめてください" >&2
[ "$AFTER" != "$BEFORE" ] && how_back
exit 1
