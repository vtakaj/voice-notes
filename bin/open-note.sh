#!/bin/bash
# ノートを開く（SwiftBar メニュー用）。
#   bin/open-note.sh                    最後に書いたノート（$VN_CONFIG_DIR/last-note。lib/write-notes.sh が残す）
#                                       中身が実在する通常ファイルで、$VAULT の下にあるときだけ開く
#   bin/open-note.sh --today            今日の日付ノート（$VAULT/$NOTES_DAILY_DIR/YYYY-MM-DD.md）
#                                       OUTPUT_LAYOUT=meeting では日付ノートを作らないので、最後に書いたノートを開く
#   bin/open-note.sh --today 2026-10-21 その日の日付ノート
#   bin/open-note.sh <ファイル>         そのファイル
#   --print を付けると、開かずに open へ渡すもの（URI かパス）を出すだけ
# 開き方は OUTPUT_TARGET で変わる。
#   obsidian … Obsidian の URI（obsidian://open?path=…）で開く。path= は絶対パスから vault を自動で
#              割り出すので、vault 名を設定に持たなくてよい。ノートがまだ無い日は Obsidian が空のノートを作る。
#   folder   … open で既定のアプリに開かせる。ノートがまだ無ければ、そのフォルダを Finder で開く。
# 旧名の bin/open-daily-note.sh は、これを --today 付きで呼ぶだけのラッパとして残してある。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

OUTPUT_TARGET="${OUTPUT_TARGET:-obsidian}"
OUTPUT_LAYOUT="${OUTPUT_LAYOUT:-daily}"
NOTES_DAILY_DIR="${NOTES_DAILY_DIR:-daily_notes}"
NOTES_MEETING_DIR="${NOTES_MEETING_DIR:-meetings}"
VN_CONFIG_DIR="${VN_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/voice-notes}"

TODAY=0; DAY=""; FILE=""; PRINT=0
while [ $# -gt 0 ]; do
  case "$1" in
    --today) TODAY=1 ;;
    --print) PRINT=1 ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) if [[ "$1" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then TODAY=1; DAY="$1"; else FILE="$1"; fi ;;
  esac
  shift
done

if [ -z "$VAULT" ] && [ -z "$FILE" ]; then
  osascript -e 'display notification "ノートの保存先が未設定です。voice-notes setup で設定してください" with title "🎙 録音メモ"' 2>/dev/null || true
  echo "ノートの保存先（VAULT）が設定されていません。voice-notes setup を実行してください" >&2
  exit 1
fi

daily_note() { printf '%s\n' "$VAULT/$NOTES_DAILY_DIR/${DAY:-$(date +%F)}.md"; }
# last-note の中身が、実在する通常ファイルで、（symlink を解決した後も）$VAULT の下にあるか
in_vault_file() {
  python3 -c '
import os, sys
n, v = os.path.realpath(sys.argv[1]), os.path.realpath(sys.argv[2])
sys.exit(0 if os.path.isfile(n) and n.startswith(v.rstrip(os.sep) + os.sep) else 1)' "$1" "$VAULT"
}

if [ -n "$FILE" ]; then
  NOTE="$FILE"
elif [ "$TODAY" = "1" ] && [ "$OUTPUT_LAYOUT" != "meeting" ]; then
  NOTE=$(daily_note)
else
  NOTE=$(head -1 "$VN_CONFIG_DIR/last-note" 2>/dev/null || true)
  if [ -z "$NOTE" ] || ! in_vault_file "$NOTE"; then
    # まだ何も書いていない・消えた・保存先を変えた、のどれか。見当違いのファイルは開かない
    osascript -e 'display notification "最後のノートが見つかりません" with title "🎙 録音メモ"' 2>/dev/null || true
    echo "最後のノートが見つかりません（${NOTE:-$VN_CONFIG_DIR/last-note が空か、ありません}）" >&2
    exit 1
  fi
fi

if [ "$OUTPUT_TARGET" = "folder" ]; then
  # ノートがまだ無ければ、あるところまでフォルダを遡って開く
  WHAT="$NOTE"
  while [ ! -e "$WHAT" ] && [ "$WHAT" != "/" ] && [ "$WHAT" != "." ]; do WHAT=$(dirname "$WHAT"); done
else
  # URI に入れるのでパス中の空白や日本語をパーセントエンコードする
  ENC="$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$NOTE")"
  WHAT="obsidian://open?path=$ENC"
fi

if [ "$PRINT" = "1" ]; then
  printf '%s\n' "$WHAT"
  exit 0
fi
exec open "$WHAT"
