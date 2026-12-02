#!/bin/bash
# install.sh と uninstall.sh のテスト。bash tests/sh/install-dry-run.sh 単体で合否を出す（失敗があれば終了コード 1）。
#   ・install.sh --dry-run が brew・defaults write・ln を実行せずに計画を出すこと（clone 済みの中から / ファイル単体から）
#   ・macOS 26 未満、Xcode Command Line Tools なし、Homebrew なしで止まること
#   ・偽の clone で本当に走らせると symlink を張り、2 回目は何もしない（冪等）こと
#   ・uninstall.sh がこのリポジトリを指す symlink だけを外し、設定は（答えなければ）残すこと
# brew / sw_vers / xcode-select / defaults / security はスタブ。HOME は一時ディレクトリ。
#   KEEP=1 bash tests/sh/install-dry-run.sh   作業ディレクトリを消さずに残す
SRC="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/vn-install.XXXXXX")
T="$(cd "$T" && pwd -P)"
cleanup() { if [ "${KEEP:-0}" = "1" ]; then echo "作業ディレクトリ: $T"; else command rm -rf "$T"; fi; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else ng "$1（期待 [$2] / 実際 [$3]）"; fi; }
has()   { if grep -qF -- "$3" "$2"; then ok "$1"; else ng "$1（「$3」が無い）"; fi; }
hasnt() { if grep -qF -- "$3" "$2"; then ng "$1（「$3」がある）"; else ok "$1"; fi; }

S="$T/stubs"; mkdir -p "$S" "$T/home"
CALLS="$T/calls.log"; : > "$CALLS"
mkstub() { printf '#!/bin/bash\necho "%s $*" >> "%s"\n%s\n' "$1" "$CALLS" "$2" > "$S/$1"; chmod +x "$S/$1"; }
mkstub brew 'exit 0'
mkstub sw_vers 'echo "${STUB_MACOS:-26.1}"'
mkstub xcode-select 'case "$1" in -p) [ "${STUB_NO_CLT:-0}" = 1 ] && exit 2; echo /Library/Developer/CommandLineTools ;; esac; exit 0'
mkstub defaults 'f="'"$T"'/defaults.txt"; case "$1" in read) [ -f "$f" ] && cat "$f" || exit 1 ;; write) printf "%s\n" "$4" > "$f" ;; esac; exit 0'
mkstub security 'exit 44'

# 使い方: inst スクリプト [VAR=値 …] -- 引数…
inst() {
  local script="$1"; shift
  local envs=()
  while [ "$1" != "--" ]; do envs[${#envs[@]}]="$1"; shift; done
  shift
  env -i HOME="$T/home" TMPDIR="${TMPDIR:-/tmp}" PATH="/usr/bin:/bin:/usr/sbin:/sbin" LANG=ja_JP.UTF-8 \
    VN_BREW="$S/brew" VN_SW_VERS="$S/sw_vers" VN_XCODE_SELECT="$S/xcode-select" VN_DEFAULTS="$S/defaults" \
    VN_SECURITY="$S/security" VN_TTY=/dev/null VN_SWIFTBAR_APP="$T/no-SwiftBar.app" \
    ${envs[@]+"${envs[@]}"} /bin/bash "$script" "$@"
}

echo "[install.sh --dry-run（clone 済みの中から）]"
inst "$SRC/install.sh" -- --dry-run > "$T/dry1.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
hasnt "brew を実行しない" "$CALLS" "brew "
hasnt "defaults write を実行しない" "$CALLS" "defaults write"
has "brew bundle の計画を出す" "$T/dry1.txt" "[dry-run] $S/brew bundle --no-upgrade --file=$SRC/Brewfile"
has "この clone を使う" "$T/dry1.txt" "この clone を使います: $SRC"
has "voice-notes の symlink の計画" "$T/dry1.txt" "[dry-run] ln -s $SRC/bin/voice-notes $T/home/.local/bin/voice-notes"
has "プラグインフォルダの設定の計画" "$T/dry1.txt" "[dry-run] $S/defaults write com.ameba.SwiftBar PluginDirectory $T/home/.config/swiftbar/plugins"
has "プラグインの symlink の計画" "$T/dry1.txt" "$T/home/.config/swiftbar/plugins/recording.2s.sh"
has "ウィザードの計画" "$T/dry1.txt" "[dry-run] $SRC/bin/voice-notes setup < /dev/null"
has "PATH の案内" "$T/dry1.txt" "PATH に入っていません"
if [ -e "$T/home/.local/bin/voice-notes" ] || [ -e "$T/home/.config/swiftbar" ]; then ng "何も作らない"; else ok "何も作らない"; fi
hasnt "BlackHole は入れない" "$T/dry1.txt" "blackhole"
hasnt "Ollama は入れない" "$T/dry1.txt" "install --cask ollama"
inst "$SRC/install.sh" -- --dry-run --no-setup > "$T/dry1b.txt" 2>&1
has "--no-setup ならウィザードを飛ばす" "$T/dry1b.txt" "飛ばします（--no-setup）"

echo "[Brewfile]"
eq "Brewfile の brew は ffmpeg jq switchaudio-osx" "ffmpeg jq switchaudio-osx" "$(sed -n 's/^brew "\([^"]*\)".*/\1/p' "$SRC/Brewfile" | tr '\n' ' ' | sed 's/ $//')"
eq "Brewfile の cask は swiftbar だけ" "swiftbar" "$(sed -n 's/^cask "\([^"]*\)".*/\1/p' "$SRC/Brewfile" | tr '\n' ' ' | sed 's/ $//')"

echo "[lib/make-multi-output.swift のビルド（実行はしない。複数出力装置を作ってしまうため）]"
if command -v swiftc >/dev/null 2>&1; then
  if swiftc -O -o "$T/make-multi-output" "$SRC/lib/make-multi-output.swift" > "$T/mmo.log" 2>&1; then ok "swiftc でビルドできる"
  else ng "swiftc でビルドできる"; sed 's/^/      /' "$T/mmo.log"; fi
  grep -q 'warning:' "$T/mmo.log" && ng "警告が出ない" || ok "警告が出ない"
  "$T/make-multi-output" --bogus >/dev/null 2>&1; [ "$?" = 64 ] && ok "知らないオプションは 64" || ng "知らないオプションは 64"
else
  echo "  （swiftc が無いので飛ばします）"
fi

echo "[install.sh --dry-run（ファイル単体から = curl で落とした形）]"
mkdir -p "$T/dl"; cp "$SRC/install.sh" "$T/dl/voice-notes-install.sh"
inst "$T/dl/voice-notes-install.sh" VN_HOME="$T/home/.local/share/voice-notes" -- --dry-run > "$T/dry2.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
has "clone の計画" "$T/dry2.txt" "[dry-run] git clone https://github.com/vtakaj/voice-notes.git $T/home/.local/share/voice-notes"
has "clone の後に brew bundle" "$T/dry2.txt" "--file=$T/home/.local/share/voice-notes/Brewfile"
[ -e "$T/home/.local/share/voice-notes" ] && ng "clone しない" || ok "clone しない"
hasnt "brew を実行しない" "$CALLS" "brew "
# パイプで実行（stdin が端末でない）
cat "$SRC/install.sh" | inst /dev/stdin VN_HOME="$T/home/.local/share/voice-notes" -- --dry-run > "$T/dry3.txt" 2>&1; rc=$?
eq "パイプで実行しても終了コード 0" "0" "$rc"
has "パイプでも clone の計画" "$T/dry3.txt" "[dry-run] git clone"

echo "[止まる条件]"
inst "$SRC/install.sh" STUB_MACOS=15.6 -- --dry-run > "$T/stop1.txt" 2>&1; rc=$?
eq "macOS 26 未満は 1" "1" "$rc"
has "理由を書く" "$T/stop1.txt" "macOS 26 以降が要ります（この Mac: 15.6）"
: > "$CALLS"
inst "$SRC/install.sh" STUB_NO_CLT=1 -- --dry-run > "$T/stop2.txt" 2>&1; rc=$?
eq "Xcode CLT が無ければ 1" "1" "$rc"
has "インストールの画面を開く（計画）" "$T/stop2.txt" "[dry-run] $S/xcode-select --install"
has "もう一度実行するよう促す" "$T/stop2.txt" "もう一度実行してください"
hasnt "--dry-run では xcode-select --install を実行しない" "$CALLS" "xcode-select --install"
inst "$SRC/install.sh" VN_BREW="$T/no-brew" -- --dry-run > "$T/stop3.txt" 2>&1; rc=$?
eq "Homebrew が無ければ 1" "1" "$rc"
has "公式の 1 行を出す" "$T/stop3.txt" "raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"

echo "[偽の clone で本当に走らせる（symlink と冪等）]"
C="$T/clone"; mkdir -p "$C/bin" "$C/lib" "$C/swiftbar"
cp "$SRC/install.sh" "$SRC/uninstall.sh" "$SRC/Brewfile" "$SRC/config.sh" "$C/"
cp "$SRC/bin/voice-notes" "$C/bin/"; cp "$SRC/lib/config-lib.sh" "$C/lib/"; cp -R "$SRC/lib/cli" "$C/lib/cli"
cp "$SRC/swiftbar/recording.2s.sh" "$C/swiftbar/"
git -C "$C" init -q 2>/dev/null
: > "$CALLS"
inst "$C/install.sh" -- --no-setup > "$T/real1.txt" 2>&1; rc=$?
eq "終了コード 0" "0" "$rc"
has "brew bundle を呼ぶ（スタブ）" "$CALLS" "brew bundle --no-upgrade --file=$C/Brewfile"
has "プラグインフォルダを決める（スタブ）" "$CALLS" "defaults write com.ameba.SwiftBar PluginDirectory $T/home/.config/swiftbar/plugins"
eq "voice-notes の symlink" "$C/bin/voice-notes" "$(readlink "$T/home/.local/bin/voice-notes")"
eq "プラグインの symlink" "$C/swiftbar/recording.2s.sh" "$(readlink "$T/home/.config/swiftbar/plugins/recording.2s.sh")"
has "swift のソースが無ければ飛ばす" "$T/real1.txt" "ソースが無いので飛ばします"
has "残っている手作業を出す（ウィザードを飛ばしたとき）" "$T/real1.txt" "残っている手作業"
inst "$C/install.sh" -- --no-setup > "$T/real2.txt" 2>&1; rc=$?
eq "2 回目も終了コード 0" "0" "$rc"
has "2 回目は symlink を張り直さない" "$T/real2.txt" "$T/home/.local/bin/voice-notes（済み）"
eq "プラグインは 1 つだけ" "1" "$(ls "$T/home/.config/swiftbar/plugins" | grep -c .)"
# 同じプラグインが別の名前で入っていれば、新しく張らない
command rm -f "$T/home/.config/swiftbar/plugins/recording.2s.sh"
ln -s "$C/swiftbar/recording.2s.sh" "$T/home/.config/swiftbar/plugins/voice.2s.sh"
inst "$C/install.sh" -- --no-setup > "$T/real3.txt" 2>&1
eq "別名のプラグインがあれば足さない" "voice.2s.sh" "$(ls "$T/home/.config/swiftbar/plugins")"
# 普通のファイルは触らない
command rm -f "$T/home/.local/bin/voice-notes"; echo "自作" > "$T/home/.local/bin/voice-notes"
inst "$C/install.sh" -- --no-setup > "$T/real4.txt" 2>&1
eq "symlink でないファイルは触らない" "自作" "$(cat "$T/home/.local/bin/voice-notes")"
has "触らないことを知らせる" "$T/real4.txt" "symlink ではないファイルなので触りません"
command rm -f "$T/home/.local/bin/voice-notes"; ln -s "$C/bin/voice-notes" "$T/home/.local/bin/voice-notes"

echo "[uninstall.sh]"
REC_ALIVE=0
if [ -f /tmp/rec-pid ]; then while read -r p; do [ -n "$p" ] && kill -0 "$p" 2>/dev/null && REC_ALIVE=1; done < /tmp/rec-pid; fi
if [ "$REC_ALIVE" -eq 1 ]; then
  echo "  （録音中なので uninstall のテストを飛ばします）"
else
  mkdir -p "$T/home/.config/voice-notes" "$T/other"
  echo 'VAULT="/x"' > "$T/home/.config/voice-notes/config.sh"
  ln -s "$T/other/elsewhere.sh" "$T/home/.config/swiftbar/plugins/other.2s.sh"
  inst "$C/uninstall.sh" REC_DIR="$T/rec" -- --dry-run > "$T/un0.txt" 2>&1; rc=$?
  eq "--dry-run は終了コード 0" "0" "$rc"
  [ -L "$T/home/.local/bin/voice-notes" ] && ok "--dry-run は何も消さない" || ng "--dry-run は何も消さない"
  inst "$C/uninstall.sh" REC_DIR="$T/rec" -- > "$T/un1.txt" 2>&1; rc=$?
  eq "終了コード 0" "0" "$rc"
  [ -e "$T/home/.local/bin/voice-notes" ] && ng "voice-notes の symlink を外す" || ok "voice-notes の symlink を外す"
  [ -e "$T/home/.config/swiftbar/plugins/voice.2s.sh" ] && ng "このリポジトリを指すプラグインを外す" || ok "このリポジトリを指すプラグインを外す"
  [ -L "$T/home/.config/swiftbar/plugins/other.2s.sh" ] && ok "別の場所を指すプラグインは残す" || ng "別の場所を指すプラグインは残す"
  [ -f "$T/home/.config/voice-notes/config.sh" ] && ok "答えなければ設定を残す" || ng "答えなければ設定を残す"
  [ -d "$C" ] && ok "install.sh が clone した場所でなければリポジトリを残す" || ng "リポジトリを残す"
  has "brew のパッケージは消さない旨" "$T/un1.txt" "Homebrew のパッケージ"
fi

echo
echo "合計: ok ${PASS} / NG ${FAIL}"
[ "$FAIL" -eq 0 ]
