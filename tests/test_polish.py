"""lib/polish-summary.py: POLISH / YOMIYASU の互換、指示文のテンプレート追従、POLISH=api の経路。
あわせて、パスを vnpaths に移した tags.py / fix-transcript.py / describe-shots.py の小さな確認。"""
import io
import os
import unittest
from unittest import mock

from helpers import EnvTestCase, load_script

import llm
import summarize

polish = load_script('polish-summary.py')

SUMMARY = '''### 概要
備品の発注先が決まりました事を確認した。

### 要点
- 発注先は A 社にする事で合意した。

### ToDo
- 見積を依頼する（担当: 山田さん、期限: 金曜）
'''


class ModeTest(unittest.TestCase):
    def test_polish_and_yomiyasu(self):
        cases = [
            ({}, 'off'),                                         # 新規利用者の既定
            ({'YOMIYASU': '1'}, 'claude-cli'),
            ({'YOMIYASU': '0'}, 'off'),
            ({'POLISH': 'api'}, 'api'),
            ({'POLISH': 'off', 'YOMIYASU': '1'}, 'off'),         # POLISH が明示されていればそちらが勝つ
            ({'POLISH': 'claude-cli', 'YOMIYASU': '0'}, 'claude-cli'),
            ({'POLISH': 'API'}, 'api'),
            ({'POLISH': '', 'YOMIYASU': '1'}, 'claude-cli'),     # 空は未設定と同じ
        ]
        for env, want in cases:
            self.assertEqual(polish.polish_mode(env), want, env)

    def test_main_respects_off(self):
        with mock.patch.dict(os.environ, {'POLISH': 'off'}), \
                mock.patch.object(polish, 'polish_api') as api, \
                mock.patch.object(polish, 'polish_claude') as cli, \
                mock.patch('sys.stdin', new=io.StringIO(SUMMARY)), \
                mock.patch('sys.stdout', new=io.StringIO()) as out:
            polish.main()
        api.assert_not_called()
        cli.assert_not_called()
        self.assertEqual(out.getvalue(), SUMMARY.strip() + '\n')

    def test_main_legacy_yomiyasu_uses_claude(self):
        env = {k: v for k, v in os.environ.items() if k != 'POLISH'}
        env['YOMIYASU'] = '1'
        with mock.patch.dict(os.environ, env, clear=True), \
                mock.patch.object(polish, 'polish_claude', return_value='推敲済み') as cli, \
                mock.patch('sys.stdin', new=io.StringIO(SUMMARY)), \
                mock.patch('sys.stdout', new=io.StringIO()) as out:
            polish.main()
        cli.assert_called_once()
        self.assertEqual(out.getvalue(), '推敲済み\n')


class PromptTest(EnvTestCase):
    def test_rules_follow_template(self):
        m = summarize.load_template('minutes')
        p = polish.claude_prompt(m)
        self.assertIn('5つの節の見出し', p)
        self.assertIn('「### タスク」は「| やること | 担当 | 期限 |」', p)
        self.assertIn('議事録（minutes）', p)
        s = summarize.load_template('simple')
        p = polish.claude_prompt(s)
        self.assertIn('3つの節の見出し', p)
        self.assertIn('「### ToDo」', p)
        self.assertNotIn('| やること |', p)
        o = summarize.load_template('oneonone')
        self.assertIn('「### 次回まで」は「| やること | 担当 | 期限 |」', polish.claude_prompt(o))

    def test_api_prompt(self):
        p = polish.api_prompt(summarize.load_template('simple'), SUMMARY)
        self.assertIn('意味を変えない', p)               # polish-prompt.txt
        self.assertIn('【このテンプレートの構造】', p)
        self.assertTrue(p.rstrip().endswith(SUMMARY.strip()))

    def test_polish_prompt_is_short(self):
        with open(polish.POLISH_PROMPT_FILE, encoding='utf-8') as f:
            self.assertLessEqual(len(f.read().strip().split('\n')), 30)


class ApiPolishTest(EnvTestCase):
    def setUp(self):
        super().setUp()
        os.environ.update(SUM_TEMPLATE='simple', POLISH='api', POLISH_MODEL='polish-model')
        summarize.use_template(summarize.load_template('simple'))
        self.addCleanup(summarize.use_template, summarize.load_template('minutes'))
        for target, kw in ((summarize.terms, 'find_leftovers'),):
            p = mock.patch.object(target, kw, return_value=[])
            p.start()
            self.addCleanup(p.stop)
        p = mock.patch.object(summarize.terms, 'apply', side_effect=lambda t: t)
        p.start()
        self.addCleanup(p.stop)

    def run_api(self, answer, reason='stop'):
        made = {}

        def fake_llm(model=None, **kw):
            made['model'] = model
            m = mock.Mock()
            m.generate.return_value = llm.Result(answer, reason)
            made['llm'] = m
            return m
        with mock.patch.object(polish, 'LLM', side_effect=fake_llm):
            out = polish.polish_api(SUMMARY.strip())
        return out, made

    def test_good_polish_is_used(self):
        good = SUMMARY.replace('決まりました事', '決まったこと').replace('する事で', 'することで')
        out, made = self.run_api('```markdown\n' + good.strip() + '\n```')
        self.assertEqual(out, good.strip())
        self.assertEqual(made['model'], 'polish-model')

    def test_broken_structure_falls_back(self):
        out, _ = self.run_api('### 概要\n発注先が決まった。')
        self.assertIsNone(out)

    def test_incomplete_generation_falls_back(self):
        out, _ = self.run_api(SUMMARY, reason='length')
        self.assertIsNone(out)

    def test_llm_error_falls_back(self):
        with mock.patch.object(polish, 'LLM', side_effect=llm.LLMError('API キーが見つかりません')):
            self.assertIsNone(polish.polish_api(SUMMARY))


class PathMigrationTest(EnvTestCase):
    def test_tag_candidates_written_to_user_data(self):
        tags = load_script('tags.py')
        saved = tags.save_candidates(['新案件'], [], 'タイトル', 'ノート')
        self.assertEqual(saved, ['新案件'])
        with open(os.path.join(self.user_data, 'tag-candidates.tsv'), encoding='utf-8') as f:
            self.assertIn('\t新案件\tノート', f.read())

    def test_tags_file_prefers_user(self):
        tags = load_script('tags.py')
        p = self.write('tags.tsv', '案件X\tX社\n')
        self.assertEqual(tags.tags_file(), p)
        self.assertEqual([t[0] for t in tags.load()], ['案件X'])

    def test_noise_reads_both_user_wins(self):
        fix = load_script('fix-transcript.py')
        a = self.write('a/noise.tsv', 'ご視聴ありがとうございました\t\n共通\tデータ版\n')
        b = self.write('b/noise.tsv', '共通\tユーザー版\n')
        rules = dict(fix.load_dict([b, a]))
        self.assertEqual(rules['共通'], 'ユーザー版')
        self.assertIn('ご視聴ありがとうございました', rules)

    def test_describe_parse_answer(self):
        d = load_script('describe-shots.py')
        self.assertEqual(d.parse_answer('```json\n{"has_material": false, "content": ""}\n```'),
                         {'has_material': False, 'content': ''})
        self.assertEqual(d.parse_answer('ただの文'), {'has_material': True, 'content': 'ただの文'})

    def test_describe_shot_provider(self):
        d = load_script('describe-shots.py')
        os.environ.update(SUM_PROVIDER='ollama', SUM_MODEL='gemma4:latest',
                          SHOT_PROVIDER='anthropic', SHOT_MODEL='gemma4:latest')
        m = d.llm()
        self.assertEqual((m.provider, m.model), ('anthropic', 'claude-sonnet-5-5'))


if __name__ == '__main__':
    unittest.main()
