MB_LABEL="$(vn_menubar_label)"
MB_APP="${VN_MENU_BUNDLE:-$ROOT/bin/voice-notes-menu.app}"
MB_EXE="$MB_APP/Contents/MacOS/voice-notes-menu"
MB_PLIST="${VN_LAUNCH_AGENTS:-$HOME/Library/LaunchAgents}/$MB_LABEL.plist"
MB_PLUGIN="$ROOT/swiftbar/recording.2s.sh"
MB_LAUNCHCTL="${VN_LAUNCHCTL:-/bin/launchctl}"
MB_TARGET="gui/$(id -u)/$MB_LABEL"
MB_LOG="$VN_CONFIG_DIR/menubar.log"

mb_usage() {
  cat <<'TXT'
使い方: voice-notes menubar start|stop|restart|status
  start    メニューバーに 🎙️ を出す。Mac にログインしたときも自動で出るようにする（LaunchAgent）
  stop     メニューバーから消し、ログイン時の起動もやめる
  restart  作り直して出し直す（start と同じ）
  status   出ているかどうかを表示する（出ていれば終了コード 0）
TXT
}

mb_xml() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

mb_loaded() { "$MB_LAUNCHCTL" print "$MB_TARGET" >/dev/null 2>&1; }

mb_bootout() {
  local i=0
  mb_loaded || return 0
  "$MB_LAUNCHCTL" bootout "$MB_TARGET" >/dev/null 2>&1
  while mb_loaded && [ "$i" -lt 25 ]; do sleep 0.2; i=$((i + 1)); done
  return 0
}

mb_drop_swiftbar() {
  local f n=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    command rm -f "$f" && n=$((n + 1))
    echo "   SwiftBar のプラグインを外しました: $f"
  done <<EOF
$(vn_swiftbar_links)
EOF
  if [ "$n" -gt 0 ]; then
    echo "   SwiftBar を他に使っていなければ、SwiftBar は終了してかまいません（brew uninstall --cask swiftbar で消せます）"
  fi
  return 0
}

mb_write_plist() {
  mkdir -p "$(dirname "$MB_PLIST")" "$VN_CONFIG_DIR" || return 1
  cat > "$MB_PLIST.tmp" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$(mb_xml "$MB_LABEL")</string>
  <key>ProgramArguments</key>
  <array>
    <string>$(mb_xml "$MB_EXE")</string>
    <string>--plugin</string>
    <string>$(mb_xml "$MB_PLUGIN")</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key>
  <dict>
    <key>SuccessfulExit</key><false/>
  </dict>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardErrorPath</key><string>$(mb_xml "$MB_LOG")</string>
</dict>
</plist>
EOF
  mv "$MB_PLIST.tmp" "$MB_PLIST"
}

mb_start() {
  "$LIB/menubar-build.sh" --if-needed || { echo "❌ メニューバーのアプリを作れませんでした" >&2; return 1; }
  mb_drop_swiftbar
  mb_write_plist || { echo "❌ $MB_PLIST を書けませんでした" >&2; return 1; }
  mb_bootout
  if ! "$MB_LAUNCHCTL" bootstrap "gui/$(id -u)" "$MB_PLIST" 2>"$MB_PLIST.err"; then
    echo "❌ メニューバーのアプリを起動できませんでした: $(tail -1 "$MB_PLIST.err" 2>/dev/null)" >&2
    echo "   → 手で試す: $MB_LAUNCHCTL bootstrap gui/$(id -u) \"$MB_PLIST\"" >&2
    command rm -f "$MB_PLIST.err"
    return 1
  fi
  command rm -f "$MB_PLIST.err"
  echo "✅ メニューバーに 🎙️ を出しました（Mac にログインしたときも自動で出ます）"
  echo "   やめるときは voice-notes menubar stop"
}

mb_stop() {
  mb_bootout
  if [ -f "$MB_PLIST" ]; then command rm -f "$MB_PLIST"; fi
  echo "✅ メニューバーから消しました（ログイン時の起動もやめました）。出し直すときは voice-notes menubar start"
}

mb_status() {
  if vn_menubar_running; then
    echo "メニューバー: 出ています（$MB_LABEL）"
    return 0
  fi
  if [ -f "$MB_PLIST" ]; then
    echo "メニューバー: 出ていません（ログイン時に起動する設定はあります。出すには voice-notes menubar start）"
  else
    echo "メニューバー: 出ていません（出すには voice-notes menubar start）"
  fi
  return 1
}

case "${1:-}" in
  start|restart) mb_start; exit $? ;;
  stop) mb_stop; exit $? ;;
  status) mb_status; exit $? ;;
  -h|--help) mb_usage; exit 0 ;;
  *) mb_usage >&2; exit 2 ;;
esac
