"""lib/llm.py: 3 つのプロバイダのリクエストの組み立てと応答の読み取り。実 API・Ollama は叩かない。"""
import base64
import email.message
import io
import json
import os
import subprocess
import unittest
import urllib.error
from unittest import mock

from helpers import EnvTestCase

import llm
import vnpaths

PNG = b'\x89PNG\r\n\x1a\n' + b'\x00' * 16
JPEG = b'\xff\xd8\xff\xe0' + b'\x00' * 16


class FakeResponse:
    def __init__(self, payload):
        self.payload = json.dumps(payload).encode()

    def read(self):
        return self.payload

    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


def http_error(code, body=None, retry_after=None):
    hdrs = email.message.Message()
    if retry_after is not None:
        hdrs['Retry-After'] = str(retry_after)
    fp = io.BytesIO(json.dumps(body or {}).encode())
    return urllib.error.HTTPError('http://x', code, 'err', hdrs, fp)


class LLMTestCase(EnvTestCase):
    def setUp(self):
        super().setUp()
        self.requests = []
        self.responses = []
        p = mock.patch('urllib.request.urlopen', side_effect=self._urlopen)
        p.start()
        self.addCleanup(p.stop)
        self.sleeps = []
        p = mock.patch.object(llm.time, 'sleep', side_effect=self.sleeps.append)
        p.start()
        self.addCleanup(p.stop)
        # 再試行のログ（標準エラー）はテストの出力に混ぜない
        p = mock.patch.object(llm.sys, 'stderr', new=io.StringIO())
        p.start()
        self.addCleanup(p.stop)
        # キーチェーンは見に行かない
        p = mock.patch.object(vnpaths.subprocess, 'run',
                              return_value=subprocess.CompletedProcess([], 44, '', ''))
        p.start()
        self.addCleanup(p.stop)

    def _urlopen(self, req, timeout=None):
        body = json.loads(req.data) if req.data else None
        self.requests.append({'url': req.full_url, 'method': req.get_method(),
                              'headers': {k.lower(): v for k, v in req.header_items()},
                              'body': body, 'timeout': timeout})
        r = self.responses.pop(0)
        if isinstance(r, Exception):
            raise r
        return FakeResponse(r)


class OllamaTest(LLMTestCase):
    def test_generate_request_and_response(self):
        self.responses.append({'response': '要約', 'done_reason': 'length',
                               'prompt_eval_count': 10, 'eval_count': 5})
        r = llm.LLM().generate('こんにちは', images=[PNG], max_tokens=100, num_ctx=32768,
                               temperature=0.3, think=False, system='sys')
        req = self.requests[0]
        self.assertEqual(req['url'], 'http://localhost:11434/api/generate')
        self.assertEqual(req['method'], 'POST')
        b = req['body']
        self.assertEqual(b['model'], 'gemma4:latest')
        self.assertEqual(b['prompt'], 'こんにちは')
        self.assertFalse(b['stream'])
        self.assertEqual(b['options'], {'num_predict': 100, 'num_ctx': 32768, 'temperature': 0.3})
        self.assertEqual(b['images'], [base64.b64encode(PNG).decode()])
        self.assertIs(b['think'], False)
        self.assertEqual(b['system'], 'sys')
        self.assertNotIn('x-api-key', req['headers'])
        self.assertEqual(r.text, '要約')
        self.assertEqual(r.done_reason, 'length')
        self.assertEqual(r.usage, {'input_tokens': 10, 'output_tokens': 5})

    def test_env_model_and_base_url(self):
        os.environ.update(SUM_PROVIDER='ollama', SUM_MODEL='qwen2.5:7b',
                          SUM_BASE_URL='http://127.0.0.1:9999/')
        self.responses.append({'response': 'x', 'done_reason': 'stop'})
        llm.LLM().generate('p', json_schema={'type': 'object'})
        req = self.requests[0]
        self.assertEqual(req['url'], 'http://127.0.0.1:9999/api/generate')
        self.assertEqual(req['body']['model'], 'qwen2.5:7b')
        self.assertEqual(req['body']['format'], {'type': 'object'})
        self.assertNotIn('num_ctx', req['body']['options'])

    def test_ping_checks_model(self):
        self.responses.append({'models': [{'name': 'gemma4:latest'}]})
        self.assertIn('gemma4:latest', llm.LLM().ping())
        self.responses.append({'models': [{'name': 'other:7b'}]})
        with self.assertRaises(llm.LLMError) as cm:
            llm.LLM().ping()
        self.assertIn('ollama pull gemma4:latest', str(cm.exception))

    def test_connection_error_retries_then_japanese_message(self):
        err = urllib.error.URLError(ConnectionRefusedError(61, 'refused'))
        self.responses += [err, err, err]
        with self.assertRaises(llm.LLMError) as cm:
            llm.LLM().generate('p')
        self.assertIn('Ollama.app を起動してください', str(cm.exception))
        self.assertEqual(len(self.requests), 3)
        self.assertEqual(self.sleeps, [1.0, 4.0])

    def test_read_timeout_from_env(self):
        os.environ['LLM_TIMEOUT'] = '42'
        self.responses.append({'response': 'x'})
        llm.LLM().generate('p')
        self.assertEqual(self.requests[0]['timeout'], 42.0)


class AnthropicTest(LLMTestCase):
    def setUp(self):
        super().setUp()
        os.environ['SUM_PROVIDER'] = 'anthropic'
        os.environ['ANTHROPIC_API_KEY'] = 'sk-test'

    def test_generate_request_and_response(self):
        self.responses.append({
            'content': [{'type': 'thinking', 'thinking': ''},
                        {'type': 'text', 'text': '前半'}, {'type': 'text', 'text': '後半'}],
            'stop_reason': 'end_turn', 'usage': {'input_tokens': 3, 'output_tokens': 4}})
        r = llm.LLM().generate('説明して', images=[JPEG], system='sys', max_tokens=100,
                               num_ctx=32768, temperature=0.3, think=False)
        req = self.requests[0]
        self.assertEqual(req['url'], 'https://api.anthropic.com/v1/messages')
        h = req['headers']
        self.assertEqual(h['x-api-key'], 'sk-test')
        self.assertEqual(h['anthropic-version'], '2023-06-01')
        self.assertEqual(h['content-type'], 'application/json')
        b = req['body']
        self.assertEqual(b['model'], 'claude-sonnet-5-5')
        self.assertEqual(b['system'], 'sys')
        self.assertGreaterEqual(b['max_tokens'], llm.API_MIN_TOKENS)
        # ollama 専用の値と、現行モデルが受け付けない temperature は送らない
        for k in ('temperature', 'num_ctx', 'think', 'options'):
            self.assertNotIn(k, b)
        content = b['messages'][0]['content']
        self.assertEqual(b['messages'][0]['role'], 'user')
        self.assertEqual(content[0], {'type': 'image', 'source': {
            'type': 'base64', 'media_type': 'image/jpeg',
            'data': base64.b64encode(JPEG).decode()}})
        self.assertEqual(content[1], {'type': 'text', 'text': '説明して'})
        # 拒否のときは別モデルでやり直させる
        self.assertEqual(b['fallbacks'], 'default')
        self.assertEqual(h['anthropic-beta'], llm.ANTHROPIC_FALLBACK_BETA)
        self.assertEqual(r.text, '前半後半')
        self.assertEqual(r.done_reason, 'stop')
        self.assertEqual(r.usage['output_tokens'], 4)

    def test_stop_reason_mapping(self):
        for raw, mapped in (('max_tokens', 'length'), ('end_turn', 'stop'),
                            ('stop_sequence', 'stop'), ('refusal', 'refusal')):
            self.responses.append({'content': [], 'stop_reason': raw})
            self.assertEqual(llm.LLM().generate('p').done_reason, mapped)

    def test_no_fallbacks_for_other_models_or_urls(self):
        self.responses.append({'content': [], 'stop_reason': 'end_turn'})
        llm.LLM(model='claude-haiku-5-5').generate('p')
        self.responses.append({'content': [], 'stop_reason': 'end_turn'})
        llm.LLM(base_url='http://proxy.local').generate('p')
        for req in self.requests:
            self.assertNotIn('fallbacks', req['body'])
            self.assertNotIn('anthropic-beta', req['headers'])
        self.assertEqual(self.requests[1]['url'], 'http://proxy.local/v1/messages')

    def test_json_schema_uses_output_config(self):
        self.responses.append({'content': [{'type': 'text', 'text': '{}'}], 'stop_reason': 'end_turn'})
        llm.LLM().generate('p', json_schema={'type': 'object', 'properties': {
            'a': {'type': 'boolean'}}, 'required': ['a']})
        fmt = self.requests[0]['body']['output_config']['format']
        self.assertEqual(fmt['type'], 'json_schema')
        self.assertIs(fmt['schema']['additionalProperties'], False)

    def test_missing_key(self):
        del os.environ['ANTHROPIC_API_KEY']
        with self.assertRaises(llm.LLMError) as cm:
            llm.LLM().generate('p')
        self.assertIn('voice-notes setup', str(cm.exception))
        self.assertEqual(self.requests, [])

    def test_429_then_success(self):
        self.responses += [http_error(429, {'error': {'message': 'rate'}}, retry_after=7),
                           {'content': [{'type': 'text', 'text': 'ok'}], 'stop_reason': 'end_turn'}]
        r = llm.LLM().generate('p')
        self.assertEqual(r.text, 'ok')
        self.assertEqual(len(self.requests), 2)
        self.assertEqual(self.sleeps, [7.0])

    def test_5xx_retries_with_backoff(self):
        self.responses += [http_error(529), http_error(500),
                           {'content': [{'type': 'text', 'text': 'ok'}], 'stop_reason': 'end_turn'}]
        self.assertEqual(llm.LLM().generate('p').text, 'ok')
        self.assertEqual(self.sleeps, [1.0, 4.0])

    def test_401_is_not_retried(self):
        self.responses += [http_error(401, {'type': 'error', 'error': {
            'type': 'authentication_error', 'message': 'invalid x-api-key'}})]
        with self.assertRaises(llm.LLMError) as cm:
            llm.LLM().generate('p')
        self.assertEqual(len(self.requests), 1)
        self.assertEqual(self.sleeps, [])
        msg = str(cm.exception)
        self.assertIn('invalid x-api-key', msg)
        self.assertIn('voice-notes setup', msg)

    def test_400_message_included(self):
        self.responses += [http_error(400, {'error': {'message': 'bad field'}})]
        with self.assertRaises(llm.LLMError) as cm:
            llm.LLM().generate('p')
        self.assertIn('bad field', str(cm.exception))
        self.assertEqual(len(self.requests), 1)

    def test_ping_uses_models_endpoint(self):
        self.responses.append({'id': 'claude-sonnet-5-5'})
        self.assertIn('claude-sonnet-5-5', llm.LLM().ping())
        req = self.requests[0]
        self.assertEqual(req['method'], 'GET')
        self.assertEqual(req['url'], 'https://api.anthropic.com/v1/models/claude-sonnet-5-5')
        self.assertEqual(req['headers']['x-api-key'], 'sk-test')

    def test_ping_404_model(self):
        self.responses.append(http_error(404, {'error': {'message': 'model not found'}}))
        with self.assertRaises(llm.LLMError) as cm:
            llm.LLM(model='claude-nope').ping()
        self.assertIn('claude-nope', str(cm.exception))

    def test_shot_provider_does_not_borrow_sum_model(self):
        # SUM_PROVIDER と違う provider では SUM_MODEL / SUM_BASE_URL を使わない
        os.environ.update(SUM_PROVIDER='ollama', SUM_MODEL='gemma4:latest',
                          SUM_BASE_URL='http://localhost:11434')
        m = llm.LLM(provider='anthropic')
        self.assertEqual(m.model, 'claude-sonnet-5-5')
        self.assertEqual(m.base_url, 'https://api.anthropic.com')


class OpenAITest(LLMTestCase):
    def setUp(self):
        super().setUp()
        os.environ['SUM_PROVIDER'] = 'openai'
        os.environ['OPENAI_API_KEY'] = 'sk-oa'

    def test_generate_request_and_response(self):
        self.responses.append({'choices': [{'message': {'content': '答え'},
                                            'finish_reason': 'length'}],
                               'usage': {'completion_tokens': 9}})
        r = llm.LLM().generate('見て', images=[PNG], system='sys', max_tokens=100,
                               temperature=0.3, num_ctx=4096)
        req = self.requests[0]
        self.assertEqual(req['url'], 'https://api.openai.com/v1/chat/completions')
        self.assertEqual(req['headers']['authorization'], 'Bearer sk-oa')
        b = req['body']
        self.assertEqual(b['model'], 'gpt-5.5')
        self.assertEqual(b['messages'][0], {'role': 'system', 'content': 'sys'})
        user = b['messages'][1]
        self.assertEqual(user['role'], 'user')
        self.assertEqual(user['content'][0], {'type': 'text', 'text': '見て'})
        self.assertEqual(user['content'][1], {'type': 'image_url', 'image_url': {
            'url': 'data:image/png;base64,' + base64.b64encode(PNG).decode()}})
        # 本家は max_completion_tokens。temperature と num_ctx は送らない
        self.assertGreaterEqual(b['max_completion_tokens'], llm.API_MIN_TOKENS)
        for k in ('max_tokens', 'temperature', 'num_ctx', 'options'):
            self.assertNotIn(k, b)
        self.assertEqual(r.text, '答え')
        self.assertEqual(r.done_reason, 'length')
        self.assertEqual(r.usage, {'completion_tokens': 9})

    def test_compatible_server_without_key(self):
        del os.environ['OPENAI_API_KEY']
        os.environ['SUM_BASE_URL'] = 'http://localhost:1234/v1'
        os.environ['SUM_MODEL'] = 'local-model'
        self.responses.append({'choices': [{'message': {'content': 'x'}, 'finish_reason': 'stop'}]})
        r = llm.LLM().generate('p', max_tokens=50, temperature=0.2)
        req = self.requests[0]
        self.assertEqual(req['url'], 'http://localhost:1234/v1/chat/completions')
        self.assertNotIn('authorization', req['headers'])
        self.assertEqual(req['body']['messages'], [{'role': 'user', 'content': 'p'}])
        self.assertEqual(req['body']['max_tokens'], 50)
        self.assertEqual(req['body']['temperature'], 0.2)
        self.assertEqual(r.done_reason, 'stop')

    def test_official_requires_key(self):
        del os.environ['OPENAI_API_KEY']
        with self.assertRaises(llm.LLMError):
            llm.LLM().generate('p')

    def test_json_schema_uses_response_format(self):
        self.responses.append({'choices': [{'message': {'content': '{}'}, 'finish_reason': 'stop'}]})
        llm.LLM().generate('p', json_schema={'type': 'object', 'properties': {}})
        rf = self.requests[0]['body']['response_format']
        self.assertEqual(rf['type'], 'json_schema')
        self.assertIs(rf['json_schema']['schema']['additionalProperties'], False)

    def test_ping_lists_models(self):
        self.responses.append({'data': [{'id': 'gpt-5.5'}, {'id': 'other'}]})
        self.assertIn('gpt-5.5', llm.LLM().ping())
        self.assertEqual(self.requests[0]['url'], 'https://api.openai.com/v1/models')
        self.responses.append({'data': [{'id': 'other'}]})
        with self.assertRaises(llm.LLMError):
            llm.LLM().ping()


class CliTest(LLMTestCase):
    def test_ping_ok_and_ng(self):
        self.responses.append({'models': [{'name': 'gemma4:latest'}]})
        with mock.patch('sys.stdout', new=io.StringIO()) as out:
            self.assertEqual(llm.main(['--ping']), 0)
        self.assertEqual(len(out.getvalue().strip().split('\n')), 1)
        self.responses.append({'models': []})
        with mock.patch('sys.stderr', new=io.StringIO()) as err:
            self.assertEqual(llm.main(['--ping']), 1)
        self.assertIn('ollama pull', err.getvalue())

    def test_unknown_provider(self):
        with mock.patch('sys.stderr', new=io.StringIO()) as err:
            self.assertEqual(llm.main(['--ping', '--provider', 'gemini']), 1)
        self.assertIn('ollama / anthropic / openai', err.getvalue())


if __name__ == '__main__':
    unittest.main()
