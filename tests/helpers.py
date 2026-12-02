"""テストの共通部品。lib/ を import できるようにし、環境変数を一時ディレクトリに向ける。"""
import importlib.util
import os
import shutil
import sys
import tempfile
import unittest
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
LIB = os.path.join(ROOT, 'lib')
if LIB not in sys.path:
    sys.path.insert(0, LIB)

# テストの結果を左右する環境変数。各テストの前に消す
ENV_KEYS = ('VN_USER_DATA', 'VN_CONFIG_DIR', 'XDG_CONFIG_HOME', 'VN_API_KEY',
            'ANTHROPIC_API_KEY', 'OPENAI_API_KEY', 'SUM_PROVIDER', 'SUM_MODEL', 'SUM_BASE_URL',
            'SUM_TEMPLATE', 'PROFILE_FILE', 'POLISH', 'POLISH_MODEL', 'YOMIYASU',
            'SHOT_PROVIDER', 'SHOT_MODEL', 'LLM_TIMEOUT', 'SUM_CTX')


def load_script(name):
    """lib/ のハイフン入りのスクリプト（polish-summary.py など）をモジュールとして読む。"""
    path = os.path.join(LIB, name)
    mod_name = name[:-3].replace('-', '_')
    spec = importlib.util.spec_from_file_location(mod_name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class EnvTestCase(unittest.TestCase):
    """VN_USER_DATA を一時ディレクトリに向け、関係する環境変数を消した状態で走らせる。"""

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='vn-test-')
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.user_data = os.path.join(self.tmp, 'user')
        os.makedirs(self.user_data)
        env = {k: v for k, v in os.environ.items() if k not in ENV_KEYS}
        env['VN_USER_DATA'] = self.user_data
        patcher = mock.patch.dict(os.environ, env, clear=True)
        patcher.start()
        self.addCleanup(patcher.stop)

    def write(self, rel, text, base=None):
        path = os.path.join(base or self.user_data, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w', encoding='utf-8') as f:
            f.write(text)
        return path


def read(path):
    with open(path, encoding='utf-8') as f:
        return f.read()
