# voice-notes version … git describe（タグが無ければ短い SHA）
v="$(git -C "$ROOT" describe --tags --always --dirty 2>/dev/null)"
[ -n "$v" ] || v="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null)"
echo "voice-notes ${v:-不明}（${ROOT}）"
exit 0
