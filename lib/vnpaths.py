#!/usr/bin/env python3
"""Python 側のパス解決。ユーザーデータ → リポジトリの data/ の順で探す。

設計書（docs/distribution-design.md の 1.1）の契約どおり、bash 側の
lib/config-lib.sh（vn_user_file / vn_template_path / vn_secret_get）と同じ規則で動く。

  user_data_dir()            VN_USER_DATA → VN_CONFIG_DIR → ${XDG_CONFIG_HOME:-~/.config}/voice-notes
  user_file(name)            ユーザー → data/ の順で、最初に存在するもの（無ければ None）
  user_files(name)           両方（noise.tsv のように重ねて読むもの）。存在するものだけ、ユーザーが先
  template_path(name)        / を含めばそのまま。$VN_USER_DATA/templates/NAME.md → data/templates/NAME.md
  template_names()           使えるテンプレートの {名前: パス}（ユーザーのものが同名を上書き）
  secret(account)            VN_API_KEY → <ACCOUNT>_API_KEY → キーチェーン（service voice-notes）

環境変数はその都度読む（モジュールの読み込み時に固定しない）。テストで差し替えられるようにするため。
"""
import os
import subprocess

_LIB = os.path.dirname(os.path.realpath(__file__))
ROOT = os.path.dirname(_LIB)
DATA = os.path.join(ROOT, 'data')
KEYCHAIN_SERVICE = 'voice-notes'


def config_dir():
    """ユーザー設定の置き場所（VN_CONFIG_DIR、無ければ XDG の既定）。"""
    d = os.environ.get('VN_CONFIG_DIR')
    if d:
        return os.path.expanduser(d)
    base = os.environ.get('XDG_CONFIG_HOME') or os.path.expanduser('~/.config')
    return os.path.join(base, 'voice-notes')


def user_data_dir():
    """辞書・プロファイル・テンプレートの置き場所。VN_USER_DATA が無ければ設定と同じ場所。"""
    d = os.environ.get('VN_USER_DATA')
    if d:
        return os.path.expanduser(d)
    return config_dir()


def user_files(name):
    """ユーザー版と data/ 版のうち、存在するものをユーザー版から順に返す。"""
    out = []
    for d in (user_data_dir(), DATA):
        p = os.path.join(d, name)
        if os.path.exists(p) and p not in out:
            out.append(p)
    return out


def user_file(name):
    """ユーザー版があればそれ、無ければ data/ 版。どちらも無ければ None。"""
    files = user_files(name)
    return files[0] if files else None


def template_path(name_or_path):
    """テンプレートの名前（minutes など）かパスから、.md のパスを返す。

    / を含めば（~ を展開して）そのまま返す。名前ならユーザーの templates/ → data/templates/ の順。
    どちらにも無ければ data/templates/NAME.md を返す（呼び出し側が「ありません」と言えるように）。
    """
    s = (name_or_path or '').strip()
    if '/' in s:
        return os.path.expanduser(s)
    if s.endswith('.md'):
        s = s[:-3]
    for d in (os.path.join(user_data_dir(), 'templates'), os.path.join(DATA, 'templates')):
        p = os.path.join(d, s + '.md')
        if os.path.exists(p):
            return p
    return os.path.join(DATA, 'templates', s + '.md')


def template_names():
    """使えるテンプレートの {名前: パス} を名前順で返す。同名はユーザーのものが勝つ。"""
    found = {}
    for d in (os.path.join(DATA, 'templates'), os.path.join(user_data_dir(), 'templates')):
        if not os.path.isdir(d):
            continue
        for f in os.listdir(d):
            if f.endswith('.md') and not f.startswith('.'):
                found[f[:-3]] = os.path.join(d, f)
    return dict(sorted(found.items()))


def secret(account):
    """API キーを探す。VN_API_KEY → <ACCOUNT>_API_KEY → macOS キーチェーンの順。

    account はプロバイダ名（anthropic / openai）。見つからなければ None。
    キーチェーンは `security find-generic-password -s voice-notes -a <account> -w`。
    """
    for var in ('VN_API_KEY', f'{account.upper()}_API_KEY'):
        v = os.environ.get(var, '').strip()
        if v:
            return v
    try:
        r = subprocess.run(['security', 'find-generic-password', '-s', KEYCHAIN_SERVICE,
                            '-a', account, '-w'],
                           capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.SubprocessError):
        return None
    v = r.stdout.strip()
    return v if r.returncode == 0 and v else None


if __name__ == '__main__':
    print(f'user_data_dir: {user_data_dir()}')
    for n in ('profile.txt', 'me.txt', 'terms.tsv', 'tags.tsv', 'noise.tsv'):
        print(f'  {n:<12} {", ".join(user_files(n)) or "(なし)"}')
    for n, p in template_names().items():
        print(f'  template {n:<10} {p}')
