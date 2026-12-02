#!/bin/bash
# 過去の文字起こしノート（$VAULT/$NOTES_TRANSCRIPT_DIR/*.md）にタグを付け直す。
# タグの辞書（tags.tsv）を育てたあと、遡って効かせるために使う。
#
#   bin/retag-notes.sh                    # プレビューのみ（ファイルは変更しない）
#   bin/retag-notes.sh --apply            # 実際に書き換える（事前にバックアップを取る）
#   bin/retag-notes.sh --no-llm           # キーワードだけで付ける（速い・毎回同じ結果）
#   bin/retag-notes.sh 2026-11 efTIP      # ファイル名にこの文字列をすべて含むノートだけ
#
# タグは録音時と同じく要約から決める（lib/tags.py）。要約は日付ノート（$NOTES_DAILY_DIR/）にあるので、
# ノート名へのリンク（[[名前]] か、OUTPUT_TARGET=folder の相対リンク）を手がかりに該当の節を探す。
# OUTPUT_LAYOUT=meeting の会議ノート（$NOTES_MEETING_DIR/ の同じ名前のファイル）があれば、その本文を要約として使う。
# 見つからなければタイトルだけで決める。
# 書き換えるのはフロントマターの tags だけ。本文と、辞書に無い手書きのタグは残す。
#
# ※ LLM を使うと 1 件あたり数秒〜十数秒かかり、結果も実行のたびに少し変わる。
#   プレビューと同じ結果で書き込みたいときは --no-llm を使う。
set -e
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
vn_require_vault
exec python3 - "$@" <<'PY'
import os, re, sys, glob, shutil, datetime, collections

sys.path.insert(0, os.environ['LIB'])
import tags

APPLY = '--apply' in sys.argv
USE_LLM = '--no-llm' not in sys.argv and tags.USE_LLM
FILTERS = [a for a in sys.argv[1:] if not a.startswith('--')]
VAULT = os.environ['VAULT']
TR_NAME = os.environ['NOTES_TRANSCRIPT_DIR']
TR_DIR = os.path.join(VAULT, TR_NAME)
NOTES = os.path.join(VAULT, os.environ['NOTES_DAILY_DIR'])
MEETINGS = os.path.join(VAULT, os.environ['NOTES_MEETING_DIR'])


def find_summary(name):
    """このノートの要約を探す。会議ノート（meeting）があればその本文、無ければ日付ノートの該当の節。"""
    mt = os.path.join(MEETINGS, name + '.md')
    if os.path.exists(mt):
        s = open(mt, encoding='utf-8').read()
        if s.startswith('---\n') and '\n---\n' in s[4:]:
            s = s[4:].split('\n---\n', 1)[1]          # フロントマターを外す
        return s
    path = os.path.join(NOTES, name[:10] + '.md')
    if not os.path.exists(path):
        return ''
    enc = name.replace('%', '%25').replace(' ', '%20').replace('(', '%28').replace(')', '%29')  # lib/write-notes.sh と同じ
    links = (f'[[{name}]]', f'{TR_NAME}/{enc}.md)', f'{TR_NAME}/{name}.md)')   # obsidian / folder のリンク
    for sec in re.split(r'^(?=## )', open(path, encoding='utf-8').read(), flags=re.M):
        if any(l in sec for l in links):
            return sec.split('\n', 1)[1] if '\n' in sec else ''
    return ''


stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
# ドット始まりにして Obsidian の一覧に出さない
bk = os.path.join(VAULT, f'.transcripts_backup_{stamp}')

changed = total = no_summary = 0
count = collections.Counter()

for f in sorted(glob.glob(os.path.join(TR_DIR, '*.md'))):
    name = os.path.basename(f)[:-3]
    if not all(k in name for k in FILTERS):
        continue
    total += 1
    s = open(f, encoding='utf-8').read()
    m = re.search(r'^# (.+)$', s, re.M)
    title = m.group(1).strip() if m else name
    summary = find_summary(name)
    if not summary:
        no_summary += 1
    old = tags.read_tags(s)
    new = tags.merge(old, tags.pick(title, summary, source=name, use_llm=USE_LLM))
    count.update(new)
    if new == old:
        continue
    changed += 1
    print(f'  {name}: ' + ' '.join('#' + t for t in new))
    if APPLY:
        os.makedirs(bk, exist_ok=True)
        shutil.copy2(f, os.path.join(bk, name + '.md'))
        open(f, 'w', encoding='utf-8').write(tags.write_tags(s, new))

print(f'\n対象 {total} 件 / タグが変わるノート {changed} 件'
      + (f' / 要約が見つからずタイトルだけで決めたノート {no_summary} 件' if no_summary else ''))
print('タグごとの件数: ' + '  '.join(f'{t}:{n}' for t, n in count.most_common()))
if APPLY:
    if changed:
        print(f'バックアップ: {bk}')
else:
    print('プレビューのみ。実際に書き換えるには --apply を付けてください。')
PY
