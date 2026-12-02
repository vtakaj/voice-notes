#!/bin/bash
set -e
# 自分の位置からリポジトリのルートを割り出し、設定を読み込む。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

# 通知（osascript が使えない環境でも止めない）
notify() { osascript -e "display notification \"$1\" with title \"🎙 録音メモ\"" 2>/dev/null || true; }

# ノートの保存先が決まっていなければ、録音は残したまま止める（初期設定の前に録音した等）
#   裏で動くことが多いので、止める前に通知も出す。
if [ -z "$VAULT" ]; then
  notify "ノートの保存先が未設定です。voice-notes setup で設定してください"
  echo "録音ファイルは残っています: $1" >&2
fi
if type vn_require_vault >/dev/null 2>&1; then
  vn_require_vault
elif [ -z "$VAULT" ]; then
  echo "ノートの保存先（VAULT）が設定されていません。voice-notes setup を実行してください" >&2
  exit 1
fi

ARG="$1"                       # 録音のBASE（拡張子なし）または 単一WAV

# --- 同時に 2 つ走らせない ---
#   作業ファイル（/tmp/rec-seg-*.tsv、/tmp/rec-clean-*.wav など）を全部の処理で共用しているため、
#   会議が続けて終わって停止処理が重なると、互いのファイルを上書きして文字起こしが混ざる
#   （2026-11-12: 42 分の会議の「自分」の行が、直後の 3 分の通話の mic から入り、3 分の方は
#   mv に失敗して止まった）。前の処理が終わるまで待つ。処理の持ち主が死んでいれば引き取る。
LOCK="${REC_PROCESS_LOCK:-/tmp/rec-process.lock}"
LOCK_WAIT_MAX="${LOCK_WAIT_MAX:-5400}"   # これ以上（秒）待ったら、警告して進む
waited=0
while ! mkdir "$LOCK" 2>/dev/null; do
  owner=$(cat "$LOCK/pid" 2>/dev/null)
  if [ -z "$owner" ] || ! kill -0 "$owner" 2>/dev/null; then
    echo "前の処理の印が残っていた（pid ${owner:-不明}、終了済み）。引き取ります"
    rm -f "$LOCK/pid"; rmdir "$LOCK" 2>/dev/null; continue
  fi
  if [ "$waited" -eq 0 ]; then echo "⏳ 前の処理（pid ${owner}）が終わるのを待ちます…"; fi
  sleep 5; waited=$((waited + 5))
  if [ "$waited" -ge "$LOCK_WAIT_MAX" ]; then echo "⚠ ${LOCK_WAIT_MAX}秒待っても終わらないため、待たずに進みます"; break; fi
done
echo $$ > "$LOCK/pid" 2>/dev/null || true
trap 'rm -f "$LOCK/pid"; rmdir "$LOCK" 2>/dev/null' EXIT
[ "$waited" -gt 0 ] && echo "   待ち時間 ${waited}秒"
# ノートの置き場所（config.sh の NOTES_*_DIR。書き出しは lib/write-notes.sh）
NOTES_DAILY_DIR="${NOTES_DAILY_DIR:-daily_notes}"
NOTES_MEETING_DIR="${NOTES_MEETING_DIR:-meetings}"
NOTES_TRANSCRIPT_DIR="${NOTES_TRANSCRIPT_DIR:-transcripts}"
export NOTES_DAILY_DIR NOTES_MEETING_DIR NOTES_TRANSCRIPT_DIR
export OUTPUT_TARGET="${OUTPUT_TARGET:-obsidian}" OUTPUT_LAYOUT="${OUTPUT_LAYOUT:-daily}" OUTPUT_TRANSCRIPT="${OUTPUT_TRANSCRIPT:-1}"
DAILY_DIR="$VAULT/$NOTES_DAILY_DIR"
# 追記先は「録音を開始した日」のノート。録音ファイル名(YYYYmmdd-HHMMSS)から取る。
# 日をまたいだ録音でも開始日側に入る（処理日時ではなく録音日時が基準）。
# ファイル名が想定外なら従来どおり処理日にフォールバックする。
REC_ID=$(basename "${ARG%.wav}")
DATE=""
if [[ "$REC_ID" =~ ^[0-9]{8}-[0-9]{6}$ ]]; then
  DATE=$(date -j -f "%Y%m%d-%H%M%S" "$REC_ID" "+%Y-%m-%d" 2>/dev/null || true)
fi
[ -z "$DATE" ] && DATE=$(date +%Y-%m-%d)
TIME=$(date +%H:%M)
if [ "$OUTPUT_LAYOUT" = "meeting" ]; then
  echo "追記先: $VAULT/$NOTES_MEETING_DIR/（会議ごとに 1 ファイル）"
else
  echo "追記先: $DAILY_DIR/$DATE.md"
fi

# --- adeclick（クリック除去）ON/OFF ---
#   既定はON(1)。OFFにしたい時は次のどちらか:
#     ・一時的に:  ADECLICK=0 bin/rec-stop.sh
#     ・恒久的に:  下行の :-1 を :-0 に変更
ADECLICK="${ADECLICK:-1}"
if [ "$ADECLICK" = "1" ]; then DECLICK_F=",adeclick"; else DECLICK_F=""; fi
echo "adeclick(クリック除去): $([ "$ADECLICK" = "1" ] && echo ON || echo OFF)"

# --- VAD（無音・非発話区間をスキップ）ON/OFF ---
#   ★既定OFF★ VADを有効にすると、セグメントの開始時刻(offsets.from)が
#   実際の発話より大幅に早くずれる。無音を挟んだ区間がひとつのセグメントに
#   まとめられ、その先頭時刻が採用されるため。実測では 178秒の発話に
#   5秒という時刻が付いた。mic/sys を時系列で統合する方式なので、
#   これは話者の並び順が丸ごと壊れることを意味する。
#   無音部の幻聴・反復は VAD ではなく、トラック単位の重複除去（下の process_one）と
#   lib/fix-transcript.py で取り除く。処理時間はVADの有無でほぼ変わらない。
#   ONにしたい時: VAD=1 bin/rec-stop.sh
VAD="${VAD:-0}"
VAD_ARGS=()
if [ "$VAD" = "1" ] && [ -f "$VAD_MODEL" ]; then
  VAD_ARGS=(--vad --vad-model "$VAD_MODEL")
  echo "VAD(無音スキップ): ON"
elif [ "$VAD" = "1" ]; then
  echo "VAD(無音スキップ): OFF（モデル未検出: ${VAD_MODEL}）"
else
  echo "VAD(無音スキップ): OFF"
fi

# ANSIエスケープ/改行コード除去の保険
strip_ansi() { sed -E $'s/\x1b\\[[0-9;?]*[A-Za-z]//g; s/\r//g'; }

# ファイルのピーク音量(dB)を返す（無ければ空）
peak_db() {
  ffmpeg -hide_banner -i "$1" -af volumedetect -f null - 2>&1 \
    | grep max_volume | sed -E 's/.*max_volume: *([-0-9.]+).*/\1/'
}
# ほぼ無音か（peak < -50dB）。無音なら0(true)を返す
is_silent() {
  local p; p=$(peak_db "$1")
  [ -z "$p" ] && return 0
  awk "BEGIN{exit !($p < -50)}"
}
# 前処理：リミッター(+adeclick)を掛けた 16k mono を生成
preprocess() { # in out
  ffmpeg -y -hide_banner -loglevel error -i "$1" -af "alimiter=limit=0.95${DECLICK_F}" -ac 1 -ar 16000 "$2"
}
# --- 初期プロンプト（語彙ヒント） ---
#   ★既定OFF★ 用語を並べた初期プロンプトを与えると、whisper が同じ一文を
#   延々と繰り返す暴走状態に入ることがある。実測では23分の会議で
#   543セグメント中540が同一文になり、内容がほぼ全て失われた。
#   （プロンプトなしなら同じ音声から178セグメント・2400字が取れた）
#   用語の統一は文字起こし側ではなく要約側で行う方針（data/terms.tsv）に
#   変えたので、ここで無理に効かせる必要はない。
#   使いたい時: WPROMPT=1 bin/rec-stop.sh
WPROMPT="${WPROMPT:-0}"
# lib/build-whisper-prompt.sh が $VN_USER_DATA に書く。無ければ以前の置き場所（data/）のものを使う
PROMPT_FILE="${VN_USER_DATA:-${VN_CONFIG_DIR:-$HOME/.config/voice-notes}}/whisper-prompt.txt"
[ -s "$PROMPT_FILE" ] || [ ! -s "$DATA/whisper-prompt.txt" ] || PROMPT_FILE="$DATA/whisper-prompt.txt"
if [ "$WPROMPT" = "1" ] && [ -x "$LIB/build-whisper-prompt.sh" ]; then
  "$LIB/build-whisper-prompt.sh" >/dev/null || echo "⚠ 語彙プロンプトの生成に失敗（既存のものを使います）"
fi
WPROMPT_ARGS=()
if [ "$WPROMPT" = "1" ] && [ -s "$PROMPT_FILE" ]; then
  WPROMPT_ARGS=(--prompt "$(cat "$PROMPT_FILE")")
  echo "初期プロンプト(語彙ヒント): 使用"
else
  echo "初期プロンプト(語彙ヒント): 不使用（whisperの暴走を避けるため既定OFF）"
fi

# --- 文字起こしのプログラム（config.sh の ASR_ENGINE）---
#   apple … bin/speech-ja（lib/speech-ja.swift）。無いか、ソースより古ければ作り直す。
#           speech-ja は whisper-cli の -oj と同じ形の JSON を書くので、後段（jq 以降）は共通。
#           作れない・動かないときは、whisper-cli が入っていれば whisper に切り替える。
#           入っていなければ通知してこの録音の処理を止める（録音ファイルは残すので、直してから処理し直せる）。
#           whisper はインストーラが入れない（macOS 26 以降の音声認識だけを前提にする）。
ASR_FAIL_MSG="文字起こしに失敗しました。voice-notes doctor で確認してください（録音は残っています）"
asr_give_up() { # 理由
  echo "⚠ ${1}。whisper-cli も無いため、この録音の処理を止めます（macOS 26 以降が必要。録音ファイルは残っています: ${ARG}）"
  echo "   処理し直すとき: bin/process-audio.sh $ARG"
  notify "$ASR_FAIL_MSG"
  exit 1
}
ASR_BIN="${ASR_BIN:-$ROOT/bin/speech-ja}"
ASR_SRC="$LIB/speech-ja.swift"
if [ "$ASR_ENGINE" = "apple" ] && { [ ! -x "$ASR_BIN" ] || [ "$ASR_SRC" -nt "$ASR_BIN" ]; }; then
  echo "🔨 音声認識プログラムをビルド中…"
  if swiftc -O -parse-as-library -o "$ASR_BIN.tmp" "$ASR_SRC" >/tmp/rec-asr-build.log 2>&1 && mv "$ASR_BIN.tmp" "$ASR_BIN"; then
    echo "   完了: $ASR_BIN"
  else
    rm -f "$ASR_BIN.tmp"
    if command -v whisper-cli >/dev/null 2>&1; then
      echo "⚠ ビルドに失敗しました（/tmp/rec-asr-build.log）。whisper で文字起こしします"
      ASR_ENGINE=whisper
    else
      asr_give_up "音声認識プログラムのビルドに失敗しました（/tmp/rec-asr-build.log）"
    fi
  fi
fi
case "$ASR_ENGINE" in
  apple) echo "文字起こし: Apple の音声認識（speech-ja）、言語 $ASR_LANG" ;;
  *)     ASR_ENGINE=whisper; echo "文字起こし: whisper.cpp、言語 $ASR_LANG"
         if ! command -v whisper-cli >/dev/null 2>&1; then
           echo "⚠ ASR_ENGINE=whisper ですが whisper-cli が見つかりません（ASR_ENGINE=apple に戻すか、whisper-cpp を入れてください）"
           notify "$ASR_FAIL_MSG"
           exit 1
         fi ;;
esac

# 文字起こし→JSON（<prefix>.json を生成）。形は whisper-cli の -oj と同じ。
#   whisper: -mc は既定(-1=文脈保持)。無音幻聴はVADで抑えるため -mc 0 は使わない。
#   apple:   失敗したら（音声サービスに届かない等）そのトラックだけ whisper で取り直す（whisper-cli があるときだけ）。
transcribe_json() { # wav prefix
  if [ "$ASR_ENGINE" = "apple" ]; then
    if "$ASR_BIN" "$1" "$2.json" 2>/tmp/rec-asr.log; then
      tail -1 /tmp/rec-asr.log | sed 's/^/  /'
      return 0
    fi
    if ! command -v whisper-cli >/dev/null 2>&1; then
      asr_give_up "Apple の音声認識に失敗しました: $(tail -1 /tmp/rec-asr.log)"
    fi
    echo "  ⚠ Apple の音声認識に失敗したため whisper で取り直します: $(tail -1 /tmp/rec-asr.log)"
  fi
  whisper-cli -m "$WHISPER_MODEL" -l "$ASR_LANG" -f "$1" -oj -of "$2" "${VAD_ARGS[@]}" "${WPROMPT_ARGS[@]}" \
    --no-speech-thold 0.6 --logprob-thold -1.0 --entropy-thold 2.4 >/dev/null 2>&1
}

MICF="${ARG}_mic.wav"; SYSF="${ARG}_sys.wav"
TRANSCRIPT=""

if [ -f "$MICF" ] || [ -f "$SYSF" ]; then
  # === 話者別（Lv1）: mic=自分 / sys=相手 を別々に文字起こしして時系列統合 ===
  SEG=/tmp/rec-seg.tsv; : > "$SEG"
  # トラックごとの結果。無音で飛ばしたトラックに前回の中身が残らないよう、先に空にする。
  : > /tmp/rec-seg-mic.tsv; : > /tmp/rec-seg-sys.tsv
  USED=0
  SILENT_mic=0; SILENT_sys=0   # 無音で飛ばしたトラック（mic 側の話者分離を掛けるかの判断に使う）

  # 1ファイル分を処理して /tmp/rec-seg-<キー>.tsv に
  # 「開始(ms)<TAB>話者<TAB>text<TAB>終了(ms)」を書く（終了は漏れ込みの判定で使う）
  process_one() { # 話者ラベル キー ファイル
    local SPK="$1" KEY="$2" F="$3"
    [ -f "$F" ] || { echo "・$SPK: 録音ファイルが無いので飛ばす（マイクなしで録音したとき等）"; return 0; }
    if is_silent "$F"; then echo "・$SPK: ほぼ無音のためスキップ"; eval "SILENT_$KEY=1"; return 0; fi
    echo "・$SPK: 文字起こし中…"
    local CLEAN="/tmp/rec-clean-$KEY.wav" PFX="/tmp/rec-tr-$KEY"
    preprocess "$F" "$CLEAN"
    transcribe_json "$CLEAN" "$PFX"
    # 同じ文が連続するのは無音部で whisper が空回りした跡。トラック単位で畳む。
    #   統合後だと相手の発言が間に挟まって「連続」でなくなり畳めないので、
    #   時系列に混ぜる前のここで落とす。句読点・空白の違いは無視して比較する。
    jq -r --arg spk "$SPK" \
      '.transcription[] | "\(.offsets.from)\t\($spk)\t\(.text|gsub("^\\s+|\\s+$";""))\t\(.offsets.to)"' \
      "$PFX.json" \
      | awk -F'\t' 'NF>=3 && $3!=""' \
      | awk -F'\t' '{ k=$3; gsub(/[ 　、。,.!?！？]/,"",k); if (k!=prev) print; prev=k }' \
      > "/tmp/rec-seg-$KEY.tsv"
    local RAW KEPT
    RAW=$(jq '.transcription|length' "$PFX.json")
    KEPT=$(wc -l < "/tmp/rec-seg-$KEY.tsv" | tr -d ' ')
    if [ "$RAW" -gt 20 ] && [ "$KEPT" -lt $((RAW / 3)) ]; then
      # 全角文字の直前の変数は ${} で閉じる（${RAW}→ だと変数名が壊れる）
      echo "  ⚠ $SPK: ${RAW}→${KEPT} セグメント。同じ文の繰り返しが多く、whisperが暴走した可能性があります"
    fi
    USED=1
  }

  process_one "自分" "mic" "$MICF"
  process_one "相手" "sys" "$SYSF"

  if [ "$USED" -eq 0 ]; then
    echo "⚠ 両方ともほぼ無音のため文字起こしをスキップしました"
    osascript -e 'display notification "録音がほぼ無音でした（スキップ）" with title "🎙 録音メモ"' 2>/dev/null || true
    exit 0
  fi

  # --- 相手の声の漏れ込みを「自分」から落とす（lib/dedup-bleed.py）---
  #   スピーカーで聞いていると相手の声がマイクにも入り、同じ発言が「自分」としても
  #   文字起こしされる（実測で「自分」の行の76%がこの重複だった）。
  #   掛けるのはスピーカーで聞いていた録音だけ。ヘッドホンでは漏れないので、
  #   相手の言葉を復唱した自分の発言を誤って落とす危険だけが残るため。
  #   出力デバイスは rec-start.sh が <BASE>_out.txt に残している。無ければ掛けない。
  #   出力に関係なく掛けたい時: BLEED_DEDUP=1 bin/process-audio.sh <BASE>（0 で常に掛けない）
  OUT_NAME=$(head -1 "${ARG}_out.txt" 2>/dev/null || true)
  case "$BLEED_DEDUP" in
    1) DO_DEDUP=1 ;;
    0) DO_DEDUP=0 ;;
    *) DO_DEDUP=0
       if [ -n "$OUT_NAME" ] && printf '%s' "$OUT_NAME" | grep -Eq "$BLEED_OUTPUTS"; then DO_DEDUP=1; fi ;;
  esac
  if [ "$DO_DEDUP" != "1" ]; then
    echo "漏れ込みの除去: 掛けない（出力: ${OUT_NAME:-不明}）"
  elif [ -s /tmp/rec-seg-mic.tsv ] && [ -s /tmp/rec-seg-sys.tsv ]; then
    if "$LIB/dedup-bleed.py" --stats /tmp/rec-seg-mic.tsv /tmp/rec-seg-sys.tsv > /tmp/rec-seg-mic.kept.tsv; then
      mv /tmp/rec-seg-mic.kept.tsv /tmp/rec-seg-mic.tsv
    else
      echo "⚠ 漏れ込みの除去に失敗したため、除去せずに続行します"
    fi
  fi
  # --- 相手側を声で分ける（lib/diarize.py、DIARIZE=1 のとき）---
  #   相手の音声に pyannote をかけ、各セグメントを「相手A」「相手B」…に書き換える。
  #   漏れ込み除去は時間と本文で比べるので、話者欄が「相手A」に変わっても影響しない。
  #   失敗したら「相手」のまま続ける。
  if [ "$DIARIZE" = "1" ] && [ -s /tmp/rec-seg-sys.tsv ]; then
    DIAR_WAV=/tmp/rec-clean-sys.wav; [ -f "$DIAR_WAV" ] || DIAR_WAV="$SYSF"
    if [ ! -x "$DIARIZE_PY" ]; then
      echo "⚠ 話者分離: pyannote の Python が無いため飛ばします（bin/setup-diarize.sh で用意できます）"
    elif "$DIARIZE_PY" "$LIB/diarize.py" --stats --device "$DIARIZE_DEVICE" \
           --save "$SPEAKERS_DIR/$REC_ID.json" "$DIAR_WAV" /tmp/rec-seg-sys.tsv \
           > /tmp/rec-seg-sys.labeled.tsv 2>/tmp/rec-diarize.log; then
      mv /tmp/rec-seg-sys.labeled.tsv /tmp/rec-seg-sys.tsv
      grep -E '^話者分離' /tmp/rec-diarize.log || true
    else
      echo "⚠ 話者分離に失敗したため「相手」のまま続けます: $(grep -E '^diarize:' /tmp/rec-diarize.log | tail -1)"
    fi
  elif [ "$DIARIZE" = "1" ]; then
    echo "話者分離: 掛けない（相手の声が無い）"
  else
    echo "話者分離: 掛けない（DIARIZE=0）"
  fi
  # --- mic 側も声で分ける（対面の会議。DIARIZE_MIC=auto|1|0）---
  #   対面の会議では同席者の声も全部 mic に入り、sys は無音になるので、文字起こしが全部「自分」になる。
  #   そこで sys が無音で飛ばされたか、sys の文字起こしがほぼ無い（mic の 5% 未満。11/19 の対面会議は
  #   sys のピークが -31dB で無音ガードを通り、「あ」1 セグメントだけ出た）ときは mic にも pyannote をかけ、
  #   「話者A」「話者B」…に分ける（sys 側の「相手A」と区別するため接頭語を変える）。
  #   自分の声を覚えさせてあれば（bin/diarize-mic.sh → bin/name-speakers.sh … 話者A=自分）、
  #   一致した話者は「自分」になる。1 人しか見つからなければ「自分」のまま。
  #   Teams の会議（sys に声がある）では掛けない。mic は自分だけで、漏れ込みは dedup-bleed.py が落とすから。
  #   話者ファイルは sys 側と別名（<録音ID>.mic.json）にして、両方掛けたときも上書きしない。
  case "$DIARIZE_MIC" in
    1) DO_MIC=1 ;;
    0) DO_MIC=0 ;;
    *) DO_MIC=0
       MIC_CHARS=$(cut -f3 /tmp/rec-seg-mic.tsv | tr -d '[:space:]' | wc -m | tr -d ' ')
       SYS_CHARS=$(cut -f3 /tmp/rec-seg-sys.tsv | tr -d '[:space:]' | wc -m | tr -d ' ')
       if [ "$SILENT_sys" = 1 ] || [ ! -s /tmp/rec-seg-sys.tsv ] || [ $((SYS_CHARS * 20)) -lt "$MIC_CHARS" ]; then
         DO_MIC=1; echo "話者分離(mic): 相手の声が sys にほぼ無い（sys ${SYS_CHARS}字 / mic ${MIC_CHARS}字）ため、対面の会議として mic を分けます"
       fi ;;
  esac
  if [ "$DIARIZE" != "1" ] || [ ! -s /tmp/rec-seg-mic.tsv ]; then
    DO_MIC=0
  fi
  if [ "$DO_MIC" = "1" ]; then
    DIAR_WAV=/tmp/rec-clean-mic.wav; [ -f "$DIAR_WAV" ] || DIAR_WAV="$MICF"
    if [ ! -x "$DIARIZE_PY" ]; then
      echo "⚠ 話者分離(mic): pyannote の Python が無いため飛ばします（bin/setup-diarize.sh で用意できます）"
    elif "$DIARIZE_PY" "$LIB/diarize.py" --stats --label 話者 --device "$DIARIZE_DEVICE" \
           --save "$SPEAKERS_DIR/$REC_ID.mic.json" "$DIAR_WAV" /tmp/rec-seg-mic.tsv \
           > /tmp/rec-seg-mic.labeled.tsv 2>/tmp/rec-diarize-mic.log; then
      mv /tmp/rec-seg-mic.labeled.tsv /tmp/rec-seg-mic.tsv
      grep -E '^話者分離' /tmp/rec-diarize-mic.log | sed 's/^話者分離/話者分離(mic)/' || true
    else
      echo "⚠ 話者分離(mic)に失敗したため「自分」のまま続けます: $(grep -E '^diarize:' /tmp/rec-diarize-mic.log | tail -1)"
    fi
  elif [ "$DIARIZE" = "1" ] && [ "$DIARIZE_MIC" != "0" ]; then
    echo "話者分離(mic): 掛けない（相手の声は sys にある。対面の会議で sys が無音なら自動で掛ける。強制は DIARIZE_MIC=1）"
  fi
  cat /tmp/rec-seg-mic.tsv /tmp/rec-seg-sys.tsv > "$SEG"

  # 時系列に統合し、連続する同一話者はまとめて [mm:ss 話者] text 形式に
  TRANSCRIPT=$(sort -n -k1,1 -t$'\t' "$SEG" | awk -F'\t' '
    function ts(ms,  s){ s=int(ms/1000); return sprintf("%02d:%02d", int(s/60), s%60) }
    {
      spk=$2; txt=$3;
      if (spk==prev) { buf=buf txt }
      else {
        if (prev!="") printf("[%s %s] %s\n", ptime, prev, buf);
        prev=spk; ptime=ts($1); buf=txt
      }
    }
    END{ if (prev!="") printf("[%s %s] %s\n", ptime, prev, buf) }
  ' | strip_ansi)
else
  # === 後方互換：単一WAV（話者ラベルなし）===
  if [ "$ADECLICK" = "1" ]; then
    WAV="${ARG%.wav}_clean.wav"
    ffmpeg -y -hide_banner -loglevel error -i "$ARG" -af "adeclick" "$WAV"
  else
    WAV="$ARG"
  fi
  if is_silent "$WAV"; then
    echo "⚠ ほぼ無音のため文字起こしをスキップしました"
    osascript -e 'display notification "録音がほぼ無音でした（スキップ）" with title "🎙 録音メモ"' 2>/dev/null || true
    exit 0
  fi
  # 単一 WAV（話者別になる前の古い録音）は whisper だけで処理している
  if ! command -v whisper-cli >/dev/null 2>&1; then
    echo "⚠ 単一 WAV の録音の文字起こしには whisper-cli が要ります（録音ファイルは残っています: ${ARG}）"
    notify "$ASR_FAIL_MSG"
    exit 1
  fi
  whisper-cli -m "$WHISPER_MODEL" -l "$ASR_LANG" -f "$WAV" -otxt -of /tmp/transcript "${VAD_ARGS[@]}" "${WPROMPT_ARGS[@]}" \
    --no-speech-thold 0.6 --logprob-thold -1.0 --entropy-thold 2.4
  TRANSCRIPT=$(cat /tmp/transcript.txt | strip_ansi)
fi

# --- 補正: 反復ループの圧縮・幻聴の除去・用語の置換 ---
#   辞書は data/noise.tsv。ここで直しておくと、ノートに残る全文文字起こしも
#   要約も両方が補正済みになる。幻聴の定型句を見つけたら辞書に足す運用。
#   候補探し: bin/suggest-corrections.sh
if [ -x "$LIB/fix-transcript.py" ]; then
  FIXED=$(printf '%s\n' "$TRANSCRIPT" | "$LIB/fix-transcript.py" --stats 2>/tmp/rec-fix.log) || FIXED=""
  if [ -n "$FIXED" ]; then
    TRANSCRIPT="$FIXED"
    cat /tmp/rec-fix.log
  else
    echo "⚠ 文字起こしの補正に失敗したため未補正のまま続行します"
  fi
fi

echo "----- 文字起こし -----"
printf '%s\n' "$TRANSCRIPT"
echo "----------------------"

# --- 画面のスクショ（lib/rec-shots.sh が録音中に <BASE>_shots/ に残したもの）---
#   録音中に ⌘⇧3/4 で撮った macOS 標準のスクショも取り込み（lib/collect-shots.sh）、
#   1 枚ずつ中身を LLM に書き出させる（lib/describe-shots.py）。結果は /tmp/rec-shots.tsv
#   「秒<TAB>種類<TAB>ファイル名<TAB>説明」。説明は <BASE>_shots/desc.tsv に溜まるので処理し直しは速い。
#   要約には [mm:ss 画面] の行として文字起こしに差し込んで渡し、ノートには画像を埋め込む。
#   文字起こしノートの本文（``` の中）には混ぜない。生の記録のまま残す。
REC_END=0
for f in "$MICF" "$SYSF" "$ARG"; do
  [ -f "$f" ] || continue
  m=$(stat -f %m "$f" 2>/dev/null || echo 0)       # エポック秒
  [ "$m" -gt "$REC_END" ] 2>/dev/null && REC_END=$m  # 遅いほうを採用
done
SHOTS_DIR="${ARG}_shots"
SHOT_TSV=/tmp/rec-shots.tsv; : > "$SHOT_TSV"
#   スクショが ON だった録音（<BASE>_shots/ がある）だけを扱う。OFF の録音で ⌘⇧3/4 を押していても拾わない。
#   内容の説明（SHOT_DESCRIBE=1）は既定では行わず、画像と時刻だけをノートに埋め込む。
if [ -d "$SHOTS_DIR" ] && [[ "$REC_ID" =~ ^[0-9]{8}-[0-9]{6}$ ]]; then
  n_user=$("$LIB/collect-shots.sh" "$ARG" "$REC_END" 2>/tmp/rec-shots-collect.log) || n_user=0
  [ "${n_user:-0}" -gt 0 ] && { echo "画面: 自分で撮ったスクショを ${n_user} 枚取り込んだ"; cat /tmp/rec-shots-collect.log; }
  HAS_SHOTS=0; for f in "$SHOTS_DIR"/*.png "$SHOTS_DIR"/*.jpg; do [ -f "$f" ] && { HAS_SHOTS=1; break; }; done
  if [ "$HAS_SHOTS" -eq 0 ]; then
    echo "画面: スクショなし"
  elif [ "$SHOT_DESCRIBE" = "1" ]; then
    if "$LIB/describe-shots.py" --stats "$SHOTS_DIR" > "$SHOT_TSV" 2>/tmp/rec-shots-desc.log; then
      cat /tmp/rec-shots-desc.log
    else
      echo "⚠ 画面の説明に失敗したため、画像だけをノートに入れます（/tmp/rec-shots-desc.log）"
      "$LIB/describe-shots.py" --no-llm "$SHOTS_DIR" > "$SHOT_TSV" 2>/dev/null || : > "$SHOT_TSV"
    fi
  else
    "$LIB/describe-shots.py" --no-llm "$SHOTS_DIR" > "$SHOT_TSV" 2>/dev/null || : > "$SHOT_TSV"
    echo "画面: $(grep -c . "$SHOT_TSV" || true) 枚（内容の説明は SHOT_DESCRIBE=0 のため省略。画像だけをノートに入れる）"
  fi
fi
# 要約に渡す本文。画面の説明がある時刻の位置に [mm:ss 画面] 説明 を差し込む（「資料なし」の画面は入れない）
SUM_INPUT="$TRANSCRIPT"
if [ -s "$SHOT_TSV" ]; then
  SUM_INPUT=$(printf '%s\n' "$TRANSCRIPT" | SHOT_TSV="$SHOT_TSV" python3 -c '
import os, re, sys
rows = []
for ln in open(os.environ["SHOT_TSV"], encoding="utf-8"):
    f = ln.rstrip("\n").split("\t")
    if len(f) < 4 or not f[3] or f[3] == "資料なし":
        continue
    rows.append((int(f[0]), f[3]))
rows.sort()
ts = re.compile(r"^\[(\d+):(\d+) ")
out = []
for line in sys.stdin.read().split("\n"):
    m = ts.match(line)
    if m:
        t = int(m.group(1)) * 60 + int(m.group(2))
        while rows and rows[0][0] <= t:
            s, d = rows.pop(0)
            out.append("[%02d:%02d 画面] %s" % (s // 60, s % 60, d))
    out.append(line)
for s, d in rows:
    out.append("[%02d:%02d 画面] %s" % (s // 60, s % 60, d))
sys.stdout.write("\n".join(out))
') || SUM_INPUT="$TRANSCRIPT"
  n_screen=$(printf '%s\n' "$SUM_INPUT" | grep -c ' 画面\] ' || true)
  [ "${n_screen:-0}" -gt 0 ] && echo "画面: ${n_screen} 枚ぶんの説明を要約の入力に差し込んだ"
fi

# 2) 要約（lib/summarize.py。SUM_PROVIDER の LLM に HTTP API で頼む＝制御文字が混入しない）
# プロンプト本文は要約テンプレート（SUM_TEMPLATE。data/templates/ か $VN_USER_DATA/templates/）にある。
# summarize.py が「テンプレートの節が揃っているか」「文末が途切れていないか」を検証し、
# 駄目なら自動で作り直す。コンテキスト長も文字起こしの長さに応じて自動で決まる。
#   set -e があるので、失敗しても下の空チェックに落ちるよう || true を付ける
#   見出しに使うタイトルは summarize.py が会話内容から作り、別ファイルに書き出す。
TITLE_FILE=/tmp/rec-title.txt; : > "$TITLE_FILE"
SUMMARY=$(printf '%s\n' "$SUM_INPUT" | "$LIB/summarize.py" --stats --title-file "$TITLE_FILE" | strip_ansi) || true
if [ -z "$SUMMARY" ]; then
  echo "⚠ 要約の生成に失敗しました（SUM_PROVIDER=${SUM_PROVIDER:-ollama} に届くか、voice-notes doctor で確認してください）"
  SUMMARY="（要約の生成に失敗しました）"
else
  # 2b) 推敲（POLISH=off|api|claude-cli。claude-cli は Claude Code の /yomiyasu をヘッドレスで呼ぶ）
  #   ローカル LLM の文体（回りくどい受け身・名詞化・比喩）を読みやすい日本語に整える。
  #   ※ api / claude-cli では要約の本文だけを外部の API に送る。音声と文字起こしは送らない。
  #   polish-summary.py は、推敲しない設定・失敗・時間切れ・推敲後の検証に落ちた
  #   いずれの場合も推敲前の要約をそのまま返すので、ここで要約が消えることはない。
  POLISHED=$(printf '%s\n' "$SUMMARY" | "$LIB/polish-summary.py" --stats | strip_ansi) || true
  [ -n "$POLISHED" ] && SUMMARY="$POLISHED"
fi
# タイトルが取れなければ従来どおり「録音メモ」にフォールバック
TITLE=$(head -1 "$TITLE_FILE" 2>/dev/null | strip_ansi | tr -d '\n' || true)
[ -z "$TITLE" ] && TITLE="録音メモ"
# 録音開始時に Teams から取れた会議名（rec-start.sh が <BASE>_title.txt に残す）があれば、
# 要約から作ったタイトルより優先する。人が付けた名前のほうが、後から探すときの手がかりになる。
# ファイル名に使えない文字は、下の TR_NAME を作るところで _ に置き換わる。
MEETING=$(head -1 "${ARG}_title.txt" 2>/dev/null | tr -d '\r\n' || true)
if [ -n "$MEETING" ]; then
  echo "会議名: ${MEETING}（要約から作ったタイトル「${TITLE}」より優先）"
  TITLE="$MEETING"
fi

# --- 見出しに使う「開始〜終了」時刻を求める ---
#   開始: 録音ファイル名($REC_DIR/YYYYmmdd-HHMMSS)から
#   終了: 録音ファイルの更新時刻（＝録音プロセスが書き終えた時刻）
#   ffmpeg で録った古い録音は、音声長が実経過より1割強短い（avfoundationの取りこぼし）ため使わない。
#   録音ファイル自体は後から書き換わらないので、後日まとめ直しても正しい。
#   ファイル名が想定外なら、従来どおり処理時刻の単一表記にフォールバックする。
TIME_RANGE="$TIME"
if [[ "$REC_ID" =~ ^[0-9]{8}-[0-9]{6}$ ]]; then
  START=$(date -j -f "%Y%m%d-%H%M%S" "$REC_ID" "+%H:%M" 2>/dev/null || true)
  LAST="$REC_END"      # 録音ファイルの更新時刻（上の「画面のスクショ」で求めた）
  if [ -n "$START" ] && [ "$LAST" -gt 0 ]; then
    END=$(date -r "$LAST" "+%H:%M" 2>/dev/null || true)
    # ノートは開始日側にあるので、終了が翌日なら「翌」を付けて区別できるようにする
    END_DATE=$(date -r "$LAST" "+%Y-%m-%d" 2>/dev/null || true)
    [ -n "$END_DATE" ] && [ "$END_DATE" != "$DATE" ] && END="翌${END}"
    # 〜 の直前は ${} で閉じる（${START}〜 だと変数名の切れ目が曖昧になり空になる）
    [ -n "$END" ] && TIME_RANGE="${START}〜${END}"
  fi
fi

# 開始時刻が取れなかった（ファイル名が想定外）ときは処理時刻をファイル名に使う（従来どおり）
START="${START:-$TIME}"

# 3) 文字起こしなどのノートのファイル名（2026-09-04_0901_タイトル）。決め方は lib/write-notes.sh にある
TR_NAME=$(TITLE="$TITLE" DATE="$DATE" START="$START" "$LIB/write-notes.sh" --name)

# 3b) タグを決める（lib/tags.py）
#   あとで同じ案件・同じ話題の録音をまとめて引けるよう、文字起こしノートの
#   フロントマターにタグを付ける。付けるのは辞書（data/tags.tsv）にあるタグだけで、
#   要約とタイトルから選ぶ（生の文字起こしは誤認識が多いので見ない）。
#   tags.py が失敗しても TAG_BASE だけは付けて、ノートの書き出しは止めない。
TAGS=$(printf '%s\n' "$SUMMARY" | "$LIB/tags.py" --pick --stats --title "$TITLE" --source "$TR_NAME" | strip_ansi) || true
[ -z "$TAGS" ] && TAGS="$TAG_BASE"
echo "タグ: $(printf '%s' "$TAGS" | tr '\n' ' ')"

# 3)〜4) ノートの書き出し（全文文字起こし・画面のスクショ・要約）と完了の通知は lib/write-notes.sh。
#   書き出し先と形は OUTPUT_TARGET（obsidian|folder）× OUTPUT_LAYOUT（daily|meeting）× OUTPUT_TRANSCRIPT（1|0）で決まる。
#   書いたノートのパスは $VN_CONFIG_DIR/last-note に残る（メニューの「最後のノートを開く」用）。
export TITLE TIME_RANGE DATE START SUMMARY TRANSCRIPT TAGS REC_ID SHOT_TSV SHOTS_DIR
"$LIB/write-notes.sh"
