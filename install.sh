#!/bin/bash
# voice-notes のインストーラ（macOS 専用）。
#   正式な手順（2 段階。中身を確かめてから実行できるよう、いったんファイルに落とす）:
#     curl -fsSL -o /tmp/voice-notes-install.sh https://raw.githubusercontent.com/vtakaj/voice-notes/main/install.sh && bash /tmp/voice-notes-install.sh
#   clone 済みなら、その中で ./install.sh
# 何度実行してもよい（入っているものは飛ばし、リポジトリは git pull --ff-only で更新する）。
#
#   --dry-run    何をするかだけを表示する（brew・git・swiftc・ln・ウィザードは実行しない）
#   --no-setup   最後に初期設定ウィザード（voice-notes setup）を起動しない
#
# 環境変数:
#   VN_HOME      リポジトリの置き場所（既定 ~/.local/share/voice-notes）。clone 済みの中から実行したときはその場所
#   VN_REPO_URL  clone 元（既定 https://github.com/vtakaj/voice-notes.git）
#   VN_BIN_DIR   voice-notes コマンドの symlink を置く場所（既定 ~/.local/bin）
#
# 手順: 1 macOS 26 以降か → 2 Xcode Command Line Tools → 3 Homebrew（無ければ止める。勝手には入れない）
#   → 4 リポジトリを clone / 更新 → 5 brew bundle（ffmpeg・jq・switchaudio-osx）
#   → 6 swift の補助プログラムとメニューバーのアプリをビルド → 7 symlink（voice-notes コマンド）
#   → 8 初期設定ウィザード → 9 残っている手作業の表示
# BlackHole と Ollama はここでは入れない（ウィザードでそれを選んだときだけ入れる）。
# パイプで実行されても（stdin が端末でなくても）壊れないよう、ウィザードへの入力は /dev/tty から渡す。

VN_REPO_URL="${VN_REPO_URL:-https://github.com/vtakaj/voice-notes.git}"
VN_BIN_DIR="${VN_BIN_DIR:-$HOME/.local/bin}"
VN_BREW="${VN_BREW:-}"
VN_SW_VERS="${VN_SW_VERS:-sw_vers}"
VN_XCODE_SELECT="${VN_XCODE_SELECT:-xcode-select}"
VN_TTY="${VN_TTY:-/dev/tty}"

DRY=0; SETUP=1
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --no-setup) SETUP=0 ;;
    -h|--help) sed -n '2,21p' "${BASH_SOURCE[0]:-$0}" 2>/dev/null | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "不明な引数: ${a}（--dry-run / --no-setup）" >&2; exit 2 ;;
  esac
done

say()  { printf '%s\n' "$*"; }
note() { printf '   %s\n' "$*"; }
step() { echo; echo "▶ $*"; }
die()  { echo "❌ $*" >&2; exit 1; }
run() {
  if [ "$DRY" -eq 1 ]; then printf '   [dry-run] %s\n' "$*"; return 0; fi
  printf '   $ %s\n' "$*"
  "$@"
}
tty_ok() { [ -n "$VN_TTY" ] && ( : < "$VN_TTY" ) 2>/dev/null; }

[ "$DRY" -eq 1 ] && say "（--dry-run: 何をするかだけを表示します。何も変更しません）"
say "🎙️ voice-notes をインストールします"

step "1/9 macOS の版"
[ "$(uname -s)" = Darwin ] || die "macOS 専用です（この OS: $(uname -s)）"
ver="$("$VN_SW_VERS" -productVersion 2>/dev/null)"
major="${ver%%.*}"
if ! [ "$major" -ge 26 ] 2>/dev/null; then
  die "macOS 26 以降が要ります（この Mac: ${ver:-不明}）。音声認識に macOS 26 の機能を使うためです。macOS をアップデートしてから、もう一度実行してください"
fi
note "✅ macOS $ver"
if [ "$(uname -m)" != arm64 ] && [ "$(sysctl -n sysctl.proc_translated 2>/dev/null)" != 1 ]; then
  note "⚠️ Intel Mac です。動きますが、ローカルの要約（Ollama）と話者分離は遅くなります"
fi

step "2/9 Xcode Command Line Tools（git と swiftc）"
if "$VN_XCODE_SELECT" -p >/dev/null 2>&1; then
  note "✅ $("$VN_XCODE_SELECT" -p 2>/dev/null)"
else
  note "入っていません。インストールの画面を開きます。"
  run "$VN_XCODE_SELECT" --install
  say ""
  say "インストールが終わったら、同じコマンドをもう一度実行してください:"
  say "  bash /tmp/voice-notes-install.sh   （clone 済みなら ./install.sh）"
  exit 1
fi

step "3/9 Homebrew"
BREW="$VN_BREW"
if [ -z "$BREW" ]; then
  BREW="$(command -v brew 2>/dev/null)"
  [ -n "$BREW" ] || { [ -x /opt/homebrew/bin/brew ] && BREW=/opt/homebrew/bin/brew; }
  [ -n "$BREW" ] || { [ -x /usr/local/bin/brew ] && BREW=/usr/local/bin/brew; }
fi
if [ -z "$BREW" ] || ! command -v "$BREW" >/dev/null 2>&1; then
  say "Homebrew が見つかりません。このインストーラは Homebrew を勝手には入れません。"
  say "https://brew.sh の手順（次の 1 行）で入れてから、もう一度実行してください:"
  say '  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'
  exit 1
fi
note "✅ $BREW"
BREW_DIR="$(dirname "$BREW")"
case ":$PATH:" in *":$BREW_DIR:"*) ;; *) export PATH="$BREW_DIR:$PATH" ;; esac

step "4/9 リポジトリ"
SELF="${BASH_SOURCE[0]:-}"
SELF_DIR=""
[ -n "$SELF" ] && [ -f "$SELF" ] && SELF_DIR="$(cd "$(dirname "$SELF")" && pwd -P)"
if [ -n "$SELF_DIR" ] && [ -f "$SELF_DIR/bin/voice-notes" ] && [ -e "$SELF_DIR/.git" ]; then
  VN_HOME="$SELF_DIR"
  note "✅ この clone を使います: ${VN_HOME}（更新は voice-notes update）"
else
  VN_HOME="${VN_HOME:-$HOME/.local/share/voice-notes}"
  if [ -e "$VN_HOME/.git" ]; then
    if [ -n "$(git -C "$VN_HOME" status --porcelain 2>/dev/null)" ]; then
      note "⚠️ $VN_HOME に手で直した変更があるので、更新を飛ばします（今の版のまま続けます）"
    else
      note "更新します: $VN_HOME"
      run git -C "$VN_HOME" pull --ff-only || note "⚠️ 更新できませんでした（今の版のまま続けます）"
    fi
  elif [ -d "$VN_HOME" ] && [ -n "$(ls -A "$VN_HOME" 2>/dev/null)" ]; then
    die "$VN_HOME は git のリポジトリではないフォルダです。中身を確かめて移すか、VN_HOME=別の場所 で実行してください"
  else
    note "clone します: $VN_REPO_URL → $VN_HOME"
    run mkdir -p "$(dirname "$VN_HOME")"
    run git clone "$VN_REPO_URL" "$VN_HOME" || die "clone できませんでした（ネットワークを確かめてください）"
  fi
fi

step "5/9 Homebrew のパッケージ（ffmpeg・jq・switchaudio-osx）"
run "$BREW" bundle --no-upgrade --file="$VN_HOME/Brewfile" || die "brew bundle に失敗しました（上の表示を確かめてください）"

step "6/9 補助プログラムのビルド（録音・音声認識・ウィンドウ一覧・メニューバー）"
build() {
  local name="$1" src="$VN_HOME/lib/$2" log="$3"; shift 3
  local bin="$VN_HOME/bin/$name"
  if [ "$DRY" -eq 0 ] && [ ! -f "$src" ]; then
    note "（$name のソースが無いので飛ばします）"; return 0
  fi
  if [ -x "$bin" ] && [ ! "$src" -nt "$bin" ]; then
    note "✅ ${name}（ビルド済み）"; return 0
  fi
  if [ "$DRY" -eq 1 ]; then printf '   [dry-run] swiftc %s -o %s %s\n' "$*" "$bin" "$src"; return 0; fi
  printf '   🔨 %s をビルド中…\n' "$name"
  if swiftc "$@" -o "$bin.tmp" "$src" >"$log" 2>&1 && mv "$bin.tmp" "$bin"; then
    note "✅ $name"
  else
    command rm -f "$bin.tmp"
    note "⚠️ $name のビルドに失敗しました（${log}）。使うときにもう一度ビルドを試みます"
  fi
}
build rec-audio rec-audio.swift /tmp/rec-build.log         -O
build rec-tap   rec-tap.swift   /tmp/rec-tap-build.log     -O
build speech-ja speech-ja.swift /tmp/rec-asr-build.log     -O -parse-as-library
build win-list  win-list.swift  /tmp/rec-winlist-build.log -O
if [ "$DRY" -eq 1 ]; then
  printf '   [dry-run] lib/app-build.sh --if-needed（録音ヘルパー bin/voice-notes.app）\n'
elif "$VN_HOME/lib/app-build.sh" --if-needed --quiet; then
  note "✅ voice-notes.app（録音ヘルパー。マイクなどの権限はこのアプリに付きます）"
else
  note "⚠️ voice-notes.app のビルドに失敗しました。使うときにもう一度ビルドを試みます"
fi
if [ "$DRY" -eq 1 ]; then
  printf '   [dry-run] lib/menubar-build.sh --if-needed（メニューバーのアプリ bin/voice-notes-menu.app）\n'
elif "$VN_HOME/lib/menubar-build.sh" --if-needed --quiet; then
  note "✅ voice-notes-menu.app（メニューバーの 🎙️。ウィザードの最後か voice-notes menubar start で出します）"
else
  note "⚠️ voice-notes-menu.app のビルドに失敗しました。voice-notes menubar start でもう一度ビルドを試みます"
fi

step "7/9 voice-notes コマンド"
link() {
  local target="$1" at="$2" cur
  if [ -L "$at" ]; then
    cur="$(readlink "$at")"
    if [ "$cur" = "$target" ]; then note "✅ ${at}（済み）"; return 0; fi
    note "張り替えます: ${at}（今は → ${cur}）"
    run ln -sfn "$target" "$at"
  elif [ -e "$at" ]; then
    note "⚠️ $at は symlink ではないファイルなので触りません（中身を確かめて、要らなければ消してから再実行してください）"
    return 1
  else
    run mkdir -p "$(dirname "$at")"
    run ln -s "$target" "$at"
  fi
}
link "$VN_HOME/bin/voice-notes" "$VN_BIN_DIR/voice-notes"
case ":$PATH:" in
  *":$VN_BIN_DIR:"*) ;;
  *) note "💡 $VN_BIN_DIR が PATH に入っていません。~/.zshrc に次の 1 行を足すと、voice-notes コマンドをそのまま使えます:"
     note "   export PATH=\"$VN_BIN_DIR:\$PATH\"" ;;
esac

step "8/9 初期設定（voice-notes setup）"
SETUP_RAN=0
if [ "$SETUP" -eq 0 ]; then
  note "飛ばします（--no-setup）。あとで voice-notes setup を実行してください"
elif [ "$DRY" -eq 1 ]; then
  printf '   [dry-run] %s setup < %s\n' "$VN_HOME/bin/voice-notes" "$VN_TTY"
elif tty_ok; then
  "$VN_HOME/bin/voice-notes" setup < "$VN_TTY" && SETUP_RAN=1
else
  note "端末につながっていないので、ウィザードを起動できません。Terminal で voice-notes setup を実行してください"
fi

step "9/9 仕上げ"
if [ "$DRY" -eq 1 ]; then
  say "（--dry-run のため、ここで終わります）"
  exit 0
fi
if [ "$SETUP_RAN" -eq 1 ]; then
  say "✅ インストールが終わりました。残っている手作業は、上の「残っている手作業」のとおりです。"
else
  say "✅ インストールが終わりました。残っている手作業:"
  say "  1. Terminal で voice-notes setup を実行する（ノートの保存先・マイク・要約 AI を決める）"
  say "  2. メニューバーに 🎙️ を出す: voice-notes menubar start（ウィザードが手伝います。ログイン時にも自動で出ます）"
  say "  3. 最初の録音で出る許可のダイアログ（マイク、システムオーディオの録音）で「許可」を押す"
  say "  4. BlackHole で録ることにしたときだけ: Audio MIDI 設定で BlackHole 入りの「複数出力装置」を作る（自動で作れなかったとき）"
  say "  5. 任意: 会議名の取得（アクセシビリティ）、画面のスクショ（画面収録）を Terminal に許可する"
fi
say "困ったときは voice-notes doctor"
exit 0
