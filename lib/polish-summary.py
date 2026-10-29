#!/usr/bin/env python3
"""要約を yomiyasu スキルで推敲する。標準入力→標準出力。

summarize.py が作った要約（ローカル LLM の文体）を、Claude Code をヘッドレスで
呼んで `/yomiyasu` に推敲させ、ノートに追記する前の本文を読みやすくする。

  1. 要約を作業ディレクトリの summary.md に書く
  2. `claude -p "/yomiyasu summary.md を推敲して summary.final.md に保存…"` を実行
  3. summary.final.md を読み、summarize.py と同じ検証にかける
  4. 通らなければ（claude が無い・失敗・時間切れ・構造が崩れた）元の要約をそのまま出す

※ このステップだけは**要約の本文を Anthropic の API に送る**。音声と文字起こしは送らない。
  送りたくなければ YOMIYASU=0 で止める（config.sh 参照）。

使い方:
  cat summary.md | lib/polish-summary.py            # 推敲した本文を標準出力へ
  cat summary.md | lib/polish-summary.py --stats    # 経過と「変えたところ」を標準エラーへ

環境変数:
  YOMIYASU          1 で有効、0 で無効（既定 1）
  YOMIYASU_MODEL    claude に渡すモデル（既定 sonnet。推敲は定型作業なので高いモデルは要らない）
  YOMIYASU_TIMEOUT  秒。超えたら打ち切って元の要約を使う（既定 900）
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
sys.path.insert(0, _LIB)
import summarize  # noqa: E402  validate / sanitize を共有する
import terms      # noqa: E402  検証前の機械置換（summarize.emit と同じ保険）

STATS = '--stats' in sys.argv
ENABLED = os.environ.get('YOMIYASU', '1') != '0'
MODEL = os.environ.get('YOMIYASU_MODEL', 'sonnet')
TIMEOUT = int(os.environ.get('YOMIYASU_TIMEOUT', '900'))
WORKDIR = os.environ.get('YOMIYASU_WORKDIR') or os.path.expanduser(
    '~/.cache/voice-notes/yomiyasu')
SRC_NAME, DST_NAME = 'summary.md', 'summary.final.md'

# ヘッドレスの claude に許すツール。推敲の最終稿を書く Write と、
# yomiyasu が自前の検査スクリプト（python3）を回すための Bash だけ。
ALLOWED_TOOLS = 'Read,Write,Edit,Bash(python3:*),Bash(python:*)'

# 推敲の指示。summarize.py の検証（5セクション・タスク行の書式）を
# 通る形のまま返してもらう。構造を変えられると検証で落ちて元に戻るだけなので、
# ここで念を押しておくほうが推敲が無駄にならない。
PROMPT = f'''/yomiyasu {SRC_NAME} を推敲して、最終稿を {DST_NAME} に保存してください。

{SRC_NAME} は、会議の文字起こしからローカルLLMが生成した要約で、このあと Obsidian のデイリーノートに追記します。
- 文書の種類は議事録（minutes）、読者は会議の出席者（expert）として扱ってください。
- 意味を変えず、情報を足さず、削らないでください。数値・日付・期限・人名・会社名・システム名・「（要確認）」の印はそのまま残してください。
- Markdown の構造は変えないでください。「### 」で始まる5つのセクション見出し、「#### 」の話題見出し、「- 」の箇条書き、「なし」だけの行は、そのままの順序と文言で残してください。
- 「### タスク」の各行は「- やること — 担当: ○○ / 期限: ○○」の形式を崩さないでください。
- {DST_NAME} には書き直した本文だけを書いてください。タイトル行や前置き、「変えたところ」のような報告はファイルに入れず、返答に書いてください。
'''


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
    """「### タスク」の箇条書き行。推敲でタスクが増減していないかを見る。"""
    if '### タスク' not in text:
        return []
    sec = text.split('### タスク', 1)[1].split('###', 1)[0]
    return [l for l in sec.split('\n') if l.strip().startswith('- ')]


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


def polish(original):
    """推敲した本文を返す。使えなければ None。"""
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

    cmd = [claude, '-p', PROMPT, '--model', MODEL, '--output-format', 'text',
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


def main():
    original = sys.stdin.read().strip()
    if not original:
        return
    out = None
    if ENABLED:
        try:
            out = polish(original)
        except Exception as e:  # 推敲は付加的な処理。何があっても要約は失わない
            log(f'  ⚠ 推敲で予期しないエラー: {e!r}。推敲前の要約を使います')
            out = None
    else:
        log('推敲: YOMIYASU=0 のため省略')
    sys.stdout.write((out or original).strip() + '\n')


if __name__ == '__main__':
    main()
