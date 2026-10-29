#!/bin/bash
# 「どのアプリがマイクを使っているか」を見張り、状態ファイルに書く。判断も操作もしない。
#
# 【仕組み】macOS のコントロールセンターは、メニューバーのマイク使用マークを出すために
#   統合ログへ「いまマイク/カメラ/位置情報を使っているアプリの一覧」を書く。
#     Sorted active attributions from SystemStatus update: [[mic] Microsoft Teams (com.microsoft.teams2), [mic] ffmpeg ()]
#   これを `log stream` で流し、AUTO_REC_APPS のどれかが [mic] として載っているかを見る。
#   アプリ単位で区別できるので、自分の ffmpeg がマイクを使っていても混ざらない。
#   一覧は変化時と、使用中は10秒前後ごとに出る（macOS 26.6 で実測）。
#
# 【状態ファイル】MIC_WATCH_STATE に key=value で書く（swiftbar/recording.2s.sh が読む）。
#   present=1|0   対象アプリがマイクを使っているか
#   since=<epoch>  present がその値になった時刻
#   updated=<epoch> 最後にログの行を見た時刻。使用中は10秒前後ごとに更新されるので、
#                   これが古い（既定60秒）なら読み手は present=0 とみなす
#   apps="..."    直近の一覧（表示・デバッグ用）
#
# 【起動と停止】swiftbar/recording.2s.sh が、自動録音 ON のとき居なければ起動し、OFF のとき止める。
#   手で動かすなら: bin/mic-watch.sh &   止めるなら: kill $(cat /tmp/mic-watch-pid)
#
# 【テスト】MIC_WATCH_INPUT=<ファイル> を与えると log stream の代わりにそのファイルを読む。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

# 多重起動を防ぐ
if [ -f "$MIC_WATCH_PID" ]; then
  OLD="$(cat "$MIC_WATCH_PID" 2>/dev/null)"
  if [ -n "$OLD" ] && kill -0 "$OLD" 2>/dev/null; then
    echo "既に動いています (pid $OLD)"; exit 0
  fi
fi
echo $$ > "$MIC_WATCH_PID"

# 終了時に子プロセス（log stream）も道連れにし、PID ファイルを消す
cleanup() { pkill -P $$ 2>/dev/null; rm -f "$MIC_WATCH_PID"; }
trap 'cleanup; exit 0' INT TERM
trap 'cleanup' EXIT

present=0; since=$(date +%s); updated=0; apps=""

write_state() {
  # 読み手が途中の状態を見ないよう、書いてから差し替える
  printf 'present=%s\nsince=%s\nupdated=%s\napps=%q\n' "$present" "$since" "$updated" "$apps" > "$MIC_WATCH_STATE.tmp"
  mv -f "$MIC_WATCH_STATE.tmp" "$MIC_WATCH_STATE"
}

# 一覧の行から「対象アプリが [mic] で載っているか」を返す（0=載っている）
has_target_mic() {
  local list="${1#*update: [}"; list="${list%]*}"   # 外側の [ ] を剥がす
  local item app
  IFS=',' read -r -a items <<< "$list"
  for item in "${items[@]}"; do
    item="${item# }"
    [[ "$item" == "[mic] "* ]] || continue
    for app in $AUTO_REC_APPS; do
      [[ "$item" == *"($app)" ]] && return 0
    done
  done
  return 1
}

# 一覧の行を1行ずつ処理する。
# ※ ログが途切れた（＝誰もマイクを使っていない）判断はここではせず、読み手が updated の古さで行う。
#   macOS 標準の bash 3.2 では read -t のタイムアウトが EOF と同じ終了コード 1 になり、区別できないため。
watch() {
  local line now new
  write_state
  while IFS= read -r line; do
    [[ "$line" == *"Sorted active attributions"* ]] || continue
    now=$(date +%s)
    apps="${line#*update: }"
    if has_target_mic "$line"; then new=1; else new=0; fi
    if [ "$new" != "$present" ]; then
      present=$new; since=$now
      echo "$(date '+%F %T') present=$present  $apps"
    fi
    updated=$now
    write_state
  done
}

echo "$(date '+%F %T') 監視開始 apps=[$AUTO_REC_APPS] pid=$$"
if [ -n "${MIC_WATCH_INPUT:-}" ]; then
  watch < "$MIC_WATCH_INPUT"
else
  PRED='subsystem == "com.apple.controlcenter" AND category == "sensor-indicators" AND eventMessage CONTAINS "Sorted active attributions"'
  # 起動直後は stream に行が来るまで present=0 のままになる。会議中に監視を立ち上げ直した
  # 場合に備え、直近の1行を log show（60秒分）で先に取り込んでから stream に入る。
  {
    /usr/bin/log show --last 60s --style compact --predicate "$PRED" 2>/dev/null | grep -F 'Sorted active attributions' | tail -1
    /usr/bin/log stream --style compact --predicate "$PRED" 2>&1
  } | watch
fi
echo "$(date '+%F %T') 監視終了"
