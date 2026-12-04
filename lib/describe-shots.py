#!/usr/bin/env python3
"""録音中に残したスクショ（<BASE>_shots/*.png）の内容を、画像入力に対応した LLM に書き出させる。

  lib/describe-shots.py <shots_dir> [--stats] [--force]
  lib/describe-shots.py <shots_dir> --no-llm      LLM を呼ばず、一覧だけを出す（説明は desc.tsv にあればそれ、無ければ空）

1 枚ごとに LLM（SHOT_PROVIDER / SHOT_MODEL、既定は要約と同じ）へ画像を送り、
画面に写っている資料の内容（見出し・箇条書き・表の数値・図の説明）を日本語で書き出させる。
人の映像しか無い画面は「資料なし」と答えさせる。

結果は <shots_dir>/desc.tsv に溜める（名前<TAB>説明）。既にある画像は再処理しない（--force で全部やり直す）。
標準出力には全枚数ぶんを「秒<TAB>種類<TAB>ファイル名<TAB>説明」で出す（説明は 1 行に畳む）。
  種類: auto=監視が自動で撮った  manual=SwiftBar から  user=⌘⇧3/4 で自分が撮った
process-audio.sh が、これを [mm:ss 画面] 行として文字起こしに差し込み、ノートに画像を埋め込む。

環境変数:
  SHOT_PROVIDER     使うプロバイダ（既定は SUM_PROVIDER。ollama / anthropic / openai）
  SHOT_MODEL        使うモデル（既定は SUM_MODEL。ollama なら ollama show <model> の Capabilities に vision があるもの）
  SHOT_DESCRIBE_PX  渡す前に縮める長辺のピクセル数（既定 1280。文字が読める最小限にして時間を抑える）
"""
import json
import os
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import vnpaths
from llm import LLM

MAX_PX = int(os.environ.get('SHOT_DESCRIBE_PX', '1280'))
STATS = '--stats' in sys.argv
FORCE = '--force' in sys.argv
NO_LLM = '--no-llm' in sys.argv
NONE = '資料なし'
NAME_RE = re.compile(r'^(\d{5,})([mu]?)\.(png|jpg)$')
KIND = {'': 'auto', 'm': 'manual', 'u': 'user'}

PROMPT = (
    'これは会議中にパソコンの画面を撮ったスクリーンショットです。JSON で答えてください。\n'
    'has_material: スライド、文書、表、図、グラフ、コード、ブラウザの画面、チャットの本文など、'
    '会議で見せている「資料」が写っていれば true。'
    '会議アプリの参加者の映像（人の顔やアバター、名前のラベルが付いたタイル）、参加者の一覧、'
    'ツールバーやボタンだけなら false。\n'
    'content: has_material が true のとき、資料の内容を日本語で書き出す。'
    '見出し・箇条書き・表の数値・固有名詞は画面の表記のまま漏らさず書く。'
    '表は「項目: 値」の箇条書き。図やグラフは何を示しているかを 1〜2 文。'
    '箇条書きは「- 」で始め、行は \\n で区切る。要約や感想、前置きは書かない。'
    '読めない箇所は推測で埋めず（読めない）と書く。has_material が false なら空文字。参加者の名前は書かない。'
)
PROMPT_EN = (
    'This is a screenshot of a computer screen taken during a meeting. Answer in JSON.\n'
    'has_material: true if the screen shows "material" being presented in the meeting: slides, a document, '
    'a table, a diagram, a chart, code, a browser page, the body of a chat. '
    'false if it only shows the meeting app\'s participant video (faces or avatars, tiles with name labels), '
    'a participant list, or toolbars and buttons.\n'
    'content: when has_material is true, write out the content of the material in English. '
    'Copy headings, bullet points, figures in tables and proper nouns exactly as shown, leaving nothing out. '
    'Write a table as a bulleted list of "item: value". Describe a diagram or chart in one or two sentences. '
    'Start each bullet with "- " and separate lines with \\n. No summary, no opinion, no preamble. '
    'Where something is unreadable, write (unreadable) rather than guessing. '
    'Empty string when has_material is false. Do not write participants\' names.'
)

def prompt():
    return PROMPT if vnpaths.lang() == 'ja' else PROMPT_EN

SCHEMA = {'type': 'object',
          'properties': {'has_material': {'type': 'boolean'}, 'content': {'type': 'string'}},
          'required': ['has_material', 'content']}

def log(msg):
    if STATS:
        print(msg, file=sys.stderr)

_LLM = None

def llm():
    """画像説明に使う LLM。SHOT_PROVIDER が要約と違うとき、要約用の SUM_MODEL は持ち込まない。"""
    global _LLM
    if _LLM is None:
        sum_provider = (os.environ.get('SUM_PROVIDER') or 'ollama').strip().lower()
        provider = (os.environ.get('SHOT_PROVIDER') or sum_provider).strip().lower()
        model = os.environ.get('SHOT_MODEL') or None
        if provider != sum_provider and model == os.environ.get('SUM_MODEL'):
            model = None
        base_url = os.environ.get('SHOT_BASE_URL') or None
        if provider != sum_provider and base_url == os.environ.get('SUM_BASE_URL'):
            base_url = None
        _LLM = LLM(provider=provider, model=model, base_url=base_url)
    return _LLM

def parse_answer(raw):
    """返事の JSON を読む。コードブロックで囲まれていても読む。読めなければ本文を資料として扱う。"""
    t = (raw or '').strip()
    t = re.sub(r'^```(?:json)?\s*|\s*```$', '', t)
    try:
        ans = json.loads(t)
        if isinstance(ans, dict):
            return ans
    except ValueError:
        pass
    return {'has_material': True, 'content': raw or ''}

def shrink(path):
    """長辺を MAX_PX に縮めた一時ファイルを返す（元が小さければそのまま）。sips は macOS 標準。"""
    tmp = tempfile.NamedTemporaryFile(suffix='.png', delete=False).name
    r = subprocess.run(['sips', '-Z', str(MAX_PX), '-s', 'format', 'png', path, '--out', tmp],
                       capture_output=True, text=True)
    if r.returncode != 0 or not os.path.getsize(tmp):
        os.unlink(tmp)
        return path, None
    return tmp, tmp

def describe(path):
    """1 枚の説明文を返す。失敗したら None。"""
    src, tmp = shrink(path)
    try:
        with open(src, 'rb') as f:
            img = f.read()
    finally:
        if tmp:
            os.unlink(tmp)
    r = llm().generate(prompt(), images=[img], json_schema=SCHEMA, think=False,
                       temperature=0.1, max_tokens=1200, num_ctx=8192)
    ans = parse_answer(r.text)
    if not ans.get('has_material'):
        return NONE
    text = str(ans.get('content', '')).strip()
    text = re.sub(r'^#+\s*', '', text, flags=re.M)
    text = re.sub(r'^\s*[・*]\s*', '- ', text, flags=re.M)
    text = re.sub(r'\n{2,}', '\n', text)
    return text or NONE

def flatten(text):
    """TSV と [mm:ss 画面] 行に入れるため 1 行にする。箇条書きは「／」でつなぐ。"""
    lines = [l.strip() for l in text.split('\n') if l.strip()]
    lines = [re.sub(r'^- ', '', l) for l in lines]
    return '／'.join(lines).replace('\t', ' ')

def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    if not args:
        sys.exit(__doc__)
    d = args[0]
    if not os.path.isdir(d):
        return
    shots = sorted(f for f in os.listdir(d) if NAME_RE.match(f))
    if not shots:
        return
    tsv = os.path.join(d, 'desc.tsv')
    done = {}
    if os.path.exists(tsv) and not FORCE:
        for ln in open(tsv, encoding='utf-8'):
            if '\t' in ln:
                k, v = ln.rstrip('\n').split('\t', 1)
                done[k] = v.replace('\\n', '\n')
    todo = [] if NO_LLM else [f for f in shots if f not in done]
    if not NO_LLM:
        log(f'画面の説明: {len(shots)}枚（新規 {len(todo)}）モデル {llm() if todo else "-"}')
    import time
    for f in todo:
        t0 = time.time()
        try:
            text = describe(os.path.join(d, f))
        except Exception as e:
            log(f'  ⚠ {f}: 説明に失敗 {e!r}。この画面は説明なしで載せる')
            text = ''
        if text is None:
            text = ''
        done[f] = text
        with open(tsv, 'a', encoding='utf-8') as out:
            out.write(f + '\t' + text.replace('\n', '\\n') + '\n')
        head = flatten(text)[:60] or '(空)'
        log(f'  {f}: {time.time() - t0:.0f}秒 {head}')
    for f in shots:
        m = NAME_RE.match(f)
        text = done.get(f, '')
        print('\t'.join([str(int(m.group(1))), KIND[m.group(2)], f, flatten(text)]))

if __name__ == '__main__':
    main()
