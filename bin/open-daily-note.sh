#!/bin/bash
# SwiftBarメニュー用: 今日のデイリーノートを Obsidian で開く。
#   bin/open-daily-note.sh              今日のノート（$VAULT/daily_notes/YYYY-MM-DD.md）
#   bin/open-daily-note.sh 2026-10-21   その日のノート
# Finder ではなく Obsidian の URI（obsidian://open?path=…）で開く。
# path= は絶対パスから vault を自動で割り出すので、vault 名を設定に持たなくてよい。
# ノートがまだ無い日（録音していない日）は Obsidian が空のノートを作る。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

DATE="${1:-$(date +%F)}"
NOTE="$VAULT/daily_notes/$DATE.md"
# URI に入れるのでパス中の空白や日本語をパーセントエンコードする
ENC="$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$NOTE")"
exec open "obsidian://open?path=$ENC"
