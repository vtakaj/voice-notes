#!/bin/bash
set -e
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
WP_VOCAB="$(vn_user_file vocab.txt || echo "$VN_USER_DATA/vocab.txt")"; export WP_VOCAB
export WP_OUT="$VN_USER_DATA/whisper-prompt.txt"
mkdir -p "$VN_USER_DATA"
exec python3 - "$@" <<'PY'
import os, re, sys

VOCAB = os.environ['WP_VOCAB']
OUT = os.environ['WP_OUT']
LEAD = ('これは社内の会議や打ち合わせの録音です。システム開発や運用について'
        '話しています。次の用語が出てきます:')
LIMIT = 200   # 文字数の目安（224トークンに相当）

if not os.path.exists(VOCAB):
    sys.exit(f'vocab.txt がありません: {VOCAB}')

terms = []
for line in open(VOCAB, encoding='utf-8'):
    line = re.sub(r'\s*#.*$', '', line).strip()   # コメント・見出しを除去
    if line:
        terms.append(line)

budget = LIMIT - len(LEAD) - 1   # 末尾の「。」の分
kept, dropped = [], []
for t in terms:
    cand = '、'.join(kept + [t])
    (kept if len(cand) <= budget else dropped).append(t)

with open(OUT, 'w', encoding='utf-8') as f:
    f.write(LEAD + '、'.join(kept) + '。\n')

n = len(open(OUT, encoding='utf-8').read().strip())
print(f'生成: {OUT} （{n}文字 / 目安上限 {LIMIT}文字）')
print(f'採用 {len(kept)}語')
if dropped:
    print(f'⚠ {len(dropped)}語が文字数上限を超えたため未採用です:', file=sys.stderr)
    print('  ' + '、'.join(dropped), file=sys.stderr)
    print('  vocab.txt で優先度の高い語を上に移動するか、使わない語を削ってください。',
          file=sys.stderr)
PY
