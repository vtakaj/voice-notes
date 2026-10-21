#!/bin/bash
# lib/fix-transcript.py（反復ループの圧縮と data/noise.tsv による幻聴の除去）を、
# 過去のデイリーノートの全文文字起こしにも遡って適用する。
#
#   bin/refix-notes.sh           # プレビューのみ（ファイルは変更しない）
#   bin/refix-notes.sh --apply   # 実際に書き換える（事前にバックアップを取る）
#
# 要約は作り直さない。文字起こしを直したうえで要約も作り直したい場合は、
# このスクリプトを --apply したあとに再要約すること。
set -e
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
exec python3 - "$@" <<'PY'
import os, re, sys, glob, shutil, subprocess, datetime

APPLY = '--apply' in sys.argv
VAULT = os.environ['VAULT']
NOTES = os.path.join(VAULT, 'daily_notes')
FIX = os.path.join(os.environ['LIB'], 'fix-transcript.py')
PAT = re.compile(r'(<details><summary>全文文字起こし(?:（話者別）)?</summary>\n\n)'
                 r'(?:(```\n)(.*?)(\n```)|(.*?))(\n\n</details>)', re.S)

if not os.path.exists(FIX):
    sys.exit(f'fix-transcript.py がありません: {FIX}')

if APPLY:
    stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
    # ドット始まりにして Obsidian の一覧に出さない
    bk = os.path.join(VAULT, f'.daily_notes_backup_{stamp}')
    os.makedirs(bk, exist_ok=True)

total_before = total_after = 0
changed_files = 0

for f in sorted(glob.glob(os.path.join(NOTES, '20*.md'))):
    s = open(f, encoding='utf-8').read()
    if '<details><summary>全文文字起こし' not in s:
        continue
    diffs = []

    def repl(m):
        global total_before, total_after
        fenced = m.group(3) is not None
        body = m.group(3) if fenced else m.group(5)
        new = subprocess.run([FIX], input=body, capture_output=True,
                             text=True, check=True).stdout.rstrip('\n')
        total_before += len(body)
        total_after += len(new)
        if new != body:
            diffs.append((len(body), len(new)))
        if fenced:
            return m.group(1) + m.group(2) + new + m.group(4) + m.group(6)
        return m.group(1) + new + m.group(6)

    out = PAT.sub(repl, s)
    if out != s:
        changed_files += 1
        name = os.path.basename(f)
        for b, a in diffs:
            print(f'  {name}: {b:,}字 → {a:,}字 ({a - b:+,})')
        if APPLY:
            shutil.copy2(f, os.path.join(bk, name))
            open(f, 'w', encoding='utf-8').write(out)

print(f'\n対象ファイル {changed_files} 件 / '
      f'文字起こし合計 {total_before:,}字 → {total_after:,}字 '
      f'({total_after - total_before:+,})')
if APPLY:
    print(f'バックアップ: {bk}')
    print('※ 要約は元のままです。必要なら再要約してください。')
else:
    print('プレビューのみ。実際に書き換えるには --apply を付けてください。')
PY
