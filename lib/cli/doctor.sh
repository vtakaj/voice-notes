# voice-notes doctor [--report [ファイル]] … 動くための条件がそろっているかを 1 行ずつ確かめる。
#   ✅ そろっている / ⚠️ 動くが一部の機能が使えない・確かめられない / ❌ 直さないと動かない
#   直し方を → の行に添える。終了コードは常に 0（結果は出力で見る）。
#   --report は「診断結果」「設定の一覧（API キーなどの値は伏せる）」「/tmp/rec-*.log の末尾 200 行」だけを
#   1 つの txt にまとめる（問い合わせ用。これ以外のファイルは集めない）。
#     ファイルを省くとデスクトップ（無ければ ~/.config/voice-notes/）に voice-notes-report-日時.txt を作る。
# Terminal の権限（マイク・アクセシビリティ・画面収録）は macOS から直接は読めないので、
# 前回の録音のログや、実際に触ってみた結果から間接的に判断する。確定できないものは「未確認」と出す。

REPORT=0; REPORT_FILE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --report) REPORT=1
              case "${2:-}" in ''|-*) ;; *) REPORT_FILE="$2"; shift ;; esac ;;
    --report=*) REPORT=1; REPORT_FILE="${1#--report=}" ;;
    -h|--help) sed -n '2,8p' "$LIB/cli/doctor.sh" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "使い方: voice-notes doctor [--report [ファイル]]" >&2; exit 2 ;;
  esac
  shift
done

# 時間のかかるコマンドを打ち切る（macOS に timeout コマンドは無いので perl の alarm を使う）
_vn_to() { local s="$1"; shift; /usr/bin/perl -e 'alarm shift @ARGV; exec @ARGV or exit 127' "$s" "$@"; }

N_OK=0; N_WARN=0; N_NG=0
ok()   { N_OK=$((N_OK + 1));     echo "✅ $1"; }
warn() { N_WARN=$((N_WARN + 1)); echo "⚠️ $1"; [ -n "${2:-}" ] && echo "   → $2"; return 0; }
ng()   { N_NG=$((N_NG + 1));     echo "❌ $1"; [ -n "${2:-}" ] && echo "   → $2"; return 0; }
section() { echo; echo "[$1]"; }

# BlackHole 入りの複数出力装置があるか（SYS_CAPTURE=blackhole のときだけ）
_vn_doctor_multi_output() {
  if command -v SwitchAudioSource >/dev/null 2>&1; then
    local multi
    multi="$(SwitchAudioSource -a -t output 2>/dev/null | grep -F BlackHole | grep -vE '^[[:space:]]*BlackHole [0-9]+ch[[:space:]]*$' | head -1 | sed 's/^[[:space:]]*//')"
    if [ -n "$multi" ]; then
      ok "BlackHole 入りの複数出力装置（${multi}）"
    else
      ng "BlackHole を含む複数出力装置がありません（相手の声が BlackHole に流れません）" "voice-notes setup で作るか、Audio MIDI 設定で「複数出力装置」を作り、使う出力と BlackHole 2ch にチェックを入れる"
    fi
  else
    warn "複数出力装置: 未確認（SwitchAudioSource が無い）" "Audio MIDI 設定で BlackHole を含む「複数出力装置」があるか確かめてください"
  fi
}

vn_doctor_run() {
  echo "voice-notes doctor（$(date '+%F %T')、版 $(git -C "$ROOT" describe --tags --always --dirty 2>/dev/null || echo 不明)）"

  # --- Mac ---
  section "Mac"
  local ver major arch
  ver="$(sw_vers -productVersion 2>/dev/null)"; major="${ver%%.*}"
  if [ -z "$ver" ]; then
    warn "macOS の版: 未確認（sw_vers が使えません）"
  elif [ "$major" -ge 26 ] 2>/dev/null; then
    ok "macOS $ver"
  else
    ng "macOS ${ver}（26 以降が要ります。音声認識に macOS 26 の機能を使います）" "macOS をアップデートしてください"
  fi
  arch="$(uname -m)"
  if [ "$arch" = "arm64" ]; then
    ok "Apple Silicon（arm64）"
  elif [ "$(sysctl -n sysctl.proc_translated 2>/dev/null)" = "1" ]; then
    ok "Apple Silicon（Rosetta で動いています）"
  else
    warn "Intel Mac（${arch}）。動きますが、要約（ollama）と話者分離が遅くなります"
  fi
  if command -v swiftc >/dev/null 2>&1; then
    ok "Xcode Command Line Tools（swiftc）"
  else
    ng "swiftc が見つかりません（録音・音声認識の補助プログラムをビルドできません）" "xcode-select --install"
  fi

  # --- コマンド ---
  section "コマンド"
  local c
  for c in ffmpeg jq; do
    if command -v "$c" >/dev/null 2>&1; then ok "$c"; else ng "$c が見つかりません" "brew install $c"; fi
  done
  if command -v SwitchAudioSource >/dev/null 2>&1; then
    ok "SwitchAudioSource"
  elif [ "$SYS_CAPTURE" = "blackhole" ]; then
    warn "SwitchAudioSource が見つかりません（録音中に出力を複数出力装置へ自動で切り替えられません）" "brew install switchaudio-osx"
  else
    warn "SwitchAudioSource が見つかりません（スピーカーで聞いた会議の漏れ込み除去が働きません）" "brew install switchaudio-osx"
  fi

  # --- オーディオ ---
  section "オーディオ"
  local devs="" auto_mic
  if command -v ffmpeg >/dev/null 2>&1; then
    devs="$(_vn_to 10 ffmpeg -hide_banner -f avfoundation -list_devices true -i "" 2>&1 | sed -n '/audio devices/,$p' | grep -E '\] \[[0-9]+\] ' | sed -E 's/.*\] \[[0-9]+\] //')"
  fi
  if [ -z "$devs" ]; then
    warn "入力デバイス: 未確認（ffmpeg で一覧を取れませんでした）" "ffmpeg -f avfoundation -list_devices true -i \"\" で確かめてください"
  else
    if [ "$SYS_CAPTURE" = "blackhole" ]; then
      if printf '%s\n' "$devs" | grep -qF "$SYS_NAME"; then
        ok "BlackHole の入力デバイス（${SYS_NAME}）"
      else
        ng "入力デバイス「${SYS_NAME}」がありません（相手の声を録れません）" "brew install --cask blackhole-2ch の後、Mac を再起動。名前が違うなら voice-notes config set SYS_NAME \"名前\"（BlackHole を使わないなら voice-notes config set SYS_CAPTURE tap）"
      fi
    fi
    if [ "$REC_MIC" = "0" ]; then
      ok "マイク: 録らない設定（REC_MIC=0）"
    elif [ -n "$MIC_NAME" ]; then
      if printf '%s\n' "$devs" | grep -qF "$MIC_NAME"; then
        ok "マイク（${MIC_NAME}）"
      else
        ng "マイク「${MIC_NAME}」が入力デバイスにありません" "voice-notes config set MIC_NAME \"名前\"（空にすると内蔵マイクを自動で選びます: voice-notes config unset MIC_NAME）"
      fi
    else
      auto_mic="$(printf '%s\n' "$devs" | grep -E 'Built-in|内蔵|MacBook' | grep -v BlackHole | head -1)"
      if [ -n "$auto_mic" ]; then
        ok "マイク（未設定のため内蔵マイク「${auto_mic}」を使います）"
      else
        ng "マイク: 内蔵マイクが見つかりません（MIC_NAME が未設定）" "voice-notes config set MIC_NAME \"名前\"（名前は voice-notes setup の一覧か ffmpeg の一覧で）"
      fi
    fi
  fi
  case "$SYS_CAPTURE" in
    tap)
      # システムオーディオ録音の許可は、rec-tap ではなく「起こしたアプリ」に対して判定される。
      # Terminal 以外（Claude Code のシェル、エディタの端末など）から診断すると、
      # 許可があっても必ず拒否されるので、許可が無いと言ってはいけない（実測）。
      if [ -x "$ROOT/bin/rec-tap" ] && [ "${TERM_PROGRAM:-}" != "Apple_Terminal" ]; then
        warn "相手の声の録音: 未確認（Terminal 以外（${TERM_PROGRAM:-不明}）から実行しているため判定できません）" \
          "標準の「ターミナル」から voice-notes doctor を実行し直してください（録音は Terminal から起こされるので、そこでの結果が本番と同じになります）"
      elif [ -x "$ROOT/bin/rec-tap" ]; then
        _vn_to 10 "$ROOT/bin/rec-tap" --probe >/dev/null 2>&1
        case $? in
          0) ok "相手の声の録音（プロセスタップ。2 秒の試し録りができました）" ;;
          2) ng "相手の声の録音: Terminal に「システムオーディオ録音」の許可がありません" "システム設定 > プライバシーとセキュリティ > 画面収録とシステムオーディオ録音 で ターミナル を許可" ;;
          3) ng "相手の声の録音: プロセスタップを作れませんでした" "macOS を最新にするか、voice-notes config set SYS_CAPTURE blackhole（BlackHole が要ります）" ;;
          142) warn "相手の声の録音: 未確認（bin/rec-tap --probe が時間内に終わりませんでした）" "Terminal で $ROOT/bin/rec-tap --probe を実行し、許可のダイアログが出ていないか確かめてください" ;;
          *) warn "相手の声の録音: 未確認（bin/rec-tap --probe が想定外の結果）" "Terminal で $ROOT/bin/rec-tap --probe を実行して確かめてください" ;;
        esac
      else
        warn "相手の声の録音（プロセスタップ）: 未確認（bin/rec-tap がまだありません）" "voice-notes update で作れます"
      fi ;;
    off)
      ok "相手の声: 録らない設定（SYS_CAPTURE=off）" ;;
    blackhole)
      _vn_doctor_multi_output ;;
    *)
      ng "SYS_CAPTURE=$SYS_CAPTURE は使えません" "voice-notes config set SYS_CAPTURE tap（または blackhole / off）" ;;
  esac

  # --- メニューバー ---
  section "メニューバー（SwiftBar）"
  if [ -d /Applications/SwiftBar.app ] || [ -d "$HOME/Applications/SwiftBar.app" ]; then
    ok "SwiftBar"
  else
    warn "SwiftBar が見つかりません（メニューバーから操作できません。voice-notes start / stop は使えます）" "brew install --cask swiftbar"
  fi
  local pdir found="" f
  pdir="$(defaults read com.ameba.SwiftBar PluginDirectory 2>/dev/null)"
  [ -n "$pdir" ] || pdir="$HOME/.config/swiftbar/plugins"
  for f in "$pdir"/*; do
    [ -e "$f" ] || continue
    [ "$(/usr/bin/readlink -f "$f" 2>/dev/null)" = "$ROOT/swiftbar/recording.2s.sh" ] && { found="$f"; break; }
  done
  if [ -n "$found" ]; then
    ok "SwiftBar のプラグイン（${found}）"
  else
    warn "SwiftBar のプラグインが $pdir にありません" "ln -s \"$ROOT/swiftbar/recording.2s.sh\" \"$pdir/recording.2s.sh\""
  fi

  # --- 保存先 ---
  section "保存先"
  if [ -z "$VAULT" ]; then
    ng "ノートの保存先（VAULT）が未設定です（録音の処理が止まります）" "voice-notes setup（すぐ決めるなら voice-notes config set VAULT ~/Documents/voice-notes）"
  elif [ ! -d "$VAULT" ]; then
    ng "ノートの保存先がありません: $VAULT" "mkdir -p \"$VAULT\" か、voice-notes config set VAULT で正しい場所に"
  else
    ok "ノートの保存先（${VAULT}）"
    if [ "$OUTPUT_TARGET" = "obsidian" ] && [ ! -d "$VAULT/.obsidian" ]; then
      warn "OUTPUT_TARGET=obsidian ですが、$VAULT は Obsidian の vault ではないようです（.obsidian が無い）" "Obsidian で開いていないフォルダなら voice-notes config set OUTPUT_TARGET folder"
    fi
  fi
  case "$OUTPUT_TARGET" in
    obsidian|folder) ok "出力の形式（OUTPUT_TARGET=${OUTPUT_TARGET}、OUTPUT_LAYOUT=${OUTPUT_LAYOUT}）" ;;
    *) ng "OUTPUT_TARGET=$OUTPUT_TARGET は使えません" "voice-notes config set OUTPUT_TARGET obsidian（または folder）" ;;
  esac
  case "$OUTPUT_LAYOUT" in
    daily|meeting) ;;
    *) ng "OUTPUT_LAYOUT=$OUTPUT_LAYOUT は使えません" "voice-notes config set OUTPUT_LAYOUT daily（または meeting）" ;;
  esac
  if [ -d "$REC_DIR" ] && [ ! -w "$REC_DIR" ]; then
    ng "録音フォルダに書き込めません: $REC_DIR" "ls -ld \"$REC_DIR\" で持ち主と権限を確かめてください"
  fi
  local left="" n
  for n in terms.tsv me.txt tags.tsv vocab.txt vocab-ignore.txt voices.json tag-candidates.tsv corrections.tsv whisper-prompt.txt; do
    [ -e "$ROOT/data/$n" ] && left="$left $n"
  done
  if [ -n "$left" ]; then
    warn "リポジトリの data/ に辞書が残っています:${left}（今のままでも読めます）" "voice-notes migrate で $VN_USER_DATA へ移せます"
  fi

  # --- 文字起こし ---
  section "文字起こし"
  case "$ASR_ENGINE" in
    apple)
      if [ -x "$ROOT/bin/speech-ja" ]; then
        ok "音声認識（macOS、bin/speech-ja）"
      else
        ok "音声認識（macOS。bin/speech-ja は最初の処理のときにビルドされます）"
      fi ;;
    whisper)
      if command -v whisper-cli >/dev/null 2>&1; then ok "whisper-cli"; else ng "whisper-cli が見つかりません（ASR_ENGINE=whisper）" "brew install whisper-cpp か、voice-notes config unset ASR_ENGINE で macOS の音声認識に戻す"; fi
      if [ -f "$WHISPER_MODEL" ]; then ok "whisper のモデル（${WHISPER_MODEL}）"; else ng "whisper のモデルがありません: $WHISPER_MODEL" "モデルを置くか、voice-notes config set WHISPER_MODEL でパスを指定"; fi ;;
    *) ng "ASR_ENGINE=$ASR_ENGINE は使えません" "voice-notes config unset ASR_ENGINE（apple に戻る）" ;;
  esac
  if [ "$DIARIZE" = "1" ]; then
    if [ -x "$DIARIZE_PY" ]; then
      ok "話者分離（${DIARIZE_PY}）"
    else
      warn "話者分離の Python がありません（相手は全員「相手」と書かれます）" "使うなら $ROOT/bin/setup-diarize.sh、使わないなら voice-notes config set DIARIZE 0"
    fi
  fi

  # --- 要約 ---
  section "要約"
  case "$SUM_PROVIDER" in
    ollama|anthropic|openai) ok "要約 AI: $SUM_PROVIDER / ${SUM_MODEL}（${SUM_BASE_URL}）" ;;
    *) ng "SUM_PROVIDER=$SUM_PROVIDER は使えません" "voice-notes config set SUM_PROVIDER ollama（または anthropic / openai）" ;;
  esac
  if [ "$SUM_PROVIDER" = "anthropic" ] || [ "$SUM_PROVIDER" = "openai" ]; then
    local envkey has=""
    envkey="$(printf '%s' "$SUM_PROVIDER" | tr '[:lower:]' '[:upper:]')_API_KEY"
    if [ -n "${VN_API_KEY:-}" ]; then has="環境変数 VN_API_KEY"
    elif [ -n "${!envkey:-}" ]; then has="環境変数 $envkey"
    elif vn_secret_get "$SUM_PROVIDER" >/dev/null 2>&1; then has="キーチェーン"
    fi
    if [ -n "$has" ]; then ok "API キー（${has}）"; else ng "$SUM_PROVIDER の API キーが見つかりません" "voice-notes setup でキーチェーンに保存してください"; fi
  fi
  if [ -f "$LIB/llm.py" ]; then
    local pong rc
    pong="$(LLM_TIMEOUT="${DOCTOR_LLM_TIMEOUT:-15}" _vn_to $(( ${DOCTOR_LLM_TIMEOUT:-15} + 5 )) python3 "$LIB/llm.py" --ping 2>&1)"; rc=$?
    pong="$(printf '%s\n' "$pong" | grep -v '^[[:space:]]*$' | tail -1)"
    pong="${pong#❌ }"; pong="${pong#✅ }"
    if [ "$rc" -eq 0 ]; then
      ok "要約 AI に接続できました${pong:+（${pong}）}"
    elif [ "$rc" -eq 142 ]; then
      ng "要約 AI が応答しません（時間切れ）" "$( [ "$SUM_PROVIDER" = ollama ] && echo "ollama が起動しているか確かめてください（ollama serve / Ollama.app）" || echo "ネットワークと SUM_BASE_URL を確かめてください" )"
    else
      ng "要約 AI に接続できません${pong:+: $pong}" "$( [ "$SUM_PROVIDER" = ollama ] && echo "Ollama を起動し、ollama pull $SUM_MODEL" || echo "API キー・SUM_MODEL・SUM_BASE_URL を確かめてください" )"
    fi
  else
    warn "要約 AI への接続: 未確認（lib/llm.py がまだありません）"
  fi
  case "$POLISH" in
    off) ok "推敲: しない（POLISH=off）" ;;
    api)
      if [ -f "$ROOT/data/polish-prompt.txt" ]; then ok "推敲: 要約 AI で整える（POLISH=api、${POLISH_MODEL}）"
      else ng "推敲の指示 data/polish-prompt.txt がありません（POLISH=api）" "voice-notes update で最新にするか、voice-notes config set POLISH off"; fi ;;
    claude-cli)
      if command -v claude >/dev/null 2>&1; then ok "推敲: Claude Code（$(command -v claude)）"
      else ng "claude コマンドが見つかりません（POLISH=claude-cli）" "Claude Code を入れるか、voice-notes config set POLISH off（または api）"; fi
      if [ -d "$HOME/.claude/skills/yomiyasu" ]; then ok "yomiyasu スキル"
      else warn "yomiyasu スキルが ~/.claude/skills にありません（プラグインで入れているなら問題ありません）" "入れていなければ voice-notes config set POLISH api（または off）"; fi ;;
    *) ng "POLISH=$POLISH は使えません" "voice-notes config set POLISH off（または api / claude-cli）" ;;
  esac
  local tpl out
  if tpl="$(vn_template_path "$SUM_TEMPLATE")"; then
    if [ -f "$LIB/cli/templates.sh" ]; then
      # templates.sh の検証関数だけを使う（サブコマンドは走らせない）
      out="$( . "$LIB/cli/templates.sh" check "$tpl" 2>&1 )"
      if [ $? -eq 0 ]; then ok "要約テンプレート（$SUM_TEMPLATE: ${tpl}）"
      else ng "要約テンプレートに問題があります（${tpl}）: $(printf '%s' "$out" | sed -n '2p' | sed 's/^ *//')" "voice-notes templates check $SUM_TEMPLATE で詳しく見られます"; fi
    else
      ok "要約テンプレート（${tpl}）"
    fi
  else
    ng "要約テンプレートが見つかりません: $SUM_TEMPLATE" "voice-notes templates list で選び、voice-notes config set SUM_TEMPLATE 名前"
  fi
  if [ -f "$PROFILE_FILE" ]; then
    ok "業種・役割（${PROFILE_FILE}）"
  else
    warn "業種・役割が未設定です（要約は動きますが、用語の読み替えが一般向けになります）" "voice-notes profiles list から選んで voice-notes profiles use 名前"
  fi

  # --- 権限 ---
  section "権限（録音を始める Terminal に付けるもの。システム設定 > プライバシーとセキュリティ）"
  local mlog="${VN_LOG_DIR:-/tmp}/rec-audio-mic.log"
  if grep -q '許可されていません\|許可されませんでした' "$mlog" 2>/dev/null; then
    ng "マイク: 前回の録音で許可されていませんでした" "システム設定 > プライバシーとセキュリティ > マイク で Terminal を ON にして、Terminal を開き直す"
  elif grep -q '録音終了' "$mlog" 2>/dev/null; then
    ok "マイク（前回の録音で使えました）"
  else
    warn "マイク: 未確認（まだ録音していないか、ログがありません）" "初回の録音で許可を求められたら「許可」を選ぶ"
  fi
  # アクセシビリティと画面収録は「実行しているアプリ」に対して判定される。Terminal 以外（IDE のシェルや
  # 別のターミナルアプリ）から走らせると、録音を担う Terminal の権限ではなくそのアプリの権限を見てしまうので、判定しない。
  if [ "${TERM_PROGRAM:-}" != "Apple_Terminal" ]; then
    warn "アクセシビリティ: 未確認（Terminal 以外（${TERM_PROGRAM:-不明}）から実行しているため判定できません）" "標準の「ターミナル」から voice-notes doctor を実行し直してください"
    warn "画面収録: 未確認（同上）"
  else
  local osa orc
  osa="$(_vn_to 8 /usr/bin/osascript -e 'tell application "System Events" to count (menu bar items of menu bar 1 of (first process whose frontmost is true))' 2>&1)"; orc=$?
  if [ "$orc" -eq 0 ]; then
    ok "アクセシビリティ（会議名の取得に使う）"
  else
    case "$osa" in
      *-25211*|*-1719*|*"assistive access"*|*補助アクセス*)
        ng "アクセシビリティ: 許可されていません（会議名を取れません）" "システム設定 > プライバシーとセキュリティ > アクセシビリティ で Terminal を ON（要らなければ voice-notes config set MEETING_TITLE 0）" ;;
      *-1743*)
        ng "オートメーション: Terminal から System Events を操作する許可がありません（会議名を取れません）" "システム設定 > プライバシーとセキュリティ > オートメーション で Terminal の System Events を ON" ;;
      *)
        osa="$(printf '%s' "$osa" | tail -1 | sed -E 's/^[0-9]+:[0-9]+: execution error: //')"
        warn "アクセシビリティ: 未確認（System Events に触れませんでした${osa:+: $osa}）" "Terminal から voice-notes doctor を実行し直してください" ;;
    esac
  fi
  if [ -x "$ROOT/bin/win-list" ]; then
    local wl titled total
    wl="$(_vn_to 8 "$ROOT/bin/win-list" 2>/dev/null | awk -F'\t' '$4 == 0')"
    total="$(printf '%s' "$wl" | grep -c . )"
    titled="$(printf '%s\n' "$wl" | awk -F'\t' '$9 != ""' | grep -c .)"
    if [ "$total" -eq 0 ]; then
      warn "画面収録: 未確認（ウィンドウの一覧を取れませんでした）" "スクショを使うときは、システム設定 > プライバシーとセキュリティ > 画面収録 で Terminal を ON"
    elif [ "$titled" -gt 0 ]; then
      ok "画面収録（ウィンドウのタイトルが読めました）"
    else
      ng "画面収録: 許可されていないようです（ウィンドウのタイトルが読めません。スクショが撮れません）" "システム設定 > プライバシーとセキュリティ > 画面収録 で Terminal を ON（スクショを使わないなら不要）"
    fi
  else
    warn "画面収録: 未確認（bin/win-list がまだありません。スクショを ON にした最初の録音でビルドされます）"
  fi
  fi

  echo
  echo "まとめ: ❌ ${N_NG}件 / ⚠️ ${N_WARN}件 / ✅ ${N_OK}件"
  [ "$N_NG" -gt 0 ] && echo "❌ を上から順に直してください。直し方が分からなければ voice-notes doctor --report の txt を添えて問い合わせてください。"
  return 0
}

# 値を伏せる（API キーらしい文字列と、KEY/TOKEN/SECRET/PASSWORD を含む変数の値）
_vn_mask() {
  sed -E \
    -e 's/(sk-[A-Za-z0-9_]{0,4})[A-Za-z0-9_-]{8,}/\1****/g' \
    -e 's/^([[:space:]]*(export[[:space:]]+)?[A-Za-z0-9_]*(API_KEY|TOKEN|SECRET|PASSWORD|PASSWD)[A-Za-z0-9_]*=).*/\1****/'
}

if [ "$REPORT" -eq 0 ]; then
  vn_doctor_run
  exit 0
fi

# --- --report ---
if [ -z "$REPORT_FILE" ]; then
  stamp="$(date +%Y%m%d-%H%M%S)"
  if [ -d "$HOME/Desktop" ] && [ -w "$HOME/Desktop" ]; then
    REPORT_FILE="$HOME/Desktop/voice-notes-report-$stamp.txt"
  else
    REPORT_FILE="$VN_CONFIG_DIR/voice-notes-report-$stamp.txt"
  fi
fi
mkdir -p "$(dirname "$REPORT_FILE")" || exit 1
DOCTOR_OUT="$(vn_doctor_run)"
printf '%s\n' "$DOCTOR_OUT"
{
  echo "voice-notes 診断レポート（$(date '+%F %T')）"
  echo "※ 会議名やファイル名が含まれます。共有する前に中身を確かめてください。API キーは伏せてあります。"
  echo
  echo "===== 診断 ====="
  printf '%s\n' "$DOCTOR_OUT"
  echo
  echo "===== 設定 ====="
  ( . "$LIB/cli/config.sh" list ) 2>&1 | _vn_mask
  echo
  echo "===== ログ（${VN_LOG_DIR:-/tmp}/rec-*.log、各ファイルの末尾 200 行）====="
  found=0
  for f in "${VN_LOG_DIR:-/tmp}"/rec-*.log; do
    [ -f "$f" ] || continue
    found=1
    echo
    echo "----- ${f}（更新 $(date -r "$f" '+%F %T' 2>/dev/null)）-----"
    tail -n 200 "$f" | _vn_mask
  done
  [ "$found" -eq 1 ] || echo "（ありません）"
} > "$REPORT_FILE" 2>&1
chmod 600 "$REPORT_FILE" 2>/dev/null
echo
echo "レポートを書きました: $REPORT_FILE"
echo "会議名やファイル名が含まれます。共有する前に中身を確かめてください（API キーなどの値は伏せてあります）。"
exit 0
