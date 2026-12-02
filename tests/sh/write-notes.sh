#!/bin/bash
# lib/write-notes.sh のスモークテスト。bash tests/sh/write-notes.sh 単体で合否を出す（失敗があれば終了コード 1）。
#
# 一時ディレクトリに VAULT と VN_CONFIG_DIR を作り、偽の SUMMARY / TRANSCRIPT / TAGS / SHOT_TSV（小さな PNG 3 枚）で
# OUTPUT_TARGET（obsidian|folder）× OUTPUT_LAYOUT（daily|meeting）の 4 通りと OUTPUT_TRANSCRIPT=0 を走らせ、
# ファイル名・リンクの形（[[…]] / 相対パス）・フロントマター・last-note を確かめる。
# 既定（obsidian × daily × 文字起こしあり）の出力は、切り出す前の bin/process-audio.sh が同じ入力から
# 書いたものとバイト単位で比べる（下の「切り出し前の出力」は、切り出し前のコードで採ったもの）。
#   KEEP=1 bash tests/sh/write-notes.sh   作業ディレクトリを消さずに残す
set -u
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/../.." && pwd)"
WN="$ROOT/lib/write-notes.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/vn-write-notes.XXXXXX")
cleanup() { if [ "${KEEP:-0}" = "1" ]; then echo "作業ディレクトリ: $T"; else command rm -rf "$T"; fi; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "  ok  $1"; }
ng() { FAIL=$((FAIL + 1)); echo "  NG  $1"; }
check() { local d="$1"; shift; if "$@"; then ok "$d"; else ng "$d"; fi; }
has() { grep -qF -- "$2" "$1" 2>/dev/null; }        # ファイルにその文字列があるか
hasnt() { [ -f "$1" ] && ! grep -qF -- "$2" "$1"; }  # ファイルはあるが、その文字列は無いか
same() { cmp -s "$1" "$2"; }

# 利用者の環境の設定が混ざらないよう、出力にかかわる変数を消す
unset OUTPUT_TARGET OUTPUT_LAYOUT OUTPUT_TRANSCRIPT NOTES_DAILY_DIR NOTES_MEETING_DIR NOTES_TRANSCRIPT_DIR \
      SHOTS_VAULT_DIR VN_USER_DATA XDG_CONFIG_HOME 2>/dev/null

# --- 入力 ---
DATE=2026-12-02; START=13:00; REC_ID=20261202-130000
TITLE="リリース判定の進め方"; TIME_RANGE="13:00〜14:05"
NAME="2026-12-02_1300_リリース判定の進め方"
SUMMARY='### 概要
相手Aと進め方を決めた。\n はそのまま。$HOME もそのまま。

### タスク
| やること | 担当 | 期限 |
|---|---|---|
| 判定表を作る | 相手A | 12/5 |'
TRANSCRIPT='[00:01 自分] はじめます。
[00:05 相手A] よろしくお願いします。\t タブ風
[01:10 相手] 以上です。'
TAGS='文字起こし
SampleApp
定例'

# 画面のスクショ（1x1 の PNG）。auto の「資料なし」は載せない・存在しないファイルは飛ばす、も含める
make_shots() { # 作業ディレクトリ
  local d="$1/rec_shots" f
  mkdir -p "$d"
  for f in auto-0030.png manual-0130.png user-0200.png; do
    printf '\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01\x08\x06\x00\x00\x00\x1f\x15\xc4\x89\x00\x00\x00\rIDATx\x9cc\xf8\x0f\x00\x00\x01\x01\x00\x05\x18\xd8N\x00\x00\x00\x00IEND\xaeB`\x82' > "$d/$f"
  done
  printf '30\tauto\tauto-0030.png\t資料なし\n90\tmanual\tmanual-0130.png\tスライド\n120\tuser\tuser-0200.png\t\n150\tauto\tmissing.png\t表\n200\tauto\tauto-0030.png\t資料あり\n' > "$1/shots.tsv"
  printf 'auto-0030.png\t資料なし\nmanual-0130.png\tスライド 3 枚目\\n- 項目1\\n- 項目2\n' > "$d/desc.tsv"
}

# write-notes.sh を 1 回走らせる。作業ディレクトリは $T/<ケース名>、標準出力は その下の stdout
run() { # ケース名 OUTPUT_TARGET OUTPUT_LAYOUT OUTPUT_TRANSCRIPT [追加の 変数=値 …]
  local W="$T/$1" target="$2" layout="$3" transcript="$4"; shift 4
  mkdir -p "$W/vault" "$W/conf"
  make_shots "$W"
  env VAULT="$W/vault" VN_CONFIG_DIR="$W/conf" VN_NOTIFY=0 \
      OUTPUT_TARGET="$target" OUTPUT_LAYOUT="$layout" OUTPUT_TRANSCRIPT="$transcript" \
      TITLE="$TITLE" TIME_RANGE="$TIME_RANGE" DATE="$DATE" START="$START" SUMMARY="$SUMMARY" \
      TRANSCRIPT="$TRANSCRIPT" TAGS="$TAGS" REC_ID="$REC_ID" SHOT_TSV="$W/shots.tsv" SHOTS_DIR="$W/rec_shots" \
      "$@" "$WN" > "$W/stdout" 2>&1
}

echo "1) 既定（obsidian × daily × 文字起こしあり）: 切り出し前と同じ出力か"
W="$T/default"; mkdir -p "$W/vault/daily_notes"
printf '# 2026-12-02\n\n朝のメモ\n' > "$W/vault/daily_notes/$DATE.md"   # 既にある日付ノートへの追記
run default obsidian daily 1; RC=$?
cat > "$T/want-daily.md" <<'GOLDEN_EOF'
# 2026-12-02

朝のメモ

## 🎙️ リリース判定の進め方 13:00〜14:05
### 概要
相手Aと進め方を決めた。\n はそのまま。$HOME もそのまま。

### タスク
| やること | 担当 | 期限 |
|---|---|---|
| 判定表を作る | 相手A | 12/5 |

文字起こし: [[2026-12-02_1300_リリース判定の進め方]]（画面 3 枚）
GOLDEN_EOF
cat > "$T/want-tr.md" <<'GOLDEN_EOF'
---
tags:
  - 文字起こし
  - SampleApp
  - 定例
---
# リリース判定の進め方

[[2026-12-02]] 13:00〜14:05 の録音メモの全文文字起こし。

```
[00:01 自分] はじめます。
[00:05 相手A] よろしくお願いします。\t タブ風
[01:10 相手] 以上です。
```

## 画面に出た資料

### 01:30（手動）
スライド 3 枚目
- 項目1
- 項目2

![[media/voice-notes/20261202-130000/manual-0130.png]]

### 02:00（⌘⇧ で撮影）

![[media/voice-notes/20261202-130000/user-0200.png]]

### 03:20
（資料なし）

![[media/voice-notes/20261202-130000/auto-0030.png]]

GOLDEN_EOF
check "終了コード 0" [ "$RC" -eq 0 ]
check "日付ノートが切り出し前と同じ" same "$W/vault/daily_notes/$DATE.md" "$T/want-daily.md"
check "文字起こしノートが切り出し前と同じ" same "$W/vault/transcripts/$NAME.md" "$T/want-tr.md"
check "画像 3 枚を vault に置いた" [ "$(ls "$W/vault/media/voice-notes/$REC_ID" | wc -l | tr -d ' ')" = 3 ]
check "last-note は日付ノート" [ "$(cat "$W/conf/last-note")" = "$W/vault/daily_notes/$DATE.md" ]
check "標準出力に「文字起こし: パス」" has "$W/stdout" "文字起こし: $W/vault/transcripts/$NAME.md"
check "標準出力に「追記完了: パス」" has "$W/stdout" "追記完了: $W/vault/daily_notes/$DATE.md"
check "会議ノートのフォルダは作らない" [ ! -e "$W/vault/meetings" ]

echo "2) 既定: タグなし・記号入りのタイトル・単独の時刻も切り出し前と同じか"
TITLE_SAVE="$TITLE"; TAGS_SAVE="$TAGS"; TR_SAVE="$TIME_RANGE"
TITLE='定例 a/b: c? (仮) [x]'; TAGS=""; TIME_RANGE="09:05"; START=15:30
run plain obsidian daily 1 SHOT_TSV=/dev/null; RC=$?
W="$T/plain"
cat > "$T/want-daily2.md" <<'GOLDEN_EOF'

## 🎙️ 定例 a/b: c? (仮) [x] 09:05
### 概要
相手Aと進め方を決めた。\n はそのまま。$HOME もそのまま。

### タスク
| やること | 担当 | 期限 |
|---|---|---|
| 判定表を作る | 相手A | 12/5 |

文字起こし: [[2026-12-02_1530_定例 a_b_ c_ (仮) _x_]]
GOLDEN_EOF
cat > "$T/want-tr2.md" <<'GOLDEN_EOF'
# 定例 a/b: c? (仮) [x]

[[2026-12-02]] 09:05 の録音メモの全文文字起こし。

```
[00:01 自分] はじめます。
[00:05 相手A] よろしくお願いします。\t タブ風
[01:10 相手] 以上です。
```
GOLDEN_EOF
check "終了コード 0" [ "$RC" -eq 0 ]
check "日付ノートが切り出し前と同じ" same "$W/vault/daily_notes/$DATE.md" "$T/want-daily2.md"
check "文字起こしノートが切り出し前と同じ（ファイル名の記号は _）" same "$W/vault/transcripts/2026-12-02_1530_定例 a_b_ c_ (仮) _x_.md" "$T/want-tr2.md"

echo "3) folder × daily: 相対パスのリンク（空白と括弧は %xx）"
run folder-plain folder daily 1 SHOT_TSV=/dev/null
W="$T/folder-plain"; N2="2026-12-02_1530_定例 a_b_ c_ (仮) _x_"
check "日付ノートのリンクが相対パス" has "$W/vault/daily_notes/$DATE.md" "文字起こし: [$N2](../transcripts/2026-12-02_1530_定例%20a_b_%20c_%20%28仮%29%20_x_.md)"
check "文字起こしから日付ノートへ相対パス" has "$W/vault/transcripts/$N2.md" "[2026-12-02](../daily_notes/2026-12-02.md) 09:05 の録音メモの全文文字起こし。"
TITLE="$TITLE_SAVE"; TAGS="$TAGS_SAVE"; TIME_RANGE="$TR_SAVE"; START=13:00

run folder-daily folder daily 1
W="$T/folder-daily"; D="$W/vault/daily_notes/$DATE.md"; TR="$W/vault/transcripts/$NAME.md"
check "日付ノート YYYY-MM-DD.md と文字起こし YYYY-MM-DD_HHMM_タイトル.md" [ -f "$D" -a -f "$TR" ]
check "日付ノートの節の見出し" has "$D" "## 🎙️ $TITLE $TIME_RANGE"
check "日付ノート → 文字起こしが相対パス" has "$D" "文字起こし: [$NAME](../transcripts/$NAME.md)（画面 3 枚）"
check "文字起こし → 日付ノートが相対パス" has "$TR" "[2026-12-02](../daily_notes/2026-12-02.md) 13:00〜14:05 の録音メモの全文文字起こし。"
check "画像が相対パス" has "$TR" "![](../media/voice-notes/$REC_ID/manual-0130.png)"
check "[[ ]] を使わない（日付ノート）" hasnt "$D" "[["
check "[[ ]] を使わない（文字起こし）" hasnt "$TR" "[["
check "last-note は日付ノート" [ "$(cat "$W/conf/last-note")" = "$D" ]

echo "4) obsidian × meeting: 会議ごとのファイル"
run obsidian-meeting obsidian meeting 1
W="$T/obsidian-meeting"; M="$W/vault/meetings/$NAME.md"; TR="$W/vault/transcripts/$NAME.md"
cat > "$T/want-head.md" <<'EOF'
---
date: "2026-12-02"
time: "13:00〜14:05"
title: "リリース判定の進め方"
tags:
  - "文字起こし"
  - "SampleApp"
  - "定例"
---
# リリース判定の進め方

### 概要
EOF
head -12 "$M" > "$T/got-head.md" 2>/dev/null
check "会議ノート meetings/YYYY-MM-DD_HHMM_タイトル.md" [ -f "$M" ]
check "フロントマター（date・time・title・tags、値は \"…\"）と # タイトル、要約が続く" same "$T/got-head.md" "$T/want-head.md"
check "会議ノート → 文字起こしは vault からのパスの [[ ]]" has "$M" "文字起こし: [[transcripts/$NAME]]（画面 3 枚）"
check "文字起こし → 会議ノートは vault からのパスの [[ ]]" has "$TR" "[[meetings/$NAME]] 13:00〜14:05 の録音メモの全文文字起こし。"
check "画像は ![[ ]]" has "$TR" "![[media/voice-notes/$REC_ID/manual-0130.png]]"
check "日付ノートは作らない" [ ! -e "$W/vault/daily_notes" ]
check "last-note は会議ノート" [ "$(cat "$W/conf/last-note")" = "$M" ]
check "標準出力に「追記完了: 会議ノート」" has "$W/stdout" "追記完了: $M"

echo "5) folder × meeting"
run folder-meeting folder meeting 1
W="$T/folder-meeting"; M="$W/vault/meetings/$NAME.md"; TR="$W/vault/transcripts/$NAME.md"
check "会議ノートがある" [ -f "$M" ]
head -12 "$M" > "$T/got-head2.md" 2>/dev/null
check "フロントマターは obsidian と同じ" same "$T/got-head2.md" "$T/want-head.md"
check "会議ノート → 文字起こしが相対パス" has "$M" "文字起こし: [$NAME](../transcripts/$NAME.md)（画面 3 枚）"
check "文字起こし → 会議ノートが相対パス" has "$TR" "[$NAME](../meetings/$NAME.md) 13:00〜14:05 の録音メモの全文文字起こし。"
check "画像が相対パス" has "$TR" "![](../media/voice-notes/$REC_ID/user-0200.png)"
check "[[ ]] を使わない（会議ノート）" hasnt "$M" "[["
check "[[ ]] を使わない（文字起こし）" hasnt "$TR" "[["
check "last-note は会議ノート" [ "$(cat "$W/conf/last-note")" = "$M" ]

echo "5b) meeting: 同名の会議ノートは上書きせず _2 を付ける。タイトルの \" や : もフロントマターを壊さない"
run obsidian-meeting obsidian meeting 1
W="$T/obsidian-meeting"; M2="$W/vault/meetings/${NAME}_2.md"
check "2 回目は ${NAME}_2.md" [ -f "$M2" ]
check "1 回目のファイルは残る（上書きしない）" has "$W/vault/meetings/$NAME.md" "文字起こし: [[transcripts/$NAME]]"
check "2 回目の文字起こしも _2 にそろえる" has "$M2" "文字起こし: [[transcripts/${NAME}_2]]"
check "_2 の文字起こしは _2 の会議ノートを指す" has "$W/vault/transcripts/${NAME}_2.md" "[[meetings/${NAME}_2]]"
check "last-note は _2" [ "$(cat "$W/conf/last-note")" = "$M2" ]
TITLE_SAVE="$TITLE"; TITLE='見積 "A案": #2 \ 確認'
run yaml-title folder meeting 1
check "title の \" と \\ をエスケープ" has "$T/yaml-title/vault/meetings/2026-12-02_1300_見積 _A案__ _2 _ 確認.md" 'title: "見積 \"A案\": #2 \\ 確認"'
TITLE="$TITLE_SAVE"

echo "6) OUTPUT_TRANSCRIPT=0: 文字起こしを残さず、画像は要約のノートへ"
run no-tr-daily obsidian daily 0
W="$T/no-tr-daily"; D="$W/vault/daily_notes/$DATE.md"
check "文字起こしノートを作らない" [ ! -e "$W/vault/transcripts" ]
check "日付ノートに要約がある" has "$D" "| 判定表を作る | 相手A | 12/5 |"
check "日付ノートに文字起こしへのリンクが無い" hasnt "$D" "文字起こし:"
check "日付ノートに画面の節（要約の節と同じ深さ）" has "$D" "### 画面に出た資料"
check "画像は 1 段下げた見出しで ![[ ]]" has "$D" "#### 01:30（手動）"
check "画像の埋め込み" has "$D" "![[media/voice-notes/$REC_ID/manual-0130.png]]"
check "標準出力に「文字起こし:」を出さない" hasnt "$W/stdout" "文字起こし:"
run no-tr-meeting folder meeting 0
W="$T/no-tr-meeting"; M="$W/vault/meetings/$NAME.md"
check "文字起こしノートを作らない（meeting）" [ ! -e "$W/vault/transcripts" ]
check "会議ノートに文字起こしへのリンクが無い" hasnt "$M" "文字起こし:"
check "会議ノートの画像は相対パス" has "$M" "![](../media/voice-notes/$REC_ID/manual-0130.png)"
check "last-note は会議ノート" [ "$(cat "$W/conf/last-note")" = "$M" ]

echo "7) その他"
GOT=$(env TITLE="$TITLE" DATE="$DATE" START="$START" VN_CONFIG_DIR="$T/conf-x" "$WN" --name 2>&1)
check "--name はファイル名だけを出す" [ "$GOT" = "$NAME" ]
env VAULT= VN_CONFIG_DIR="$T/conf-x" VN_NOTIFY=0 SUMMARY=x TRANSCRIPT=x "$WN" >/dev/null 2>&1
check "VAULT が空なら止まる（終了コード 0 以外）" [ $? -ne 0 ]
run conf-ro obsidian daily 1 VN_CONFIG_DIR=/dev/null/voice-notes; RC=$?
check "last-note を書けなくてもノートは書き、終了コード 0" [ "$RC" -eq 0 -a -f "$T/conf-ro/vault/daily_notes/$DATE.md" ]
check "last-note を書けなかったことを知らせる" has "$T/conf-ro/stdout" "last-note を書けませんでした"
run subdir folder daily 1 NOTES_DAILY_DIR="日記/2026" NOTES_TRANSCRIPT_DIR="会議/全文"
check "NOTES_*_DIR が入れ子でも相対パスが合う（文字起こし）" has "$T/subdir/vault/日記/2026/$DATE.md" "文字起こし: [$NAME](../../会議/全文/$NAME.md)（画面 3 枚）"

check "NOTES_*_DIR が入れ子でも相対パスが合う（画像）" has "$T/subdir/vault/会議/全文/$NAME.md" "![](../../media/voice-notes/$REC_ID/manual-0130.png)"
run subdir-m folder meeting 0 NOTES_MEETING_DIR="notes/meetings/2026"
check "NOTES_MEETING_DIR が入れ子でも画像の相対パスが合う" has "$T/subdir-m/vault/notes/meetings/2026/$NAME.md" "![](../../../media/voice-notes/$REC_ID/manual-0130.png)"

echo ""
echo "write-notes: ok ${PASS} / NG ${FAIL}"
[ "$FAIL" -eq 0 ]
