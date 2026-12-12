#!/bin/bash
# voice-notes のアンインストール。voice-notes uninstall からも呼ばれる。
#   ./uninstall.sh            外すものを表示し、残すかどうかを聞きながら進める
#   ./uninstall.sh --dry-run  何をするかだけを表示する（何も変えない）
#
# 外すもの:
#   ・voice-notes コマンドの symlink（~/.local/bin/voice-notes）
#   ・メニューバーのアプリ（止めて、ログイン時の起動の設定を消す）と、以前の SwiftBar のプラグインの symlink
#   symlink は readlink でリンク先を確かめ、このリポジトリを指すものだけを消す。
# 聞いてから片付けるもの（既定は「残す」。片付けるときもゴミ箱へ移すだけで、消しはしない）:
#   ・ユーザー設定とデータ（~/.config/voice-notes: 設定・辞書・プロファイル・テンプレート・声の特徴）
#   ・録音（REC_DIR の YYYYmmdd-HHMMSS* のファイルだけ）
#   ・キーチェーンの API キー（service voice-notes）
#   ・リポジトリ本体（install.sh が clone した ~/.local/share/voice-notes のときだけ）
# Homebrew のパッケージ（ffmpeg・jq・switchaudio-osx・BlackHole・Ollama）は消さない（他で使っている可能性がある）。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
. "$ROOT/config.sh"

VN_BIN_DIR="${VN_BIN_DIR:-$HOME/.local/bin}"
VN_DEFAULTS="${VN_DEFAULTS:-defaults}"
VN_TTY="${VN_TTY:-/dev/tty}"
VN_TRASH="${VN_TRASH:-$HOME/.Trash}"
INSTALL_HOME="${VN_HOME:-$HOME/.local/share/voice-notes}"

DRY=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "使い方: uninstall.sh [--dry-run]" >&2; exit 2 ;;
  esac
done

note() { printf '   %s\n' "$*"; }
run() {
  if [ "$DRY" -eq 1 ]; then printf '   [dry-run] %s\n' "$*"; return 0; fi
  printf '   $ %s\n' "$*"
  "$@"
}
ask_yn() {
  local q="$1" def="${2:-N}" hint a=""
  case "$def" in [Yy]*) def=Y; hint="Y/n" ;; *) def=N; hint="y/N" ;; esac
  printf '%s [%s・Enter で %s]: ' "$q" "$hint" "$def"
  if [ "$DRY" -eq 0 ] && ( : < "$VN_TTY" ) 2>/dev/null; then
    IFS= read -r a < "$VN_TTY" || a=""
  else
    echo
  fi
  case "${a:-$def}" in [Yy]*|はい) return 0 ;; *) return 1 ;; esac
}
to_trash() {
  local src="$1" base dst
  base="$(basename "$src")"
  dst="$VN_TRASH/$base"
  [ -e "$dst" ] && dst="$VN_TRASH/$base-$(date +%Y%m%d-%H%M%S)"
  run mkdir -p "$VN_TRASH" && run mv "$src" "$dst"
}
points_here() {
  local t raw
  if ! t="$(/usr/bin/readlink -f "$1" 2>/dev/null)"; then
    raw="$(/usr/bin/readlink "$1" 2>/dev/null)" || return 1
    case "$raw" in */swiftbar/recording.2s.sh) ;; *) return 1 ;; esac
    t="$(/usr/bin/readlink -f "${raw%/swiftbar/recording.2s.sh}" 2>/dev/null)/swiftbar/recording.2s.sh"
  fi
  case "$t" in "$ROOT"/*) return 0 ;; esac
  return 1
}

[ "$DRY" -eq 1 ] && echo "（--dry-run: 何をするかだけを表示します。何も変更しません）"
echo "voice-notes をアンインストールします（リポジトリ: ${ROOT}）"

if [ -f /tmp/rec-pid ]; then
  while read -r p; do
    if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then
      echo "❌ 録音中です。先にメニューバーの「⏹ 停止して文字起こし」か voice-notes stop で止めてください" >&2
      exit 1
    fi
  done < /tmp/rec-pid
fi

echo
echo "▶ メニューバーのアプリ"
MB_LABEL="$(vn_menubar_label)"
MB_PLIST="${VN_LAUNCH_AGENTS:-$HOME/Library/LaunchAgents}/$MB_LABEL.plist"
MB_TARGET="gui/$(id -u)/$MB_LABEL"
VN_LAUNCHCTL="${VN_LAUNCHCTL:-/bin/launchctl}"
if "$VN_LAUNCHCTL" print "$MB_TARGET" >/dev/null 2>&1; then
  run "$VN_LAUNCHCTL" bootout "$MB_TARGET"
else
  note "（動いていません）"
fi
if [ -f "$MB_PLIST" ]; then
  run command rm -f "$MB_PLIST"
else
  note "（ログイン時の起動の設定 $MB_PLIST はありません）"
fi

echo
echo "▶ symlink"
if [ -L "$VN_BIN_DIR/voice-notes" ]; then
  if points_here "$VN_BIN_DIR/voice-notes"; then
    run command rm -f "$VN_BIN_DIR/voice-notes"
  else
    note "触りません: $VN_BIN_DIR/voice-notes（別の場所 $(readlink "$VN_BIN_DIR/voice-notes") を指しています）"
  fi
else
  note "（$VN_BIN_DIR/voice-notes はありません）"
fi
PLUGIN_DIR="$("$VN_DEFAULTS" read com.ameba.SwiftBar PluginDirectory 2>/dev/null)"
# shellcheck disable=SC2088  # this side expands a literal ~ that SwiftBar stored, so the pattern it matches must stay unexpanded
case "$PLUGIN_DIR" in '~') PLUGIN_DIR="$HOME" ;; '~/'*) PLUGIN_DIR="$HOME/${PLUGIN_DIR#\~/}" ;; esac
[ -n "$PLUGIN_DIR" ] || PLUGIN_DIR="$HOME/.config/swiftbar/plugins"
n=0
for f in "$PLUGIN_DIR"/*; do
  [ -L "$f" ] || continue
  points_here "$f" || continue
  run command rm -f "$f"; n=$((n + 1))
done
[ "$n" -eq 0 ] && note "（以前の SwiftBar のプラグインフォルダ $PLUGIN_DIR に、このリポジトリを指すものはありません）"

echo
echo "▶ ユーザー設定とデータ（${VN_CONFIG_DIR}）"
if [ -d "$VN_CONFIG_DIR" ]; then
  note "設定・辞書・プロファイル・テンプレート・声の特徴（voices.json）が入っています。入れ直したときにそのまま使えます。"
  if ask_yn "ゴミ箱へ移しますか（N なら残す）" N; then
    to_trash "$VN_CONFIG_DIR"
  else
    note "残します"
  fi
else
  note "（ありません）"
fi

echo
echo "▶ 録音（${REC_DIR}）"
recs=""
[ -d "$REC_DIR" ] && recs="$(find "$REC_DIR" -maxdepth 1 -name '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]*' 2>/dev/null)"
if [ -n "$recs" ]; then
  note "voice-notes の録音が $(printf '%s\n' "$recs" | grep -c .) 件あります（$(printf '%s\n' "$recs" | tr '\n' '\0' | xargs -0 du -sch 2>/dev/null | tail -1 | cut -f1)）。ノートと文字起こしは保存先（VAULT）にあり、ここでは触りません。"
  if ask_yn "録音をゴミ箱へ移しますか（N なら残す）" N; then
    dst="$VN_TRASH/voice-notes-recordings-$(date +%Y%m%d-%H%M%S)"
    run mkdir -p "$dst"
    printf '%s\n' "$recs" | while IFS= read -r f; do run mv "$f" "$dst/"; done
  else
    note "残します"
  fi
else
  note "（voice-notes の録音はありません）"
fi

echo
echo "▶ キーチェーンの API キー（service voice-notes）"
keys=""
for acct in anthropic openai; do
  vn_secret_get "$acct" >/dev/null 2>&1 && keys="$keys $acct"
done
if [ -n "$keys" ]; then
  note "保存されているもの:$keys"
  if ask_yn "キーチェーンから消しますか（N なら残す）" N; then
    for acct in $keys; do
      if [ "$DRY" -eq 1 ]; then note "[dry-run] キーチェーンから $acct の API キーを消す"; else vn_secret_delete "$acct" && note "消しました: $acct"; fi
    done
  else
    note "残します"
  fi
else
  note "（ありません）"
fi

echo
echo "▶ リポジトリ本体（${ROOT}）"
if [ "$(cd "$INSTALL_HOME" 2>/dev/null && pwd -P)" = "$(cd "$ROOT" && pwd -P)" ]; then
  if ask_yn "ゴミ箱へ移しますか（N なら残す）" N; then
    to_trash "$ROOT"
  else
    note "残します（入れ直すときは install.sh）"
  fi
else
  note "install.sh が clone した場所ではない（開発用の clone など）ので、残します"
fi

echo
echo "✅ アンインストールしました。必要なら手で片付けてください:"
echo "  ・Homebrew のパッケージ（他で使っていなければ）: brew uninstall ffmpeg jq switchaudio-osx"
echo "  ・BlackHole を入れた人: brew uninstall --cask blackhole-2ch（Audio MIDI 設定の「複数出力装置」も消す）"
echo "  ・Ollama を入れた人: brew uninstall --cask ollama（モデルは ~/.ollama/models に残ります）"
echo "  ・話者分離を用意した人: ~/.cache/voice-notes（Python の環境とモデル、約 1GB）"
echo "  ・Terminal に付けた権限（マイク・システムオーディオ録音・アクセシビリティ・画面収録）"
exit 0
