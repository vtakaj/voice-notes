"""lib/summarize.py: テンプレートのフロントマター、validate のテンプレート追従、プロンプトの組み立て。"""
import io
import os
import unittest
from unittest import mock

from helpers import EnvTestCase, read

import llm
import summarize

MINUTES_OK = '''タイトル: 中継サーバー移行の段取り
### 概要
中継サーバーの移行手順を確認し、来週末に切り替えることで合意した。

### 議題ごとの詳細
#### 移行の段取り
- 切り替えは来週末の夜間に行うことで合意した。

### 決定事項
- 切り替えは来週末に行う。利用者が少ない時間帯のため。

### タスク
| やること | 担当 | 期限 |
|---|---|---|
| バックアップを前日中に取得する | 高橋さん | 金曜まで |
| 手順書を更新する | 未定 | 未定 |

### 未決・要確認事項
なし
'''

SIMPLE_OK = '''タイトル: 備品の発注
### 概要
備品の発注先を決めた。

### 要点
- 発注先は A 社にすることで合意した。

### ToDo
- 見積を依頼する（担当: 山田さん、期限: 金曜）
'''


class FrontmatterTest(EnvTestCase):
    def test_parse_lists_scalars_comments(self):
        meta, body = summarize.parse_frontmatter(
            '---\n# コメント\nname: "議事録"\nsections:\n  - 概要\n  - タスク\n\n'
            "task_table: 'タスク'\ntitle: false\n---\n本文\n{{PROFILE}}\n")
        self.assertEqual(meta, {'name': '議事録', 'sections': ['概要', 'タスク'],
                                'task_table': 'タスク', 'title': 'false'})
        self.assertEqual(body, '本文\n{{PROFILE}}')

    def test_no_frontmatter(self):
        meta, body = summarize.parse_frontmatter('ただの本文')
        self.assertEqual((meta, body), ({}, 'ただの本文'))

    def test_unsupported_line_is_error_with_line_number(self):
        with self.assertRaises(summarize.TemplateError) as cm:
            summarize.parse_frontmatter('---\nname: x\n  nested: y\n---\n本文')
        self.assertIn('3 行目', str(cm.exception))

    def test_item_without_list_key_is_error(self):
        with self.assertRaises(summarize.TemplateError):
            summarize.parse_frontmatter('---\nname: x\n- 概要\n---\n本文')

    def test_unclosed(self):
        with self.assertRaises(summarize.TemplateError):
            summarize.parse_frontmatter('---\nname: x\n本文')

    def test_template_object(self):
        p = self.write('templates/t.md', '---\nname: テスト\nsections:\n  - "### A"\n  - B\n'
                                         'task_table: B\ntitle: no\n---\n指示')
        t = summarize.load_template(p)
        self.assertEqual(t.key, 't')
        self.assertEqual(t.sections, ['A', 'B'])
        self.assertEqual(t.headings, ['### A', '### B'])
        self.assertEqual(t.task_table, 'B')
        self.assertFalse(t.title)
        self.assertEqual(t.check(), [])

    def test_shipped_templates_are_valid(self):
        for name in ('minutes', 'oneonone', 'sales', 'lecture', 'simple'):
            t = summarize.load_template(name)
            self.assertEqual(t.check(), [], name)
            self.assertTrue(t.title, name)
            self.assertIn('{{PROFILE}}', t.body, name)
            self.assertLessEqual(len(read(t.path).split('\n')), 200, name)
        m = summarize.load_template('minutes')
        self.assertEqual(m.sections, summarize.DEFAULT_SECTIONS)
        self.assertEqual(m.task_table, 'タスク')
        self.assertIsNone(summarize.load_template('simple').task_table)

    def test_user_template_overrides_builtin(self):
        self.write('templates/minutes.md', '---\nname: 私の議事録\nsections:\n  - 要点\n---\n本文')
        self.assertEqual(summarize.load_template('minutes').name, '私の議事録')
        os.environ['SUM_TEMPLATE'] = 'minutes'
        self.assertEqual(summarize.load_template().sections, ['要点'])

    def test_missing_template(self):
        with self.assertRaises(summarize.TemplateError) as cm:
            summarize.load_template('nope')
        self.assertIn('minutes', str(cm.exception))   # 使えるものを示す

    def test_check_problems(self):
        p = self.write('templates/bad.md', '---\nsections:\n  - A\ntask_table: Z\ntitle: maybe\n'
                                           'extra: 1\n---\n{{UNKNOWN}}')
        problems = summarize.load_template(p).check()
        joined = '\n'.join(problems)
        self.assertIn('task_table「Z」', joined)
        self.assertIn('title は true か false', joined)
        self.assertIn('{{UNKNOWN}}', joined)
        self.assertIn('知らない項目「extra」', joined)

    def test_check_template_cli(self):
        good = self.write('templates/good.md', '---\nsections:\n  - A\n---\n本文')
        bad = self.write('templates/bad.md', '---\nsections:\n  - A\n  oops\n---\n本文')
        with mock.patch('sys.stdout', new=io.StringIO()) as out:
            self.assertEqual(summarize.check_template(good), 0)
        self.assertIn('OK', out.getvalue())
        with mock.patch('sys.stderr', new=io.StringIO()) as err:
            self.assertEqual(summarize.check_template(bad), 1)
        self.assertIn('bad.md', err.getvalue())
        self.assertIn('4 行目', err.getvalue())

    def test_list_templates(self):
        self.write('templates/mine.md', '---\nname: 自分用\ndescription: 説明\nsections:\n  - A\n---\nx')
        with mock.patch('sys.stdout', new=io.StringIO()) as out:
            summarize.list_templates()
        rows = [ln.split('\t') for ln in out.getvalue().strip().split('\n')]
        self.assertIn(['mine', '自分用', '説明', 'user'], rows)
        self.assertIn('minutes', [r[0] for r in rows])
        self.assertTrue(all(len(r) == 4 for r in rows))


class ValidateTest(EnvTestCase):
    def setUp(self):
        super().setUp()
        # 用語集（data/terms.tsv）の中身に左右されないようにする
        p = mock.patch.object(summarize.terms, 'find_leftovers', return_value=[])
        p.start()
        self.addCleanup(p.stop)
        self.minutes = summarize.load_template('minutes')
        self.simple = summarize.load_template('simple')

    def test_minutes_ok(self):
        self.assertEqual(summarize.validate(MINUTES_OK, self.minutes), [])

    def test_minutes_missing_section(self):
        text = MINUTES_OK.replace('### 決定事項', '### 決まったこと')
        problems = summarize.validate(text, self.minutes)
        self.assertTrue(any('欠落' in p and '決定事項' in p for p in problems), problems)

    def test_heading_spaces_are_ignored(self):
        text = MINUTES_OK.replace('### 概要', '###  概要').replace('### タスク', '###　タスク')
        self.assertEqual(summarize.validate(text, self.minutes), [])

    def test_minutes_task_table_checks(self):
        text = MINUTES_OK.replace('| 高橋さん |', '| 関係者 |')
        self.assertTrue(any('担当が曖昧' in p for p in summarize.validate(text, self.minutes)))
        bullets = MINUTES_OK.replace('| バックアップを前日中に取得する | 高橋さん | 金曜まで |',
                                     '- バックアップを取得する')
        bullets = bullets.replace('| 手順書を更新する | 未定 | 未定 |\n', '')
        bullets = bullets.replace('| やること | 担当 | 期限 |\n|---|---|---|\n', '')
        self.assertTrue(any('箇条書き' in p for p in summarize.validate(bullets, self.minutes)))
        two_cols = MINUTES_OK.replace('| 手順書を更新する | 未定 | 未定 |', '| 手順書を更新する | 未定 |')
        self.assertTrue(any('3列' in p for p in summarize.validate(two_cols, self.minutes)))

    def test_simple_ok_and_follows_its_sections(self):
        self.assertEqual(summarize.validate(SIMPLE_OK, self.simple), [])
        # minutes の節は simple では要求しない。逆に minutes の要約は simple の節が欠ける
        self.assertTrue(any('要点' in p for p in summarize.validate(MINUTES_OK, self.simple)))
        self.assertTrue(any('議題ごとの詳細' in p
                            for p in summarize.validate(SIMPLE_OK, self.minutes)))

    def test_simple_has_no_table_checks(self):
        # task_table の無いテンプレートでは、箇条書きのやることや曖昧な担当を咎めない
        text = SIMPLE_OK.replace('山田さん', '関係者')
        self.assertEqual(summarize.validate(text, self.simple), [])
        self.assertEqual(summarize.task_table(text, self.simple), [])

    def test_truncated_ending(self):
        problems = summarize.validate(SIMPLE_OK.rstrip() + '\n- 次回は来週の', self.simple)
        self.assertTrue(any('途切れ' in p for p in problems))

    def test_use_template_switches_default(self):
        summarize.use_template(self.simple)
        self.addCleanup(summarize.use_template, self.minutes)
        self.assertEqual(summarize.SECTIONS, ['### 概要', '### 要点', '### ToDo'])
        self.assertEqual(summarize.validate(SIMPLE_OK), [])

    def test_leftovers_still_checked(self):
        with mock.patch.object(summarize.terms, 'find_leftovers', return_value=[('補修', '保守')]):
            problems = summarize.validate(SIMPLE_OK, self.simple)
        self.assertTrue(any('誤認識' in p for p in problems))

    def test_sanitize_follows_template(self):
        summarize.use_template(self.simple)
        self.addCleanup(summarize.use_template, self.minutes)
        out = summarize.sanitize('## 要点\n* 合意した。\n#### 要点の補足\nToDo\n- [ ] 見積を依頼する')
        self.assertEqual(out, '### 要点\n- 合意した。\n#### 要点の補足\n### ToDo\n- 見積を依頼する')


class PromptTest(EnvTestCase):
    def setUp(self):
        super().setUp()
        p = mock.patch.object(summarize.terms, 'build_prompt_block', return_value='\n【用語集】\n- X')
        p.start()
        self.addCleanup(p.stop)
        summarize.ME = ['山田さん']
        self.addCleanup(setattr, summarize, 'ME', [])

    def test_placeholders(self):
        self.write('profile.txt', '# コメント\n自分は営業です。\n')
        t = summarize.Template('t', '-', {'sections': ['A', 'B']},
                               '前\n{{PROFILE}}\n{{SECTIONS}}\n後\n{{ME}}{{TERMS}}')
        p = summarize.build_prompt(t, '文字起こし本文')
        self.assertIn('前\n自分は営業です。\n### A\n### B\n後\n', p)
        self.assertNotIn('コメント', p)
        self.assertIn('【自分の呼ばれ方】', p)
        self.assertIn('「山田さん」', p)
        self.assertIn('【用語集】', p)
        self.assertTrue(p.endswith('\n\n文字起こし:\n文字起こし本文'))
        self.assertNotIn('{{', p)

    def test_profile_file_env_and_missing(self):
        t = summarize.Template('t', '-', {}, 'A{{PROFILE}}B')
        self.assertTrue(summarize.build_prompt(t, 'x').startswith('AB'))
        path = self.write('other/p.txt', '製造業')
        os.environ['PROFILE_FILE'] = path
        self.assertTrue(summarize.build_prompt(t, 'x').startswith('A製造業B'))

    def test_body_without_placeholders_gets_me_and_terms_appended(self):
        t = summarize.Template('t', '-', {}, '古い本文')
        p = summarize.build_prompt(t, 'x')
        self.assertTrue(p.startswith('古い本文\n\n【自分の呼ばれ方】'))
        self.assertIn('【用語集】\n- X\n\n文字起こし:\nx', p)

    def test_minutes_matches_old_prompt_layout(self):
        # minutes.md は旧 data/summary-prompt.txt の本文 ＋ 末尾に ME と用語集（従来と同じ並び）
        self.write('profile.txt', read(os.path.join(summarize._ROOT, 'data', 'profiles',
                                                    'it-engineer.txt')))
        p = summarize.build_prompt(summarize.load_template('minutes'), 'x')
        self.assertIn('「自分」はソフトウェアエンジニアで', p)
        self.assertIn('行頭に「なし」とだけ書く。\n\n【自分の呼ばれ方】', p)


class MainTest(EnvTestCase):
    """標準入出力の契約: stdin に文字起こし、stdout に本文、--title-file にタイトル。"""

    def run_main(self, template, answer, title_file):
        transcript = '[00:01 自分] ' + 'テストの会議です。' * 10
        summarize.use_template(summarize.load_template(template))
        self.addCleanup(summarize.use_template, summarize.load_template('minutes'))
        fake = mock.Mock()
        fake.provider = 'anthropic'
        fake.generate.return_value = llm.Result(answer, 'stop', {'output_tokens': 10})
        with mock.patch.object(summarize, 'llm', return_value=fake), \
                mock.patch.object(summarize.terms, 'find_leftovers', return_value=[]), \
                mock.patch.object(summarize.terms, 'apply', side_effect=lambda t: t), \
                mock.patch.object(summarize, 'TITLE_FILE', title_file), \
                mock.patch('sys.stdin', new=io.StringIO(transcript)), \
                mock.patch('sys.stdout', new=io.StringIO()) as out:
            summarize.main()
        return out.getvalue(), fake

    def test_minutes_title_and_body(self):
        tf = os.path.join(self.tmp, 'title.txt')
        out, fake = self.run_main('minutes', MINUTES_OK, tf)
        self.assertTrue(out.startswith('### 概要'))
        self.assertNotIn('タイトル:', out)
        self.assertEqual(read(tf), '中継サーバー移行の段取り\n')
        kw = fake.generate.call_args.kwargs
        self.assertIsNone(kw['num_ctx'])          # num_ctx の自動決定は ollama のときだけ
        self.assertEqual(kw['max_tokens'], summarize.API_MAX_TOKENS)
        self.assertEqual(fake.generate.call_count, 1)

    def test_retry_until_valid(self):
        tf = os.path.join(self.tmp, 'title.txt')
        summarize.use_template(summarize.load_template('simple'))
        self.addCleanup(summarize.use_template, summarize.load_template('minutes'))
        fake = mock.Mock()
        fake.provider = 'ollama'
        fake.generate.side_effect = [llm.Result('### 概要\n途中で', 'length'),
                                     llm.Result(SIMPLE_OK, 'stop')]
        with mock.patch.object(summarize, 'llm', return_value=fake), \
                mock.patch.object(summarize.terms, 'find_leftovers', return_value=[]), \
                mock.patch.object(summarize, 'TITLE_FILE', tf), \
                mock.patch('sys.stdin', new=io.StringIO('あ' * 100)), \
                mock.patch('sys.stdout', new=io.StringIO()) as out:
            summarize.main()
        self.assertEqual(fake.generate.call_count, 2)
        self.assertIsNotNone(fake.generate.call_args.kwargs['num_ctx'])
        self.assertTrue(out.getvalue().startswith('### 概要\n備品'))

    def test_title_false_leaves_title_file_empty(self):
        tf = os.path.join(self.tmp, 'title.txt')
        path = self.write('templates/notitle.md',
                          '---\nsections:\n  - 概要\ntitle: false\n---\n要約してください。')
        out, fake = self.run_main(path, 'タイトル: 余計\n### 概要\n内容です。', tf)
        self.assertEqual(read(tf), '')
        self.assertEqual(out, '### 概要\n内容です。\n')
        self.assertEqual(fake.generate.call_count, 1)   # タイトルの作り直しをしない


if __name__ == '__main__':
    unittest.main()
