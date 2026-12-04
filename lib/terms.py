#!/usr/bin/env python3
"""用語集(terms.tsv)の読み込みと、要約への適用。

用語集は $VN_USER_DATA/terms.tsv、無ければリポジトリの data/terms.tsv（lib/vnpaths.py）。

方針:
  文字起こし本文は書き換えない（生の記録として残す）。
  用語の正規化は要約を作るときに行う。手順は3段構え。

    1. build_prompt_block() が用語集を要約プロンプトに添える
       → LLM が文脈を読んで正しい表記で書く。
         「確度」と「撮影角度」のように文脈でしか判断できない語はここで解決する。
    2. find_leftovers() が要約に既知の誤表記が残っていないか調べる
       → 残っていたら summarize.py が要約を作り直す。
    3. apply() が最後の保険として決定的に置換する
       → カタカナは長音・小書き・濁点のゆれを吸収するので、
         誤認識の例を1つ登録すれば似た崩れ方も拾える。

単体で実行すると用語集の内容を確認できる:
    lib/terms.py            用語集の一覧
    lib/terms.py --prompt   要約プロンプトに差し込まれる文面
    echo テキスト | lib/terms.py --apply
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import vnpaths

def terms_file():
    """用語集のパス。ユーザー → data/ の順。どちらも無ければ None。"""
    return vnpaths.user_file('terms.tsv')

_DAKUTEN = str.maketrans(
    'ガギグゲゴザジズゼゾダヂヅデドバビブベボパピプペポヴ',
    'カキクケコサシスセソタチツテトハヒフヘホハヒフヘホウ')
_DROP = 'ァィゥェォャュョヮヵヶーッ・ 　'

def norm_kana(s):
    """カタカナを、長音・小書き・促音・濁点の違いを無視した形にそろえる。

    小書き文字は「フォ」の一部にも伸ばし棒代わりにも使われ、崩れ方が一定しない。
    まとめて落としてしまうほうが、ゆれの吸収には都合がよい。
      エニーフォーカス / エニフォーカス / エニィフォーカス → エニフカス
    """
    s = s.translate(_DAKUTEN)
    return ''.join(c for c in s if c not in _DROP)

def near(a, b):
    """編集距離が1以内か。1文字だけ違う崩れ方（フ→ホ 等）を拾う。"""
    if a == b:
        return True
    if abs(len(a) - len(b)) > 1 or min(len(a), len(b)) < 4:
        return False
    if len(a) > len(b):
        a, b = b, a
    i = 0
    while i < len(a) and a[i] == b[i]:
        i += 1
    if len(a) == len(b):
        return a[i + 1:] == b[i + 1:]
    return a[i:] == b[i + 1:]

def is_kana(s):
    return bool(s) and all('ァ' <= c <= 'ヶ' or c in 'ー・' for c in s)

def load(path=None):
    """[(正表記, [確実な誤り...], [文脈依存の誤り...], 補足), ...] を返す。"""
    out = []
    path = path or terms_file()
    if not path or not os.path.exists(path):
        return out
    with open(path, encoding='utf-8') as f:
        lines = f.read().split('\n')
    for line in lines:
        if not line.strip() or line.lstrip().startswith('#'):
            continue
        cols = (line.split('\t') + ['', ''])[:3]
        right = cols[0].strip()
        raw = [w.strip() for w in cols[1].split(',') if w.strip() and w.strip() != right]
        wrongs = [w for w in raw if not w.startswith('?')]
        ambiguous = [w[1:] for w in raw if w.startswith('?')]
        note = cols[2].strip()
        if right:
            out.append((right, wrongs, ambiguous, note))
    return out

def build_prompt_block(terms=None):
    """要約プロンプトの末尾に添える用語集の文面を作る。"""
    terms = load() if terms is None else terms
    if not terms:
        return ''
    if vnpaths.lang() != 'ja':
        lines = [
            '',
            '[Glossary]',
            'The transcript comes from speech recognition, so proper nouns and technical terms are often',
            'written wrongly. The correct spellings are listed below. Wherever the context shows that the',
            'same thing is meant, write the correct spelling in the summary.',
            'Do not guess at words that are not in the glossary. Where a note is given, follow it and make',
            'sure the word is really used in that sense before correcting it.',
        ]
        for right, wrongs, ambiguous, note in terms:
            s = f'- {right}'
            ex = wrongs + ambiguous
            if ex:
                s += f' (misrecognized as: {", ".join(ex)})'
            if note:
                s += f' … {note}'
            if ambiguous:
                s += ' (the same spelling is sometimes used correctly; judge from the context)'
            lines.append(s)
        return '\n'.join(lines)
    lines = [
        '',
        '【用語集】',
        'この文字起こしは音声認識なので、固有名詞や専門用語が誤って書き起こされています。',
        '下記が正しい表記です。文脈から同じものを指していると判断できる箇所は、',
        '要約では必ず正しい表記に直して書いてください。',
        '用語集に無い語を推測で言い換えてはいけません。補足がある語は、その説明に従って',
        '本当にその意味で使われているかを判断してから直してください。',
    ]
    for right, wrongs, ambiguous, note in terms:
        s = f'- {right}'
        ex = wrongs + ambiguous
        if ex:
            s += f'（誤認識の例: {"、".join(ex)}）'
        if note:
            s += f' … {note}'
        if ambiguous:
            s += '（※同じ表記が正しい意味で使われることもあるので、文脈を見て判断すること）'
        lines.append(s)
    return '\n'.join(lines)

def find_leftovers(text, terms=None):
    """要約に残っている既知の誤表記を返す。

    文脈依存(? 印)の語は、正しい意味で使われている可能性があるので対象外。

    カタカナのゆれ吸収（norm_kana + near）で探すとき、**正しい表記そのもの**は
    誤表記と見なさない。「セキュリティー→セキュリティ」のように長音や促音だけが
    違う組は、ゆれを吸収すると両者が同じ形（セキリテ）になり、正しく書けている
    要約まで「誤認識が残っている」と判定して作り直しと推敲の棄却を繰り返していた。
    """
    terms = load() if terms is None else terms
    hit = []
    kana_runs = re.findall(r'[ァ-ヶー・]{2,}', text)
    for right, wrongs, _amb, _note in terms:
        nr = norm_kana(right)
        for w in wrongs:
            if w in text:
                hit.append((w, right))
            elif is_kana(w) and len(w) >= 4:
                t = norm_kana(w)
                if any(near(norm_kana(k), t) and k != right and norm_kana(k) != nr
                       for k in kana_runs):
                    hit.append((w, right))
    return hit

def apply(text, terms=None):
    """最後の保険。既知の誤表記を決定的に置換する。

    カタカナは norm_kana でゆれを吸収するので、登録していない崩れ方も拾える。
    漢字は文脈判断ができないため、完全一致のときだけ置換する。
    """
    terms = load() if terms is None else terms
    rules = sorted(((w, r) for r, ws, _a, _n in terms for w in ws),
                   key=lambda x: -len(x[0]))
    for wrong, right in rules:
        if wrong in text:
            text = text.replace(wrong, right)
        if is_kana(wrong) and len(wrong) >= 4:
            target = norm_kana(wrong)
            text = re.sub(r'[ァ-ヶー・]{2,}',
                          lambda m: right if near(norm_kana(m.group(0)), target)
                          else m.group(0), text)
    return text

if __name__ == '__main__':
    if '--prompt' in sys.argv:
        print(build_prompt_block())
    elif '--apply' in sys.argv:
        src = sys.stdin.read()
        fixed = apply(src)
        sys.stdout.write(fixed)
        for w, r in find_leftovers(fixed):
            print(f'残存: {w} → {r}', file=sys.stderr)
    else:
        t = load()
        amb = sum(1 for _r, _w, a, _n in t if a)
        print(f'{terms_file() or "(terms.tsv なし)"}: {len(t)}語（うち文脈依存 {amb}語）')
        for right, wrongs, ambiguous, note in t:
            ex = "、".join(wrongs + [f'?{a}' for a in ambiguous]) or '(誤認識例なし)'
            print(f'  {right:<18} ← {ex:<28} {note}')
