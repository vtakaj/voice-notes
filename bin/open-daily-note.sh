#!/bin/bash
# 旧名。今日の日付ノートを開く（bin/open-note.sh --today。日付を渡せばその日）。
# ~/bin/ の symlink から呼ばれても実体の隣を探すよう、readlink -f で解決する。
exec "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/open-note.sh" --today "$@"
