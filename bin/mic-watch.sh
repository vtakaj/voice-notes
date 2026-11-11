#!/bin/bash
# 「どのアプリがマイクを使っているか」を見張り、状態ファイルに書く。判断も操作もしない。
#
# 【仕組み】macOS のコントロールセンターは、メニューバーのマイク使用マークを出すために
#   統合ログへ「いまマイク/カメラ/位置情報を使っているアプリの一覧」を書く。
#     Sorted active attributions from SystemStatus update: [[mic] Microsoft Teams (com.microsoft.teams2), [mic] ffmpeg ()]
#   これを `log stream` で流し、AUTO_REC_APPS のどれかが [mic] として載っているかを見る。
#   アプリ単位で区別できるので、自分の録音プロセス（上の例では ffmpeg）がマイクを使っていても混ざらない。
#   一覧は「変化があったときだけ」出る。定期的には出ない（macOS 26.6 で実測。
#   初版は10秒ごとに出ると誤解し、沈黙を「使い終えた」と判断して会議中に停止→再開を繰り返した）。
#   そのため取りこぼしの保険として、RESYNC_SEC ごとに log show で直近の1行を読み直す。
#
# 【状態ファイル】MIC_WATCH_STATE に key=value で書く（swiftbar/recording.2s.sh が読む）。
#   present=1|0   対象アプリがマイクを使っているか
#   since=<epoch>  present がその値になった時刻
#   updated=<epoch> 最後にログの行を見た時刻（表示用。古くても「使っていない」とは限らない）
#   apps="..."    直近の一覧（表示・デバッグ用）
#   wpid=<pid>    書いた監視プロセスの PID。読み手はこれが生きている監視と一致する時だけ信用する
#                 （起動直後の seed 中や、死んだ監視が残した古い状態で判断しないため）
#
# 【起動と停止】swiftbar/recording.2s.sh が、自動録音 ON のとき居なければ起動し、OFF のとき止める。
#   手で動かすなら: bin/mic-watch.sh &   止めるなら: kill $(cat /tmp/mic-watch-pid)
#
# 【多重起動させない】監視は 1 本だけ動く。持ち主は MIC_WATCH_PID に PID を書いた方。
#   ・起動時: PID ファイルの監視が生きていれば、新しい方が引き下がる（exit 0）。
#   ・TICK ごと（RESYNC_SEC）: PID ファイルを見直す。自分が持ち主なら touch して若返らせ、消えていれば
#     書き直し、別の生きた監視が持ち主になっていたら自分が終了する（keepalive）。
#   touch が要るのは、macOS 14 以降の /usr/libexec/tmp_cleaner（launchd、毎日 0:00）が /tmp の
#   「atime・mtime・ctime がどれも 3 日より古い」ファイルを消すため。macOS は読んでも atime を進めないので、
#   起動時に 1 度書いただけの PID ファイルは 4 日目の 0:00 に消え、プラグインが監視を死んだと見て
#   もう 1 本起こしていた（2026-11-03 と 11-08 の 00:00:01。古い監視は残ったまま）。
#   状態ファイルの一時名にも $$ を付け、万一 2 本が重なっても mv で取り合わないようにしてある。
#
# 【テスト】MIC_WATCH_INPUT=<ファイル> を与えると log stream の代わりにそのファイルを読む。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

# 多重起動を防ぐ: PID ファイルの監視が生きていれば新しい方が引き下がる。
# （PID ファイルが消えていて見えない「野良」の監視は、その監視自身が次の TICK の keepalive で引き下がる）
if [ -f "$MIC_WATCH_PID" ]; then
  OLD="$(cat "$MIC_WATCH_PID" 2>/dev/null)"
  if [ -n "$OLD" ] && kill -0 "$OLD" 2>/dev/null; then
    echo "既に動いています (pid $OLD)"; exit 0
  fi
fi
echo $$ > "$MIC_WATCH_PID"

# 終了時に子プロセス（log stream）も道連れにし、PID ファイルを消す
# PID ファイルは自分が書いたものである時だけ消す（入れ替わりの直後に新しい方のを消さないため）
cleanup() {
  pkill -P $$ 2>/dev/null
  [ "$(cat "$MIC_WATCH_PID" 2>/dev/null)" = "$$" ] && rm -f "$MIC_WATCH_PID"
  rm -f "${FIFO:-}" "$MIC_WATCH_STATE.tmp.$$"
}
trap 'cleanup; exit 0' INT TERM
trap 'cleanup' EXIT

present=0; since=$(date +%s); updated=0; apps=""

write_state() {
  # 読み手が途中の状態を見ないよう、書いてから差し替える。
  # 一時名には $$ を付ける。付けないと、監視が 2 本重なったとき同じ一時ファイルを mv で取り合い、
  # 負けた方に「mv: rename …: No such file or directory」が 2 秒ごとに出る（1 万行以上出たことがある）。
  printf 'present=%s\nsince=%s\nupdated=%s\napps=%q\nwpid=%s\n' "$present" "$since" "$updated" "$apps" "$$" > "$MIC_WATCH_STATE.tmp.$$"
  mv -f "$MIC_WATCH_STATE.tmp.$$" "$MIC_WATCH_STATE"
}

# PID ファイルの持ち主を確かめる（TICK ごと）。0=自分が持ち主（続ける） 1=別の監視に譲る（終了する）
#   ・自分の PID が書いてある → touch して若返らせる（tmp_cleaner に 3 日放置と見られないため）
#   ・無い／空／死んだ PID    → 自分の PID を書き直す（tmp_cleaner に消された、など）
#   ・別の生きた PID          → その監視が持ち主。2 本は要らないので自分が引き下がる
#   状態ファイルも書き直して、持ち主の wpid と mtime を新しくしておく。
keepalive() {
  local cur; cur="$(cat "$MIC_WATCH_PID" 2>/dev/null)"
  if [ "$cur" = "$$" ]; then
    touch "$MIC_WATCH_PID"
  elif [ -n "$cur" ] && kill -0 "$cur" 2>/dev/null; then
    echo "$(date '+%F %T') 別の監視 (pid $cur) が PID ファイルの持ち主なので、こちら (pid $$) は終了する"
    return 1
  else
    echo "$(date '+%F %T') PID ファイルが無い／古い (${cur:-空}) ので書き直す pid=$$"
    echo $$ > "$MIC_WATCH_PID"
  fi
  write_state
  return 0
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

PRED='subsystem == "com.apple.controlcenter" AND category == "sensor-indicators" AND eventMessage CONTAINS "Sorted active attributions"'
# 取りこぼしの保険: この秒数ごとに log show で直近の1行を読み直す（stream が行を落としても追いつく）
RESYNC_SEC="${MIC_WATCH_RESYNC_SEC:-300}"

# 一覧の1行を状態に反映する
apply_line() {
  local line="$1" now new
  # log stream の先頭に出る「Filtering the log data using "...Sorted active attributions..."」という
  # ヘッダ行にも述語の文言が入るので、実際の行の形（update: [ ... ]）まで見て判定する
  [[ "$line" == *"Sorted active attributions from SystemStatus update: ["* ]] || return 0
  now=$(date +%s)
  apps="${line#*update: }"
  if has_target_mic "$line"; then new=1; else new=0; fi
  if [ "$new" != "$present" ]; then
    present=$new; since=$now
    echo "$(date '+%F %T') present=$present  $apps"
  fi
  updated=$now
  write_state
}

# 期間内の最後の1行を log show で取って反映する（起動時と RESYNC ごと）
resync() {
  local last
  last=$(/usr/bin/log show --last "$1" --style compact --predicate "$PRED" 2>/dev/null | grep -F 'SystemStatus update: [' | tail -1)
  [ -n "$last" ] && apply_line "$last"
}

# 行を1行ずつ処理する。TICK は保険の読み直しの合図（別プロセスが RESYNC_SEC ごとに流し込む）。
# ※ bash 3.2 では read -t のタイムアウトが EOF と区別できないため、タイマーは read ではなく
#   TICK を流し込む側で作っている。
watch() {
  local line
  while IFS= read -r line; do
    # 読み直しの範囲は間隔の2倍にして、境目の行を取りこぼさないようにする
    if [ "$line" = "TICK" ]; then
      keepalive || return 0
      resync "$((RESYNC_SEC * 2))s"
    else
      apply_line "$line"
    fi
  done
}

echo "$(date '+%F %T') 監視開始 apps=[$AUTO_REC_APPS] pid=$$"
if [ -n "${MIC_WATCH_INPUT:-}" ]; then
  write_state
  watch < "$MIC_WATCH_INPUT"
else
  # 一覧は変化時にしか出ないので、起動時は過去6時間の最後の1行が「いまの状態」。
  # 会議中に監視を立ち上げ直しても、これで present=1 から始められる（2秒程度）。
  # 状態ファイルはこの読み込みが済んでから書く（読み手が中途半端な初期値を見ないように）。
  resync 6h
  write_state
  # stream と TICK（RESYNC_SEC ごと）を1本の FIFO に流し込み、watch はこのシェル自身で回す。
  # 子プロセスはどちらもこのシェルの直下なので、終了時の pkill -P $$ で道連れにできる。
  FIFO="${TMPDIR:-/tmp}/mic-watch-fifo.$$"
  rm -f "$FIFO"; mkfifo "$FIFO"
  /usr/bin/log stream --style compact --predicate "$PRED" > "$FIFO" 2>/dev/null &
  ( while sleep "$RESYNC_SEC"; do echo TICK; done ) > "$FIFO" &
  watch < "$FIFO"
  rm -f "$FIFO"
fi
echo "$(date '+%F %T') 監視終了"
