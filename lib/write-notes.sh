#!/bin/bash
set -e
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"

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

rel_link() {
  python3 -c '
import os, sys
p = os.path.relpath(sys.argv[2], sys.argv[1])
for a, b in (("%", "%25"), (" ", "%20"), ("(", "%28"), (")", "%29")):
    p = p.replace(a, b)
print(p)' "$1" "$2"
}
vault_path() { local p="${1#"$VAULT"/}"; printf '%s' "${p%.md}"; }
yaml_str() { local s="${1//\\/\\\\}"; s="${s//\"/\\\"}"; printf '"%s"' "$s"; }

NAME=$(note_name)
TR_DIR="$VAULT/$NOTES_TRANSCRIPT_DIR"
if [ "$OUTPUT_LAYOUT" = "meeting" ]; then
  NOTE_DIR="$VAULT/$NOTES_MEETING_DIR"
  BASE_NAME="$NAME"; k=1
  while [ -e "$NOTE_DIR/$NAME.md" ]; do k=$((k + 1)); NAME="${BASE_NAME}_$k"; done
  NOTE="$NOTE_DIR/$NAME.md"
else
  NOTE_DIR="$VAULT/$NOTES_DAILY_DIR"; NOTE="$NOTE_DIR/$DATE.md"
fi
TR_FILE="$TR_DIR/$NAME.md"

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

if [ "$OUTPUT_TRANSCRIPT" = "1" ]; then
  SHOT_HOST_DIR="$TR_DIR"; SHOT_H="###"
else
  SHOT_HOST_DIR="$NOTE_DIR"; SHOT_H="####"
fi
N_SHOTS=0
SECTION=""
if [ -n "$SHOT_TSV" ] && [ -s "$SHOT_TSV" ]; then
  SHOT_VAULT="${SHOTS_VAULT_DIR:-$VAULT/media/voice-notes}/$REC_ID"
  SHOT_REL="${SHOT_VAULT#"$VAULT"/}"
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
  {
    echo ""
    echo "## 🎙️ $TITLE $TIME_RANGE"
    echo "$SUMMARY"
    note_tail
  } >> "$NOTE"
  MSG="要約をデイリーノートに追記しました"
fi
echo "追記完了: $NOTE"

{ mkdir -p "$VN_CONFIG_DIR" && printf '%s\t%s\n' "$REC_ID" "$NOTE" >> "$VN_CONFIG_DIR/processed.tsv"; } 2>/dev/null || true
if ! { mkdir -p "$VN_CONFIG_DIR" && printf '%s\n' "$NOTE" > "$VN_CONFIG_DIR/last-note"; } 2>/dev/null; then
  echo "⚠ $VN_CONFIG_DIR/last-note を書けませんでした（「最後のノートを開く」が古いノートを開きます）"
fi
if [ "${VN_NOTIFY:-1}" != "0" ]; then
  osascript -e "display notification \"$MSG\" with title \"🎙 録音メモ\" sound name \"Glass\"" 2>/dev/null || true
fi
