#!/bin/bash
# デイリーノートの文字起こしを走査し、辞書に未登録の語を頻度順に提示する。
# ここに出た語のうち「幻聴の定型句」を data/noise.tsv に、
# 「正しい専門用語」を data/vocab.txt に、「誤認識する用語」を data/terms.tsv に
# 足していくのがフィードバックの回し方。
#
# 使い方:
#   bin/suggest-corrections.sh              # 直近30日分
#   bin/suggest-corrections.sh 7            # 直近7日分
#   bin/suggest-corrections.sh 0            # 全期間
set -e
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
exec python3 - "${1:-30}" <<'PY'
import os, re, sys, glob, collections, datetime

DAYS = int(sys.argv[1])
NOTES = os.path.join(os.environ['VAULT'], 'daily_notes')
DATA = os.environ['DATA']
VOCAB = os.path.join(DATA, 'vocab.txt')
IGNORE = os.path.join(DATA, 'vocab-ignore.txt')
DICT = os.path.join(DATA, 'corrections.tsv')
MIN_COUNT = 3      # これ未満の出現数は雑音として出さない

PAT = re.compile(r'<details><summary>全文文字起こし(?:（話者別）)?</summary>\n\n'
                 r'(?:```\n(.*?)\n```|(.*?))\n\n</details>', re.S)

# --- 既知語（vocab / corrections の両辺）を集める ---
known = set()
for path in (VOCAB, IGNORE):
    if not os.path.exists(path):
        continue
    for line in open(path, encoding='utf-8'):
        line = re.sub(r'\s*#.*$', '', line).strip()
        if line:
            known.add(line)
if os.path.exists(DICT):
    for line in open(DICT, encoding='utf-8'):
        if line.lstrip().startswith('#') or not line.strip():
            continue
        for c in line.split('\t')[:2]:
            if c.strip():
                known.add(c.strip())
# 部分一致でも既知扱いにするため、既知語を含む候補は落とす
known_l = [k for k in known if len(k) >= 3]

# --- 対象ファイルを絞る ---
files = sorted(glob.glob(os.path.join(NOTES, '20*.md')))
if DAYS > 0:
    lim = (datetime.date.today() - datetime.timedelta(days=DAYS)).isoformat()
    files = [f for f in files if os.path.basename(f)[:10] >= lim]

texts, per_file = [], []
for f in files:
    s = open(f, encoding='utf-8').read()
    for m in PAT.finditer(s):
        t = m.group(1) if m.group(1) is not None else m.group(2)
        texts.append(t)
        per_file.append((os.path.basename(f), t))
if not texts:
    sys.exit('対象の文字起こしが見つかりませんでした。')
all_t = '\n'.join(texts)
print(f'走査: {len(files)}ファイル / 文字起こし{len(texts)}件 / {len(all_t):,}文字\n')

# --- 1. 反復ループの検出（whisper の暴走） ---
print('=== 反復ループが疑われる箇所 ===')
loops = []
for name, t in per_file:
    for m in re.finditer(r'(.{3,30}?)\1{4,}', t):
        loops.append((name, m.group(1), len(m.group(0)) // len(m.group(1))))
if loops:
    for name, frag, n in sorted(loops, key=lambda x: -x[2])[:10]:
        print(f'  {name}: 「{frag}」× {n}回')
    print('  → fix-transcript.py が自動で畳みます。対応する正しい語を')
    print('    corrections.tsv に足すとさらに良くなります。')
else:
    print('  なし')

# --- 2. 幻聴っぽい定型句 ---
print('\n=== 幻聴が疑われる定型句 ===')
HALLU = ['ご視聴', 'チャンネル登録', 'おやすみなさい', 'また次の動画',
         'ありがとうございました。ありがとうございました']
found = [(h, all_t.count(h)) for h in HALLU if all_t.count(h) >= MIN_COUNT]
if found:
    for h, c in sorted(found, key=lambda x: -x[1]):
        mark = '登録済' if any(h in k for k in known) else '★未登録'
        print(f'  {c:5d}回  {h}    [{mark}]')
else:
    print('  なし')

# --- 3. 未登録の頻出語 ---
def report(title, counter):
    print(f'\n=== {title} ===')
    rows = []
    for w, c in counter.most_common():
        if c < MIN_COUNT:
            break
        if w in known or any(k in w or w in k for k in known_l):
            continue
        i = all_t.find(w)
        ctx = all_t[max(0, i - 22):i + 28].replace('\n', ' ')
        rows.append((c, w, ctx))
    if not rows:
        print('  未登録の語はありません')
        return
    for c, w, ctx in rows[:25]:
        print(f'  {c:5d}回  {w}')
        print(f'          …{ctx}…')

report('未登録のカタカナ語（誤認識の温床）',
       collections.Counter(re.findall(r'[ァ-ヴー]{4,}', all_t)))
report('未登録の英数字トークン',
       collections.Counter(re.findall(r'[A-Za-z][A-Za-z0-9]{2,}', all_t)))

print('\n--- 追記のしかた ---')
print('  幻聴の定型句だった   → data/noise.tsv に「誤<TAB>正」を1行追加（正を空にすると削除）')
print('  誤認識する用語だった → data/terms.tsv に「正<TAB>誤認識の例」を1行追加')
print('  正しい専門用語だった → data/vocab.txt に追加し lib/build-whisper-prompt.sh を実行')
PY
