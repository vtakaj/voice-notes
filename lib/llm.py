#!/usr/bin/env python3
"""要約・タグ・画像説明・推敲が使う LLM クライアント。通信は urllib.request だけ。

プロバイダ（SUM_PROVIDER）:
  ollama     ローカルの Ollama。POST {base}/api/generate（num_ctx は ollama にだけ渡す）
  anthropic  Claude の Messages API。POST {base}/v1/messages（x-api-key、anthropic-version）
  openai     OpenAI と OpenAI 互換のサーバ（LM Studio など）。POST {base}/chat/completions

  from llm import LLM
  r = LLM().generate('プロンプト', images=[png_bytes], max_tokens=8192, num_ctx=32768)
  r.text, r.done_reason ('stop' | 'length' | その他), r.usage (dict)

単体で実行すると接続を確かめられる（voice-notes doctor と setup が呼ぶ）:
  lib/llm.py --ping                   接続とモデルの存在を確認。成功なら 1 行、失敗なら日本語の理由で非 0
  lib/llm.py --prompt "こんにちは"     1 回だけ生成して標準出力へ（手動確認用。--image PATH で画像も渡せる）
  共通: --provider P --model M --base-url U（省略時は環境変数）

環境変数:
  SUM_PROVIDER  ollama / anthropic / openai（既定 ollama）
  SUM_MODEL     モデル（既定は provider ごと: gemma4:latest / claude-sonnet-5-5 / gpt-5.5）
  SUM_BASE_URL  接続先（既定は provider ごと）
  LLM_TIMEOUT   読み取りのタイムアウト秒（既定 600）。接続のタイムアウトは 10 秒
  VN_API_KEY ほか API キーの探し方は lib/vnpaths.py の secret()
"""
import base64
import http.client
import json
import os
import socket
import sys
import time
import urllib.error
import urllib.request

_LIB = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, _LIB)
import vnpaths  # noqa: E402

DEFAULTS = {
    'ollama': {'model': 'gemma4:latest', 'base_url': 'http://localhost:11434'},
    'anthropic': {'model': 'claude-sonnet-5-5', 'base_url': 'https://api.anthropic.com'},
    'openai': {'model': 'gpt-5.5', 'base_url': 'https://api.openai.com/v1'},
}
ANTHROPIC_VERSION = '2023-06-01'
# サーバー側の拒否（stop_reason=refusal）を別モデルでやり直させる設定。対応するモデルと本家の API だけで送る。
ANTHROPIC_FALLBACK_BETA = 'server-side-fallback-2026-07-01'
ANTHROPIC_FALLBACK_MODELS = ('claude-sonnet-5-5', 'claude-opus-5-5', 'claude-opus-5',
                             'claude-fable-5-1', 'claude-fable-5')
# API のモデルは考える分（thinking / reasoning）も max_tokens に数える。
# タイトルやタグのような短い生成でも、考えるだけで上限に達して本文が空にならないよう下限を設ける。
API_MIN_TOKENS = 2048
# 一時的な失敗（HTTP 429・5xx・接続エラー）はこの回数まで待ってやり直す（1 秒→4 秒。Retry-After があればそれ）
RETRIES = 2
RETRY_WAITS = (1.0, 4.0)
RETRY_AFTER_MAX = 60.0
CONNECT_TIMEOUT = 10.0


def _retryable(code):
    return code == 429 or code >= 500


# --- 接続と読み取りでタイムアウトを分ける ---
# urllib の timeout は接続にも読み取りにも同じ値が掛かる。読み取り（生成）は長く待ちたいが、
# 接続できない相手を 600 秒待つのは困るので、接続の間だけ CONNECT_TIMEOUT にする。
class _HTTPConnection(http.client.HTTPConnection):
    def connect(self):
        read_timeout = self.timeout
        self.timeout = CONNECT_TIMEOUT
        try:
            super().connect()
        finally:
            self.timeout = read_timeout
        self.sock.settimeout(read_timeout)


class _HTTPSConnection(http.client.HTTPSConnection):
    def connect(self):
        read_timeout = self.timeout
        self.timeout = CONNECT_TIMEOUT
        try:
            super().connect()
        finally:
            self.timeout = read_timeout
        self.sock.settimeout(read_timeout)


class _HTTPHandler(urllib.request.HTTPHandler):
    def http_open(self, req):
        return self.do_open(_HTTPConnection, req)


class _HTTPSHandler(urllib.request.HTTPSHandler):
    def https_open(self, req):
        kw = {'context': getattr(self, '_context', None)}
        if hasattr(self, '_check_hostname'):          # Python 3.11 まで
            kw['check_hostname'] = self._check_hostname
        return self.do_open(_HTTPSConnection, req, **kw)


# urllib.request.urlopen がこの 2 つを使うようにする（このプロセスの中だけ）
urllib.request.install_opener(urllib.request.build_opener(_HTTPHandler, _HTTPSHandler))


class LLMError(Exception):
    """LLM の呼び出しに失敗した。メッセージは日本語で、原因と直し方を書く。"""


class Result:
    """生成結果。text は本文、done_reason は 'stop' / 'length' / その他、usage は dict。"""

    def __init__(self, text, done_reason=None, usage=None, raw=None):
        self.text = text or ''
        self.done_reason = done_reason
        self.usage = usage or {}
        self.raw = raw

    def __repr__(self):
        return f'Result(done_reason={self.done_reason!r}, len={len(self.text)})'


def _media_type(data):
    """画像の bytes から MIME タイプを決める（PNG / JPEG / GIF / WebP）。"""
    if data[:8] == b'\x89PNG\r\n\x1a\n':
        return 'image/png'
    if data[:2] == b'\xff\xd8':
        return 'image/jpeg'
    if data[:6] in (b'GIF87a', b'GIF89a'):
        return 'image/gif'
    if data[:4] == b'RIFF' and data[8:12] == b'WEBP':
        return 'image/webp'
    return 'image/png'


def _strict_schema(schema):
    """構造化出力に渡すスキーマ。object には additionalProperties: false を付ける（API の要件）。"""
    if not isinstance(schema, dict):
        return schema
    s = dict(schema)
    if s.get('type') == 'object':
        s.setdefault('additionalProperties', False)
        if 'properties' in s:
            s['properties'] = {k: _strict_schema(v) for k, v in s['properties'].items()}
    if 'items' in s:
        s['items'] = _strict_schema(s['items'])
    return s


class LLM:
    def __init__(self, provider=None, model=None, base_url=None, api_key=None):
        """省略した値は環境変数（SUM_PROVIDER / SUM_MODEL / SUM_BASE_URL）、無ければ provider の既定。

        SUM_MODEL と SUM_BASE_URL は、provider が SUM_PROVIDER と同じときだけ使う
        （画像説明で SHOT_PROVIDER だけを変えたとき、要約側のモデル名や URL を持ち込まないため）。
        """
        env_provider = (os.environ.get('SUM_PROVIDER') or 'ollama').strip().lower()
        self.provider = (provider or env_provider).strip().lower()
        if self.provider not in DEFAULTS:
            raise LLMError(f'SUM_PROVIDER「{self.provider}」は使えません。'
                           f'ollama / anthropic / openai のどれかにしてください')
        same = self.provider == env_provider
        d = DEFAULTS[self.provider]
        self.model = model or (os.environ.get('SUM_MODEL') if same else None) or d['model']
        self.base_url = (base_url or (os.environ.get('SUM_BASE_URL') if same else None)
                         or d['base_url']).rstrip('/')
        self._api_key = api_key
        self.timeout = float(os.environ.get('LLM_TIMEOUT') or 600)

    # --- 共通 ---
    def __repr__(self):
        return f'{self.provider}/{self.model}'

    @property
    def official_openai(self):
        return self.provider == 'openai' and 'api.openai.com' in self.base_url

    def api_key(self, required=True):
        """API キー。無ければ（required なら）日本語の例外。"""
        if self._api_key is None:
            self._api_key = vnpaths.secret(self.provider) or ''
        if not self._api_key and required:
            env = f'{self.provider.upper()}_API_KEY'
            raise LLMError(f'{self.provider} の API キーが見つかりません。'
                           f'voice-notes setup で設定してください（環境変数 {env} でも渡せます）')
        return self._api_key

    def _headers(self):
        h = {'Content-Type': 'application/json'}
        if self.provider == 'anthropic':
            h['x-api-key'] = self.api_key()
            h['anthropic-version'] = ANTHROPIC_VERSION
        elif self.provider == 'openai':
            # OpenAI 互換のローカルサーバー（LM Studio など）はキーが要らない
            key = self.api_key(required=self.official_openai)
            if key:
                h['Authorization'] = f'Bearer {key}'
        return h

    def _request(self, method, url, body=None, headers=None, timeout=None):
        """HTTP を投げて JSON を返す。失敗は原因と直し方を書いた LLMError にする。

        HTTP 429・5xx・接続エラーは RETRIES 回まで待って再試行する。ほかの 4xx は再試行しない。
        """
        data = json.dumps(body).encode() if body is not None else None
        headers = headers if headers is not None else self._headers()
        timeout = timeout or self.timeout
        for attempt in range(RETRIES + 1):
            req = urllib.request.Request(url, data=data, headers=headers, method=method)
            last = attempt >= RETRIES
            try:
                with urllib.request.urlopen(req, timeout=timeout) as r:
                    return json.loads(r.read() or b'{}')
            except urllib.error.HTTPError as e:
                detail = self._error_detail(e)
                if _retryable(e.code) and not last:
                    self._wait(f'HTTP {e.code}', self._retry_after(e, attempt))
                    continue
                raise LLMError(self._http_message(e.code, detail)) from None
            except (socket.timeout, TimeoutError):
                raise LLMError(f'{self} が {timeout:.0f} 秒以内に応答しませんでした。'
                               f'LLM_TIMEOUT を長くするか、短い文字起こしで試してください') from None
            except urllib.error.URLError as e:
                if not last:
                    self._wait('接続エラー', RETRY_WAITS[attempt])
                    continue
                if isinstance(e.reason, (socket.timeout, TimeoutError)):
                    raise LLMError(f'{self.base_url} に {CONNECT_TIMEOUT:.0f} 秒以内に接続できませんでした。'
                                   f'SUM_BASE_URL とネットワークを確認してください') from None
                raise LLMError(self._connect_message(e)) from None
            except (ConnectionError, http.client.HTTPException) as e:
                if not last:
                    self._wait('接続エラー', RETRY_WAITS[attempt])
                    continue
                raise LLMError(f'{self} との通信が途中で切れました（{e!r}）。'
                               f'しばらく待ってからやり直してください') from None
            except ValueError:
                raise LLMError(f'{self} の応答が JSON ではありません（{url}）。'
                               f'SUM_BASE_URL が正しいか確認してください') from None
        raise LLMError(f'{self} の呼び出しに失敗しました')   # ここには来ない

    def _wait(self, why, sec):
        print(f'  {self}: {why}。{sec:.0f}秒待ってやり直します', file=sys.stderr)
        time.sleep(sec)

    @staticmethod
    def _error_detail(e):
        try:
            d = json.loads(e.read() or b'{}')
        except Exception:
            return ''
        err = d.get('error', d)
        if isinstance(err, dict):
            return str(err.get('message') or err.get('type') or '')[:300]
        return str(err)[:300]

    @staticmethod
    def _retry_after(e, attempt):
        """Retry-After（秒）があればそれ、無ければ 1 秒→4 秒。"""
        try:
            return max(0.0, min(float(e.headers.get('retry-after', '')), RETRY_AFTER_MAX))
        except (TypeError, ValueError, AttributeError):
            return RETRY_WAITS[min(attempt, len(RETRY_WAITS) - 1)]

    def _http_message(self, code, detail):
        tail = f'（{detail}）' if detail else ''
        if code in (401, 403):
            return (f'{self.provider} の API キーが受け付けられませんでした（HTTP {code}）{tail}。'
                    f'voice-notes setup でキーを設定し直してください')
        if code == 404:
            if self.provider == 'ollama':
                return (f'Ollama にモデル {self.model} がありません{tail}。'
                        f'ollama pull {self.model} を実行してください')
            return (f'モデル {self.model} か接続先 {self.base_url} が見つかりません（HTTP 404）{tail}。'
                    f'SUM_MODEL と SUM_BASE_URL を確認してください')
        if code == 429:
            return f'{self} の利用上限に達しました（HTTP 429）{tail}。しばらく待ってからやり直してください'
        if code == 400:
            return f'{self} がリクエストを受け付けませんでした（HTTP 400）{tail}'
        return f'{self} がエラーを返しました（HTTP {code}）{tail}。しばらく待ってからやり直してください'

    def _connect_message(self, e):
        if self.provider == 'ollama':
            return (f'Ollama に接続できません（{self.base_url}）。'
                    f'Ollama.app を起動してください（理由: {e.reason}）')
        return (f'{self.provider} に接続できません（{self.base_url}）。'
                f'ネットワークと SUM_BASE_URL を確認してください（理由: {e.reason}）')

    # --- 生成 ---
    def generate(self, prompt, *, system=None, images=None, max_tokens=8192,
                 num_ctx=None, temperature=None, think=None, json_schema=None, timeout=None):
        """1 回生成して Result を返す。

        images      PNG / JPEG の bytes のリスト
        num_ctx     ollama だけに渡す（コンテキスト長）
        temperature anthropic と OpenAI 本家には送らない（現行モデルは既定値以外を受け付けない）
        think       ollama だけに渡す（False で考えさせない。一覧から選ぶだけの作業向け）
        json_schema 返事の JSON の型。ollama は format、anthropic は output_config.format、
                    openai は response_format で固定する
        timeout     この呼び出しだけのタイムアウト秒（省略時は LLM_TIMEOUT）
        """
        images = [bytes(b) for b in (images or [])]
        fn = {'ollama': self._ollama, 'anthropic': self._anthropic, 'openai': self._openai}
        return fn[self.provider](prompt, system, images, max_tokens, num_ctx, temperature,
                                 think, json_schema, timeout)

    def _ollama(self, prompt, system, images, max_tokens, num_ctx, temperature, think,
                json_schema, timeout):
        options = {'num_predict': max_tokens}
        if num_ctx:
            options['num_ctx'] = num_ctx
        if temperature is not None:
            options['temperature'] = temperature
        body = {'model': self.model, 'prompt': prompt, 'stream': False, 'options': options}
        if system:
            body['system'] = system
        if images:
            body['images'] = [base64.b64encode(b).decode() for b in images]
        if think is not None:
            body['think'] = bool(think)
        if json_schema:
            body['format'] = json_schema
        d = self._request('POST', f'{self.base_url}/api/generate', body, timeout=timeout)
        usage = {}
        if 'prompt_eval_count' in d:
            usage['input_tokens'] = d['prompt_eval_count']
        if 'eval_count' in d:
            usage['output_tokens'] = d['eval_count']
        return Result(d.get('response', ''), d.get('done_reason'), usage, d)

    def _anthropic(self, prompt, system, images, max_tokens, num_ctx, temperature, think,
                   json_schema, timeout):
        # 画像はテキストより前に置く
        content = [{'type': 'image',
                    'source': {'type': 'base64', 'media_type': _media_type(b),
                               'data': base64.b64encode(b).decode()}} for b in images]
        content.append({'type': 'text', 'text': prompt})
        body = {'model': self.model, 'max_tokens': max(max_tokens, API_MIN_TOKENS),
                'messages': [{'role': 'user', 'content': content}]}
        if system:
            body['system'] = system
        if json_schema:
            body['output_config'] = {'format': {'type': 'json_schema',
                                                'schema': _strict_schema(json_schema)}}
        headers = self._headers()
        if (self.model in ANTHROPIC_FALLBACK_MODELS
                and self.base_url == DEFAULTS['anthropic']['base_url']):
            body['fallbacks'] = 'default'
            headers['anthropic-beta'] = ANTHROPIC_FALLBACK_BETA
        d = self._request('POST', f'{self.base_url}/v1/messages', body, headers=headers,
                          timeout=timeout)
        text = ''.join(b.get('text', '') for b in d.get('content') or []
                       if b.get('type') == 'text')
        reason = d.get('stop_reason')
        reason = {'end_turn': 'stop', 'stop_sequence': 'stop', 'max_tokens': 'length'}.get(
            reason, reason)
        return Result(text, reason, d.get('usage') or {}, d)

    def _openai(self, prompt, system, images, max_tokens, num_ctx, temperature, think,
                json_schema, timeout):
        if images:
            content = [{'type': 'text', 'text': prompt}]
            content += [{'type': 'image_url',
                         'image_url': {'url': f'data:{_media_type(b)};base64,'
                                              f'{base64.b64encode(b).decode()}'}}
                        for b in images]
        else:
            content = prompt
        messages = ([{'role': 'system', 'content': system}] if system else [])
        messages.append({'role': 'user', 'content': content})
        body = {'model': self.model, 'messages': messages}
        if self.official_openai:
            # 本家の現行モデル（推論モデル）は max_tokens と既定値以外の temperature を受け付けない
            body['max_completion_tokens'] = max(max_tokens, API_MIN_TOKENS)
        else:
            body['max_tokens'] = max_tokens
            if temperature is not None:
                body['temperature'] = temperature
        if json_schema:
            body['response_format'] = {'type': 'json_schema',
                                       'json_schema': {'name': 'answer', 'strict': True,
                                                       'schema': _strict_schema(json_schema)}}
        d = self._request('POST', f'{self.base_url}/chat/completions', body, timeout=timeout)
        choices = d.get('choices') or [{}]
        msg = choices[0].get('message') or {}
        return Result(msg.get('content') or '', choices[0].get('finish_reason'),
                      d.get('usage') or {}, d)

    # --- 接続確認 ---
    def ping(self):
        """接続とモデルの存在を確かめ、1 行の説明を返す。問題があれば LLMError。"""
        if self.provider == 'ollama':
            d = self._request('GET', f'{self.base_url}/api/tags', timeout=10)
            names = {m.get('name') for m in d.get('models') or []}
            names |= {n[:-len(':latest')] for n in names if n and n.endswith(':latest')}
            if self.model not in names and f'{self.model}:latest' not in names:
                raise LLMError(f'Ollama にモデル {self.model} がありません。'
                               f'ollama pull {self.model} を実行してください')
            return f'ollama: {self.model} を使えます（{self.base_url}）'
        if self.provider == 'anthropic':
            d = self._request('GET', f'{self.base_url}/v1/models/{self.model}', timeout=30)
            return f'anthropic: {d.get("id") or self.model} を使えます（{self.base_url}）'
        d = self._request('GET', f'{self.base_url}/models', timeout=30)
        ids = [m.get('id') for m in d.get('data') or [] if isinstance(m, dict)]
        if ids and self.model not in ids:
            raise LLMError(f'{self.base_url} にモデル {self.model} がありません'
                           f'（使えるもの: {", ".join(ids[:8])}…）。SUM_MODEL を確認してください')
        return f'openai: {self.model} を使えます（{self.base_url}）'


def _arg(argv, name, default=None):
    if name in argv:
        i = argv.index(name)
        if i + 1 < len(argv):
            return argv[i + 1]
    return default


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    try:
        llm = LLM(_arg(argv, '--provider'), _arg(argv, '--model'), _arg(argv, '--base-url'))
        if '--ping' in argv:
            print(llm.ping())
            return 0
        prompt = _arg(argv, '--prompt')
        if prompt is not None:
            images = []
            for i, a in enumerate(argv):
                if a == '--image' and i + 1 < len(argv):
                    with open(argv[i + 1], 'rb') as f:
                        images.append(f.read())
            r = llm.generate(prompt, images=images, system=_arg(argv, '--system'),
                             max_tokens=int(_arg(argv, '--max-tokens', '2048')))
            print(r.text)
            print(f'({llm} done_reason={r.done_reason} usage={json.dumps(r.usage)})',
                  file=sys.stderr)
            return 0
    except LLMError as e:
        print(f'❌ {e}', file=sys.stderr)
        return 1
    except OSError as e:
        print(f'❌ ファイルを読めません: {e}', file=sys.stderr)
        return 1
    print(__doc__.strip(), file=sys.stderr)
    return 2


if __name__ == '__main__':
    sys.exit(main())
