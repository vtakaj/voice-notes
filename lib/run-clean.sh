#!/bin/bash
# voice-notes の設定を環境変数から落としてから、渡されたコマンドを実行する。
#
#   lib/run-clean.sh <コマンド> [引数…]
#
# メニュー（SwiftBar）から Terminal で何かを動かすときに、bin/rec-start-term.sh が間に挟む。
# なぜ要るかは lib/config-lib.sh の vn_env_strip_names の説明を参照（Terminal.app が持ち続ける
# 環境変数の中で日本語の値が壊れ、それが設定ファイルに勝って録音が始まらなくなった）。
# これを通すと、設定は $VN_CONFIG_DIR/config.sh と config.sh の既定値だけから決まる。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/lib/config-lib.sh"
vn_env_strip_names
for k in $_VN_STRIP; do unset "$k"; done
[ $# -eq 0 ] && { echo "使い方: $(basename "$0") <コマンド> [引数…]" >&2; exit 2; }
exec "$@"
