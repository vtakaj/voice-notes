# 手順 9: 仕上げ（SwiftBar の起動とログイン項目、voice-notes doctor、残っている手作業の一覧）

setup_swiftbar() {
  local items
  if [ ! -d "$VN_SWIFTBAR_APP" ]; then
    warn "SwiftBar が見つかりません（${VN_SWIFTBAR_APP}）"
    todo "SwiftBar を入れる: brew install --cask swiftbar（メニューバーから録音を操作するのに使う）"
    return 0
  fi
  if "$VN_PGREP" -xq SwiftBar 2>/dev/null; then
    okay "SwiftBar は起動しています"
  elif ask_yn "SwiftBar を起動しますか（メニューバーに 🎙️ が出ます）" Y; then
    if "$VN_OPEN" -a "$VN_SWIFTBAR_APP" >/dev/null 2>&1; then
      okay "SwiftBar を起動しました（初回はプラグインのフォルダを聞かれることがあります。$(short_path "$HOME/.config/swiftbar/plugins") を選んでください）"
    else
      warn "SwiftBar を起動できませんでした"
      todo "SwiftBar を起動する（アプリケーション フォルダの SwiftBar を開く）"
    fi
  else
    todo "SwiftBar を起動する（アプリケーション フォルダの SwiftBar を開く）"
  fi

  items="$("$VN_OSASCRIPT" -e 'tell application "System Events" to get the name of every login item' 2>/dev/null)"
  case "$items" in
    *SwiftBar*) okay "SwiftBar はログイン項目に入っています"; return 0 ;;
  esac
  note "Mac にログインしたとき SwiftBar が自動で起動するよう、ログイン項目に足せます。"
  note "（「\"ターミナル\"が\"System Events\"を制御しようとしています」と出たら「許可」を押してください）"
  if ask_yn "ログイン項目に SwiftBar を足しますか" Y; then
    if "$VN_OSASCRIPT" -e "tell application \"System Events\" to make login item at end with properties {path:\"$VN_SWIFTBAR_APP\", hidden:false}" >/dev/null 2>&1; then
      okay "ログイン項目に足しました"
    else
      warn "足せませんでした"
      todo "SwiftBar をログイン時に起動する（システム設定 > 一般 > ログイン項目と機能拡張 で SwiftBar を足す）"
    fi
  else
    todo "SwiftBar をログイン時に起動する（システム設定 > 一般 > ログイン項目と機能拡張 で SwiftBar を足す）"
  fi
}

# 残っている手作業（設計書 12.5）。TODO_LIST に溜めたものも出す
print_remaining() {
  local i=0 line
  echo
  echo "━━━ 残っている手作業 ━━━"
  i=$((i + 1))
  case "$SYS_CAPTURE" in
    tap) echo "  $i. 最初の録音で出る許可のダイアログ 2 つ（マイク、システムオーディオの録音）で「許可」を押す" ;;
    *)   echo "  $i. 最初の録音で出るマイクの許可のダイアログで「許可」を押す" ;;
  esac
  echo "     録音はメニューバーの 🎙️ →「🔴 録音開始」。Terminal のウィンドウが開いて録音が始まります"
  if [ -n "$TODO_LIST" ]; then
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      i=$((i + 1)); echo "  $i. $line"
    done <<EOF
$TODO_LIST
EOF
  fi
  i=$((i + 1))
  echo "  $i. 任意の機能を使うときだけ: 録音中の画面のスクショ（Terminal に「画面収録」）、話者分離（Hugging Face のアカウント）"
  echo
  echo "設定を変えるときは voice-notes setup（一部だけなら --only llm など）か、メニューバーの「⚙️ 設定…」。"
}

step_finish() {
  step_header "仕上げ"
  setup_swiftbar
  echo
  say "設定を確かめます（voice-notes doctor）…"
  if [ -n "$VN_DOCTOR" ]; then
    vn_fresh $VN_DOCTOR
  else
    vn_fresh "$VN_CLI" doctor
  fi
  print_remaining
  return 0
}
