#!/usr/bin/env python3
"""要約を推敲する。標準入力→標準出力。

summarize.py が作った要約（LLM の文体）を読みやすい日本語に整えてから、ノートに追記する。
方式は POLISH で選ぶ:

  off         何もしない（新規利用者の既定）
  api         要約と同じ LLM（lib/llm.py。モデルは POLISH_MODEL、既定 SUM_MODEL）に、
              data/polish-prompt.txt（yomiyasu の中核原則の要約）とテンプレートの構造条件を渡す
  claude-cli  Claude Code をヘッドレスで呼んで `/yomiyasu` に推敲させる（作者の環境の従来の経路）
                1. 要約を作業ディレクトリの summary.md に書く
                2. `claude -p "/yomiyasu summary.md を推敲して summary.final.md に保存…"` を実行
                3. summary.final.md を読む

どちらの方式でも、結果は summarize.py と同じ検証（check()）にかけ、通らなければ
（失敗・時間切れ・構造が崩れた）元の要約をそのまま出す。推敲で要約を失うことはない。

※ api と claude-cli は**要約の本文を外部の API に送る**（api で SUM_PROVIDER=ollama のときを除く）。
  音声と文字起こしは送らない。送りたくなければ POLISH=off。

使い方:
  cat summary.md | lib/polish-summary.py            # 推敲した本文を標準出力へ
  cat summary.md | lib/polish-summary.py --stats    # 経過と「変えたところ」を標準エラーへ

環境変数:
  POLISH            off / api / claude-cli。未設定なら旧 YOMIYASU から決める（1→claude-cli、0→off）。
                    どちらも無ければ off
  POLISH_MODEL      POLISH=api のモデル（既定 SUM_MODEL）
  SUM_TEMPLATE      要約テンプレート（節の構成とタスク表の有無を推敲の指示に使う）
  YOMIYASU_MODEL    claude-cli で claude に渡すモデル（既定 sonnet。推敲は定型作業なので高いモデルは要らない）
  YOMIYASU_TIMEOUT  秒。超えたら打ち切って元の要約を使う（既定 900。api のタイムアウトにも使う）
  YOMIYASU_WORKDIR  claude を動かす作業ディレクトリ（既定 ~/.cache/voice-notes/yomiyasu）
  CLAUDE_BIN        claude コマンドの場所（既定は PATH から探す）
"""
import os
import re
import shutil
import subprocess
import sys
import time

# リポジトリのルートを自分の位置から割り出す（symlink 経由でも実体に解決する）
_LIB = os.path.dirname(os.path.realpath(__file__))
_ROOT = os.path.dirname(_LIB)
sys.path.insert(0, _LIB)
import summarize  # noqa: E402  validate / sanitize / テンプレートを共有する
import terms      # noqa: E402  検証前の機械置換（summarize.emit と同じ保険）
from llm import LLM, LLMError  # noqa: E402

STATS = '--stats' in sys.argv
MODES = ('off', 'api', 'claude-cli')
POLISH_PROMPT_FILE = os.path.join(_ROOT, 'data', 'polish-prompt.txt')
MODEL = os.environ.get('YOMIYASU_MODEL', 'sonnet')
TIMEOUT = int(os.environ.get('YOMIYASU_TIMEOUT', '900'))
WORKDIR = os.environ.get('YOMIYASU_WORKDIR') or os.path.expanduser(
    '~/.cache/voice-notes/yomiyasu')
SRC_NAME, DST_NAME = 'summary.md', 'summary.final.md'

# ヘッドレスの claude に許すツール。推敲の最終稿を書く Write と、
# yomiyasu が自前の検査スクリプト（python3）を回すための Bash だけ。
ALLOWED_TOOLS = 'Read,Write,Edit,Bash(python3:*),Bash(python:*)'


def polish_mode(env=None):
    """POLISH の値を決める。POLISH が明示されていればそれ、無ければ旧 YOMIYASU（1→claude-cli、0→off）。"""
    env = os.environ if env is None else env
    v = (env.get('POLISH') or '').strip().lower()
    if v:
        if v in ('0', 'false', 'no', 'none'):
            return 'off'
        if v in ('1', 'yomiyasu', 'claude'):
            return 'claude-cli'
        return v
    y = (env.get('YOMIYASU') or '').strip()
    if y:
        return 'off' if y == '0' else 'claude-cli'
    return 'off'


def structure_rules(tmpl):
    """推敲で崩してはいけない構造の条件を、テンプレートの sections / task_table から組む。"""
    heads = '、'.join(f'「{h}」' for h in tmpl.headings)
    rules = [
        f'Markdown の構造は変えないでください。「### 」で始まる{len(tmpl.headings)}つの節の見出し'
        f'（{heads}）、「#### 」の話題見出し、「- 」の箇条書き、「なし」だけの行は、'
        f'そのままの順序と文言で残してください。',
    ]
    if tmpl.task_table:
        rules.append(f'「### {tmpl.task_table}」は「| やること | 担当 | 期限 |」の3列の Markdown の表です。'
                     f'ヘッダー行・区切り行・行数・列数を変えず、セルの中の文だけを推敲してください。'
                     f'表の行は字下げしないでください。')
    return rules


def claude_prompt(tmpl):
    """claude-cli（/yomiyasu）に渡す指示。summarize.py の検証を通る形のまま返してもらう。

    構造を変えられると検証で落ちて元に戻るだけなので、ここで念を押しておくほうが推敲が無駄にならない。
    """
    lines = [f'/yomiyasu {SRC_NAME} を推敲して、最終稿を {DST_NAME} に保存してください。', '',
             f'{SRC_NAME} は、会議の文字起こしから LLM が生成した要約で、このあとノートに追記します。',
             f'- 文書の種類は{tmpl.name}（{tmpl.key}）、読者は会議の出席者（expert）として扱ってください。',
             '- 意味を変えず、情報を足さず、削らないでください。数値・日付・期限・人名・会社名・'
             'システム名・「（要確認）」の印はそのまま残してください。']
    lines += ['- ' + r for r in structure_rules(tmpl)]
    lines.append(f'- {DST_NAME} には書き直した本文だけを書いてください。タイトル行や前置き、'
                 f'「変えたところ」のような報告はファイルに入れず、返答に書いてください。')
    return '\n'.join(lines) + '\n'


def api_prompt(tmpl, original):
    """POLISH=api の LLM に渡すプロンプト。polish-prompt.txt ＋ 構造の条件 ＋ 要約。"""
    with open(POLISH_PROMPT_FILE, encoding='utf-8') as f:
        base = f.read().strip()
    rules = '\n'.join('- ' + r for r in structure_rules(tmpl))
    return f'{base}\n\n【このテンプレートの構造】\n{rules}\n\n【推敲する要約】\n{original}\n'


def log(msg):
    if STATS:
        print(msg, file=sys.stderr)


def find_claude():
    """claude コマンドを探す。GUI 起動だと PATH が最小なので既定の置き場所も見る。"""
    cand = os.environ.get('CLAUDE_BIN') or shutil.which('claude')
    if not cand:
        for p in ('~/.local/bin/claude', '/opt/homebrew/bin/claude', '/usr/local/bin/claude'):
            p = os.path.expanduser(p)
            if os.access(p, os.X_OK):
                cand = p
                break
    if cand and os.access(cand, os.X_OK):
        return cand
    return None


def task_lines(text):
    """タスク表（テンプレートの task_table の節）の本体行。推敲でタスクが増減していないかを見る。"""
    return summarize.task_table(text)


def check(original, polished):
    """推敲後の本文が要約として使える形かを調べ、問題のリストを返す（空なら合格）。"""
    problems = summarize.validate(polished)
    if len(polished) < len(original) * 0.6:
        problems.append(f'短くなりすぎ: {len(original)}字→{len(polished)}字')
    if len(task_lines(original)) != len(task_lines(polished)):
        problems.append(f'タスクの件数が変わった: '
                        f'{len(task_lines(original))}→{len(task_lines(polished))}')
    heads = lambda t: len(re.findall(r'^#### ', t, re.M))  # noqa: E731
    if heads(original) != heads(polished):
        problems.append(f'話題見出しの数が変わった: {heads(original)}→{heads(polished)}')
    return problems


def report(stdout):
    """claude の返答から「変えたところ」以降を取り出してログに流す。"""
    if not stdout.strip():
        return
    i = stdout.find('### 変えたところ')
    body = stdout[i:] if i >= 0 else stdout
    for ln in body.strip().split('\n'):
        log('    ' + ln)


def polish_claude(original):
    """claude-cli（/yomiyasu）で推敲した本文を返す。使えなければ None。"""
    claude = find_claude()
    if not claude:
        log('推敲: claude コマンドが見つからないので省略します（CLAUDE_BIN で指定可）')
        return None

    # 作業ディレクトリは固定。毎回作り直すと ~/.claude/projects にセッションの
    # 置き場所が増え続けるため。前回の原稿と検査記録（.yomiyasu/）は消してから使う。
    os.makedirs(WORKDIR, exist_ok=True)
    for name in (SRC_NAME, DST_NAME):
        p = os.path.join(WORKDIR, name)
        if os.path.exists(p):
            os.remove(p)
    shutil.rmtree(os.path.join(WORKDIR, '.yomiyasu'), ignore_errors=True)
    with open(os.path.join(WORKDIR, SRC_NAME), 'w', encoding='utf-8') as f:
        f.write(original.rstrip('\n') + '\n')

    cmd = [claude, '-p', claude_prompt(summarize.template()), '--model', MODEL, '--output-format', 'text',
           '--allowedTools', ALLOWED_TOOLS]
    log(f'推敲: yomiyasu ({MODEL}) {len(original)}字 timeout={TIMEOUT}s')
    t0 = time.time()
    try:
        r = subprocess.run(cmd, cwd=WORKDIR, stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, timeout=TIMEOUT)
    except subprocess.TimeoutExpired:
        log(f'  ⚠ {TIMEOUT}秒で打ち切りました。推敲前の要約を使います')
        return None
    except OSError as e:
        log(f'  ⚠ claude を起動できません: {e}')
        return None
    sec = time.time() - t0
    if r.returncode != 0:
        err = (r.stderr or r.stdout).strip().split('\n')[-1][:200]
        log(f'  ⚠ claude が失敗しました (exit {r.returncode}, {sec:.0f}秒): {err}')
        return None

    dst = os.path.join(WORKDIR, DST_NAME)
    if not os.path.exists(dst):
        log(f'  ⚠ {DST_NAME} が書かれませんでした ({sec:.0f}秒)。推敲前の要約を使います')
        report(r.stdout)
        return None
    # summarize.py の emit() と同じく、既知の誤表記は機械置換で吸収してから検証する。
    # 推敲で「セキュリティー」のような表記ゆれが入っただけで推敲全体を捨てないため。
    polished = terms.apply(summarize.sanitize(open(dst, encoding='utf-8').read()))
    problems = check(original, polished)
    if problems:
        log(f'  ⚠ 推敲後の検証に落ちました ({sec:.0f}秒): ' + '／'.join(problems))
        log('    推敲前の要約を使います')
        return None
    log(f'  OK: {len(original)}字→{len(polished)}字 ({sec:.0f}秒)')
    report(r.stdout)
    return polished


def _unfence(text):
    """モデルが ```markdown … ``` で囲んで返したときに外す。"""
    t = text.strip()
    m = re.match(r'^```[\w-]*\n(.*)\n```$', t, re.S)
    return m.group(1) if m else t


def polish_api(original):
    """POLISH=api。要約と同じ LLM（POLISH_MODEL）で推敲した本文を返す。使えなければ None。"""
    tmpl = summarize.template()
    try:
        model = LLM(model=os.environ.get('POLISH_MODEL') or None)
    except LLMError as e:
        log(f'推敲: ⚠ {e}')
        return None
    log(f'推敲: api ({model}) {len(original)}字 テンプレート={tmpl.key}')
    t0 = time.time()
    try:
        r = model.generate(api_prompt(tmpl, original), temperature=0.2, timeout=TIMEOUT,
                           max_tokens=min(max(4096, len(original) * 3), 16000))
    except LLMError as e:
        log(f'  ⚠ {e}。推敲前の要約を使います')
        return None
    sec = time.time() - t0
    if r.done_reason not in (None, 'stop'):
        log(f'  ⚠ 生成が完結しませんでした (done={r.done_reason}, {sec:.0f}秒)。推敲前の要約を使います')
        return None
    polished = terms.apply(summarize.sanitize(_unfence(r.text)))
    problems = check(original, polished)
    if problems:
        log(f'  ⚠ 推敲後の検証に落ちました ({sec:.0f}秒): ' + '／'.join(problems))
        log('    推敲前の要約を使います')
        return None
    log(f'  OK: {len(original)}字→{len(polished)}字 ({sec:.0f}秒)')
    return polished


def main():
    original = sys.stdin.read().strip()
    if not original:
        return
    mode = polish_mode()
    out = None
    if mode == 'off':
        log('推敲: POLISH=off のため省略')
    elif mode not in MODES:
        log(f'推敲: POLISH={mode} は使えません（off / api / claude-cli）。省略します')
    else:
        try:
            out = polish_api(original) if mode == 'api' else polish_claude(original)
        except Exception as e:  # 推敲は付加的な処理。何があっても要約は失わない
            log(f'  ⚠ 推敲で予期しないエラー: {e!r}。推敲前の要約を使います')
            out = None
    sys.stdout.write((out or original).strip() + '\n')


if __name__ == '__main__':
    main()
