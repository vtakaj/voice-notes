#!/bin/bash
set -e
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/.." && pwd)"
. "$ROOT/config.sh"
vn_require_vault
exec python3 - "$@" <<'PY'
import os, re, sys, glob, shutil, datetime

APPLY = '--apply' in sys.argv
SHOW = '--show' in sys.argv
FILTERS = [a for a in sys.argv[1:] if not a.startswith('--')]
SINCE = next((a.split('=', 1)[1] for a in sys.argv[1:] if a.startswith('--since=')), '')
VAULT = os.environ['VAULT']
TR_DIR = os.path.join(VAULT, os.environ['NOTES_TRANSCRIPT_DIR'])

BACK = 35        # whisper の 1 セグメントは最長 30 秒。相手の長い文の後半が漏れた場合に届くように
FWD = 10
THRESHOLD = 0.6  # 「自分」の行の 2 文字の並びのうち、相手側にもある割合がこれ以上なら漏れ込み
MIN_CHARS = 6    # これより短い行は判定しない（相づちと区別できない）
KEEP = 8         # 漏れ込みと判定した行でも、相手側に無い部分がこの文字数以上続けば残す
LEAK_MIN = 0.3   # 漏れ込みと判定した行がこの割合に満たないノートは、スピーカーの会議ではないとみて触らない

LINE = re.compile(r'^\[(\d+):(\d\d) (自分|相手)\] (.*)$')
PUNCT = ' 　、。,.!?！？'


def bigrams(t):
    t = ''.join(c for c in t if c not in PUNCT)
    return {t[i:i + 2] for i in range(len(t) - 1)}


def judge(text, theirs):
    """(残す本文 or None, 一致率) を返す。本文が元と同じなら手を付けない。"""
    idx = [i for i, c in enumerate(text) if c not in PUNCT]   # 句読点を除いた各文字の、元の位置
    t = ''.join(text[i] for i in idx)
    if len(t) < MIN_CHARS:
        return text, 0.0
    hit = [t[i:i + 2] in theirs for i in range(len(t) - 1)]
    rate = sum(hit) / len(hit)
    if rate < THRESHOLD:
        return text, rate
    # 相手側に無い文字の連なりを拾う（前後どちらの 2 文字組も相手側に無い文字）
    free = [not (hit[i] if i < len(hit) else False) and not (hit[i - 1] if i > 0 else False)
            for i in range(len(t))]
    pieces, i = [], 0
    while i < len(t):
        if not free[i]:
            i += 1
            continue
        j = i
        while j < len(t) and free[j]:
            j += 1
        if j - i >= KEEP:
            pieces.append(text[idx[i]:idx[j - 1] + 1])
        i = j
    return (' '.join(pieces) if pieces else None), rate


def fix(s):
    """ノート全文を受け取り、(直した全文, 統計, 表示用の記録) を返す。"""
    lines = s.split('\n')
    rows = []                                 # (行番号, 秒, 話者, 本文)
    for n, ln in enumerate(lines):
        m = LINE.match(ln)
        if m:
            rows.append((n, int(m[1]) * 60 + int(m[2]), m[3], m[4]))
    others = [(t, bigrams(x)) for _, t, spk, x in rows if spk == '相手']
    st = {'me': 0, 'drop': 0, 'trim': 0, 'before': 0, 'after': 0}
    log, remove = [], set()
    for k, (n, t, spk, x) in enumerate(rows):
        if spk != '自分':
            continue
        st['me'] += 1
        st['before'] += len(x)
        end = rows[k + 1][1] if k + 1 < len(rows) else t + 30
        theirs = set()
        for ot, grams in others:
            if t - BACK <= ot <= end + FWD:
                theirs |= grams
        kept, rate = judge(x, theirs)
        if kept is None:
            st['drop'] += 1
            remove.add(n)
            log.append(f'  - 削除 [{t // 60:02d}:{t % 60:02d}] {rate:.0%} {x}')
        elif kept != x:
            st['trim'] += 1
            st['after'] += len(kept)
            lines[n] = lines[n][:lines[n].index('] ') + 2] + kept
            log.append(f'  ~ 一部 [{t // 60:02d}:{t % 60:02d}] {rate:.0%} {x}\n      → {kept}')
        else:
            st['after'] += len(x)
    return '\n'.join(l for n, l in enumerate(lines) if n not in remove), st, log


stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
# ドット始まりにして Obsidian の一覧に出さない
bk = os.path.join(VAULT, f'.transcripts_backup_{stamp}')

total = changed = few = 0
for f in sorted(glob.glob(os.path.join(TR_DIR, '*.md'))):
    name = os.path.basename(f)[:-3]
    if not all(k in name for k in FILTERS) or name[:10] < SINCE:
        continue
    total += 1
    s = open(f, encoding='utf-8').read()
    new, st, log = fix(s)
    if new == s:
        continue
    if (st['drop'] + st['trim']) / st['me'] < LEAK_MIN:
        few += 1
        continue
    changed += 1
    label = name if SHOW else name[:15]      # 既定では題名を出さない（一覧が長くなるため）
    print(f'  {label}: 自分 {st["me"]}行 → 削除 {st["drop"]} / 一部 {st["trim"]} / '
          f'そのまま {st["me"] - st["drop"] - st["trim"]}  （自分の文字数 {st["before"]} → {st["after"]}）')
    if SHOW:
        print('\n'.join(log))
    if APPLY:
        os.makedirs(bk, exist_ok=True)
        shutil.copy2(f, os.path.join(bk, name + '.md'))
        open(f, 'w', encoding='utf-8').write(new)

print(f'\n対象 {total} 件 / 漏れ込みを落とすノート {changed} 件'
      + (f' / 一致が少なく触らないノート {few} 件' if few else ''))
if APPLY:
    if changed:
        print(f'バックアップ: {bk}')
else:
    print('プレビューのみ。実際に書き換えるには --apply を付けてください。')
PY
