#!/usr/bin/env python3
"""会議の文字起こしを要約する。標準入力→標準出力。

要点は「生成しっぱなしにしない」こと。LLM（とくにローカルLLM）は
  ・文の途中でいきなり停止する
  ・後半のセクションを丸ごと省略する
ことがあるため、生成のたびに完結性を検証し、駄目なら作り直す。

  1. num_ctx を文字起こしの長さに合わせて自動で決める（ollama のときだけ。入力の切り捨てを防ぐ）
  2. 生成 → テンプレートの節が揃っているか・文末が途切れていないかを検証
  3. 不合格なら再生成（最大 RETRIES 回）。全滅なら最良のものを返して警告する

プロンプトと検証の条件は要約テンプレート（data/templates/<名前>.md、
ユーザーの $VN_USER_DATA/templates/<名前>.md が同名なら優先）から決める。
テンプレートはフロントマター（sections / task_table / title）と、LLM に渡す本文からなる。
本文のプレースホルダ {{PROFILE}} {{ME}} {{TERMS}} {{SECTIONS}} は生成のたびに差し込む。

使い方:
  cat transcript.txt | lib/summarize.py            # 要約を標準出力へ
  cat transcript.txt | lib/summarize.py --stats    # 経過を標準エラーへ
  ... --title-file PATH       抽出したタイトルを PATH に書く（title: false のテンプレートでは空）
  ... --template NAME         テンプレートを指定（SUM_TEMPLATE と同じ。名前か .md のパス）
  lib/summarize.py --list-templates        使えるテンプレートを「名前<TAB>表示名<TAB>説明<TAB>場所」で一覧
  lib/summarize.py --check-template PATH   テンプレートのフロントマターだけを検証（名前でもよい）

環境変数:
  SUM_TEMPLATE  要約テンプレート（既定 minutes）
  SUM_LANG      要約の言語（ja / en。既定は ASR_LANG）。en なら <名前>.en.md のテンプレートと英語の指示を使う
  PROFILE_FILE  業種・役割の文（既定 $VN_USER_DATA/profile.txt。{{PROFILE}} に入る）
  SUM_PROVIDER / SUM_MODEL / SUM_BASE_URL  使う LLM（lib/llm.py）
  SUM_CTX       コンテキスト長を固定したいとき（ollama のみ。既定は自動）
  SUM_RETRIES   再生成の上限（既定 3）
"""
import os
import re
import sys

_LIB = os.path.dirname(os.path.realpath(__file__))
_ROOT = os.path.dirname(_LIB)
sys.path.insert(0, _LIB)
import terms
import vnpaths
from llm import LLM, LLMError

RETRIES = int(os.environ.get('SUM_RETRIES', '3'))
NUM_PREDICT = 8192
API_MAX_TOKENS = 16000
STATS = '--stats' in sys.argv
TITLE_MAX = {'ja': 20, 'en': 60}

def lang():
    return vnpaths.lang()

def title_max():
    return TITLE_MAX.get(lang(), TITLE_MAX['ja'])

def none_word():
    return 'なし' if lang() == 'ja' else 'None'

def _arg(name, default=None):
    """コマンドライン引数 name の次の値を返す。"""
    if name in sys.argv:
        i = sys.argv.index(name)
        if i + 1 < len(sys.argv):
            return sys.argv[i + 1]
    return default

TITLE_FILE = _arg('--title-file')

class TemplateError(Exception):
    """テンプレートを読めない・形式が正しくない。メッセージは日本語。"""

PLACEHOLDERS = ('{{PROFILE}}', '{{ME}}', '{{TERMS}}', '{{SECTIONS}}')
DEFAULT_SECTIONS = ['概要', '議題ごとの詳細', '決定事項', 'タスク', '未決・要確認事項']

def _scalar(v):
    """フロントマターの値。前後の引用符だけを外す。"""
    v = v.strip()
    if len(v) >= 2 and v[0] == v[-1] and v[0] in '"\'':
        v = v[1:-1]
    return v

def parse_frontmatter(text):
    """先頭の --- で囲んだフロントマターを読み、(dict, 本文) を返す。

    解釈するのは「key: value」と、値が空の key の下に続く「- item」のリストだけ。
    それ以上の YAML（入れ子・インラインのリスト・複数行の文字列）は使わない。
    フロントマターが無ければ ({}, 全文)。読めない行があれば TemplateError。
    """
    lines = text.split('\n')
    if not lines or lines[0].strip() != '---':
        return {}, text
    try:
        end = next(i for i in range(1, len(lines)) if lines[i].strip() == '---')
    except StopIteration:
        raise TemplateError('フロントマターの終わりの「---」がありません') from None
    meta, cur = {}, None
    for no, ln in enumerate(lines[1:end], start=2):
        if not ln.strip() or ln.lstrip().startswith('#'):
            continue
        m = re.match(r'^\s*-\s*(.*)$', ln)
        if m and cur is not None:
            meta[cur].append(_scalar(m.group(1)))
            continue
        m = re.match(r'^([A-Za-z_][\w-]*)\s*:\s*(.*)$', ln)
        if not m:
            raise TemplateError(f'フロントマターの {no} 行目を読めません（使えるのは「key: value」'
                                f'「  - item」「# コメント」と空行だけ）: {ln.strip()}')
        key, val = m.group(1), m.group(2).strip()
        if val == '':
            meta[key], cur = [], key
        else:
            meta[key], cur = _scalar(val), None
    return meta, '\n'.join(lines[end + 1:]).strip('\n')

def _truthy(v, default=True):
    if v is None or v == '' or v == []:
        return default
    return str(v).strip().lower() in ('true', 'yes', 'on', '1')

class Template:
    """要約テンプレート。sections（### 見出しの名前の一覧）、task_table、title、本文を持つ。"""

    def __init__(self, key, path, meta, body):
        self.key = key
        self.path = path
        self.meta = meta
        self.body = body
        self.name = str(meta.get('name') or key)
        self.description = str(meta.get('description') or '')
        secs = meta.get('sections') or []
        if isinstance(secs, str):
            secs = [secs]
        self.sections = [re.sub(r'^#+\s*', '', s).strip() for s in secs if s.strip()]
        tt = meta.get('task_table')
        self.task_table = re.sub(r'^#+\s*', '', tt).strip() if isinstance(tt, str) and tt.strip() else None
        self.title = _truthy(meta.get('title'), default=True)

    @property
    def headings(self):
        """本文の見出し（### 付き）。"""
        return ['### ' + s for s in self.sections]

    def check(self):
        """フロントマターの問題のリストを返す（空なら合格）。"""
        problems = []
        if not self.body.strip():
            problems.append('本文（LLM に渡す指示）がありません')
        if not isinstance(self.meta.get('sections'), list) or not self.sections:
            problems.append('sections がありません（「sections:」の下に「  - 節の名前」を並べる）')
        if len(set(self.sections)) != len(self.sections):
            problems.append('sections に同じ名前が重複しています')
        if self.task_table and self.task_table not in self.sections:
            problems.append(f'task_table「{self.task_table}」が sections にありません')
        t = self.meta.get('title')
        if t is not None and str(t).strip().lower() not in (
                'true', 'false', 'yes', 'no', 'on', 'off', '1', '0'):
            problems.append(f'title は true か false にしてください（いまは「{t}」）')
        for ph in sorted(set(re.findall(r'\{\{[^{}]*\}\}', self.body)) - set(PLACEHOLDERS)):
            problems.append(f'知らないプレースホルダ {ph}（使えるのは {" ".join(PLACEHOLDERS)}）')
        for k in sorted(set(self.meta) - {'name', 'description', 'sections', 'task_table', 'title'}):
            problems.append(f'知らない項目「{k}」（無視されます）')
        return problems

def load_template(name_or_path=None):
    """名前かパスからテンプレートを読む。省略時は SUM_TEMPLATE（既定 minutes）。"""
    name_or_path = name_or_path or os.environ.get('SUM_TEMPLATE') or 'minutes'
    path = vnpaths.template_path(name_or_path)
    if not os.path.exists(path):
        names = '、'.join(vnpaths.template_names()) or '(なし)'
        raise TemplateError(f'要約テンプレート「{name_or_path}」がありません（{path}）。'
                            f'使えるもの: {names}')
    try:
        with open(path, encoding='utf-8') as f:
            text = f.read()
    except OSError as e:
        raise TemplateError(f'テンプレートを読めません: {e}') from None
    try:
        meta, body = parse_frontmatter(text)
    except TemplateError as e:
        raise TemplateError(f'{path}: {e}') from None
    return Template(vnpaths.template_key(path), path, meta, body)

_TMPL = None
SECTIONS = ['### ' + s for s in DEFAULT_SECTIONS]

def use_template(tmpl):
    """以降の検証・整形・生成に使うテンプレートを切り替える。"""
    global _TMPL, SECTIONS
    _TMPL = tmpl
    SECTIONS = list(tmpl.headings)
    return tmpl

def template():
    """使用中のテンプレート。まだ無ければ --template / SUM_TEMPLATE から読む。"""
    if _TMPL is None:
        use_template(load_template(_arg('--template')))
    return _TMPL

def _task_name(tmpl=None):
    tmpl = tmpl or template()
    return tmpl.task_table

_HEADING_SPACE = re.compile(r'^###[ \t\u3000]+([^ \t\u3000#][^\n]*?)[ \t\u3000]*$', re.M)

def normalize_headings(text):
    """節の見出しの空白の違いだけを揃える（照合用）。それ以上の正規化はしない。"""
    return _HEADING_SPACE.sub(r'### \1', text)

def _section(text, heading):
    """見出し heading（### 付き）の下から次の ### 見出しまでを返す。無ければ None。"""
    if heading not in text:
        return None
    return re.split(r'^###(?!#)', text.split(heading, 1)[1], maxsplit=1, flags=re.M)[0]

def task_table(text, tmpl=None):
    """タスク表（テンプレートの task_table の節）の本体行を [[やること, 担当, 期限], ...] で返す。

    ヘッダー行（やること | 担当 | 期限）と区切り行（|---|---|---|）は除く。
    表が無い・テンプレートに task_table が無ければ空リスト。
    """
    name = _task_name(tmpl)
    sec = _section(normalize_headings(text), f'### {name}') if name else None
    if sec is None:
        return []
    rows = []
    for ln in sec.split('\n'):
        ln = ln.strip()
        if not ln.startswith('|'):
            continue
        cells = [c.strip() for c in ln.strip('|').split('|')]
        if all(re.fullmatch(r':?-+:?', c) for c in cells):
            if rows:
                rows.pop()
            continue
        if cells and cells[0] in TASK_HEADERS:
            continue
        rows.append(cells)
    return rows

TASK_HEADERS = ('やること', 'Task', 'Tasks', 'Action', 'Item', 'What')

def load_me():
    """会議で自分がどう呼ばれるか（me.txt。ユーザー → data/ の順）を読む。"""
    path = vnpaths.user_file('me.txt')
    if not path:
        return []
    out = []
    with open(path, encoding='utf-8') as f:
        for line in f:
            line = re.sub(r'\s*#.*$', '', line).strip()
            if line:
                out.append(line)
    return out

ME = []

def me_block():
    """自分の呼ばれ方をプロンプトに伝える文面。"""
    if not ME:
        return ''
    if lang() != 'ja':
        names = ', '.join(f'"{n}"' for n in ME)
        return (f'\n[How you are addressed]\n'
                f'Lines marked [time 自分] in the transcript are your own words. '
                f'In meetings you are called {names}.\n'
                f'For tasks you took on, and tasks others asked of these names, '
                f'write "{ME[0]}" as the owner.\n')
    names = '」「'.join(ME)
    return (f'\n【自分の呼ばれ方】\n'
            f'文字起こしの [時刻 自分] はあなた自身の発言です。'
            f'あなたは会議で「{names}」と呼ばれます。\n'
            f'あなたが引き受けたタスクや、相手がこの名前に向かって依頼した'
            f'タスクの担当は「{ME[0]}」と書いてください。\n')

def profile_path():
    """業種・役割の文のパス（PROFILE_FILE、既定 $VN_USER_DATA/profile.txt）。"""
    return os.path.expanduser(os.environ.get('PROFILE_FILE')
                              or os.path.join(vnpaths.user_data_dir(), 'profile.txt'))

def profile_text():
    """{{PROFILE}} に入れる文。# で始まる行はコメントとして除く。無ければ空。

    SUM_LANG が ja 以外のとき: PROFILE_FILE の言語版（profile.en.txt）→ PROFILE_FILE が同梱プリセットの
    写しならそのプリセットの言語版 → PROFILE_FILE の順。
    """
    path = profile_path()
    if lang() != 'ja':
        path = vnpaths.localized(path)
        if path == profile_path() and os.path.exists(path):
            path = _shipped_profile_twin(path) or path
    if not os.path.exists(path):
        return ''
    with open(path, encoding='utf-8') as f:
        lines = [ln.rstrip() for ln in f if not ln.lstrip().startswith('#')]
    return '\n'.join(lines).strip('\n')

def _shipped_profile_twin(path):
    """path が data/profiles/<名前>.txt と同じ内容なら、その言語版のパス。無ければ None。"""
    d = os.path.join(vnpaths.DATA, 'profiles')
    if not os.path.isdir(d):
        return None
    try:
        with open(path, 'rb') as f:
            mine = f.read()
    except OSError:
        return None
    for name in sorted(os.listdir(d)):
        p = os.path.join(d, name)
        if not name.endswith('.txt') or vnpaths._LANG_SUFFIX.search(name[:-4]):
            continue
        twin = vnpaths.localized(p)
        if twin == p:
            continue
        try:
            with open(p, 'rb') as f:
                if f.read() == mine:
                    return twin
        except OSError:
            continue
    return None

def build_prompt(tmpl, transcript):
    """テンプレートの本文にプレースホルダを差し込み、文字起こしを付けたプロンプトを返す。

    {{ME}} と {{TERMS}} が本文に無ければ、従来どおり末尾に足す（プレースホルダの無い古い本文の互換）。
    """
    body = tmpl.body.rstrip('\n')
    me, glossary = me_block(), terms.build_prompt_block()
    body = (body.replace('{{PROFILE}}', profile_text())
                .replace('{{SECTIONS}}', '\n'.join(tmpl.headings)))
    tail = ''
    if '{{ME}}' in body:
        body = body.replace('{{ME}}', me)
    else:
        tail += me
    if '{{TERMS}}' in body:
        body = body.replace('{{TERMS}}', glossary)
    else:
        tail += glossary
    if tail:
        body += '\n' + tail
    label = '文字起こし' if lang() == 'ja' else 'Transcript'
    return f'{body.rstrip()}\n\n{label}:\n{transcript}'

def log(msg):
    if STATS:
        print(msg, file=sys.stderr)

def pick_ctx(transcript):
    """文字起こしが収まるコンテキスト長を選ぶ。

    日本語はおよそ1文字=1トークン強。プロンプトと出力の分も足して余裕を取る。
    """
    if os.environ.get('SUM_CTX'):
        return int(os.environ['SUM_CTX'])
    need = int(len(transcript) * 1.4) + 2000 + NUM_PREDICT
    for size in (16384, 32768, 65536, 131072):
        if need <= size:
            return size
    return 131072

TITLE_RE = re.compile(r'^[#\s]*(?:タイトル|Title)[:：]\s*(.+?)\s*$', re.M | re.I)

def split_title(text):
    """先頭の「タイトル: ○○」を切り出し、(タイトル, 本文) を返す。"""
    m = TITLE_RE.search(text)
    if not m:
        return '', text
    title = m.group(1).strip().strip('「」『』"\'“”').rstrip('。.')
    body = (text[:m.start()] + text[m.end():]).lstrip('\n')
    return title, body

def validate(text, tmpl=None):
    """要約が完結しているかを調べ、問題のリストを返す（空なら合格）。

    節の一覧とタスク表の有無は、テンプレート（省略時は使用中のもの）に従う。
    task_table が無いテンプレートでは、表の検査（列数・担当の曖昧語）を行わない。
    """
    tmpl = tmpl or template()
    problems = []
    _, text = split_title(text)
    text = normalize_headings(text)
    missing = [s for s in tmpl.headings if s not in text]
    if missing:
        problems.append('欠落: ' + ', '.join(s.lstrip('# ') for s in missing))
    last = text.rstrip().split('\n')[-1].strip()
    if last and not NONE_LINE.match(last) and not LINE_END.search(last):
        problems.append(f'文末が途切れている: …{last[-30:]}')
    head = f'### {tmpl.task_table}' if tmpl.task_table else None
    task = _section(text, head) if head else None
    if task is not None:
        rows = task_table(text, tmpl)
        bullets = [l for l in task.split('\n') if l.strip().startswith('- ')]
        label = tmpl.task_table
        if rows:
            ng = [r for r in rows if len(r) != 3 or not all(r)]
            if ng:
                problems.append(f'{label}の表が3列（やること/担当/期限）になっていない（{len(ng)}/{len(rows)}行）')
            w = next((w for r in rows if len(r) > 1 for w in [vague_owner(r[1])] if w), None)
            if w:
                problems.append(f'担当が曖昧: 「{w}」ではなく人名か「未定」にする')
        elif bullets:
            problems.append(f'{label}が表ではなく箇条書きで書かれている')
        elif not NONE_WORD.search(task):
            problems.append(f'{label}が列挙されていない')
    left = terms.find_leftovers(text)
    if left:
        u = sorted({f'{w}→{r}' for w, r in left})[:4]
        problems.append('誤認識が残っている: ' + '、'.join(u))
    return problems

LINE_END = re.compile(r'(?:[。！？）\)】」.|?!:"\'*]|まで|未定|なし|none|n/a|tbd)$', re.I)
NONE_WORD = re.compile(r'なし|\bnone\b|\bn/a\b', re.I)
VAGUE_OWNERS_JA = ('関係者', '担当者', '他の参加者', '各担当')
VAGUE_OWNERS_EN = ('team', 'everyone', 'all', 'stakeholders', 'participants', 'members',
                   'owners', 'someone', 'the team', 'others')

def vague_owner(cell):
    """担当のセルに曖昧な言い換えがあればその語、無ければ None。英語は単語単位で見る。"""
    for w in VAGUE_OWNERS_JA:
        if w in cell:
            return w
    for w in VAGUE_OWNERS_EN:
        if re.search(r'(?<![A-Za-z])' + re.escape(w) + r'(?![A-Za-z])', cell, re.I):
            return w
    return None

_DEEP_SECTIONS = set(DEFAULT_SECTIONS) | {'保留・次回確認事項'}
OLD_SECTION = {'### 保留・次回確認事項': '### 未決・要確認事項'}
_SECTION_RE = {}

def section_line_re(tmpl=None):
    """節の見出し行を見つける正規表現（テンプレートごと）。"""
    tmpl = tmpl or template()
    names = list(tmpl.sections)
    if '### 未決・要確認事項' in tmpl.headings:
        names.append('保留・次回確認事項')
    key = tuple(names)
    if key not in _SECTION_RE:
        deep = [re.escape(n) for n in names if n in _DEEP_SECTIONS]
        shallow = [re.escape(n) for n in names if n not in _DEEP_SECTIONS]
        alts = []
        if deep:
            alts.append(r'#{0,4}[ \t\u3000]*(' + '|'.join(deep) + ')')
        if shallow:
            alts.append(r'#{0,3}[ \t\u3000]*(' + '|'.join(shallow) + ')')
        _SECTION_RE[key] = re.compile(r'^(?:' + '|'.join(alts) + r')[ \t\u3000]*$') if alts else None
    return _SECTION_RE[key]

TASK_CHECKBOX = re.compile(r'^([ \t]*- )\[[ xX]?\][ \t]*')

NONE_LINE = re.compile(
    r'^[ \t]*(?:-[ \t]*)?'
    r'(?:\[[ xX]?\][ \t]*)?'
    r'(?:[（(]?(?:自分|相手|未定)[）)]?[ \t]*)?'
    r'(?:[（(][^）)]*[）)][ \t]*)?'
    r'(?:なし|none|n/a)[ \t]*\.?[ \t]*$', re.I)

ASPECT_LABEL = re.compile(
    r'^([ \t]*)-[ \t]+(?:\*\*)?'
    r'(?:背景・経緯|背景|経緯|議論された内容|議論内容|議論|'
    r'出た懸念や反対意見|懸念や反対意見|懸念|反対意見|'
    r'結論または現時点の状態|結論・現時点の状態|現時点の状態|結論|'
    r'Background|Context|Discussion|Concerns|Conclusion|Outcome|Status|Decision)'
    r'(?:\*\*)?[ \t]*[:：][ \t]*(?:\*\*[ \t]*)?')

def sanitize(t):
    """モデルが書式指示を外したときの保険。process-audio.sh の sed と同じ規則。"""
    tmpl = template()
    sec_re = section_line_re(tmpl)
    out = []
    for ln in t.split('\n'):
        if sec_re:
            m = sec_re.match(ln)
            if m:
                ln = '### ' + next(g for g in m.groups() if g)
        if OLD_SECTION.get(ln) in tmpl.headings:
            ln = OLD_SECTION[ln]
        ln = ASPECT_LABEL.sub(r'\1- ', ln)
        if ln.lstrip().startswith('|'):
            ln = ln.strip().replace('担当未確定', '未定')
        if NONE_LINE.match(ln):
            ln = none_word()
        ln = re.sub(r'^([ \t]*)(\*[ \t]+|・[ \t]*)', r'\1- ', ln)
        ln = TASK_CHECKBOX.sub(r'\1', ln)
        ln = re.sub(r'^([ \t]*- )\[\d+:\d+[^\]]*\][ \t]*', r'\1', ln)
        out.append(ln)
    return '\n'.join(out).strip()

_LLM = None

def llm():
    """要約に使う LLM（SUM_PROVIDER / SUM_MODEL / SUM_BASE_URL）。"""
    global _LLM
    if _LLM is None:
        _LLM = LLM()
    return _LLM

def _timeout():
    """要約 1 回のタイムアウト。ollama で LLM_TIMEOUT が無ければ従来どおり 3600 秒（長い会議の要約は遅い）。"""
    if llm().provider == 'ollama' and not os.environ.get('LLM_TIMEOUT'):
        return 3600
    return None

def max_tokens():
    return NUM_PREDICT if llm().provider == 'ollama' else API_MAX_TOKENS

def generate(transcript, ctx, temperature):
    """1 回生成し、(整形した本文, done_reason, 出力トークン数) を返す。"""
    prompt = build_prompt(template(), transcript)
    r = llm().generate(prompt, max_tokens=max_tokens(), num_ctx=ctx,
                       temperature=temperature, timeout=_timeout())
    return sanitize(r.text), r.done_reason, r.usage.get('output_tokens')

def _gist(body, tmpl=None):
    """タイトル作りに渡す要点。最初の節（概要など）だけ。2 つ目の節が無ければ先頭から。"""
    tmpl = tmpl or template()
    if len(tmpl.headings) >= 2 and tmpl.headings[1] in body:
        body = body.split(tmpl.headings[1])[0]
    return body[:600]

def make_title(body):
    """タイトルが長すぎる/無いときに、タイトルだけを作り直す。

    要約本文の作り直しは高くつくので、概要だけを渡した短い生成に切り替える。
    それでも収まらなければ、末尾の助詞を落として整えたうえで切り詰める。
    """
    gist = _gist(body)
    if lang() == 'ja':
        prompt = (f'次の会議要約に日本語のタイトルを1つ付けてください。\n'
                  f'条件: {title_max()}文字以内（厳守）。主題が分かる具体的な語を使う。'
                  f'「会議」「打ち合わせ」だけの一般語にしない。'
                  f'記号・鍵括弧・句点を付けない。タイトルだけを1行で出力する。\n\n'
                  f'{gist}')
    else:
        prompt = (f'Give the meeting summary below one title, in English.\n'
                  f'Rules: at most {title_max()} characters (strict). Use concrete words that '
                  f'name the subject; do not stop at generic words such as "meeting" or "sync". '
                  f'No quotes, no symbols, no trailing period. Output the title alone, on one line.\n\n'
                  f'{gist}')
    cands = []
    for i in range(3):
        try:
            t = llm().generate(prompt, max_tokens=64, num_ctx=4096,
                               temperature=0.2 + 0.2 * i, timeout=300).text
        except Exception:
            break
        t = t.strip().split('\n')[0].strip().strip('「」『』"\'“”#*- ').rstrip('。.')
        t = re.sub(r'^(?:タイトル|Title)[:：]\s*', '', t, flags=re.I)
        if not t:
            continue
        cands.append(t)
        log(f'  タイトル再生成{i + 1}: {t} ({len(t)}文字)')
        if len(t) <= title_max():
            return t
    if not cands:
        return ''
    return shorten(min(cands, key=len))

_EN_TAIL = re.compile(r'(?:\s+(?:and|or|of|for|the|a|an|with|on|in|to|at|by|about)|[\s,;:\-–—])+$', re.I)

def shorten(t):
    """長すぎるタイトルを、語の途中ではなく区切りで切り詰める。"""
    limit = title_max()
    if lang() != 'ja':
        t = re.sub(r'\s+(?:meeting|sync|call|session)$', '', t.strip(), flags=re.I)
        if len(t) <= limit:
            return t
        for sep in (' - ', ' – ', ': ', ', ', ' and ', ' '):
            i = t.rfind(sep, 0, limit + 1)
            if i >= 12:
                return _EN_TAIL.sub('', t[:i])
        return _EN_TAIL.sub('', t[:limit])
    for _ in range(3):
        if len(t) <= limit:
            return t
        m = re.search(r'(会議|ミーティング|打ち合わせ|の件|について|に関する検討|の検討)$', t)
        if not m:
            break
        t = t[:m.start()].rstrip('のとに、')
    if len(t) <= limit:
        return t
    for sep in ('、', 'および', 'ならびに', 'と', 'に関する', 'の'):
        i = t.rfind(sep, 0, limit + 1)
        if i >= 6:
            return re.sub(r'[のとにでをはがへやも、]+$', '', t[:i])
    return re.sub(r'[のとにでをはがへやも、]+$', '', t[:limit])

def emit(text):
    """タイトルを分離し、本文だけを標準出力へ。タイトルは --title-file へ。

    title: false のテンプレートではタイトルを作らず、--title-file は空にする。
    """
    text = terms.apply(text)
    title, body = split_title(text)
    if not template().title:
        title = ''
    elif not title or len(title) > title_max():
        log(f'  タイトル要調整（{len(title)}文字）→ 作り直します')
        title = make_title(body) or shorten(title)
    if TITLE_FILE:
        with open(TITLE_FILE, 'w', encoding='utf-8') as f:
            f.write(title + '\n' if title else '')
    log(f'  タイトル: {title or "(なし)"}')
    sys.stdout.write(body.strip() + '\n')

def list_templates():
    """使えるテンプレートを「名前<TAB>表示名<TAB>説明<TAB>場所(user|builtin)」で出す。"""
    user_dir = os.path.join(vnpaths.user_data_dir(), 'templates')
    for key, path in vnpaths.template_names().items():
        where = 'user' if os.path.dirname(path) == user_dir else 'builtin'
        try:
            t = load_template(vnpaths.template_path(key))
            name, desc = t.name, t.description
        except TemplateError as e:
            name, desc = key, f'⚠ {e}'
        print('\t'.join([key, name, desc.replace('\t', ' '), where]))

def check_template(name_or_path):
    """テンプレートのフロントマターを検証する。合格なら 0、問題があれば 1。"""
    try:
        t = load_template(name_or_path)
    except TemplateError as e:
        print(f'❌ {e}', file=sys.stderr)
        return 1
    problems = t.check()
    fatal = [p for p in problems if not p.startswith('知らない項目')]
    for p in problems:
        print(f'{"❌" if p in fatal else "⚠️"} {t.path}: {p}', file=sys.stderr)
    if fatal:
        return 1
    tt = f'、表: {t.task_table}' if t.task_table else ''
    print(f'OK: {t.key}（{t.name}）節 {len(t.sections)} 個: {" / ".join(t.sections)}{tt}'
          f'、タイトル: {"あり" if t.title else "なし"}')
    return 0

def main():
    global ME
    if '--list-templates' in sys.argv:
        list_templates()
        return
    if '--check-template' in sys.argv:
        sys.exit(check_template(_arg('--check-template') or os.environ.get('SUM_TEMPLATE')))
    try:
        tmpl = template()
    except TemplateError as e:
        sys.exit(f'要約: {e}')
    ME = load_me()
    transcript = sys.stdin.read().strip()
    if len(transcript) < 50:
        sys.exit('文字起こしが短すぎます')

    try:
        model = llm()
    except LLMError as e:
        sys.exit(f'要約: {e}')
    ctx = pick_ctx(transcript) if model.provider == 'ollama' else None
    log(f'要約: {model} テンプレート={tmpl.key}'
        + (f' num_ctx={ctx}' if ctx else '') + f' 文字起こし{len(transcript)}字')

    best, best_problems = None, None
    for attempt in range(1, RETRIES + 1):
        try:
            text, reason, evals = generate(transcript, ctx, 0.3 + 0.1 * (attempt - 1))
        except LLMError as e:
            log(f'  試行{attempt}: ⚠ {e}')
            if best is None:
                sys.exit(f'要約: {e}')
            break
        problems = validate(text)
        log(f'  試行{attempt}: {len(text)}字 done={reason} tokens={evals} '
            + ('OK' if not problems else '／'.join(problems)))
        if reason == 'length':
            problems.append(f'生成上限({max_tokens()})に到達')
        elif reason == 'refusal':
            problems.append('モデルが応答を拒否した（stop_reason=refusal）')
        if not problems:
            emit(text)
            return
        if best is None or (len(problems), -len(text)) < (len(best_problems), -len(best)):
            best, best_problems = text, problems

    if best is None:
        sys.exit('要約: 生成に失敗しました')
    log(f'⚠ {RETRIES}回とも検証に通りませんでした。最良のものを出力します: '
        + '／'.join(best_problems))
    emit(best)
    print('要約の再生成が上限に達しました（内容が不完全な可能性があります）', file=sys.stderr)

if __name__ == '__main__':
    main()
