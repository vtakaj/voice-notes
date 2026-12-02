# voice-notes setup [--defaults] … 初期設定ウィザード（中身は lib/setup/main.sh）
if [ ! -f "$LIB/setup/main.sh" ]; then
  echo "初期設定ウィザードはまだ入っていません（$LIB/setup/main.sh が無い）。" >&2
  echo "当面は voice-notes config set で設定してください（例: voice-notes config set VAULT ~/Documents/voice-notes）。" >&2
  exit 1
fi
exec /bin/bash "$LIB/setup/main.sh" "$@"
