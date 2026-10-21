#!/bin/bash
# data/vocab.txt から whisper の初期プロンプト(data/whisper-prompt.txt)を生成する。
#
# whisper の初期プロンプトは「次に出てきそうな語」のヒントとして働き、
# 固有名詞や専門用語の認識精度を上げる。ただし 224トークン(日本語で概ね200文字)
# までしか効かず、超えた分は静かに無視される。
# そのため vocab.txt の「上から順に」詰めていき、超えたら警告して打ち切る。
#
# process-audio.sh から自動で呼ばれるので、通常は手で実行しなくてよい。
# （SwiftBar 経由だとロケールが C になり多バイト文字が壊れるため Python で処理する）
set -e
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
exec python3 - "$@" <<'PY'
import os, re, sys

DATA = os.environ['DATA']
VOCAB = os.path.join(DATA, 'vocab.txt')
OUT = os.path.join(DATA, 'whisper-prompt.txt')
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
