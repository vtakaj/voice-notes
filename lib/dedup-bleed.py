#!/usr/bin/env python3
"""相手の声がマイクに漏れてできた「自分」の重複セグメントを落とす。

スピーカーで聞いていると、相手の声が mic 側にも入り、同じ発言が sys（相手）と
mic（自分）の両方で文字起こしされる。mic 側の各セグメントについて、同じ時間帯の
相手セグメントに同じ文があれば、漏れ込みとして落とす。

  使い方: lib/dedup-bleed.py [--stats] mic.tsv sys.tsv > 残したmic.tsv
  入力:   開始(ms) <TAB> 話者 <TAB> 本文 <TAB> 終了(ms)   （process-audio.sh が作る）
  出力:   残した mic の行（入力と同じ形式）。統計は --stats で標準エラーに出す

判定は「迷ったら残す」。自分の発言を消すほうが、重複が残るより害が大きい。
  ・時間は開始時刻ではなく区間の重なりで見る。whisper の文の切り方はトラックごとに違い、
    相手側の長い 1 文の後半だけが mic 側で別セグメントになる（開始が 10 秒以上ずれる）ため
  ・短い文は判定しない。「はい」「そうですね」は、自分の相づちと漏れ込みを文字では区別できない
  ・相手側の文字起こしが飛ばした一節は、漏れ込みでも残る（比べる相手がない）
  ・漏れ込みと自分の発言が 1 セグメントに混ざったものは、一致率が下がるので丸ごと残る
"""
import re
import sys

# 区間の前後に持たせる余裕（ミリ秒）。whisper のセグメント時刻は 1〜2 秒ずれることがある。
# 広げすぎると、相手の言葉を少し後で復唱した自分の発言まで落とす。
SLACK_MS = 2000
# mic 側の「2 文字の並び」のうち、相手側にもある割合がこれ以上なら漏れ込みとみなす。
# 漏れた音は音質が悪く、同じ発言でも数文字は違う文字起こしになるので 1.0 にはしない。
THRESHOLD = 0.6
# 句読点と空白を除いてこの文字数に満たない文は判定しない（残す）。
MIN_CHARS = 6

STATS = '--stats' in sys.argv


def norm(text):
    """比較用に句読点と空白を落とす（process-audio.sh の重複除去と同じ文字）。"""
    return re.sub(r'[ 　、。,.!?！？]', '', text)


def bigrams(text):
    t = norm(text)
    return {t[i:i + 2] for i in range(len(t) - 1)}


def load(path):
    """TSV を (開始ms, 終了ms, 本文, 元の行) の一覧にする。読めない行は捨てずに素通しする。"""
    rows = []
    with open(path, encoding='utf-8') as f:
        for line in f:
            line = line.rstrip('\n')
            if not line:
                continue
            cols = line.split('\t')
            try:
                start = int(cols[0])
                end = int(cols[3]) if len(cols) > 3 else start
            except (ValueError, IndexError):
                start = end = None
            rows.append((start, end, cols[2] if len(cols) > 2 else '', line))
    return rows


def is_bleed(start, end, text, others):
    if start is None or len(norm(text)) < MIN_CHARS:
        return False
    mine = bigrams(text)
    theirs = set()
    for o_start, o_end, o_text, _ in others:
        if o_start is None:
            continue
        if o_start - SLACK_MS <= end and o_end + SLACK_MS >= start:
            theirs |= bigrams(o_text)
    return len(mine & theirs) / len(mine) >= THRESHOLD


def main():
    paths = [a for a in sys.argv[1:] if not a.startswith('--')]
    if len(paths) != 2:
        sys.exit('使い方: dedup-bleed.py [--stats] mic.tsv sys.tsv')
    mic, others = load(paths[0]), load(paths[1])

    dropped = 0
    for start, end, text, line in mic:
        if is_bleed(start, end, text, others):
            dropped += 1
        else:
            print(line)

    if STATS:
        print(f'漏れ込みの除去: 自分 {len(mic)}セグメント → {len(mic) - dropped} '
              f'(相手と同じ文 {dropped}件を除去)', file=sys.stderr)


if __name__ == '__main__':
    main()
