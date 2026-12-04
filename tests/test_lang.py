"""SUM_LANG: 言語の決め方、言語版ファイルの探索、英語の要約が検証を通ること、英語の指示文。"""
import os
import unittest
from unittest import mock

from helpers import EnvTestCase, load_script, read

import summarize
import terms
import vnpaths

MINUTES_EN_OK = '''Title: Growth Lead Line daily: scrum updates and leave planning
### Overview
The team held its daily scrum. Somi reported progress on the license management system.

### Discussion by topic
#### Scrum updates
- Somi reported that work on the license management requirements continued from yesterday.

### Decisions
None

### Tasks
| Task | Owner | Due |
|---|---|---|
| Put the planned leave on the Google Calendar | Somi | TBD |
| Review the test specification | Takahashi | Friday |

### Open questions
- Task number one has not started; Somi will confirm when it can start.
'''

class LangTest(EnvTestCase):
    def test_lang_from_sum_lang_then_asr_lang(self):
        cases = [({}, 'ja'), ({'ASR_LANG': 'en'}, 'en'), ({'ASR_LANG': 'en-US'}, 'en'),
                 ({'ASR_LANG': 'ja-JP'}, 'ja'), ({'ASR_LANG': 'auto'}, 'ja'),
                 ({'SUM_LANG': 'en', 'ASR_LANG': 'ja'}, 'en'), ({'SUM_LANG': 'JA', 'ASR_LANG': 'en'}, 'ja'),
                 ({'SUM_LANG': 'fr'}, 'ja'), ({'SUM_LANG': '', 'ASR_LANG': 'en'}, 'en')]
        for env, want in cases:
            with mock.patch.dict(os.environ, env):
                self.assertEqual(vnpaths.lang(), want, env)

    def test_localized(self):
        base = self.write('p/polish.txt', 'ja')
        self.assertEqual(vnpaths.localized(base), base)
        os.environ['SUM_LANG'] = 'en'
        self.assertEqual(vnpaths.localized(base), base)
        en = self.write('p/polish.en.txt', 'en')
        self.assertEqual(vnpaths.localized(base), en)
        self.assertEqual(vnpaths.template_key(en.replace('.txt', '.md')), 'polish')
        self.assertEqual(vnpaths.template_key('/x/minutes.md'), 'minutes')

    def test_template_lookup_order(self):
        os.environ['SUM_LANG'] = 'en'
        shipped_en = os.path.join(vnpaths.DATA, 'templates', 'minutes.en.md')
        self.assertEqual(vnpaths.template_path('minutes'), shipped_en)
        self.write('templates/minutes.md', '---\nname: 私の議事録\nsections:\n  - 要点\n---\n本文')
        self.assertEqual(vnpaths.template_path('minutes'), shipped_en, '同梱の英語版 > ユーザーの日本語版')
        user_en = self.write('templates/minutes.en.md', '---\nname: My minutes\nsections:\n  - Points\n---\nbody')
        self.assertEqual(vnpaths.template_path('minutes'), user_en)
        mine = self.write('templates/mine.md', '---\nname: 自分用\nsections:\n  - A\n---\nx')
        self.assertEqual(vnpaths.template_path('mine'), mine, '英語版が無ければ日本語版に落ちる')
        names = vnpaths.template_names()
        self.assertIn('mine', names)
        self.assertNotIn('minutes.en', names)
        t = summarize.load_template('minutes')
        self.assertEqual((t.key, t.name, t.sections), ('minutes', 'My minutes', ['Points']))
        os.environ['SUM_LANG'] = 'ja'
        self.assertEqual(summarize.load_template('minutes').name, '私の議事録')

    def test_shipped_english_templates_are_valid(self):
        os.environ['SUM_LANG'] = 'en'
        for name in ('minutes', 'oneonone', 'sales', 'lecture', 'simple'):
            t = summarize.load_template(name)
            self.assertTrue(t.path.endswith(f'{name}.en.md'), t.path)
            self.assertEqual(t.check(), [], name)
            self.assertTrue(t.title, name)
            self.assertIn('{{PROFILE}}', t.body, name)
            self.assertIn('Write in English', t.body, name)
            with mock.patch.dict(os.environ, {'SUM_LANG': 'ja'}):
                ja = summarize.load_template(name)
            self.assertEqual(len(t.sections), len(ja.sections), name)
            self.assertEqual(bool(t.task_table), bool(ja.task_table), name)
            self.assertNotEqual(t.sections, ja.sections, name)
        m = summarize.load_template('minutes')
        self.assertEqual(m.task_table, 'Tasks')

class ValidateEnglishTest(EnvTestCase):
    def setUp(self):
        super().setUp()
        os.environ['SUM_LANG'] = 'en'
        p = mock.patch.object(summarize.terms, 'find_leftovers', return_value=[])
        p.start()
        self.addCleanup(p.stop)
        self.minutes = summarize.load_template('minutes')
        summarize.use_template(self.minutes)
        self.addCleanup(summarize.use_template, summarize.load_template('minutes.md'))

    def test_ok(self):
        self.assertEqual(summarize.validate(MINUTES_EN_OK), [])
        self.assertEqual(summarize.task_table(MINUTES_EN_OK),
                         [['Put the planned leave on the Google Calendar', 'Somi', 'TBD'],
                          ['Review the test specification', 'Takahashi', 'Friday']])
        title, body = summarize.split_title(MINUTES_EN_OK)
        self.assertEqual(title, 'Growth Lead Line daily: scrum updates and leave planning')
        self.assertTrue(body.startswith('### Overview'))

    def test_problems(self):
        missing = MINUTES_EN_OK.replace('### Decisions', '### Decided')
        self.assertTrue(any('Decisions' in p for p in summarize.validate(missing)))
        vague = MINUTES_EN_OK.replace('| Somi |', '| the team |')
        self.assertTrue(any('担当が曖昧' in p for p in summarize.validate(vague)))
        named = MINUTES_EN_OK.replace('| Somi |', '| Allison |')
        self.assertEqual(summarize.validate(named), [], '「All」を Allison に当てない')
        cut = MINUTES_EN_OK.rstrip() + '\n- The next step is to'
        self.assertTrue(any('途切れ' in p for p in summarize.validate(cut)))
        no_table = MINUTES_EN_OK.replace(
            '| Task | Owner | Due |\n|---|---|---|\n| Put the planned leave on the Google Calendar | Somi | TBD |\n'
            '| Review the test specification | Takahashi | Friday |', '- Put the leave on the calendar.')
        self.assertTrue(any('箇条書き' in p for p in summarize.validate(no_table)))
        none_table = MINUTES_EN_OK.replace(
            '| Task | Owner | Due |\n|---|---|---|\n| Put the planned leave on the Google Calendar | Somi | TBD |\n'
            '| Review the test specification | Takahashi | Friday |', 'None')
        self.assertEqual(summarize.validate(none_table), [])

    def test_unknown_header_word_is_dropped_by_separator(self):
        text = MINUTES_EN_OK.replace('| Task | Owner | Due |', '| What | Who | When |')
        self.assertEqual(len(summarize.task_table(text)), 2)

    def test_sanitize_none(self):
        out = summarize.sanitize('## Decisions\n- none.\n### Tasks\n* [ ] Do it\n- Background: x happened.')
        self.assertEqual(out, '### Decisions\nNone\n### Tasks\n- Do it\n- x happened.')
        with mock.patch.dict(os.environ, {'SUM_LANG': 'ja'}):
            self.assertEqual(summarize.sanitize('- なし'), 'なし')

    def test_title_max_and_shorten(self):
        self.assertEqual(summarize.title_max(), 60)
        long = 'Growth Lead Line English Daily: scrum updates, leave planning and the license system'
        short = summarize.shorten(long)
        self.assertLessEqual(len(short), 60)
        self.assertEqual(short, 'Growth Lead Line English Daily')
        self.assertEqual(summarize.shorten('Short title'), 'Short title')
        self.assertEqual(summarize.shorten('License management requirements review meeting'),
                         'License management requirements review')
        with mock.patch.dict(os.environ, {'SUM_LANG': 'ja'}):
            self.assertEqual(summarize.title_max(), 20)
            self.assertEqual(summarize.shorten('中継サーバー移行の段取りについての打ち合わせ'), '中継サーバー移行の段取りについて')

class PromptEnglishTest(EnvTestCase):
    def setUp(self):
        super().setUp()
        os.environ['SUM_LANG'] = 'en'
        summarize.ME = ['Taka']
        self.addCleanup(setattr, summarize, 'ME', [])

    def test_build_prompt(self):
        glossary = terms.build_prompt_block([('Kubernetes', ['cuber netties'], [], '')])
        self.assertIn('[Glossary]', glossary)
        self.assertIn('(misrecognized as: cuber netties)', glossary)
        with mock.patch.object(summarize.terms, 'build_prompt_block', return_value=glossary):
            p = summarize.build_prompt(summarize.load_template('minutes'), 'hello')
        self.assertIn('[How you are addressed]', p)
        self.assertIn('you are called "Taka"', p)
        self.assertNotIn('【', p)
        self.assertTrue(p.endswith('\n\nTranscript:\nhello'))
        with mock.patch.dict(os.environ, {'SUM_LANG': 'ja'}):
            self.assertIn('【用語集】', terms.build_prompt_block([('X', ['x'], [], '')]))

    def test_profile_follows_language(self):
        shipped = os.path.join(vnpaths.DATA, 'profiles', 'it-engineer.txt')
        self.write('profile.txt', read(shipped))
        self.assertIn('software engineer', summarize.profile_text(), '同梱プリセットの写しなら、その英語版')
        with mock.patch.dict(os.environ, {'SUM_LANG': 'ja'}):
            self.assertIn('ソフトウェアエンジニア', summarize.profile_text())
        self.write('profile.txt', '「自分」は自分で書いた。')
        self.assertEqual(summarize.profile_text(), '「自分」は自分で書いた。', '自分で書いた文はそのまま')
        self.write('profile.en.txt', 'I wrote this myself.')
        self.assertEqual(summarize.profile_text(), 'I wrote this myself.', 'profile.en.txt があればそれ')

    def test_make_title_prompt(self):
        fake = mock.Mock()
        fake.generate.return_value = mock.Mock(text='Title: Leave planning and scrum updates\n')
        with mock.patch.object(summarize, 'llm', return_value=fake):
            t = summarize.make_title('### Overview\nx\n\n### Discussion by topic\ny')
        self.assertEqual(t, 'Leave planning and scrum updates')
        self.assertIn('in English', fake.generate.call_args.args[0])
        self.assertIn('60 characters', fake.generate.call_args.args[0])

class OtherScriptsEnglishTest(EnvTestCase):
    def setUp(self):
        super().setUp()
        os.environ['SUM_LANG'] = 'en'

    def test_polish(self):
        polish = load_script('polish-summary.py')
        m = summarize.load_template('minutes')
        rules = polish.structure_rules(m)
        self.assertIn('"| Task | Owner | Due |"', rules[1])
        self.assertIn('"### Overview"', rules[0])
        cp = polish.claude_prompt(m)
        self.assertNotIn('/yomiyasu', cp)
        self.assertIn('Minutes (minutes)', cp)
        self.assertTrue(polish.polish_prompt_file().endswith('polish-prompt.en.txt'))
        self.assertLessEqual(len(read(polish.polish_prompt_file()).strip().split('\n')), 30)
        ap = polish.api_prompt(m, '### Overview\nx')
        self.assertIn('editor polishing English', ap)
        self.assertIn('[Summary to polish]', ap)
        self.assertNotIn('【', ap)
        with mock.patch.dict(os.environ, {'SUM_LANG': 'ja'}):
            self.assertTrue(polish.polish_prompt_file().endswith('polish-prompt.txt'))
            self.assertIn('/yomiyasu', polish.claude_prompt(summarize.load_template('minutes')))

    def test_tags(self):
        tags = load_script('tags.py')
        g = tags.gist('T', '### Overview\nbody\n#### Topic A\n- x')
        self.assertTrue(g.startswith('Title: T\nOverview: body'))
        self.assertIn('Topics: Topic A', g)
        self.assertEqual(tags.save_candidates(['none', 'None'], [], 'T', 'n'), [])
        self.assertEqual(tags.save_candidates(['Kubernetes'], [], 'T', 'n'), ['Kubernetes'])
        fake = mock.Mock()
        fake.generate.return_value = mock.Mock(text='License\nnone\nNew: Kubernetes, Helm\n')
        with mock.patch.object(tags, 'LLM', return_value=fake):
            picked, fresh = tags.ask_llm('T', '### Overview\nx', [('License', ['license'], [], '')])
        self.assertEqual((picked, fresh), (['License'], ['Kubernetes', ' Helm']))
        self.assertIn('[Tag list]', fake.generate.call_args.args[0])

    def test_describe_shots(self):
        d = load_script('describe-shots.py')
        self.assertIn('in English', d.prompt())
        with mock.patch.dict(os.environ, {'SUM_LANG': 'ja'}):
            self.assertIn('日本語', d.prompt())

class DetectLangTest(EnvTestCase):
    """lib/detect-lang.py: ASR_LANG=auto の判定。会議名の規則と、ja で仮認識した文章の英字の割合。"""

    def setUp(self):
        super().setUp()
        self.d = load_script('detect-lang.py')

    def test_title_rule(self):
        d = self.d
        self.assertEqual(d.from_title('Growth Lead Line English Daily'), 'en')
        self.assertEqual(d.from_title('英語ミーティング'), 'en')
        self.assertEqual(d.from_title('Japanese lesson'), 'ja')
        self.assertIsNone(d.from_title('DSU (KDLメンバのみ)'))
        self.assertIsNone(d.from_title(''))
        self.assertEqual(d.from_title('Growth Daily', {'ASR_LANG_EN_TITLES': 'Growth'}), 'en')
        self.assertIsNone(d.from_title('English', {'ASR_LANG_EN_TITLES': ''}))
        self.assertIsNone(d.from_title('English', {'ASR_LANG_EN_TITLES': '(', 'ASR_LANG_JA_TITLES': ''}))

    def test_latin_ratio(self):
        d = self.d
        self.assertEqual(d.latin_ratio(''), 0.0)
        self.assertAlmostEqual(d.latin_ratio('abcd'), 1.0)
        self.assertAlmostEqual(d.latin_ratio('ab cd あい'), 4 / 6)
        en = 'Like thin iftenビーodftenleAsn from 9 to teth genaly people say good moningン'
        ja = 'ソミさんから、前日のライセンス管理システムに関する作業と、本日のAIによるQAの作業について報告があった。PR は Azure で確認する。'
        self.assertEqual(d.from_text(en)[0], 'en')
        self.assertEqual(d.from_text(ja)[0], 'ja')
        self.assertEqual(d.from_text(ja, {'ASR_LANG_AUTO_LATIN': '0.1'})[0], 'en')
        self.assertEqual(d.threshold({'ASR_LANG_AUTO_LATIN': 'x'}), 0.4)

    def test_json_from_speech_ja(self):
        p = self.write('tr.json', '{"transcription": [{"offsets": {"from": 0, "to": 1}, "text": "Hello "},'
                                  '{"offsets": {"from": 1, "to": 2}, "text": "world"}]}')
        self.assertEqual(self.d.text_of_json(p), 'Hello world')

if __name__ == '__main__':
    unittest.main()
