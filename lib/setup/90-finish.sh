
menubar_start() {
  if [ -n "$VN_MENUBAR" ]; then "$VN_MENUBAR" start; else "$VN_CLI" menubar start; fi
}

setup_menubar() {
  if vn_menubar_running; then
    okay "メニューバーに 🎙️ が出ています"
    return 0
  fi
  note "メニューバーの 🎙️ から、録音の開始と停止、設定の変更ができます。Mac にログインしたときも自動で出ます。"
  if ask_yn "メニューバーに 🎙️ を出しますか" Y; then
    if menubar_start >/dev/null 2>&1; then
      okay "メニューバーに 🎙️ を出しました"
    else
      warn "メニューバーに出せませんでした"
      todo "メニューバーに 🎙️ を出す: voice-notes menubar start"
    fi
  else
    todo "メニューバーに 🎙️ を出す: voice-notes menubar start"
  fi
}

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
  echo "  $i. 任意の機能を使うときだけ: 録音中の画面のスクショ（$(vn_perm_app) に「画面収録」）、話者分離（Hugging Face のアカウント）"
  echo
  echo "設定を変えるときは voice-notes setup（一部だけなら --only llm など）か、メニューバーの「⚙️ 設定…」。"
}

step_finish() {
  step_header "仕上げ"
  setup_menubar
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
