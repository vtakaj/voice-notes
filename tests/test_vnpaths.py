"""lib/vnpaths.py: ユーザーデータ → data/ の探索順と、API キーの探索順。"""
import os
import subprocess
import unittest
from unittest import mock

from helpers import EnvTestCase

import vnpaths


class UserDataDirTest(EnvTestCase):
    def test_vn_user_data_wins(self):
        os.environ['VN_CONFIG_DIR'] = os.path.join(self.tmp, 'conf')
        self.assertEqual(vnpaths.user_data_dir(), self.user_data)

    def test_falls_back_to_config_dir(self):
        del os.environ['VN_USER_DATA']
        os.environ['VN_CONFIG_DIR'] = os.path.join(self.tmp, 'conf')
        self.assertEqual(vnpaths.user_data_dir(), os.path.join(self.tmp, 'conf'))

    def test_falls_back_to_xdg(self):
        del os.environ['VN_USER_DATA']
        os.environ['XDG_CONFIG_HOME'] = os.path.join(self.tmp, 'xdg')
        self.assertEqual(vnpaths.user_data_dir(), os.path.join(self.tmp, 'xdg', 'voice-notes'))

    def test_default_is_dot_config(self):
        del os.environ['VN_USER_DATA']
        self.assertEqual(vnpaths.user_data_dir(),
                         os.path.expanduser('~/.config/voice-notes'))


class UserFileTest(EnvTestCase):
    def setUp(self):
        super().setUp()
        # data/ 側は一時ディレクトリに差し替える（リポジトリの実ファイルに左右されないため）
        self.data = os.path.join(self.tmp, 'data')
        os.makedirs(self.data)
        p = mock.patch.object(vnpaths, 'DATA', self.data)
        p.start()
        self.addCleanup(p.stop)

    def test_user_first_then_data(self):
        d = self.write('terms.tsv', 'data\n', base=self.data)
        self.assertEqual(vnpaths.user_file('terms.tsv'), d)
        u = self.write('terms.tsv', 'user\n')
        self.assertEqual(vnpaths.user_file('terms.tsv'), u)

    def test_missing_is_none(self):
        self.assertIsNone(vnpaths.user_file('nothing.tsv'))
        self.assertEqual(vnpaths.user_files('nothing.tsv'), [])

    def test_user_files_returns_both_user_first(self):
        d = self.write('noise.tsv', 'a\n', base=self.data)
        u = self.write('noise.tsv', 'b\n')
        self.assertEqual(vnpaths.user_files('noise.tsv'), [u, d])

    def test_template_path_order(self):
        d = self.write('templates/minutes.md', '---\n---\nx', base=self.data)
        self.assertEqual(vnpaths.template_path('minutes'), d)
        self.assertEqual(vnpaths.template_path('minutes.md'), d)
        u = self.write('templates/minutes.md', '---\n---\ny')
        self.assertEqual(vnpaths.template_path('minutes'), u)

    def test_template_path_with_slash_is_used_as_is(self):
        p = os.path.join(self.tmp, 'mine', 'custom.md')
        self.assertEqual(vnpaths.template_path(p), p)
        self.assertEqual(vnpaths.template_path('~/t/x.md'), os.path.expanduser('~/t/x.md'))

    def test_template_path_missing_points_to_data(self):
        self.assertEqual(vnpaths.template_path('nope'),
                         os.path.join(self.data, 'templates', 'nope.md'))

    def test_template_names_user_overrides(self):
        self.write('templates/minutes.md', 'x', base=self.data)
        self.write('templates/simple.md', 'x', base=self.data)
        u = self.write('templates/minutes.md', 'y')
        self.write('templates/mine.md', 'z')
        names = vnpaths.template_names()
        self.assertEqual(list(names), ['mine', 'minutes', 'simple'])
        self.assertEqual(names['minutes'], u)


class SecretTest(EnvTestCase):
    def stub_security(self, value='', code=0):
        calls = []

        def run(cmd, **kw):
            calls.append(cmd)
            return subprocess.CompletedProcess(cmd, code, stdout=value, stderr='')
        p = mock.patch.object(vnpaths.subprocess, 'run', side_effect=run)
        p.start()
        self.addCleanup(p.stop)
        return calls

    def test_vn_api_key_first(self):
        calls = self.stub_security('kc-key\n')
        os.environ['VN_API_KEY'] = 'vn-key'
        os.environ['ANTHROPIC_API_KEY'] = 'env-key'
        self.assertEqual(vnpaths.secret('anthropic'), 'vn-key')
        self.assertEqual(calls, [])

    def test_provider_env_second(self):
        calls = self.stub_security('kc-key\n')
        os.environ['OPENAI_API_KEY'] = 'oa-key'
        self.assertEqual(vnpaths.secret('openai'), 'oa-key')
        # 別プロバイダの変数は使わない
        self.assertIsNone(os.environ.get('ANTHROPIC_API_KEY'))
        self.assertEqual(vnpaths.secret('anthropic'), 'kc-key')
        self.assertEqual(len(calls), 1)

    def test_keychain_last(self):
        calls = self.stub_security('kc-key\n')
        self.assertEqual(vnpaths.secret('anthropic'), 'kc-key')
        self.assertEqual(calls[0], ['security', 'find-generic-password', '-s', 'voice-notes',
                                    '-a', 'anthropic', '-w'])

    def test_not_found(self):
        self.stub_security('', code=44)
        self.assertIsNone(vnpaths.secret('anthropic'))

    def test_security_missing(self):
        p = mock.patch.object(vnpaths.subprocess, 'run', side_effect=FileNotFoundError())
        p.start()
        self.addCleanup(p.stop)
        self.assertIsNone(vnpaths.secret('openai'))


if __name__ == '__main__':
    unittest.main()
