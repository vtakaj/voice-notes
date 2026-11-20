#!/usr/bin/env python3
"""「この録音の相手A は河地さん」と教える。ノートのラベルを実名にし、その声を名前付きで覚える。

  使い方: bin/name-speakers.sh [--apply] [--no-voice|--voice-only] <録音ID> A=河地 B=ソミ …
          （bin/name-speakers.sh が config.sh を読んでからこれを呼ぶ。直接呼ぶなら VAULT 等を環境変数で渡す）
  --apply を付けなければ、何をどう変えるかを表示するだけ。
  --no-voice を付けると、ノートのラベルだけ直して声は覚えない（2 人が混ざった塊や、
  自分の声が相手側に漏れたもの（A=自分）など、その声を記録に残したくないとき）。
  --voice-only は逆に、声を覚えるだけでノートは直さない（自分の声を覚えさせるときなど）。

やること:
  1. 録音の話者ファイル（$SPEAKERS_DIR/<録音ID>.json。diarize.py が処理時に残す）から、
     相手A・相手B の声の特徴を取り出し、名前付きで $VOICES_FILE（data/voices.json）に足す。
     以後の録音では diarize.py がこれと照合して、似ていれば最初から名前を書く。
     mic 側を分けた録音（対面の会議、または bin/diarize-mic.sh）は <録音ID>.mic.json に「話者A」「話者B」…で
     残っているので、こちらも読む。ラベルは A= なら 相手A、話者A= と書けば mic 側の話者
  2. 文字起こしノート（$VAULT/transcripts/<日付>_<時刻>_*.md）の [mm:ss 相手A] を [mm:ss 河地] にする
  3. デイリーノート（$VAULT/daily_notes/<日付>.md）の、その録音の見出し（## 🎙️ … HH:MM〜）の節だけ、
     「相手A」を「河地」にする（要約の担当欄など）。別の会議の節には触らない
  書き換える前に、元のファイルを $VAULT/.notes_backup_<日時>/ に退避する。

名前の付け方は自由（姓だけ、呼び名）。すでに名前で書かれている話者を別の名前に直すこともできる
（例: 河内=河地）。声の特徴は個人の生体情報なので、voices.json は git に入れない（.gitignore 済み）。

自分の声を覚えさせる（対面の会議で「自分」を見分けるため）:
  bin/diarize-mic.sh 20261119-085936                      # mic を声で分け、<録音ID>.mic.json に残す（話者ごとの秒数を表示）
  bin/name-speakers.sh --apply --voice-only 20261119-085936 話者A=自分   # いちばん長く話した話者が自分なら
  名前は必ず「自分」にする（diarize.py はこの名前に一致した mic 側の話者を「自分」と書く）。
"""
import json
import os
import re
import shutil
import sys
import time

APPLY = '--apply' in sys.argv
NO_VOICE = '--no-voice' in sys.argv
VOICE_ONLY = '--voice-only' in sys.argv
LABEL_BASE = '相手'
# 話者ファイルごとの、1 人しか居なかったときにノートに書かれているラベル
SINGLE_LABEL = {'.json': '相手', '.mic.json': '自分'}


def die(msg):
    sys.exit(f'name-speakers: {msg}')


def env(name, default=None):
    v = os.environ.get(name)
    if not v and default is None:
        die(f'環境変数 {name} が無い（bin/name-speakers.sh 経由で呼ぶ）')
    return v or default


def main():
    args = [a for a in sys.argv[1:] if a not in ('--apply', '--no-voice', '--voice-only')]
    if NO_VOICE and VOICE_ONLY:
        die('--no-voice と --voice-only は同時に付けられない（どちらも書き込まないことになる）')
    if len(args) < 2 or not re.fullmatch(r'\d{8}-\d{6}', args[0]):
        sys.exit(__doc__)
    rec_id, pairs = args[0], args[1:]
    renames = {}
    for p in pairs:
        if '=' not in p:
            die(f'「ラベル=名前」の形で: {p}')
        label, name = p.split('=', 1)
        label = label.strip()
        if re.fullmatch(r'[A-Z]', label):
            label = '相手' + label
        if not name.strip():
            die(f'名前が空: {p}')
        renames[label] = name.strip()

    vault = env('VAULT')
    speakers_dir = env('SPEAKERS_DIR', os.path.expanduser('~/.config/voice-notes/speakers'))
    voices_file = env('VOICES_FILE')

    # 1. 声を覚える
    #   sys 側（相手A…）は <録音ID>.json、mic 側（話者A…）は <録音ID>.mic.json。ある方を全部読む
    files = {}      # 拡張子 → (パス, 中身)
    speakers = {}   # ラベル → 声の特徴。どのファイル由来かは owner に
    owner = {}
    for ext in SINGLE_LABEL:
        sp_path = os.path.join(speakers_dir, rec_id + ext)
        try:
            with open(sp_path, encoding='utf-8') as f:
                sp = json.load(f)
        except FileNotFoundError:
            continue
        files[ext] = (sp_path, sp)
        for label, entry in sp.get('speakers', {}).items():
            speakers[label] = entry
            owner[label] = ext
    if not files:
        die(f'話者ファイルが無い: {os.path.join(speakers_dir, rec_id)}.json（.mic.json も無い）\n'
            f'  この録音は話者分離の前に処理されたか、DIARIZE=0 だった。wav が残っていれば\n'
            f'  bin/process-audio.sh でもう一度処理すると作られる（ノートに要約が二重に付くので注意）。\n'
            f'  mic 側だけなら bin/diarize-mic.sh {rec_id} で作れる')
    missing = [l for l in renames if l not in speakers]
    if missing:
        die(f'この録音に {", ".join(missing)} は居ない。居るのは: {", ".join(speakers) or "（なし）"}')

    try:
        with open(voices_file, encoding='utf-8') as f:
            voices = json.load(f)
    except FileNotFoundError:
        voices = {}
    date = f'{rec_id[0:4]}-{rec_id[4:6]}-{rec_id[6:8]}'
    added = []
    for label, name in renames.items():
        if NO_VOICE:
            break
        vec = speakers[label].get('vec')
        if not vec:
            print(f'⚠ {label} の声の特徴が無いので覚えられない（ノートだけ直す）')
            continue
        samples = voices.setdefault(name, [])
        if any(s.get('rec') == rec_id and s.get('label') == label for s in samples):
            print(f'・{name}: この録音の {label} はすでに覚えている')
            continue
        samples.append({'rec': rec_id, 'label': label, 'date': date, 'src': 'mic' if owner[label] == '.mic.json' else 'sys',
                        'seconds': speakers[label].get('seconds'), 'vec': vec})
        added.append(f'{name}（{label}、{speakers[label].get("seconds", 0):.0f}秒）')
    if NO_VOICE:
        print('声は覚えない（--no-voice）')
    else:
        print(f'声を覚える: {", ".join(added) if added else "（新しいものなし）"} → {voices_file}')

    # 2. 3. ノートを直す
    #   相手が 1 人だけの録音では diarize.py はラベルを「相手」のまま残す（話者ファイルの鍵は 相手A）。
    #   その場合はノート側では「相手」を名前に置き換える。要約の「相手待ち」「相手側」は役割の語なので触らない。
    #   mic 側も同じで、1 人なら「自分」のまま
    note_renames = dict(renames)
    for ext, (_, sp) in files.items():
        names_in = list(sp.get('speakers', {}))
        if len(names_in) == 1 and names_in[0] in renames:
            del note_renames[names_in[0]]
            note_renames[SINGLE_LABEL[ext]] = renames[names_in[0]]
    hhmm = f'{rec_id[9:11]}:{rec_id[11:13]}'
    tr_dir = os.path.join(vault, 'transcripts')
    prefix = f'{date}_{rec_id[9:13]}_'
    tr_files = sorted(f for f in os.listdir(tr_dir) if f.startswith(prefix) and f.endswith('.md')) if os.path.isdir(tr_dir) else []
    daily = os.path.join(vault, 'daily_notes', date + '.md')
    edits = []  # (path, new_text, 変えた数)
    if VOICE_ONLY:
        tr_files, daily = [], ''
        print('ノート: 直さない（--voice-only）')

    for fn in tr_files:
        path = os.path.join(tr_dir, fn)
        text = open(path, encoding='utf-8').read()
        n = 0
        for label, name in note_renames.items():
            text, k = re.subn(r'(\[\d\d:\d\d )' + re.escape(label) + r'\]', lambda m: m.group(1) + name + ']', text)
            n += k
        edits.append((path, text, n))

    if daily and os.path.exists(daily):
        text = open(daily, encoding='utf-8').read()
        m = re.search(r'^## 🎙️ .*' + re.escape(hhmm) + r'〜.*$', text, re.M)
        if m:
            end = re.search(r'^## ', text[m.end():], re.M)
            stop = m.end() + end.start() if end else len(text)
            section = text[m.start():stop]
            n = 0
            for label, name in note_renames.items():
                section, k = re.subn(re.escape(label) + r'(?![A-Z]|待ち|側|先)', name, section)
                n += k
            edits.append((daily, text[:m.start()] + section + text[stop:], n))
        else:
            print(f'⚠ デイリーノートに {hhmm}〜 の見出しが見つからない: {daily}')
    elif not VOICE_ONLY:
        print(f'⚠ デイリーノートが無い: {daily}')

    for path, _, n in edits:
        print(f'ノート: {os.path.relpath(path, vault)} … {n} 箇所')
    if not tr_files and not VOICE_ONLY:
        print(f'⚠ 文字起こしノートが見つからない: {tr_dir}/{prefix}*.md')

    if not APPLY:
        print('（表示だけ。書き込むには --apply）')
        return

    backup = os.path.join(vault, '.notes_backup_' + time.strftime('%Y%m%d-%H%M%S'))
    if any(n for _, _, n in edits):
        os.makedirs(backup, exist_ok=True)
    for path, new_text, n in edits:
        if n == 0:
            continue
        shutil.copy2(path, os.path.join(backup, os.path.basename(path)))
        tmp = path + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            f.write(new_text)
        os.replace(tmp, path)
    for label, name in renames.items():
        speakers[label]['name'] = name
    for path, data in ([] if NO_VOICE else [(voices_file, voices)]) + list(files.values()):
        os.makedirs(os.path.dirname(path) or '.', exist_ok=True)
        tmp = path + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            json.dump(data, f, ensure_ascii=False)
        os.replace(tmp, path)
    print(f'書き込み完了' + (f'（退避先: {backup}）' if os.path.isdir(backup) else ''))


if __name__ == '__main__':
    main()
