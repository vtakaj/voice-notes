#!/bin/bash
# 録音中に ⌘⇧3/4/5 で撮った macOS 標準のスクショを、録音のスクショ置き場（<BASE>_shots/）に取り込む。
#
# 【なぜ】見せたい画面は人が一番よく分かっている。普段どおり ⌘⇧4 で撮ったものが、何もしなくても
#   まとめに入るのがいちばん楽。SwiftBar のメニューを開く必要も、別のショートカットを覚える必要も無い。
# 【どう選ぶか】保存先（SHOT_NATIVE_DIR、空なら defaults read com.apple.screencapture location、
#   それも無ければ ~/Desktop）にある画像のうち、更新時刻が録音の開始〜終了の間にあるもの。
#   同じ時間に保存された別の画像（ダウンロード等）を拾わないよう、Spotlight の
#   kMDItemIsScreenCapture が立っているか、名前が「スクリーンショット」「Screenshot」で始まるものだけ。
#   取り込み先の名前は <開始からの秒数 5 桁>u.png（u=自分で撮った）。既にあれば（処理し直し）取り込まない。
#   元のファイルは消さない。
#
# 使い方: lib/collect-shots.sh <BASE> <終了エポック秒>     取り込んだ枚数を標準出力に出す
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

BASE="${1:?使い方: collect-shots.sh <BASE> <終了エポック秒>}"
END="${2:?使い方: collect-shots.sh <BASE> <終了エポック秒>}"
REC_ID=$(basename "$BASE")
START=$(date -j -f "%Y%m%d-%H%M%S" "$REC_ID" "+%s" 2>/dev/null) || { echo 0; exit 0; }

DIR="$SHOT_NATIVE_DIR"
if [ -z "$DIR" ]; then
  DIR=$(defaults read com.apple.screencapture location 2>/dev/null || true)
  DIR="${DIR/#\~/$HOME}"
  [ -n "$DIR" ] || DIR="$HOME/Desktop"
fi
[ -d "$DIR" ] || { echo 0; exit 0; }

is_screenshot() { # ファイル
  local v; v=$(mdls -raw -name kMDItemIsScreenCapture "$1" 2>/dev/null)
  [ "$v" = "1" ] && return 0
  case "$(basename "$1")" in スクリーンショット*|Screenshot*|"Screen Shot"*) return 0 ;; esac
  return 1
}

n=0
for f in "$DIR"/*.png "$DIR"/*.jpg "$DIR"/*.jpeg; do
  [ -f "$f" ] || continue
  m=$(stat -f %m "$f" 2>/dev/null || echo 0)
  [ "$m" -ge $((START - 3)) ] && [ "$m" -le $((END + 3)) ] || continue
  is_screenshot "$f" || continue
  el=$((m - START)); [ "$el" -lt 0 ] && el=0
  ext="${f##*.}"; [ "$ext" = "jpeg" ] && ext=jpg
  dst="${BASE}_shots/$(printf '%05du' "$el").$ext"
  [ -e "$dst" ] && continue
  mkdir -p "${BASE}_shots"
  cp -p "$f" "$dst" && n=$((n + 1)) && echo "  取り込み: $(basename "$f") → $(basename "$dst")" >&2
done
echo "$n"
