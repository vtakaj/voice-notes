
ZOOM_BUNDLE_ID="us.zoom.xos"

step_options() {
  step_header "任意の機能"
  local apps def

  say "■ 通話アプリに合わせた自動録音（Teams がマイクを使い始めたら録音し、終われば止める）"
  def=N; [ -f "$AUTO_REC_FLAG" ] && def=Y
  if ask_yn "自動録音を ON にしますか（メニューバーからいつでも切り替えられます）" "$def"; then
    mkdir -p "$(dirname "$AUTO_REC_FLAG")" && : > "$AUTO_REC_FLAG" && note "→ 自動録音: ON"
  else
    if [ -f "$AUTO_REC_FLAG" ]; then command rm -f "$AUTO_REC_FLAG"; fi
    note "→ 自動録音: OFF"
  fi
  def=N; case " $AUTO_REC_APPS " in *" $ZOOM_BUNDLE_ID "*) def=Y ;; esac
  if ask_yn "Teams に加えて Zoom も対象にしますか" "$def"; then
    case " $AUTO_REC_APPS " in
      *" $ZOOM_BUNDLE_ID "*) ;;
      *) setv AUTO_REC_APPS "$AUTO_REC_APPS $ZOOM_BUNDLE_ID" ;;
    esac
  else
    case " $AUTO_REC_APPS " in
      *" $ZOOM_BUNDLE_ID "*)
        apps="$(printf '%s\n' $AUTO_REC_APPS | grep -vxF "$ZOOM_BUNDLE_ID" | tr '\n' ' ' | sed 's/ $//')"
        setv AUTO_REC_APPS "$apps" ;;
    esac
  fi

  echo
  say "■ 会議名の取得（Teams のウィンドウから会議名を読み、ノートの見出しにする）"
  note "$(vn_perm_app) に「アクセシビリティ」の権限が要ります（システム設定 > プライバシーとセキュリティ）。"
  def=Y; [ "$MEETING_TITLE" = 0 ] && def=N
  if ask_yn "会議名を取得しますか" "$def"; then
    setv MEETING_TITLE 1
    if { [ "${VN_APP:-}" = "1" ] || vn_app_available; } && [ -x "$ROOT/bin/win-list" ] \
       && _vn_to 12 "$LIB/app-run.sh" --wait -- "$ROOT/bin/win-list" --request-access accessibility 2>/dev/null | grep -q '^accessibility.1$'; then
      okay "アクセシビリティは許可済みです"
    else
      todo "（会議名を使うなら）$(vn_perm_app) に「アクセシビリティ」を許可する（システム設定 > プライバシーとセキュリティ > アクセシビリティ。一覧に載せてあります）"
    fi
  else
    setv MEETING_TITLE 0
  fi

  echo
  say "■ 話者分離（相手が複数いるとき、声で「相手A」「相手B」…と分ける）"
  if [ -x "$DIARIZE_PY" ]; then
    okay "用意できています（$(short_path "$DIARIZE_PY")）"
    [ "$DIARIZE" = 1 ] || setv DIARIZE 1
  else
    note "Python の環境（約 1GB）と、モデルの取得に Hugging Face のアカウント（無料）が要ります。"
    if ask_yn "いま用意しますか（$ROOT/bin/setup-diarize.sh を走らせます）" N; then
      if run_shown "$ROOT/bin/setup-diarize.sh"; then
        setv DIARIZE 1
      else
        warn "用意できませんでした。表示された手順を済ませてから $ROOT/bin/setup-diarize.sh を走らせてください"
        setv DIARIZE 0
        todo "（話者分離を使うなら）$ROOT/bin/setup-diarize.sh を走らせ、voice-notes config set DIARIZE 1"
      fi
    else
      setv DIARIZE 0
      note "使うときは $ROOT/bin/setup-diarize.sh を走らせてから voice-notes config set DIARIZE 1"
    fi
  fi
  return 0
}
