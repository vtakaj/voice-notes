#!/bin/bash
# transcripts/ の全文文字起こしを走査し、辞書に未登録の語を頻度順に提示する。
# ここに出た語のうち「幻聴の定型句」を data/noise.tsv に、
# 「誤認識する用語」を data/terms.tsv に、「誤認識ではない」と判断した語を
# data/vocab-ignore.txt に足していくのがフィードバックの回し方。
#
# 文字起こし本文は書き換えない（生の記録として残す）。用語の正規化は
# 要約を作るときに data/terms.tsv で行う（lib/terms.py）。このスクリプトは
# その terms.tsv を育てるための候補探しで、ファイルには何も書かない。
#
# 使い方:
#   bin/suggest-corrections.sh              # 直近30日分
#   bin/suggest-corrections.sh 7            # 直近7日分
#   bin/suggest-corrections.sh 0            # 全期間
#
# 対象は $VAULT/transcripts/*.md（ファイル名が YYYY-MM-DD_HHMM_会議名.md、
# 本文は ``` で囲まれている）。日付はファイル名の先頭 10 文字で見る。
# ファイル名が日付で始まらないときは、本文の [[YYYY-MM-DD]] リンクで補う。
set -e
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
exec python3 - "${1:-30}" <<'PY'
import os, re, sys, glob, collections, datetime

DAYS = int(sys.argv[1])
TRANSCRIPTS = os.path.join(os.environ['VAULT'], 'transcripts')
DATA = os.environ['DATA']
sys.path.insert(0, os.environ['LIB'])
import terms as terms_mod          # data/terms.tsv の読み込みを要約側と共用する

VOCAB = os.path.join(DATA, 'vocab.txt')
IGNORE = os.path.join(DATA, 'vocab-ignore.txt')
NOISE = os.path.join(DATA, 'noise.tsv')
MIN_COUNT = 3      # これ未満の出現数は雑音として出さない

# 本文の ``` ブロック。行頭の [mm:ss 話者] は語の候補から外す
FENCE = re.compile(r'^```[^\n]*\n(.*?)\n```[ \t]*$', re.S | re.M)
LABEL = re.compile(r'^\[\d+:\d+(?::\d+)? [^\]]*\] ?', re.M)
DATE_IN_NAME = re.compile(r'^(\d{4}-\d{2}-\d{2})')
DATE_IN_BODY = re.compile(r'\[\[(\d{4}-\d{2}-\d{2})\]\]')

# --- 既知語を集める ---
#   vocab.txt / vocab-ignore.txt … 1 行 1 語（# 以降はコメント）
#   terms.tsv                    … 正表記と誤認識の例（文脈依存の ? 付きも含む）
known = set()
for path in (VOCAB, IGNORE):
    if not os.path.exists(path):
        continue
    for line in open(path, encoding='utf-8'):
        line = re.sub(r'\s*#.*$', '', line).strip()
        if line:
            known.add(line)
for right, wrongs, ambiguous, _note in terms_mod.load():
    known.add(right)
    known.update(wrongs)
    known.update(ambiguous)
# 部分一致でも既知扱いにするため、既知語を含む候補は落とす
known_l = [k for k in known if len(k) >= 3]

# noise.tsv に登録済みの幻聴（誤の列）
noise = set()
if os.path.exists(NOISE):
    for line in open(NOISE, encoding='utf-8'):
        if line.lstrip().startswith('#') or not line.strip():
            continue
        w = line.split('\t')[0].strip()
        if w:
            noise.add(w)

# --- 対象ファイルを絞る ---
def file_date(path, body):
    m = DATE_IN_NAME.match(os.path.basename(path))
    if m:
        return m.group(1)
    m = DATE_IN_BODY.search(body)
    return m.group(1) if m else ''

lim = ''
if DAYS > 0:
    lim = (datetime.date.today() - datetime.timedelta(days=DAYS)).isoformat()

n_files = 0
texts, per_file = [], []
for f in sorted(glob.glob(os.path.join(TRANSCRIPTS, '*.md'))):
    s = open(f, encoding='utf-8').read()
    if file_date(f, s) < lim:
        continue
    n_files += 1
    for m in FENCE.finditer(s):
        t = LABEL.sub('', m.group(1))
        texts.append(t)
        per_file.append((os.path.basename(f), t))
if not texts:
    where = f'直近{DAYS}日' if DAYS > 0 else '全期間'
    sys.exit(f'対象の文字起こしが見つかりませんでした（{TRANSCRIPTS}、{where}）。')
all_t = '\n'.join(texts)
span = f'{lim} 以降' if lim else '全期間'
print(f'走査: {TRANSCRIPTS}（{span}）')
print(f'      {n_files}ファイル / 文字起こし{len(texts)}件 / {len(all_t):,}文字\n')

# --- 1. 反復ループの検出（whisper の暴走。Apple の音声認識ではほぼ出ない） ---
print('=== 反復ループが疑われる箇所 ===')
loops = []
for name, t in per_file:
    for m in re.finditer(r'(.{3,30}?)\1{4,}', t):
        loops.append((name, m.group(1), len(m.group(0)) // len(m.group(1))))
if loops:
    for name, frag, n in sorted(loops, key=lambda x: -x[2])[:10]:
        print(f'  {name}: 「{frag}」× {n}回')
    print('  → 次回からは lib/fix-transcript.py が文字起こし直後に畳みます。')
    print('    保存済みの文字起こしは書き換えません。')
else:
    print('  なし')

# --- 2. 幻聴っぽい定型句 ---
print('\n=== 幻聴が疑われる定型句 ===')
HALLU = ['ご視聴', 'チャンネル登録', 'おやすみなさい', 'また次の動画',
         'ありがとうございました。ありがとうございました']
found = [(h, all_t.count(h)) for h in HALLU if all_t.count(h) >= MIN_COUNT]
if found:
    for h, c in sorted(found, key=lambda x: -x[1]):
        mark = '登録済' if any(h in k for k in noise) else '★未登録'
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
print('  誤認識する用語だった → data/terms.tsv に「正<TAB>誤認識の例」を1行追加（要約時に直る）')
print('  誤認識ではなかった   → data/vocab-ignore.txt に追加（次から候補に出ない）')
print('  正しい専門用語だった → data/vocab.txt に追加。ただし効くのは ASR_ENGINE=whisper かつ')
print('                         WPROMPT=1 のときだけ（lib/build-whisper-prompt.sh を実行）')
PY
