#!/usr/bin/env python3
"""文字起こしから、明らかなノイズだけを取り除く。標準入力→標準出力。

  1. 反復ループの圧縮 … whisper が同じ語句を延々繰り返す暴走を畳む
  2. 幻聴の削除      … noise.tsv の定型句を消す
                       （$VN_USER_DATA/noise.tsv と data/noise.tsv の両方を読む。同じ語はユーザー版が勝つ）
  3. 後始末          … 空になった行や重複行を掃除

用語の言い換え（ストリームリット→Streamlit 等）はここでは行わない。
文字起こしは生の記録として残し、用語の正規化は要約を作るときに
terms.tsv を使って文脈込みで行う（詳細は lib/terms.py）。

使い方: cat transcript.txt | lib/fix-transcript.py
        統計を見たいときは --stats を付ける（標準エラーに出力）
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import vnpaths  # noqa: E402

STATS = '--stats' in sys.argv

# 行頭の [mm:ss 話者] を保ったまま本文だけ触るための分解パターン
LINE = re.compile(r'^(\[\d+:\d+ [^\]]*\] )?(.*)$')


def load_dict(paths=None):
    """noise.tsv を読む（複数可。先のファイルが優先）。長い文字列から順に適用するよう並べ替える。"""
    if paths is None:
        paths = vnpaths.user_files('noise.tsv')
    elif isinstance(paths, str):
        paths = [paths]
    found = {}
    for path in paths:
        if not os.path.exists(path):
            continue
        with open(path, encoding='utf-8') as f:
            for line in f:
                line = line.rstrip('\n')
                if not line.strip() or line.lstrip().startswith('#'):
                    continue
                cols = line.split('\t')
                wrong = cols[0].strip()
                right = cols[1].strip() if len(cols) > 1 else ''
                if wrong and wrong not in found:
                    found[wrong] = right
    rules = list(found.items())
    rules.sort(key=lambda r: -len(r[0]))
    return rules


def collapse_repeats(text):
    """同じ語句が3回以上続く暴走を1回に畳む。

    whisper は無音や音割れで「Xの?Xの?Xの?…」のようなループに入ることがある。
    2回までは自然な言い直しの可能性があるので残し、3回以上を圧縮する。
    """
    # 行内の反復（2〜40文字のまとまりが3回以上続く）
    prev = None
    while prev != text:
        prev = text
        text = re.sub(r'(.{2,40}?)\1{2,}', r'\1', text)
    # 同一行の連続（話者ラベルを除いた本文で判定）
    out, last, run = [], None, 0
    for ln in text.split('\n'):
        body = LINE.match(ln).group(2).strip()
        if body and body == last:
            run += 1
            if run >= 2:
                continue
        else:
            run = 0
        last = body
        out.append(ln)
    return '\n'.join(out)


def apply_dict(text, rules):
    """辞書を適用する。置換後が空の項目は削除として働く。"""
    hits = {}
    for wrong, right in rules:
        n = text.count(wrong)
        if n:
            text = text.replace(wrong, right)
            hits[wrong] = (right, n)
    return text, hits


def tidy(text):
    """置換で空になった行や、余った句読点・空白を掃除する。"""
    out = []
    for ln in text.split('\n'):
        m = LINE.match(ln)
        head, body = m.group(1) or '', m.group(2)
        body = re.sub(r'[ \t]{2,}', ' ', body).strip()
        body = re.sub(r'^[、。,.\s]+', '', body)
        # 語を削除した跡に残る句読点の重複を畳む（「…。。」「…、。」など）
        body = re.sub(r'[、。][、。\s]*([、。])', r'\1', body)
        body = re.sub(r'\s+([、。])', r'\1', body)
        if not body:          # 幻聴だけの行は丸ごと落とす
            continue
        out.append(head + body)
    return '\n'.join(out)


def main():
    src = sys.stdin.read()
    before = len(src)
    rules = load_dict()

    text = collapse_repeats(src)
    after_loop = len(text)
    text, hits = apply_dict(text, rules)
    text = tidy(text)

    sys.stdout.write(text)
    if not text.endswith('\n'):
        sys.stdout.write('\n')

    if STATS:
        e = sys.stderr
        print(f'ノイズ除去: {before}字 → {len(text)}字 '
              f'(反復圧縮 -{before - after_loop}字 / 定型句 {len(rules)}件)', file=e)
        for wrong, (right, n) in sorted(hits.items(), key=lambda x: -x[1][1]):
            print(f'  {n:5d}× {wrong} → {right or "(削除)"}', file=e)


if __name__ == '__main__':
    main()
