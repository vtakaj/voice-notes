#!/usr/bin/env python3
"""相手側の文字起こしを、声の特徴で「相手A」「相手B」…に分ける（話者ダイアライゼーション）。

mic=自分 / sys=相手 の分け方では、相手が何人いても全員「相手」になる。そこで sys の音声に
pyannote（speaker-diarization-community-1）をかけて「何秒〜何秒は誰の声か」を求め、
文字起こしの各セグメントを、いちばん長く重なる声の持ち主に割り当てる。

  使い方: lib/diarize.py [--stats] [--device auto|mps|cpu] [--threshold 0.6] [--label 相手] [--save 話者.json] sys.wav sys.tsv > 話者を付けたsys.tsv
  入力:   開始(ms) <TAB> 話者 <TAB> 本文 <TAB> 終了(ms)   （process-audio.sh が作る）
  出力:   話者欄を「相手A」「相手B」…（声を覚えている人なら名前）に書き換えた同じ形式。統計は --stats で標準エラーに出す
  実行:   pyannote の入った Python で動かす（config.sh の DIARIZE_PY。標準の python3 では動かない）

  --label は仮の名前の接頭語（既定「相手」）。対面の会議では相手の声も mic に入るので、process-audio.sh が
  mic 側にも --label 話者 で掛け、「話者A」「話者B」…と書く（sys 側の「相手A」と区別するため）。
  自分の声を覚えさせてあれば（bin/diarize-mic.sh → bin/name-speakers.sh … 話者A=自分）、一致した話者は「自分」になる。
  tsv に - を渡すと文字起こしは読まず、声の特徴を --save に残すだけ（自分の声を覚えさせるときに使う）。

誰が A で誰が B かは録音ごとに決まり、別の録音とは対応しない。A・B… は最初に話した順に付ける。

声を覚えている人には名前を付ける（data/voices.json、config.sh の VOICES_FILE）:
  ・bin/name-speakers.sh で「この録音の相手A は河地さん」と教えると、その声の特徴（256 個の数値）が
    名前付きで voices.json に溜まる。以後は、話者ごとの声を溜めたものと比べ、似ていれば名前を書く
  ・「迷ったら書かない」… いちばん似た人との類似度が VOICE_MATCH_MIN 以上で、2 番目に似た人との差が
    VOICE_MATCH_MARGIN 以上のときだけ名前にする。似た声の人が増えても、誤って名前を付けるより文字のまま残す
  ・--save に渡したファイルへ、話者ごとの声の特徴と秒数を残す（数 KB）。wav が消えた後からでも
    name-speakers.sh で教えられるようにするため
  ・声の特徴は個人の生体情報。Mac の外に出さず、voices.json は git に入れない

  ・モデルは ~/.cache/voice-notes/hf（HF_HUB_CACHE）から読み、通信はしない。pyannote の利用統計の
    送信も止める。音声は外に出ない
  ・1 人しか見つからなければ何も書き換えない（「相手」のまま。mic 側なら「自分」のまま）
  ・声の区間と重ならないセグメントは、2 秒以内にある最も近い区間の話者にする。それも無ければ「相手」のまま
  ・合計 5 秒に満たない話者は相づちや雑音の寄せ集めなので、話者として数えない
  ・短いセグメント（10 字未満か 1.5 秒未満）は声の判定を信用せず、時間的に最も近い長いセグメントの
    話者に合わせる。短い声は特徴が取れず、「はい」「そうですね」ばかりの架空の話者ができるため。
    相手が 1 人だった 2 つの会議（11/10 の 1on1 と DSU）が、どちらも「主役 + 短い発言だけの 1 人」の
    2 人に分かれていた。クラスタリングの閾値を上げても直らず（0.9 でも 2 人のまま、朝会は 5 人→3 人に崩れる）、
    この後処理なら 1 人になり、5 人の朝会は 5 人のまま残った
  ・それでも残った小さな話者（文字量が全体の 15% 未満で、文の長さの中央値が 12 字以下）は、
    時間的に近い別の話者に畳む。長く話す人は中央値が長いので畳まれない
  ・pyannote が無い・モデルが無い・失敗した、のどれでも終了コード 2 で終わる。
    呼ぶ側（process-audio.sh）は、そのときは入力をそのまま使う
"""
import os
import re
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
# 声の判定を信用するセグメントの下限。これ未満は近くの長いセグメントの話者に合わせる
TRUST_CHARS = 10
TRUST_MS = 1500
# 畳む話者の条件: 文字量の割合がこれ未満、かつ文の長さの中央値がこれ以下
FOLD_SHARE = 0.15
FOLD_MEDIAN_CHARS = 12
# 声の照合（コサイン類似度）。環境変数で上書きできる
ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
VOICES_FILE = os.environ.get('VOICES_FILE') or os.path.join(ROOT, 'data', 'voices.json')
VOICE_MATCH_MIN = float(os.environ.get('VOICE_MATCH_MIN', '0.7'))
VOICE_MATCH_MARGIN = float(os.environ.get('VOICE_MATCH_MARGIN', '0.1'))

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


def diarize(wav, device_name, threshold=None):
    """(開始ms, 終了ms, 話者id) の一覧と、かかった秒数を返す。

    threshold は声を同じ人とみなす緩さ（クラスタリングの閾値。モデルの既定は 0.6）。
    大きくすると人数が減る。"""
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
    if threshold is not None:
        params = pipeline.parameters(instantiated=True)
        params['clustering']['threshold'] = threshold
        pipeline.instantiate(params)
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
    # 話者ごとの声の特徴（speaker_diarization.labels() の順に並んでいる）
    vectors = {}
    emb = getattr(out, 'speaker_embeddings', None)
    if emb is not None:
        base = getattr(out, 'speaker_diarization', ann)
        for spk, vec in zip(base.labels(), emb):
            vectors[spk] = [float(x) for x in vec]
    return turns, elapsed, str(device), audio.shape[0] / rate, vectors


def centroid(pairs):
    """(ベクトル, 重み) の一覧から、重み付き平均を長さ 1 にして返す。空なら None。"""
    pairs = [(v, w) for v, w in pairs if v]
    if not pairs:
        return None
    dim = len(pairs[0][0])
    total = sum(w for _, w in pairs) or len(pairs)
    acc = [0.0] * dim
    for v, w in pairs:
        w = w if total else 1
        for i in range(dim):
            acc[i] += v[i] * (w or 1)
    norm = sum(x * x for x in acc) ** 0.5 or 1.0
    return [x / norm for x in acc]


def cosine(a, b):
    na = sum(x * x for x in a) ** 0.5 or 1.0
    nb = sum(x * x for x in b) ** 0.5 or 1.0
    return sum(x * y for x, y in zip(a, b)) / (na * nb)


def load_voices():
    """data/voices.json → {名前: [ベクトル, …]}。無ければ空。"""
    import json
    try:
        with open(VOICES_FILE, encoding='utf-8') as f:
            data = json.load(f)
    except FileNotFoundError:
        return {}
    except Exception as e:
        print(f'diarize: {VOICES_FILE} を読めません（声の照合を飛ばします）: {e}', file=sys.stderr)
        return {}
    return {name: [s['vec'] for s in samples if s.get('vec')] for name, samples in data.items()}


def match_voices(centroids, voices):
    """話者ごとの声を、覚えている声と比べる。戻り値は ({話者id: 名前}, {話者id: 類似度})。

    いちばん似た人との類似度が VOICE_MATCH_MIN 以上で、2 番目に似た人との差が VOICE_MATCH_MARGIN 以上の
    ときだけ名前を付ける。同じ名前に 2 人が当たったら、似ているほうだけに付ける。"""
    if not voices:
        return {}, {}
    best = {}
    for spk, vec in centroids.items():
        if vec is None:
            continue
        scored = sorted(((max(cosine(vec, v) for v in vecs), name) for name, vecs in voices.items() if vecs),
                        reverse=True)
        if not scored:
            continue
        top, name = scored[0]
        second = scored[1][0] if len(scored) > 1 else -1.0
        if top >= VOICE_MATCH_MIN and top - second >= VOICE_MATCH_MARGIN:
            best[spk] = (name, top)
    names, sims, taken = {}, {}, {}
    for spk, (name, sim) in sorted(best.items(), key=lambda x: -x[1][1]):
        if name in taken:
            continue
        taken[name] = spk
        names[spk], sims[spk] = name, sim
    return names, sims


def save_speakers(path, wav, order, labels, centroids, seconds):
    """話者ごとの声の特徴と秒数を JSON に残す（name-speakers.sh が後から読む）。"""
    import json
    import time as _time
    data = {
        'wav': os.path.basename(wav),
        'created': _time.strftime('%Y-%m-%d %H:%M:%S'),
        'speakers': {
            labels[s]: {'seconds': round(seconds[s], 1), 'vec': centroids[s]}
            for s in order if centroids.get(s) is not None
        },
    }
    os.makedirs(os.path.dirname(path) or '.', exist_ok=True)
    tmp = path + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        json.dump(data, f, ensure_ascii=False)
    os.replace(tmp, path)


def nchars(text):
    return len(re.sub(r'[\s、。,.!?！？]', '', text))


def nearest(i, rows, candidates):
    """rows[i] に時間的に最も近い candidates の添字を返す。"""
    s, e = rows[i][0], rows[i][1]
    return min(candidates, key=lambda k: min(abs(rows[k][0] - e), abs(s - rows[k][1])))


def smooth(rows, assigned):
    """短いセグメントを近くの長いセグメントの話者に合わせ、小さな話者を畳む。"""
    long_idx = [i for i, (s, e, cols, _) in enumerate(rows)
                if s is not None and assigned[i] is not None
                and nchars(cols[2]) >= TRUST_CHARS and e - s >= TRUST_MS]
    if not long_idx:
        return assigned
    out = list(assigned)
    for i, (s, e, cols, _) in enumerate(rows):
        if s is None or i in long_idx:
            continue
        out[i] = assigned[long_idx[0] if len(long_idx) == 1 else nearest(i, rows, long_idx)]

    chars, lens = {}, {}
    for i, (s, e, cols, _) in enumerate(rows):
        if out[i] is None:
            continue
        n = nchars(cols[2])
        chars[out[i]] = chars.get(out[i], 0) + n
        lens.setdefault(out[i], []).append(n)
    total = sum(chars.values()) or 1
    small = {spk for spk, n in chars.items()
             if n / total < FOLD_SHARE and sorted(lens[spk])[len(lens[spk]) // 2] <= FOLD_MEDIAN_CHARS}
    keep = [i for i in range(len(rows)) if out[i] is not None and out[i] not in small]
    if small and keep:
        for i in range(len(rows)):
            if out[i] in small:
                out[i] = out[nearest(i, rows, keep)]
    return out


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
    global LABEL_BASE
    args = [a for a in sys.argv[1:] if a != '--stats']
    if '--label' in args:
        i = args.index('--label')
        LABEL_BASE = args[i + 1]
        del args[i:i + 2]
    device_name = 'auto'
    threshold = None
    if '--device' in args:
        i = args.index('--device')
        device_name = args[i + 1]
        del args[i:i + 2]
    if '--threshold' in args:
        i = args.index('--threshold')
        threshold = float(args[i + 1])
        del args[i:i + 2]
    save_path = None
    if '--save' in args:
        i = args.index('--save')
        save_path = args[i + 1]
        del args[i:i + 2]
    if len(args) != 2:
        sys.exit('使い方: diarize.py [--stats] [--device auto|mps|cpu] [--threshold 0.6] [--label 相手] [--save 話者.json] sys.wav sys.tsv')
    wav, tsv = args

    rows = load_segments(tsv) if tsv != '-' else []
    if not rows and tsv != '-':
        return
    turns, elapsed, device, duration, vectors = diarize(wav, device_name, threshold)
    raw_totals = {}
    for s, e, spk in turns:
        raw_totals[spk] = raw_totals.get(spk, 0) + (e - s)
    if not rows:
        # 文字起こしなし（tsv が -）: 声の特徴を残すだけ。話者は最初に話した順、短すぎる話者は数えない
        order = []
        for s, e, spk in sorted(turns):
            if spk not in order and raw_totals[spk] >= MIN_SPEAKER_MS:
                order.append(spk)
        centroids = {spk: vectors.get(spk) for spk in order}
        seconds = {spk: raw_totals[spk] / 1000 for spk in order}
        names, sims = match_voices(centroids, load_voices())
        labels, n = {}, 0
        for spk in order:
            if spk in names:
                labels[spk] = names[spk]
            else:
                labels[spk] = LABEL_BASE + chr(ord('A') + n)
                n += 1
        if save_path:
            save_speakers(save_path, wav, order, labels, centroids, seconds)
        parts = [f'{labels[s]} {seconds[s]:.0f}秒' + (f'（声の一致 {sims[s]:.2f}）' if s in sims else '') for s in order]
        log(f'話者分離: {LABEL_BASE} {len(order)} 人（{" / ".join(parts)}）。音声 {duration:.0f} 秒を {device} で {elapsed:.0f} 秒'
            + (f'。声の特徴を {save_path} に残しました' if save_path else ''))
        return
    assigned0, totals = assign(rows, turns)
    assigned = smooth(rows, assigned0)

    # 最初に話した順に並べる
    order = []
    for spk in assigned:
        if spk is not None and spk not in order:
            order.append(spk)
    # 畳まれて消えた話者の声は、畳んだ先に合算する（秒数で重み付け）。
    # 短いセグメントの付け替えだけで残っている話者は、相手の声に混ぜない
    merged = {spk: {spk} for spk in order}
    alive = set(order)
    for a0, a1 in zip(assigned0, assigned):
        if a0 is not None and a1 is not None and a0 != a1 and a0 not in alive and a1 in merged:
            merged[a1].add(a0)
    centroids = {spk: centroid([(vectors[m], raw_totals.get(m, 0)) for m in members if m in vectors])
                 for spk, members in merged.items()}
    seconds = {spk: sum(raw_totals.get(m, 0) for m in members) / 1000 for spk, members in merged.items()}

    # 声を覚えている人なら名前を、そうでなければ最初に話した順に A, B, C …
    names, sims = match_voices(centroids, load_voices())
    labels, n = {}, 0
    for spk in order:
        if spk in names:
            labels[spk] = names[spk]
        else:
            labels[spk] = LABEL_BASE + chr(ord('A') + n)
            n += 1

    if save_path:
        save_speakers(save_path, wav, order, labels, centroids, seconds)

    if len(order) <= 1 and not names:
        for _, _, _, line in rows:
            print(line)
        log(f'話者分離: {LABEL_BASE}は 1 人（{device}、{elapsed:.0f} 秒）。ラベルは変えません')
        return

    unassigned = 0
    for (start, end, cols, line), spk in zip(rows, assigned):
        if spk is None or len(cols) < 2:
            unassigned += 1
            print(line)
            continue
        cols[1] = labels[spk]
        print('\t'.join(cols))

    def desc(s):
        d = f'{labels[s]} {seconds[s]:.0f}秒'
        if s in sims:
            d += f'（声の一致 {sims[s]:.2f}）'
        return d
    log(f'話者分離: {LABEL_BASE} {len(order)} 人（{" / ".join(desc(s) for s in order)}）。音声 {duration:.0f} 秒を {device} で {elapsed:.0f} 秒'
        + (f'。割り当てられず元の話者のまま {unassigned} 行' if unassigned else ''))


if __name__ == '__main__':
    main()
