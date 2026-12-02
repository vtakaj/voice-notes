#!/bin/bash
# ノート（要約・全文文字起こし・画面のスクショ）を書き出す。bin/process-audio.sh が最後に呼ぶ。
#
# 入力は環境変数（process-audio.sh が export する）:
#   TITLE TIME_RANGE DATE START SUMMARY TRANSCRIPT TAGS REC_ID SHOT_TSV SHOTS_DIR
# 書き出し方は config.sh の次の変数で決まる（docs/distribution-design.md の 4）:
#   OUTPUT_LAYOUT=daily    … $VAULT/$NOTES_DAILY_DIR/YYYY-MM-DD.md に「## 🎙️ タイトル 時刻」の節を追記する（既定）
#   OUTPUT_LAYOUT=meeting  … $VAULT/$NOTES_MEETING_DIR/YYYY-MM-DD_HHMM_タイトル.md を会議ごとに作る
#                            （フロントマターに date・time・title・tags、# タイトル、要約、文字起こしへのリンク）。
#                            同名のファイルがあれば上書きせず _2、_3 … を付ける（文字起こしも同じ名前にそろえる）
#   OUTPUT_TARGET=obsidian … リンクは [[名前]]、画像は ![[vault 内のパス]]（既定）
#   OUTPUT_TARGET=folder   … リンクは [名前](相対パス)、画像は ![](相対パス)。Obsidian 以外のエディタ向け
#   OUTPUT_TRANSCRIPT=1    … 全文文字起こしを $VAULT/$NOTES_TRANSCRIPT_DIR/ に別ファイルで残す（既定）
#                     0    … 残さない。画面のスクショは要約のノートに入れる
# 標準出力に「文字起こし: パス」と「追記完了: パス」を出し、書いたノートのパスを
# $VN_CONFIG_DIR/last-note に残す（bin/open-note.sh とメニューの「最後のノートを開く」が読む）。
#
#   lib/write-notes.sh --name   ノートのファイル名（拡張子なし。YYYY-MM-DD_HHMM_タイトル）だけを出す
#                               （process-audio.sh が tags.py の --source に渡すのに使う）
set -e
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

# config.sh に無い（古い）ときの既定。値は config.sh と同じ。
OUTPUT_TARGET="${OUTPUT_TARGET:-obsidian}"
OUTPUT_LAYOUT="${OUTPUT_LAYOUT:-daily}"
OUTPUT_TRANSCRIPT="${OUTPUT_TRANSCRIPT:-1}"
NOTES_DAILY_DIR="${NOTES_DAILY_DIR:-daily_notes}"
NOTES_MEETING_DIR="${NOTES_MEETING_DIR:-meetings}"
NOTES_TRANSCRIPT_DIR="${NOTES_TRANSCRIPT_DIR:-transcripts}"
VN_CONFIG_DIR="${VN_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/voice-notes}"
DATE="${DATE:-$(date +%Y-%m-%d)}"
START="${START:-$(date +%H:%M)}"
TIME_RANGE="${TIME_RANGE:-$START}"
TITLE="${TITLE:-録音メモ}"

# ファイル名: 2026-09-04_0901_タイトル （Obsidianで使えない文字は _ に置換）
note_name() {
  TITLE="$TITLE" DATE="$DATE" START="$START" python3 -c '
import os, re
e = os.environ
t = re.sub(r"[\[\]#^|\\/:*?\"<>]", "_", e["TITLE"]).strip() or "録音メモ"
hhmm = e["START"].replace(":", "")
print("_".join([e["DATE"], hhmm, t]))'
}

if [ "$1" = "--name" ]; then
  note_name
  exit 0
fi

if [ -z "$VAULT" ]; then
  echo "⚠ ノートの保存先（VAULT）が設定されていません。voice-notes setup で設定してください" >&2
  exit 1
fi
case "$OUTPUT_TARGET" in
  obsidian|folder) ;;
  *) echo "⚠ OUTPUT_TARGET=${OUTPUT_TARGET} は使えません（obsidian か folder）。obsidian として書きます"; OUTPUT_TARGET=obsidian ;;
esac
case "$OUTPUT_LAYOUT" in
  daily|meeting) ;;
  *) echo "⚠ OUTPUT_LAYOUT=${OUTPUT_LAYOUT} は使えません（daily か meeting）。daily として書きます"; OUTPUT_LAYOUT=daily ;;
esac
[ "$OUTPUT_TRANSCRIPT" = "0" ] || OUTPUT_TRANSCRIPT=1

# from_dir から target への相対パス。Markdown のリンク先で切れる文字（空白・括弧）と % だけを %xx にする。
# 日本語はそのまま残す（多くのエディタがそのまま開ける。エンコードすると読めなくなる）。
rel_link() { # from_dir target
  python3 -c '
import os, sys
p = os.path.relpath(sys.argv[2], sys.argv[1])
for a, b in (("%", "%25"), (" ", "%20"), ("(", "%28"), (")", "%29")):
    p = p.replace(a, b)
print(p)' "$1" "$2"
}
# vault からのパス（.md を落とす）。Obsidian のパス付きリンク [[フォルダ/名前]] に使う。
vault_path() { local p="${1#"$VAULT"/}"; printf '%s' "${p%.md}"; }
# YAML の "…" で囲んだ値。中の \ と " はエスケープする（タイトルに : や # があっても壊れない）
yaml_str() { local s="${1//\\/\\\\}"; s="${s//\"/\\\"}"; printf '"%s"' "$s"; }

NAME=$(note_name)
TR_DIR="$VAULT/$NOTES_TRANSCRIPT_DIR"
if [ "$OUTPUT_LAYOUT" = "meeting" ]; then
  NOTE_DIR="$VAULT/$NOTES_MEETING_DIR"
  # 処理し直したときや、同じ時刻・同じ名前の会議が重なったときは _2、_3 … を付けて別に作る（上書きしない）
  BASE_NAME="$NAME"; k=1
  while [ -e "$NOTE_DIR/$NAME.md" ]; do k=$((k + 1)); NAME="${BASE_NAME}_$k"; done
  NOTE="$NOTE_DIR/$NAME.md"
else
  NOTE_DIR="$VAULT/$NOTES_DAILY_DIR"; NOTE="$NOTE_DIR/$DATE.md"
fi
TR_FILE="$TR_DIR/$NAME.md"

# 要約のノート → 文字起こし（TR_LINK）と、文字起こし → 要約のノート（BACK_LINK）のリンク。
#   obsidian の daily は従来どおり名前だけ（[[名前]]、[[日付]]）。meeting は会議ファイルと文字起こしが
#   同じ名前になるので、vault からのパスで書いて取り違えを防ぐ（[[transcripts/名前]]）。
#   folder は書き出し先からの相対パス（[名前](../transcripts/名前.md)）。
if [ "$OUTPUT_TARGET" = "folder" ]; then
  TR_LINK="[$NAME]($(rel_link "$NOTE_DIR" "$TR_FILE"))"
  if [ "$OUTPUT_LAYOUT" = "meeting" ]; then BACK_LINK="[$NAME]($(rel_link "$TR_DIR" "$NOTE"))"
  else BACK_LINK="[$DATE]($(rel_link "$TR_DIR" "$NOTE"))"; fi
elif [ "$OUTPUT_LAYOUT" = "meeting" ]; then
  TR_LINK="[[$(vault_path "$TR_FILE")]]"
  BACK_LINK="[[$(vault_path "$NOTE")]]"
else
  TR_LINK="[[$NAME]]"
  BACK_LINK="[[$DATE]]"
fi

# 3c) 画面のスクショを vault に置き、埋め込む節（SECTION）を作る
#   置き場所は SHOTS_VAULT_DIR/<録音ID>/（attachmentFolderPath=./media の下）。
#   埋め込む先は文字起こしノートの末尾（OUTPUT_TRANSCRIPT=0 なら要約のノート）。
#   説明を付けたとき（SHOT_DESCRIBE=1）、自動で撮ったもので「資料なし」（参加者の映像だけ）と判定された画面は載せない。
#   自分で撮ったもの（手動・⌘⇧3/4）は判定に関わらず載せる。説明が無いときは全部を時刻だけで載せる。
if [ "$OUTPUT_TRANSCRIPT" = "1" ]; then
  SHOT_HOST_DIR="$TR_DIR"; SHOT_H="###"
else
  # 要約の節（### 概要 など）と並ぶよう、1 段下げる
  SHOT_HOST_DIR="$NOTE_DIR"; SHOT_H="####"
fi
N_SHOTS=0
SECTION=""
if [ -n "$SHOT_TSV" ] && [ -s "$SHOT_TSV" ]; then
  SHOT_VAULT="${SHOTS_VAULT_DIR:-$VAULT/media/voice-notes}/$REC_ID"
  SHOT_REL="${SHOT_VAULT#"$VAULT"/}"      # ノートに書く vault 内の相対パス
  while IFS=$'\t' read -r sec kind name desc; do
    [ -n "$name" ] || continue
    if [ "$kind" = "auto" ] && [ "$desc" = "資料なし" ]; then continue; fi
    mkdir -p "$SHOT_VAULT"
    cp -p "$SHOTS_DIR/$name" "$SHOT_VAULT/$name" 2>/dev/null || continue
    N_SHOTS=$((N_SHOTS + 1))
    label=$(printf '%02d:%02d' $((sec / 60)) $((sec % 60)))
    case "$kind" in manual) label="${label}（手動）" ;; user) label="${label}（⌘⇧ で撮影）" ;; esac
    body=""
    if [ -n "$desc" ]; then
      body=$(grep -F "$name	" "$SHOTS_DIR/desc.tsv" 2>/dev/null | head -1 | cut -f2- | sed 's/\\n/\n/g')
      [ "$body" = "資料なし" ] && body="（資料なし）"
    fi
    if [ "$OUTPUT_TARGET" = "folder" ]; then embed="![]($(rel_link "$SHOT_HOST_DIR" "$SHOT_VAULT/$name"))"
    else embed="![[$SHOT_REL/$name]]"; fi
    SECTION="$SECTION
$SHOT_H $label
${body:+$body
}
$embed
"
  done < "$SHOT_TSV"
fi

# 3) 全文文字起こしは別ファイル（$NOTES_TRANSCRIPT_DIR/）に保存する
#   デイリーノートの8割が文字起こしで埋まって開きにくくなるため分離した。
#   vault 内に置くので Obsidian の全文検索は従来どおり効き、要約のノートからはリンクで辿れる。
if [ "$OUTPUT_TRANSCRIPT" = "1" ]; then
  mkdir -p "$TR_DIR"
  {
    if [ -n "$TAGS" ]; then
      echo "---"
      echo "tags:"
      printf '%s\n' "$TAGS" | sed 's/^/  - /'
      echo "---"
    fi
    echo "# $TITLE"
    echo ""
    echo "$BACK_LINK $TIME_RANGE の録音メモの全文文字起こし。"
    echo ""
    echo '```'
    echo "$TRANSCRIPT"
    echo '```'
  } > "$TR_FILE"
  echo "文字起こし: $TR_FILE"
  if [ "$N_SHOTS" -gt 0 ]; then
    { echo ""; echo "## 画面に出た資料"; printf '%s\n' "$SECTION"; } >> "$TR_FILE"
    echo "画面: ${N_SHOTS} 枚を $SHOT_VAULT に置き、文字起こしノートに埋め込んだ"
  fi
elif [ "$N_SHOTS" -gt 0 ]; then
  echo "画面: ${N_SHOTS} 枚を $SHOT_VAULT に置き、要約のノートに埋め込んだ（OUTPUT_TRANSCRIPT=0）"
fi

# 要約のノートの末尾（文字起こしへのリンク。文字起こしを残さないときは画面の節）
note_tail() {
  if [ "$OUTPUT_TRANSCRIPT" = "1" ]; then
    echo ""
    if [ "$N_SHOTS" -gt 0 ]; then echo "文字起こし: ${TR_LINK}（画面 ${N_SHOTS} 枚）"
    else echo "文字起こし: $TR_LINK"; fi
  elif [ "$N_SHOTS" -gt 0 ]; then
    echo ""
    echo "### 画面に出た資料"
    printf '%s\n' "$SECTION"
  fi
}

mkdir -p "$NOTE_DIR"
if [ "$OUTPUT_LAYOUT" = "meeting" ]; then
  # 4) 会議ごとに 1 ファイル。フロントマターの値はすべて "…" で囲む
  #   （13:00 だけだと YAML によっては数値と読まれる。タイトルの : や # で壊れないようにもする）
  {
    echo "---"
    echo "date: $(yaml_str "$DATE")"
    echo "time: $(yaml_str "$TIME_RANGE")"
    echo "title: $(yaml_str "$TITLE")"
    if [ -n "$TAGS" ]; then
      echo "tags:"
      printf '%s\n' "$TAGS" | while IFS= read -r tag; do echo "  - $(yaml_str "$tag")"; done
    fi
    echo "---"
    echo "# $TITLE"
    echo ""
    echo "$SUMMARY"
    note_tail
  } > "$NOTE"
  MSG="要約をノートに書き出しました"
else
  # 4) デイリーノートには要約とリンクだけを追記
  {
    echo ""
    echo "## 🎙️ $TITLE $TIME_RANGE"
    echo "$SUMMARY"
    note_tail
  } >> "$NOTE"
  MSG="要約をデイリーノートに追記しました"
fi
echo "追記完了: $NOTE"

# メニューの「最後のノートを開く」用。書けなくてもノートの書き出しは済んでいるので止めない
# 処理済みの印。OUTPUT_TRANSCRIPT=0 だと文字起こしノートが無く、bin/cleanup-recordings.sh が
# 「文字起こし済みか」を transcripts/ で判定できないので、録音 ID とノートのパスをここに残す。
{ mkdir -p "$VN_CONFIG_DIR" && printf '%s\t%s\n' "$REC_ID" "$NOTE" >> "$VN_CONFIG_DIR/processed.tsv"; } 2>/dev/null || true
if ! { mkdir -p "$VN_CONFIG_DIR" && printf '%s\n' "$NOTE" > "$VN_CONFIG_DIR/last-note"; } 2>/dev/null; then
  echo "⚠ $VN_CONFIG_DIR/last-note を書けませんでした（「最後のノートを開く」が古いノートを開きます）"
fi
# 完了の通知（VN_NOTIFY=0 で出さない。テスト用）
if [ "${VN_NOTIFY:-1}" != "0" ]; then
  osascript -e "display notification \"$MSG\" with title \"🎙 録音メモ\" sound name \"Glass\"" 2>/dev/null || true
fi
