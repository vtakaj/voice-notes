#!/usr/bin/env python3
"""会議の文字起こしを要約する。標準入力→標準出力。

要点は「生成しっぱなしにしない」こと。ローカルLLMは
  ・文の途中でいきなり停止する
  ・後半のセクションを丸ごと省略する
ことがあるため、生成のたびに完結性を検証し、駄目なら作り直す。

  1. num_ctx を文字起こしの長さに合わせて自動で決める（入力の切り捨てを防ぐ）
  2. 生成 → 5セクションが揃っているか・文末が途切れていないかを検証
  3. 不合格なら再生成（最大 RETRIES 回）。全滅なら最良のものを返して警告する

使い方:
  cat transcript.txt | lib/summarize.py            # 要約を標準出力へ
  cat transcript.txt | lib/summarize.py --stats    # 経過を標準エラーへ

環境変数:
  SUM_MODEL   使用モデル（既定 gemma4:latest）
  SUM_CTX     コンテキスト長を固定したいとき（既定は自動）
  SUM_RETRIES 再生成の上限（既定 3）
"""
import json
import os
import re
import sys
import urllib.request

# リポジトリのルートを自分の位置から割り出す（symlink 経由でも実体に解決する）
_LIB = os.path.dirname(os.path.realpath(__file__))
_ROOT = os.path.dirname(_LIB)
sys.path.insert(0, _LIB)
import terms  # noqa: E402  用語集の読み込みと適用

PROMPT_FILE = os.path.join(_ROOT, 'data', 'summary-prompt.txt')
ME_FILE = os.path.join(_ROOT, 'data', 'me.txt')
API = 'http://localhost:11434/api/generate'
MODEL = os.environ.get('SUM_MODEL', 'gemma4:latest')
RETRIES = int(os.environ.get('SUM_RETRIES', '3'))
NUM_PREDICT = 8192
STATS = '--stats' in sys.argv
TITLE_MAX = 20

# --title-file PATH を渡すと、抽出したタイトルをそのファイルへ書き出す。
# 標準出力には本文だけを流すので、見出しは呼び出し側で組み立てる。
TITLE_FILE = None
if '--title-file' in sys.argv:
    TITLE_FILE = sys.argv[sys.argv.index('--title-file') + 1]

# 録音メモ見出し(##)の下に入るので、セクションは ### から始まる
SECTIONS = ['### 概要', '### 議題ごとの詳細', '### 決定事項', '### タスク',
            '### 未決・要確認事項']


def task_table(text):
    """「### タスク」の表の本体行を [[やること, 担当, 期限], ...] で返す。

    ヘッダー行（やること | 担当 | 期限）と区切り行（|---|---|---|）は除く。
    表が無ければ空リスト。
    """
    if '### タスク' not in text:
        return []
    sec = text.split('### タスク', 1)[1].split('###', 1)[0]
    rows = []
    for ln in sec.split('\n'):
        ln = ln.strip()
        if not ln.startswith('|'):
            continue
        cells = [c.strip() for c in ln.strip('|').split('|')]
        if all(re.fullmatch(r':?-+:?', c) for c in cells):
            continue                      # 区切り行
        if cells and cells[0] == 'やること':
            continue                      # ヘッダー行
        rows.append(cells)
    return rows


def load_me():
    """会議で自分がどう呼ばれるか（data/me.txt）を読む。"""
    if not os.path.exists(ME_FILE):
        return []
    out = []
    for line in open(ME_FILE, encoding='utf-8'):
        line = re.sub(r'\s*#.*$', '', line).strip()
        if line:
            out.append(line)
    return out


ME = []


def me_block():
    """自分の呼ばれ方をプロンプトに伝える文面。"""
    if not ME:
        return ''
    names = '」「'.join(ME)
    return (f'\n【自分の呼ばれ方】\n'
            f'文字起こしの [時刻 自分] はあなた自身の発言です。'
            f'あなたは会議で「{names}」と呼ばれます。\n'
            f'あなたが引き受けたタスクや、相手がこの名前に向かって依頼した'
            f'タスクの担当は「{ME[0]}」と書いてください。\n')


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


TITLE_RE = re.compile(r'^[#\s]*タイトル[:：]\s*(.+?)\s*$', re.M)


def split_title(text):
    """先頭の「タイトル: ○○」を切り出し、(タイトル, 本文) を返す。"""
    m = TITLE_RE.search(text)
    if not m:
        return '', text
    title = m.group(1).strip().strip('「」『』"\'“”').rstrip('。')
    body = (text[:m.start()] + text[m.end():]).lstrip('\n')
    return title, body


def validate(text):
    """要約が完結しているかを調べ、問題のリストを返す（空なら合格）。"""
    # タイトルは本文とは別に作り直せるので、ここでは本文だけを見る
    problems = []
    _, text = split_title(text)
    missing = [s for s in SECTIONS if s not in text]
    if missing:
        problems.append('欠落: ' + ', '.join(s.lstrip('# ') for s in missing))
    # 最終行が表の行（| で終わる）や「〜まで」「未定」で終わることもあるので、句点以外の結びも許す
    last = text.rstrip().split('\n')[-1].strip()
    if (last and last not in ('なし', '- なし')
            and not re.search(r'([。！？）\)】」\.|]|まで|未定|なし)$', last)):
        problems.append(f'文末が途切れている: …{last[-30:]}')
    if '### タスク' in text:
        task = text.split('### タスク', 1)[1].split('###', 1)[0]
        rows = task_table(text)
        bullets = [l for l in task.split('\n') if l.strip().startswith('- ')]
        if rows:
            # 「| やること | 担当 | 期限 |」の3列の表で書かせる
            ng = [r for r in rows if len(r) != 3 or not all(r)]
            if ng:
                problems.append(f'タスク表が3列（やること/担当/期限）になっていない（{len(ng)}/{len(rows)}行）')
            # 曖昧な担当名は使わせない（判断できないなら「未定」と書かせる）
            for w in ('関係者', '担当者', '他の参加者', '各担当'):
                if any(len(r) > 1 and w in r[1] for r in rows):
                    problems.append(f'担当が曖昧: 「{w}」ではなく人名か「未定」にする')
                    break
        elif bullets:
            problems.append('タスクが表ではなく箇条書きで書かれている')
        elif 'なし' not in task:
            problems.append('タスクが列挙されていない')
    # 用語集にある誤表記が残っていたら、文脈判断に失敗しているので作り直す
    left = terms.find_leftovers(text)
    if left:
        u = sorted({f'{w}→{r}' for w, r in left})[:4]
        problems.append('誤認識が残っている: ' + '、'.join(u))
    return problems


# セクション見出しは # が落ちたりレベルがずれたりしやすいので機械的に直す
SECTION_LINE = re.compile(
    r'^#{0,4}[ \t]*(概要|議題ごとの詳細|決定事項|タスク|未決・要確認事項|保留・次回確認事項)[ \t]*$')
# 旧テンプレートの見出し名（2026-12 までの要約）。モデルが古い名前で書いてきても新しい名前に揃える
OLD_SECTION = {'### 保留・次回確認事項': '### 未決・要確認事項'}

# タスク行に付いたチェックボックスを落とす。
# 自動生成の時点では誰の宿題か確定していないので、- [ ] にすると
# Obsidian の dataview が他人の分まで自分の ToDo に並べてしまう。
# 振り分けは人がやり、そのとき自分の分だけ - [ ] （自分）… に書き換える運用。
TASK_CHECKBOX = re.compile(r'^([ \t]*- )\[[ xX]?\][ \t]*')

# 「該当なし」の行は素の「なし」だけにする。
# - [ ] （自分）なし のようにチェックボックスが付くと、
#   dataview の ToDo に中身のないタスクとして並んでしまう。
NONE_LINE = re.compile(
    r'^[ \t]*(?:-[ \t]*)?'                    # 箇条書き記号
    r'(?:\[[ xX]?\][ \t]*)?'                  # チェックボックス
    r'(?:[（(]?(?:自分|相手|未定)[）)]?[ \t]*)?'   # 担当
    r'(?:[（(][^）)]*[）)][ \t]*)?'             # 名前などの括弧
    r'なし[ \t]*$')


# 「議題ごとの詳細」の箇条書きに付く観点ラベルを落とす。
# プロンプトで「背景・経緯 / 議論された内容 / … が読み取れるように」と書いた観点を、
# モデルが「- 議論された内容: 〜」と全行の行頭ラベルにしてしまうことがある。
# 同じ語が何度も並んで読みにくいだけで情報は無いので、ラベルだけを外して本文を残す。
# 太字（**ラベル**:）と全角コロンの揺れも拾う。
ASPECT_LABEL = re.compile(
    r'^([ \t]*)-[ \t]+(?:\*\*)?'
    r'(?:背景・経緯|背景|経緯|議論された内容|議論内容|議論|'
    r'出た懸念や反対意見|懸念や反対意見|懸念|反対意見|'
    r'結論または現時点の状態|結論・現時点の状態|現時点の状態|結論)'
    r'(?:\*\*)?[ \t]*[:：][ \t]*(?:\*\*[ \t]*)?')


def sanitize(t):
    """モデルが書式指示を外したときの保険。process-audio.sh の sed と同じ規則。"""
    out = []
    for ln in t.split('\n'):
        ln = SECTION_LINE.sub(r'### \1', ln)
        ln = OLD_SECTION.get(ln, ln)
        ln = ASPECT_LABEL.sub(r'\1- ', ln)
        if ln.lstrip().startswith('|'):
            # 表の行。字下げされていると Markdown の表として描かれないので行頭に寄せる
            ln = ln.strip().replace('担当未確定', '未定')
        if NONE_LINE.match(ln):
            ln = 'なし'
        ln = re.sub(r'^([ \t]*)(\*[ \t]+|・[ \t]*)', r'\1- ', ln)
        ln = TASK_CHECKBOX.sub(r'\1', ln)
        ln = re.sub(r'^([ \t]*- )\[\d+:\d+[^\]]*\][ \t]*', r'\1', ln)
        out.append(ln)
    return '\n'.join(out).strip()


def generate(transcript, ctx, temperature):
    tmpl = open(PROMPT_FILE, encoding='utf-8').read().rstrip('\n')
    # 用語集をプロンプトに添える。文字起こし本文は書き換えず、
    # 誤認識の直しは LLM の文脈判断に任せる（詳細は lib/terms.py）。
    tmpl += '\n' + me_block() + terms.build_prompt_block()
    body = json.dumps({
        'model': MODEL,
        'prompt': f'{tmpl}\n\n文字起こし:\n{transcript}',
        'stream': False,
        'options': {'num_ctx': ctx, 'num_predict': NUM_PREDICT,
                    'temperature': temperature},
    }).encode()
    req = urllib.request.Request(API, data=body,
                                 headers={'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=3600) as r:
        d = json.loads(r.read())
    return sanitize(d['response']), d.get('done_reason'), d.get('eval_count')


def make_title(body):
    """タイトルが長すぎる/無いときに、タイトルだけを作り直す。

    要約本文の作り直しは高くつくので、概要だけを渡した短い生成に切り替える。
    それでも収まらなければ、末尾の助詞を落として整えたうえで切り詰める。
    """
    gist = body.split('### 議題ごとの詳細')[0][:600]
    prompt = (f'次の会議要約に日本語のタイトルを1つ付けてください。\n'
              f'条件: {TITLE_MAX}文字以内（厳守）。主題が分かる具体的な語を使う。'
              f'「会議」「打ち合わせ」だけの一般語にしない。'
              f'記号・鍵括弧・句点を付けない。タイトルだけを1行で出力する。\n\n'
              f'{gist}')
    cands = []
    for i in range(3):
        try:
            body_json = json.dumps({
                'model': MODEL, 'prompt': prompt, 'stream': False,
                'options': {'num_ctx': 4096, 'num_predict': 64,
                            'temperature': 0.2 + 0.2 * i},
            }).encode()
            req = urllib.request.Request(
                API, data=body_json, headers={'Content-Type': 'application/json'})
            with urllib.request.urlopen(req, timeout=300) as r:
                t = json.loads(r.read())['response']
        except Exception:
            break
        t = t.strip().split('\n')[0].strip().strip('「」『』"\'“”#*- ').rstrip('。')
        t = re.sub(r'^タイトル[:：]\s*', '', t)
        if not t:
            continue
        cands.append(t)
        log(f'  タイトル再生成{i + 1}: {t} ({len(t)}文字)')
        if len(t) <= TITLE_MAX:
            return t
    if not cands:
        return ''
    return shorten(min(cands, key=len))


def shorten(t):
    """長すぎるタイトルを、語の途中ではなく区切りで切り詰める。"""
    # まず情報量の少ない接尾語を落とす（これだけで収まることが多い）
    for _ in range(3):
        if len(t) <= TITLE_MAX:
            return t
        m = re.search(r'(会議|ミーティング|打ち合わせ|の件|について|に関する検討|の検討)$', t)
        if not m:
            break
        t = t[:m.start()].rstrip('のとに、')
    if len(t) <= TITLE_MAX:
        return t
    # 「A と B」「A、B」のような並列は前半だけ残すのが自然
    for sep in ('、', 'および', 'ならびに', 'と', 'に関する', 'の'):
        i = t.rfind(sep, 0, TITLE_MAX + 1)
        if i >= 6:                       # 短くなりすぎない位置でだけ切る
            return re.sub(r'[のとにでをはがへやも、]+$', '', t[:i])
    return re.sub(r'[のとにでをはがへやも、]+$', '', t[:TITLE_MAX])


def emit(text):
    """タイトルを分離し、本文だけを標準出力へ。タイトルは --title-file へ。"""
    text = terms.apply(text)          # 取りこぼしへの保険（文脈依存語は触らない）
    title, body = split_title(text)
    if not title or len(title) > TITLE_MAX:
        log(f'  タイトル要調整（{len(title)}文字）→ 作り直します')
        title = make_title(body) or shorten(title)
    if TITLE_FILE:
        with open(TITLE_FILE, 'w', encoding='utf-8') as f:
            f.write(title + '\n')
    log(f'  タイトル: {title or "(なし)"}')
    sys.stdout.write(body.strip() + '\n')


def main():
    global ME
    ME = load_me()
    transcript = sys.stdin.read().strip()
    if len(transcript) < 50:
        sys.exit('文字起こしが短すぎます')
    if not os.path.exists(PROMPT_FILE):
        sys.exit(f'プロンプトがありません: {PROMPT_FILE}')

    ctx = pick_ctx(transcript)
    log(f'要約: {MODEL} num_ctx={ctx} 文字起こし{len(transcript)}字')

    best, best_problems = None, None
    for attempt in range(1, RETRIES + 1):
        # 再試行では温度を少し上げて、同じ失敗の繰り返しを避ける
        text, reason, evals = generate(transcript, ctx, 0.3 + 0.1 * (attempt - 1))
        problems = validate(text)
        log(f'  試行{attempt}: {len(text)}字 done={reason} tokens={evals} '
            + ('OK' if not problems else '／'.join(problems)))
        if reason == 'length':
            problems.append(f'生成上限({NUM_PREDICT})に到達')
        if not problems:
            emit(text)
            return
        # より問題が少なく、より長いものを残す
        if best is None or (len(problems), -len(text)) < (len(best_problems), -len(best)):
            best, best_problems = text, problems

    log(f'⚠ {RETRIES}回とも検証に通りませんでした。最良のものを出力します: '
        + '／'.join(best_problems))
    emit(best)
    print('要約の再生成が上限に達しました（内容が不完全な可能性があります）', file=sys.stderr)


if __name__ == '__main__':
    main()
