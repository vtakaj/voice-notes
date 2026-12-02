# 手順 2: マイク（MIC_NAME）と、相手の声（Mac が鳴らす音）の録り方（SYS_CAPTURE）

# bin/rec-tap --probe を走らせ、終了コードを返す（0 録れた / 2 権限なし / 3 作れない / 4 プログラムが無い / 142 時間切れ）
tap_probe() {
  local bin="$VN_REC_TAP"
  if [ ! -x "$bin" ] && [ "$bin" = "$ROOT/bin/rec-tap" ] && [ -f "$LIB/rec-tap.swift" ] && have swiftc; then
    note "🔨 bin/rec-tap をビルドしています（初回だけ。1 分ほど）…"
    if swiftc -O -o "$bin.tmp" "$LIB/rec-tap.swift" >/tmp/rec-tap-build.log 2>&1 && mv "$bin.tmp" "$bin"; then
      okay "ビルドしました"
    else
      command rm -f "$bin.tmp"
      warn "ビルドに失敗しました（/tmp/rec-tap-build.log）"
    fi
  fi
  [ -x "$bin" ] || return 4
  _vn_to 20 "$bin" --probe 2>&1 | sed 's/^/   /'
  return "${PIPESTATUS[0]}"
}

# BlackHole 入りの複数出力装置の名前（無ければ空）
multi_output_name() {
  have "$VN_SWITCH_AUDIO" || return 1
  "$VN_SWITCH_AUDIO" -a -t output 2>/dev/null | grep -F BlackHole \
    | grep -vE '^[[:space:]]*BlackHole [0-9]+ch[[:space:]]*$' | head -1 | sed 's/^[[:space:]]*//'
}

# Audio MIDI 設定で複数出力装置を作る手順
show_multi_output_steps() {
  note "Audio MIDI 設定で「複数出力装置」を作ってください:"
  note "  1. Finder > アプリケーション > ユーティリティ > Audio MIDI 設定 を開く"
  note "  2. 左下の ＋ >「複数出力装置を作成」"
  note "  3. 右側で、ふだん使う出力（例: MacBook Pro のスピーカー）と「${SYS_NAME}」にチェックを入れる"
  note "  4. 「プライマリ装置」を $SYS_NAME にし、スピーカー側の「ドリフト補正」にチェックを入れる"
  note "  5. 名前を「Mac と BlackHole」にする（録音中だけ、この装置に自動で切り替えます）"
}

# SYS_CAPTURE=blackhole の準備。100 を返したらウィザードを止める（再起動が要る）
setup_blackhole() {
  local i multi
  if ! audio_inputs | grep -qF "$SYS_NAME"; then
    say "BlackHole（仮想オーディオ、${SYS_NAME}）が入っていません。"
    note "brew install --cask blackhole-2ch で入れます。途中で Mac のログインパスワード（管理者）を聞かれます。"
    if ask_yn "BlackHole を入れますか" Y; then
      if ! run_shown "$VN_BREW" install --cask blackhole-2ch; then
        warn "BlackHole を入れられませんでした"
        todo "BlackHole を入れる: brew install --cask blackhole-2ch（その後 voice-notes setup --only audio）"
        setv SYS_CAPTURE blackhole
        return 0
      fi
      note "入力デバイスに現れるのを待っています（最大 ${VN_BH_WAIT} 秒）…"
      i=0
      while [ "$i" -lt "$VN_BH_WAIT" ]; do
        audio_inputs | grep -qF "$SYS_NAME" && break
        sleep 2; i=$((i + 2))
      done
      if ! audio_inputs | grep -qF "$SYS_NAME"; then
        setv SYS_CAPTURE blackhole
        warn "BlackHole が入力デバイスに見えません。Mac を再起動してから、もう一度 voice-notes setup を実行してください"
        note "（ここまでの答えは保存してあります）"
        return 100
      fi
      okay "BlackHole が見えました"
    else
      todo "BlackHole を入れる: brew install --cask blackhole-2ch（その後 voice-notes setup --only audio）"
    fi
  else
    okay "BlackHole（${SYS_NAME}）"
  fi
  setv SYS_CAPTURE blackhole

  multi="$(multi_output_name)"
  if [ -n "$multi" ]; then
    okay "BlackHole 入りの複数出力装置（${multi}）"
    return 0
  fi
  say "BlackHole 入りの「複数出力装置」がありません（録音中、相手の声をスピーカーと BlackHole の両方に流すのに使います）。"
  if [ -f "$LIB/make-multi-output.swift" ] && have swiftc && ask_yn "自動で作りますか（いま使っている出力と BlackHole を束ねます）" Y; then
    local bin="${TMPDIR:-/tmp}/vn-make-multi-output"
    if swiftc -O -o "$bin" "$LIB/make-multi-output.swift" >/tmp/vn-make-multi-output.log 2>&1 \
       && "$bin" --blackhole "$SYS_NAME" 2>&1 | sed 's/^/   /' && [ "${PIPESTATUS[0]}" -eq 0 ]; then
      okay "作りました"
      command rm -f "$bin"
      return 0
    fi
    command rm -f "$bin"
    warn "自動では作れませんでした（/tmp/vn-make-multi-output.log）"
  fi
  show_multi_output_steps
  todo "Audio MIDI 設定で BlackHole 入りの「複数出力装置」を作る（名前は「Mac と BlackHole」）"
  return 0
}

step_audio() {
  step_header "マイクと、相手の声の録り方"
  local devs mics=() items=() def=1 i=1 d rc
  devs="$(audio_inputs)"
  # --- マイク ---
  if [ -z "$devs" ]; then
    warn "入力デバイスの一覧を取れませんでした（ffmpeg が無いか、マイクの一覧を読めません）"
    note "マイクは「自動（内蔵マイク）」のままにします。変えるときは voice-notes config set MIC_NAME \"名前\""
  else
    say "自分の声を録るマイク:"
    items[0]="自動（内蔵マイクを使う）"
    while IFS= read -r d; do
      [ -n "$d" ] || continue
      case "$d" in *BlackHole*) continue ;; esac
      mics[${#mics[@]}]="$d"; items[${#items[@]}]="$d"
      i=$((i + 1))
      [ -n "$MIC_NAME" ] && [ "$d" = "$MIC_NAME" ] && def=$i
    done <<EOF
$devs
EOF
    [ -n "$MIC_NAME" ] && [ "$def" -eq 1 ] && note "（今の MIC_NAME「${MIC_NAME}」は一覧にありません）"
    choose "$def" "${items[@]}"
    if [ "$CHOICE" -eq 1 ]; then
      unsetv MIC_NAME ""
      note "→ マイクは自動（内蔵マイク）"
    else
      setv MIC_NAME "${mics[$((CHOICE - 2))]}"
    fi
  fi

  # --- 相手の声 ---
  echo
  say "相手の声（Teams などで Mac が鳴らす音）の録り方:"
  case "$SYS_CAPTURE" in blackhole) def=2 ;; off) def=3 ;; *) def=1 ;; esac
  choose "$def" \
    "tap       … Mac が鳴らす音を直接録る（おすすめ。追加のインストール不要。初回に許可のダイアログが出る）" \
    "blackhole … BlackHole と複数出力装置で録る（従来の方法。管理者パスワードと Audio MIDI 設定が要る）" \
    "off       … 録らない（対面の会議だけで使う人向け）"
  case "$CHOICE" in
    2) setup_blackhole; return $? ;;
    3) setv SYS_CAPTURE off; return 0 ;;
  esac

  setv SYS_CAPTURE tap
  note "2 秒だけ試し録りします。「\"ターミナル\"がシステムオーディオを録音しようとしています」と出たら「許可」を押してください。"
  while :; do
    tap_probe; rc=$?
    case "$rc" in
      0) okay "Mac の音を録れました"; return 0 ;;
      2)
        warn "Terminal に「システムオーディオ録音」の許可がありません"
        note "システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音 で「ターミナル」を ON にしてください。"
        note "（Terminal の再起動を求められたら、開き直してから voice-notes setup --only audio を実行してください）"
        choose 1 "許可したので、もう一度試す" "BlackHole を使う" "このまま進む（許可するまでは、自分の声だけを録ります）"
        case "$CHOICE" in
          1) [ "$DEFAULTS" -eq 1 ] && { todo "Terminal に「画面収録とシステムオーディオ録音」を許可する"; return 0; }; continue ;;
          2) setup_blackhole; return $? ;;
          *) todo "Terminal に「画面収録とシステムオーディオ録音」を許可する（システム設定 > プライバシーとセキュリティ）"; return 0 ;;
        esac ;;
      3)
        warn "この Mac ではプロセスタップを作れませんでした"
        choose 1 "BlackHole を使う" "相手の声を録らない（off）" "このまま tap にしておく"
        case "$CHOICE" in
          1) [ "$DEFAULTS" -eq 1 ] && { todo "相手の声を録れるか確かめる（voice-notes doctor）"; return 0; }; setup_blackhole; return $? ;;
          2) setv SYS_CAPTURE off; return 0 ;;
          *) todo "相手の声を録れるか確かめる（voice-notes doctor）"; return 0 ;;
        esac ;;
      4)
        warn "bin/rec-tap がまだありません（Xcode Command Line Tools を入れると、最初の録音で作られます）"
        todo "最初の録音で出る「システムオーディオ録音」の許可ダイアログで「許可」を押す"
        return 0 ;;
      *)
        warn "試し録りが時間内に終わりませんでした（許可のダイアログが出ていないか確かめてください）"
        todo "最初の録音で出る「システムオーディオ録音」の許可ダイアログで「許可」を押す"
        return 0 ;;
    esac
  done
}
