#!/bin/bash
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
APP="${VN_MENU_BUNDLE:-$ROOT/bin/voice-notes-menu.app}"
APP_ID="${VN_MENU_ID:-local.voice-notes.menu}"
SRC="$ROOT/lib/menubar.swift"
EXE="$APP/Contents/MacOS/voice-notes-menu"
PLIST="$APP/Contents/Info.plist"
LOG="${TMPDIR:-/tmp}/rec-menubar-build.log"

IF_NEEDED=0; QUIET=0
for a in "$@"; do
  case "$a" in
    --if-needed) IF_NEEDED=1 ;;
    --quiet) QUIET=1 ;;
    -h|--help) echo "使い方: $(basename "$0") [--if-needed] [--quiet]"; exit 0 ;;
    *) echo "不明な引数: $a" >&2; exit 2 ;;
  esac
done
say() { [ "$QUIET" -eq 1 ] || echo "$@"; }

[ -f "$SRC" ] || { echo "エラー: $SRC がありません" >&2; exit 1; }
if [ "$IF_NEEDED" -eq 1 ] && [ -x "$EXE" ] && [ -f "$PLIST" ] && [ ! "$SRC" -nt "$EXE" ] && [ ! "$0" -nt "$EXE" ]; then
  exit 0
fi
command -v swiftc >/dev/null 2>&1 || { echo "エラー: swiftc がありません（xcode-select --install）" >&2; exit 1; }

say "🔨 メニューバーのアプリ（voice-notes-menu.app）をビルド中…"
mkdir -p "$APP/Contents/MacOS"
if ! swiftc -O -o "$EXE.tmp" "$SRC" >"$LOG" 2>&1; then
  command rm -f "$EXE.tmp"
  echo "⚠ voice-notes-menu.app のビルドに失敗しました（$LOG）" >&2
  exit 1
fi
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>ja</string>
  <key>CFBundleExecutable</key><string>voice-notes-menu</string>
  <key>CFBundleIdentifier</key><string>${APP_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>voice-notes-menu</string>
  <key>CFBundleDisplayName</key><string>voice-notes メニュー</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>録音や設定を Terminal のウィンドウで始め、通知を出します。</string>
</dict>
</plist>
EOF
mv "$EXE.tmp" "$EXE"
if ! /usr/bin/codesign --force --sign - --identifier "$APP_ID" "$APP" >>"$LOG" 2>&1; then
  echo "⚠ voice-notes-menu.app の署名に失敗しました（$LOG）。そのまま使います" >&2
fi
say "   完了: $APP"
exit 0
