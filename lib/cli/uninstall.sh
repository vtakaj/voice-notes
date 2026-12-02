# voice-notes uninstall … アンインストール（リポジトリの uninstall.sh）
if [ ! -f "$ROOT/uninstall.sh" ]; then
  echo "uninstall.sh が見つかりません（$ROOT/uninstall.sh）" >&2
  exit 1
fi
exec /bin/bash "$ROOT/uninstall.sh" "$@"
