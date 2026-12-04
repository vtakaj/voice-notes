#!/usr/bin/env python3
"""文字起こしノートに付けるタグを、要約から選ぶ。

方針:
  タグは「あとで同じ案件・同じ話題の録音をまとめて引く」ためのもの。
  表記がゆれると引けなくなるので、LLM に自由に作らせない。
  付けてよいタグは辞書(tags.tsv)に登録したものだけにする。
  辞書は $VN_USER_DATA/tags.tsv、無ければリポジトリの data/tags.tsv（lib/vnpaths.py）。

    1. match() が、辞書のキーワードを要約とタイトルから探す
       → 案件名・顧客名のような固有名詞は、これで確実に付く。
    2. ask_llm() が、辞書の一覧を LLM に見せて主題に合うものを選ばせる
       → 「定例」「セキュリティ」のように、語が出てくるかどうかでは
         決められないタグはここで付く。一覧に無い語は捨てる。
    3. LLM が一覧に無い主題を挙げたら、ノートには書かず候補として貯める
       ($VN_USER_DATA/tag-candidates.tsv)。何度も挙がる語を人が辞書に昇格させる。

  探す先は生の文字起こしではなく要約。文字起こしは誤認識が多く、
  要約は用語集(terms.tsv)で表記が直っているため。

単体で実行すると辞書と候補を確認できる:
    lib/tags.py                 辞書の一覧
    lib/tags.py --candidates    貯まった候補を回数の多い順に
    cat 要約.md | lib/tags.py --pick --title タイトル [--source ノート名] [--stats]
                                タグを1行に1つ、標準出力へ

環境変数:
  TAG_BASE   すべてのノートに付けるタグ（既定 文字起こし）
  TAG_LLM    1 で LLM にも選ばせる、0 でキーワードだけ（既定 1）
  TAG_MAX    LLM が選べる上限（既定 3。キーワードで付く分は数えない）
  SUM_PROVIDER / SUM_MODEL / SUM_BASE_URL  使う LLM（要約と同じ。lib/llm.py）
"""
import collections
import datetime
import os
import re
import sys
import unicodedata

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import vnpaths
from llm import LLM

BASE = os.environ.get('TAG_BASE', '文字起こし')
USE_LLM = os.environ.get('TAG_LLM', '1') != '0'
MAX_PICK = int(os.environ.get('TAG_MAX', '3'))
STATS = '--stats' in sys.argv

_VALID = re.compile(r'^(?!\d+$)[\w/][\w/-]*$')
_NONE = re.compile(r'なし|none|n/a', re.I)

def log(msg):
    if STATS:
        print(msg, file=sys.stderr)

def _lines(path):
    """ファイルの行（改行付き）を読み、すぐ閉じる。"""
    with open(path, encoding='utf-8') as f:
        return f.readlines()

def tags_file():
    """タグ辞書のパス。ユーザー → data/ の順。どちらも無ければ None。"""
    return vnpaths.user_file('tags.tsv')

def cand_file():
    """候補を貯めるファイル。書き込むので、常にユーザーデータの直下。"""
    return os.path.join(vnpaths.user_data_dir(), 'tag-candidates.tsv')

def clean(name):
    """タグ名を Obsidian で使える形にする。使えなければ空文字。"""
    t = unicodedata.normalize('NFKC', name).strip().lstrip('#').strip()
    t = re.sub(r'\s+', '_', t)
    return t if _VALID.match(t) else ''

def _key(s):
    """LLM の返答を辞書と突き合わせるための形。大文字小文字・空白・_ を無視する。"""
    return re.sub(r'[\s_]+', '', unicodedata.normalize('NFKC', s)).lower()

def load(path=None):
    """[(タグ, [機械的に探す語...], [LLM向けのヒント...], 補足), ...] を返す。"""
    out = []
    path = path or tags_file()
    if not path or not os.path.exists(path):
        return out
    for line in _lines(path):
        line = line.rstrip('\n')
        if not line.strip() or line.lstrip().startswith('#'):
            continue
        cols = (line.split('\t') + ['', ''])[:3]
        raw = cols[0].strip()
        tag = clean(raw.lstrip('?'))
        if not tag:
            print(f'⚠ タグに使えない名前なので読み飛ばします: {raw}', file=sys.stderr)
            continue
        words = [w.strip() for w in cols[1].split(',') if w.strip()]
        keys = [w for w in words if not w.startswith('?')]
        hints = [w[1:] for w in words if w.startswith('?')]
        if raw.startswith('?'):
            hints.insert(0, raw[1:])
        else:
            keys.insert(0, raw)
        out.append((tag, keys, hints, cols[2].strip()))
    return out

def _pattern(word):
    """キーワードを探す正規表現。英数字の語は、別の単語の一部には当てない。

    「AI」が「MAIL」に、「PD」が「PDF」に当たるのを防ぐ。
    日本語は分かち書きが無いので部分一致のまま（AIサーチ の AI は拾う）。
    """
    w = unicodedata.normalize('NFKC', word)
    p = re.escape(w)
    if re.match(r'[A-Za-z0-9]', w[0]):
        p = r'(?<![A-Za-z0-9])' + p
    if re.match(r'[A-Za-z0-9]', w[-1]):
        p += r'(?![A-Za-z0-9])'
    return re.compile(p, re.I)

def match(text, vocab):
    """キーワードが出てくるタグを返す。{タグ: 当たった語}"""
    text = unicodedata.normalize('NFKC', text)
    hit = {}
    for tag, keys, _hints, _note in vocab:
        for w in keys:
            if _pattern(w).search(text):
                hit[tag] = w
                break
    return hit

def gist(title, summary):
    """LLM に見せる要点。タイトル・最初の節（概要など）・話題の見出しだけにして主題を絞らせる。

    節の名前はテンプレートで変わるので、名前ではなく「最初の ### 節」を概要として扱う。
    """
    parts = re.split(r'^###(?!#)[^\n]*\n?', summary, flags=re.M)
    overview = (parts[1] if len(parts) > 1 else parts[0]).strip()[:800]
    topics = re.findall(r'^#### *(.+)$', summary, re.M)
    if vnpaths.lang() != 'ja':
        lines = [f'Title: {title}', f'Overview: {overview}']
        if topics:
            lines.append('Topics: ' + ' / '.join(topics))
        return '\n'.join(lines)
    lines = [f'タイトル: {title}', f'概要: {overview}']
    if topics:
        lines.append('話題: ' + ' / '.join(topics))
    return '\n'.join(lines)

def ask_llm(title, summary, vocab):
    """辞書から主題に合うタグを選ばせる。(選んだタグ, 一覧に無い候補) を返す。"""
    listing = []
    en = vnpaths.lang() != 'ja'
    for tag, keys, hints, note in vocab:
        s = f'- {tag}'
        ex = [w for w in keys + hints if _key(w) != _key(tag)]
        if ex:
            s += f' (related: {", ".join(ex)})' if en else f'（関連語: {"、".join(ex)}）'
        if note:
            s += f' … {note}'
        listing.append(s)
    if en:
        prompt = (
            'Choose the tags for the meeting summary below from the [Tag list].\n'
            '- Pick only tags that are a main subject of the meeting. Skip topics that were only '
            'touched on, or that fit only under a broad reading. When in doubt, do not pick.\n'
            f'- At most {MAX_PICK}; fewer is fine. If none fits, write just "none".\n'
            '- Write each tag exactly as it appears in the list, one per line, with no explanation, '
            'symbols or numbering.\n'
            '- If a project, customer or technical area that is not in the list is likely to be a '
            'recurring subject in later meetings, add one last line of the form "New: X, Y" with at most '
            '3 items. Leave that line out if there is none.\n\n'
            '[Tag list]\n' + ('\n'.join(listing) or '(none yet)') + '\n\n'
            '[Meeting summary]\n' + gist(title, summary))
    else:
        prompt = (
            '次の会議要約に付けるタグを、下の【タグ一覧】から選んでください。\n'
            '- 会議の主題になっているものだけを選ぶ。一度触れただけの話題や、'
            '広く解釈すれば当てはまる程度のものは選ばない。迷ったら選ばない。\n'
            f'- 最大{MAX_PICK}個。少なくてよい。当てはまるものが無ければ「なし」とだけ書く。\n'
            '- タグ一覧の表記をそのまま、1行に1つ書く。説明・記号・番号は付けない。\n'
            '- 一覧に無いが、今後の会議でも繰り返し主題になりそうな案件名・顧客名・'
            '技術領域があれば、最後の行に「新規: ○○, ○○」の形で最大3個まで挙げる。'
            '無ければこの行は書かない。\n\n'
            '【タグ一覧】\n' + ('\n'.join(listing) or '（まだありません）') + '\n\n'
            '【会議要約】\n' + gist(title, summary))
    answer = LLM().generate(prompt, max_tokens=256, num_ctx=8192, temperature=0.1,
                            think=False, timeout=300).text

    known = {_key(tag): tag for tag, _k, _h, _n in vocab}
    picked, fresh = [], []
    for ln in answer.split('\n'):
        ln = re.sub(r'^(?:[-*・#]+|\d+[.)、])\s*', '', ln.strip()).strip('「」『』"\'` ')
        m = re.match(r'(?:新規|New)\s*[:：]\s*(.*)$', ln, re.I)
        if m:
            fresh += [c for c in re.split(r'[,、，/]', m.group(1)) if c.strip()]
            continue
        ln = re.split(r'[（(…]', ln)[0].strip()
        if not ln or _NONE.fullmatch(ln):
            continue
        if _key(ln) in known:
            picked.append(known[_key(ln)])
        else:
            fresh.append(ln)
    return picked[:MAX_PICK], fresh

def save_candidates(cands, vocab, title, source):
    """一覧に無かった主題を候補として貯める。同じノートの同じ候補は重ねない。"""
    used = {_key(w) for tag, keys, hints, _n in vocab for w in [tag] + keys + hints}
    cands = [c for c in dict.fromkeys(clean(c) for c in cands)
             if c and not _NONE.fullmatch(c) and _key(c) not in used][:3]
    if not cands:
        return []
    seen = set()
    path = cand_file()
    if os.path.exists(path):
        for line in _lines(path):
            cols = line.rstrip('\n').split('\t')
            if len(cols) >= 3:
                seen.add((cols[1], cols[2]))
    source = source or title
    today = datetime.date.today().isoformat()
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'a', encoding='utf-8') as f:
        for c in cands:
            if (c, source) not in seen:
                f.write(f'{today}\t{c}\t{source}\n')
    return cands

def pick(title, summary, source='', use_llm=None):
    """ノートに付けるタグを返す。先頭は TAG_BASE、続きは辞書に書いた順。"""
    use_llm = USE_LLM if use_llm is None else use_llm
    if len(summary.strip()) < 50:
        use_llm = False
    vocab = load()
    hit = match(title + '\n' + summary, vocab)
    for tag, word in hit.items():
        log(f'  {tag} ← キーワード「{word}」')
    if use_llm:
        try:
            picked, fresh = ask_llm(title, summary, vocab)
        except Exception as e:
            log(f'  ⚠ LLM に選ばせられませんでした（キーワードの分だけ付けます）: {e}')
            picked, fresh = [], []
        for tag in picked:
            if tag not in hit:
                log(f'  {tag} ← LLM')
                hit[tag] = None
        saved = save_candidates(fresh, vocab, title, source)
        if saved:
            log('  辞書に無い候補: ' + '、'.join(saved) + '（lib/tags.py --candidates）')
    tags = [BASE] if clean(BASE) else []
    tags += [tag for tag, _k, _h, _n in vocab if tag in hit and tag not in tags]
    return tags

_FM = re.compile(r'\A---\n(.*?)^---[ \t]*\n', re.S | re.M)
_TAGS_BLOCK = re.compile(r'^tags:[ \t]*(.*)\n((?:[ \t]+-[ \t]*.*\n)*)', re.M)

def read_tags(text):
    """ノートのフロントマターにある tags を返す。"""
    fm = _FM.match(text)
    m = _TAGS_BLOCK.search(fm.group(1)) if fm else None
    if not m:
        return []
    items = re.findall(r'^[ \t]+-[ \t]*(.*)$', m.group(2), re.M)
    if not items and m.group(1).strip():
        items = re.split(r'[,\s]+', m.group(1).strip().strip('[]'))
    return [t.strip().strip('"\'').lstrip('#') for t in items if t.strip()]

def write_tags(text, tags):
    """ノートのフロントマターの tags を差し替える。ほかの項目と本文は触らない。"""
    block = 'tags:\n' + ''.join(f'  - {t}\n' for t in tags)
    fm = _FM.match(text)
    if not fm:
        return f'---\n{block}---\n{text}'
    inner = fm.group(1)
    if _TAGS_BLOCK.search(inner):
        inner = _TAGS_BLOCK.sub(lambda _m: block, inner, count=1)
    else:
        inner += block
    return f'---\n{inner}---\n{text[fm.end():]}'

def merge(existing, new):
    """付け直すとき、人が手で足したタグ（辞書に無いもの）は残す。"""
    managed = {tag for tag, _k, _h, _n in load()} | {BASE}
    return new + [t for t in existing if t not in managed and t not in new]

def _arg(name, default=''):
    if name in sys.argv:
        return sys.argv[sys.argv.index(name) + 1]
    return default

if __name__ == '__main__':
    if '--pick' in sys.argv:
        print('\n'.join(pick(_arg('--title'), sys.stdin.read(), _arg('--source'))))
    elif '--candidates' in sys.argv:
        count = collections.Counter()
        path = vnpaths.user_file('tag-candidates.tsv') or cand_file()
        if os.path.exists(path):
            for line in _lines(path):
                cols = line.rstrip('\n').split('\t')
                if len(cols) >= 3:
                    count[cols[1]] += 1
        print(f'{path}: {len(count)}語')
        for c, n in count.most_common():
            print(f'  {n:>3}回  {c}')
    else:
        v = load()
        print(f'{tags_file() or "(tags.tsv なし)"}: {len(v)}タグ（毎回付けるタグ: {BASE or "なし"}）')
        for tag, keys, hints, note in v:
            ex = '、'.join(keys + [f'?{h}' for h in hints])
            print(f'  {tag:<16} ← {ex:<40} {note}')
