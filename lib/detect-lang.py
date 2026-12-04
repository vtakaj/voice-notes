#!/usr/bin/env python3
"""ASR_LANG=auto のとき、録音の言語（ja / en）を決める。process-audio.sh が呼ぶ。

  lib/detect-lang.py --title 会議名          会議名の規則だけで決める。決まれば ja か en、決まらなければ終了コード 1
  lib/detect-lang.py --json 認識結果.json    ja で認識した結果（speech-ja の JSON）の英字の割合で決める
  cat 文字起こし | lib/detect-lang.py --text  同じことを標準入力の文章で

判定の順は process-audio.sh が決める: 会議名 → ja での仮認識。
英語の会議を ja のロケールで認識すると、英字と片仮名の混ざった文になり、英字の割合が
日本語の会議（英語の用語が混ざっても 1〜2 割）より明らかに高い。その割合が閾値以上なら en。

環境変数:
  ASR_LANG_EN_TITLES     会議名がこの正規表現（大文字小文字を区別しない）に当たれば en（既定 English|英語）
  ASR_LANG_JA_TITLES     同じく ja（既定 日本語|Japanese）
  ASR_LANG_AUTO_LATIN    en と判定する英字の割合の下限（既定 0.4）
"""
import json
import os
import re
import sys

STATS = '--stats' in sys.argv

def _arg(name):
    if name in sys.argv:
        i = sys.argv.index(name)
        if i + 1 < len(sys.argv):
            return sys.argv[i + 1]
    return None

def log(msg):
    if STATS:
        print(msg, file=sys.stderr)

def from_title(title, env=None):
    """会議名の規則。en / ja、どちらにも当たらなければ None。"""
    env = os.environ if env is None else env
    title = (title or '').strip()
    if not title:
        return None
    for code, var, default in (('en', 'ASR_LANG_EN_TITLES', r'English|英語'),
                               ('ja', 'ASR_LANG_JA_TITLES', r'日本語|Japanese')):
        pat = env.get(var, default)
        try:
            if pat and re.search(pat, title, re.I):
                return code
        except re.error as e:
            print(f'⚠ {var} の正規表現が読めません（{e}）。無視します', file=sys.stderr)
    return None

def latin_ratio(text):
    """空白を除いた文字のうち英字の割合。文字が無ければ 0。"""
    s = re.sub(r'\s', '', text or '')
    if not s:
        return 0.0
    return len(re.findall(r'[A-Za-z]', s)) / len(s)

def threshold(env=None):
    env = os.environ if env is None else env
    try:
        return float(env.get('ASR_LANG_AUTO_LATIN') or 0.4)
    except ValueError:
        return 0.4

def from_text(text, env=None):
    """ja で認識した文章から決める。(言語, 英字の割合)。"""
    r = latin_ratio(text)
    return ('en' if r >= threshold(env) else 'ja'), r

def text_of_json(path):
    with open(path, encoding='utf-8') as f:
        d = json.load(f)
    return ''.join(seg.get('text', '') for seg in d.get('transcription', []))

def main():
    title = _arg('--title')
    if title is not None:
        code = from_title(title)
        if not code:
            log(f'言語: 会議名「{title}」からは決まらない')
            sys.exit(1)
        log(f'言語: {code}（会議名「{title}」から）')
        print(code)
        return
    if _arg('--json'):
        text = text_of_json(_arg('--json'))
    elif '--text' in sys.argv:
        text = sys.stdin.read()
    else:
        sys.exit(__doc__)
    code, r = from_text(text)
    n = len(re.sub(r'\s', '', text))
    log(f'言語: {code}（ja で仮認識した {n} 字のうち英字 {r:.0%}、閾値 {threshold():.0%}）')
    print(code)

if __name__ == '__main__':
    main()
