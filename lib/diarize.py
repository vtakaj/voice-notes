#!/usr/bin/env python3
"""相手側の文字起こしを、声の特徴で「相手A」「相手B」…に分ける（話者ダイアライゼーション）。

mic=自分 / sys=相手 の分け方では、相手が何人いても全員「相手」になる。そこで sys の音声に
pyannote（speaker-diarization-community-1）をかけて「何秒〜何秒は誰の声か」を求め、
文字起こしの各セグメントを、いちばん長く重なる声の持ち主に割り当てる。

  使い方: lib/diarize.py [--stats] [--device auto|mps|cpu] sys.wav sys.tsv > 話者を付けたsys.tsv
  入力:   開始(ms) <TAB> 話者 <TAB> 本文 <TAB> 終了(ms)   （process-audio.sh が作る）
  出力:   話者欄を「相手A」「相手B」…に書き換えた同じ形式。統計は --stats で標準エラーに出す
  実行:   pyannote の入った Python で動かす（config.sh の DIARIZE_PY。標準の python3 では動かない）

誰が A で誰が B かは録音ごとに決まり、別の録音とは対応しない（人を特定しているわけではない）。
A・B… は最初に話した順に付ける。

  ・モデルは ~/.cache/voice-notes/hf（HF_HUB_CACHE）から読み、通信はしない。pyannote の利用統計の
    送信も止める。音声は外に出ない
  ・1 人しか見つからなければ何も書き換えない（「相手」のまま）
  ・声の区間と重ならないセグメントは、2 秒以内にある最も近い区間の話者にする。それも無ければ「相手」のまま
  ・合計 5 秒に満たない話者は相づちや雑音の寄せ集めなので、話者として数えない
  ・pyannote が無い・モデルが無い・失敗した、のどれでも終了コード 2 で終わる。
    呼ぶ側（process-audio.sh）は、そのときは入力をそのまま使う
"""
import os
import sys
import time

# pyannote を import する前に環境を固める。モデルはローカルの置き場所だけを見る。
os.environ.setdefault('HF_HUB_CACHE', os.path.expanduser('~/.cache/voice-notes/hf'))
os.environ.setdefault('HF_HUB_OFFLINE', '1')
os.environ.setdefault('HF_HUB_DISABLE_TELEMETRY', '1')
os.environ.setdefault('PYANNOTE_METRICS_ENABLED', '0')
os.environ.setdefault('MPLCONFIGDIR', os.path.expanduser('~/.cache/voice-notes/matplotlib'))

MODEL = 'pyannote/speaker-diarization-community-1'
LABEL_BASE = '相手'
# 声の区間と重ならないセグメントを、近くの区間に寄せる限界（ミリ秒）
NEAR_MS = 2000
# これより合計の短い話者は数えない（ミリ秒）
MIN_SPEAKER_MS = 5000

STATS = '--stats' in sys.argv


def log(msg):
    if STATS:
        print(msg, file=sys.stderr)


def fail(msg):
    print(f'diarize: {msg}', file=sys.stderr)
    sys.exit(2)


def load_segments(path):
    rows = []
    with open(path, encoding='utf-8') as f:
        for line in f:
            line = line.rstrip('\n')
            if not line:
                continue
            cols = line.split('\t')
            try:
                start, end = int(cols[0]), int(cols[3])
            except (ValueError, IndexError):
                start = end = None
            rows.append((start, end, cols, line))
    return rows


def pick_device(name):
    import torch
    if name == 'auto':
        name = 'mps' if torch.backends.mps.is_available() else 'cpu'
    return torch.device(name)


def diarize(wav, device_name):
    """(開始ms, 終了ms, 話者id) の一覧と、かかった秒数を返す。"""
    try:
        import soundfile as sf
        import torch
        from pyannote.audio import Pipeline
    except ImportError as e:
        fail(f'pyannote が入っていない Python で呼ばれました: {e}')
    try:
        pipeline = Pipeline.from_pretrained(MODEL)
    except Exception as e:  # モデルが置き場所に無い等
        fail(f'モデルを読み込めません（{os.environ["HF_HUB_CACHE"]}）: {e}')
    if pipeline is None:
        fail('モデルを読み込めません')
    device = pick_device(device_name)
    pipeline.to(device)

    audio, rate = sf.read(wav, dtype='float32', always_2d=True)
    waveform = torch.from_numpy(audio[:, :1].T.copy())
    t0 = time.time()
    out = pipeline({'waveform': waveform, 'sample_rate': rate})
    elapsed = time.time() - t0
    # 重なりを除いた版（1 時刻に 1 人）があればそれを使う
    ann = getattr(out, 'exclusive_speaker_diarization', None) or getattr(out, 'speaker_diarization', out)
    turns = [(int(t.start * 1000), int(t.end * 1000), spk) for t, _, spk in ann.itertracks(yield_label=True)]
    return turns, elapsed, str(device), audio.shape[0] / rate


def assign(rows, turns):
    """各セグメントに話者を割り当てる。戻り値は (行ごとの話者id or None, 話者ごとの秒数)。"""
    total = {}
    for s, e, spk in turns:
        total[spk] = total.get(spk, 0) + (e - s)
    speakers = {spk for spk, ms in total.items() if ms >= MIN_SPEAKER_MS}
    turns = [t for t in turns if t[2] in speakers]

    result = []
    for start, end, _, _ in rows:
        if start is None:
            result.append(None)
            continue
        overlap = {}
        nearest, nearest_gap = None, None
        for s, e, spk in turns:
            d = min(end, e) - max(start, s)
            if d > 0:
                overlap[spk] = overlap.get(spk, 0) + d
            else:
                gap = -d
                if nearest_gap is None or gap < nearest_gap:
                    nearest, nearest_gap = spk, gap
        if overlap:
            result.append(max(overlap, key=overlap.get))
        elif nearest is not None and nearest_gap <= NEAR_MS:
            result.append(nearest)
        else:
            result.append(None)
    return result, {spk: total[spk] for spk in speakers}


def main():
    args = [a for a in sys.argv[1:] if a != '--stats']
    device_name = 'auto'
    if '--device' in args:
        i = args.index('--device')
        device_name = args[i + 1]
        del args[i:i + 2]
    if len(args) != 2:
        sys.exit('使い方: diarize.py [--stats] [--device auto|mps|cpu] sys.wav sys.tsv')
    wav, tsv = args

    rows = load_segments(tsv)
    if not rows:
        return
    turns, elapsed, device, duration = diarize(wav, device_name)
    assigned, totals = assign(rows, turns)

    # 最初に話した順に A, B, C …
    order = []
    for spk in assigned:
        if spk is not None and spk not in order:
            order.append(spk)
    labels = {spk: LABEL_BASE + chr(ord('A') + i) for i, spk in enumerate(order)}

    if len(order) <= 1:
        for _, _, _, line in rows:
            print(line)
        log(f'話者分離: 相手は 1 人（{device}、{elapsed:.0f} 秒）。ラベルは変えません')
        return

    unassigned = 0
    for (start, end, cols, line), spk in zip(rows, assigned):
        if spk is None or len(cols) < 2:
            unassigned += 1
            print(line)
            continue
        cols[1] = labels[spk]
        print('\t'.join(cols))

    detail = ' / '.join(f'{labels[s]} {totals[s] / 1000:.0f}秒' for s in order)
    log(f'話者分離: 相手 {len(order)} 人（{detail}）。音声 {duration:.0f} 秒を {device} で {elapsed:.0f} 秒'
        + (f'。割り当てられず「相手」のまま {unassigned} 行' if unassigned else ''))


if __name__ == '__main__':
    main()
