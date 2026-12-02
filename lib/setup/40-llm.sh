# 手順 4: 要約 AI（SUM_PROVIDER・SUM_MODEL・SUM_BASE_URL、API キーはキーチェーン）

# llm.py --ping で接続を確かめる。引数: provider model base_url
llm_ping() {
  local out rc
  note "接続を確かめています…"
  out="$(python3 "$VN_LLM_PY" --ping --provider "$1" --model "$2" --base-url "$3" 2>&1)"; rc=$?
  out="$(printf '%s\n' "$out" | grep -v '^[[:space:]]*$' | tail -1)"
  out="${out#✅ }"
  if [ "$rc" -eq 0 ]; then
    okay "${out:-接続できました}"
  else
    warn "接続できませんでした: ${out#❌ }"
  fi
  return "$rc"
}

# Ollama が入っているか
ollama_installed() {
  have "$VN_OLLAMA" || [ -d "$VN_OLLAMA_APP" ]
}

# ollama のサーバが応答するまで待つ（最大 20 秒）。起動していなければ Ollama.app を開く
ollama_ready() {
  local i=0
  "$VN_OLLAMA" list >/dev/null 2>&1 && return 0
  note "Ollama を起動します…"
  "$VN_OPEN" -a Ollama >/dev/null 2>&1 || true
  while [ "$i" -lt 20 ]; do
    sleep 2; i=$((i + 2))
    "$VN_OLLAMA" list >/dev/null 2>&1 && return 0
  done
  return 1
}

setup_ollama() {
  local mem gb model def_model
  if ! ollama_installed; then
    say "Ollama（この Mac で LLM を動かすアプリ）が入っていません。"
    if ask_yn "brew install --cask ollama で入れますか" Y; then
      # cask は ollama コマンドを Homebrew の bin に置く（config.sh の PATH に入っている）
      run_shown "$VN_BREW" install --cask ollama || warn "Ollama を入れられませんでした"
    fi
    if ! ollama_installed; then
      todo "Ollama を入れる: brew install --cask ollama（その後 voice-notes setup --only llm）"
    fi
  else
    okay "Ollama"
  fi

  mem="${VN_MEMSIZE:-$(sysctl -n hw.memsize 2>/dev/null)}"
  gb=$(( ${mem:-0} / 1073741824 ))
  if [ "$gb" -ge 16 ]; then def_model="gemma4:latest"; else def_model="qwen2.5:7b"; fi
  note "この Mac のメモリは ${gb}GB です。おすすめのモデル: $def_model$([ "$gb" -ge 16 ] && echo "（約 9.6GB）" || echo "（16GB 未満向けの軽いモデル）")"
  # 前回 ollama を選んでいれば、そのときのモデルを既定にする
  if [ "$(vn_config_get SUM_PROVIDER 2>/dev/null)" = ollama ] && configured SUM_MODEL; then
    def_model="$(vn_config_get SUM_MODEL)"
  fi
  ask "モデル" "$def_model"
  model="$ANSWER"
  setv SUM_PROVIDER ollama
  setv SUM_MODEL "$model"
  unsetv SUM_BASE_URL "$(vn_default_base_url ollama)"

  if ollama_installed; then
    if ! ollama_ready; then
      warn "Ollama が応答しません"
      todo "Ollama を起動して、モデルを取得する: ollama pull $model"
    elif "$VN_OLLAMA" list 2>/dev/null | awk 'NR > 1 { print $1 }' | grep -qxF -e "$model" -e "$model:latest"; then
      okay "モデル $model は取得済みです"
    else
      note "モデルの取得には 10〜30 分かかります（回線による）。途中でやめても、あとで ollama pull $model で続きから取れます。"
      if ask_yn "いま $model を取得しますか" Y; then
        run_shown "$VN_OLLAMA" pull "$model" || { warn "取得できませんでした"; todo "モデルを取得する: ollama pull $model"; }
      else
        todo "モデルを取得する: ollama pull $model"
      fi
    fi
    llm_ping ollama "$model" "$SUM_BASE_URL" || todo "要約 AI（ollama / ${model}）に接続できるようにする（voice-notes doctor で確認）"
  fi
  return 0
}

# 送られるデータを示して同意を取る。同意しなければ 1
api_consent() {
  local url="$1" agreed=N
  case "$url" in
    http://localhost*|http://127.0.0.1*|http://\[::1\]*)
      note "接続先（${url}）はこの Mac の中です。文字起こしは外へ出ません。"
      return 0 ;;
  esac
  echo
  say "⚠️ API を使うと、会議のたびに次のものが $url に送られます:"
  note "・文字起こしの全文"
  note "・要約（タグ選び・推敲のとき）"
  note "・タグの候補"
  if [ "${SHOT_DESCRIBE:-0}" = "1" ]; then note "・画面のスクショ（SHOT_DESCRIBE=1 のため）"; else note "・画面のスクショ（SHOT_DESCRIBE=1 にしたときだけ）"; fi
  note "・用語集（terms.tsv）とプロファイル（profile.txt）の文"
  note "録音の音声は送りません（文字起こしはこの Mac の中で行います）。"
  # 前回このプロバイダで同意していれば、既定を y にする
  [ "$(vn_config_get SUM_PROVIDER 2>/dev/null)" = "$2" ] && agreed=Y
  ask_yn "会社の規程（社外の AI サービスに会議の内容を送ってよいか）を確認し、送ってよいことを確かめましたか" "$agreed"
}

# API キーを確かめ、無ければ聞いてキーチェーンへ（引数: account）。キーが無いまま進めたら 1
api_key() {
  local acct="$1" optional="${2:-0}"
  if [ -n "${VN_API_KEY:-}" ]; then
    okay "API キー: 環境変数 VN_API_KEY を使います"; return 0
  fi
  if vn_secret_get "$acct" >/dev/null 2>&1; then
    if ask_yn "キーチェーンに保存済みの $acct の API キーを使いますか" Y; then return 0; fi
  fi
  if [ "$DEFAULTS" -eq 1 ]; then
    [ "$optional" = 1 ] && return 0
    warn "API キーが未設定です（--defaults では聞きません）"
    return 1
  fi
  [ "$optional" = 1 ] && note "（キーが要らないサーバなら Enter で飛ばせます）"
  if ask_secret "$acct の API キー（画面には出ません）"; then
    if printf '%s\n' "$ANSWER" | vn_secret_set "$acct"; then
      okay "キーチェーンに保存しました（service voice-notes / account ${acct}）"
      ANSWER=""
      return 0
    fi
    ANSWER=""
    warn "キーチェーンに保存できませんでした"
    return 1
  fi
  [ "$optional" = 1 ] && return 0
  warn "API キーが入力されませんでした"
  return 1
}

setup_api() { # provider(anthropic|openai|compat)
  local kind="$1" provider url model def_model acct optional=0 tries=0
  case "$kind" in
    compat)
      provider=openai; acct=openai; optional=1
      url="$SUM_BASE_URL"
      case "$url" in ''|"$(vn_default_base_url openai)"|"$(vn_default_base_url anthropic)"|"$(vn_default_base_url ollama)") url="http://localhost:1234/v1" ;; esac
      ask "サーバの URL（OpenAI 互換。末尾は /v1 が多い）" "$url"
      url="${ANSWER%/}" ;;
    *)
      provider="$kind"; acct="$kind"
      url="$(vn_default_base_url "$kind")" ;;
  esac
  if ! api_consent "$url" "$provider"; then
    note "社外へ送らない ollama（この Mac の中で要約）にします。"
    setup_ollama
    return 0
  fi
  def_model="$(vn_default_model "$provider")"
  if [ "$(vn_config_get SUM_PROVIDER 2>/dev/null)" = "$provider" ] && configured SUM_MODEL; then
    def_model="$(vn_config_get SUM_MODEL)"
  fi
  ask "モデル" "$def_model"
  model="$ANSWER"
  setv SUM_PROVIDER "$provider"
  setv SUM_MODEL "$model"
  if [ "$kind" = compat ]; then setv SUM_BASE_URL "$url"; else unsetv SUM_BASE_URL "$url"; fi

  while :; do
    if ! api_key "$acct" "$optional"; then
      todo "$provider の API キーを保存する: voice-notes setup --only llm"
      return 0
    fi
    llm_ping "$provider" "$model" "$url" && return 0
    tries=$((tries + 1))
    if [ "$tries" -ge 3 ] || [ "$DEFAULTS" -eq 1 ] || ! ask_yn "API キーを入れ直しますか" Y; then
      todo "要約 AI（$provider / ${model}）に接続できるようにする（API キー・モデル名・ネットワーク。voice-notes doctor で確認）"
      return 0
    fi
    vn_secret_delete "$acct"
  done
}

step_llm() {
  step_header "要約 AI"
  local def=1
  say "文字起こしを要約する AI を選びます。"
  note "API（Claude / OpenAI）… キーを入れれば数分で使い始められる。文字起こしを社外のサービスへ送る"
  note "Ollama … この Mac の中で要約する。モデルの取得に 10〜30 分。メモリ 16GB 以上がおすすめ"
  case "$SUM_PROVIDER" in
    anthropic) def=2 ;;
    openai) if [ -n "$SUM_BASE_URL" ] && [ "$SUM_BASE_URL" != "$(vn_default_base_url openai)" ]; then def=4; else def=3; fi ;;
  esac
  choose "$def" \
    "ollama    … この Mac の Ollama（社外へ送らない）" \
    "anthropic … Claude の API（API キーが要る）" \
    "openai    … OpenAI の API（API キーが要る）" \
    "OpenAI 互換のサーバ（LM Studio など。URL を指定）"
  case "$CHOICE" in
    2) setup_api anthropic ;;
    3) setup_api openai ;;
    4) setup_api compat ;;
    *) setup_ollama ;;
  esac
  return 0
}
