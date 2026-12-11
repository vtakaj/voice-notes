cat <<'TXT'
使い方: voice-notes <コマンド> [引数]

  setup [--defaults]          初期設定ウィザード（何度でも実行できる。今の値を既定にする）
  doctor [--report [ファイル]] 依存・権限・デバイス・要約 AI・テンプレートを確かめる
                              --report はログと設定（API キーは伏せる）と診断結果を 1 つの txt にまとめる
  config list|get KEY|set KEY VALUE|unset KEY|edit|path
                              ユーザー設定（~/.config/voice-notes/config.sh）を見る・変える
  templates list|show NAME|new NAME [--from BASE]|check NAME
                              要約テンプレート
  profiles list|show NAME|use NAME
                              業種・役割のプリセット（use は profile.txt に写す）
  start [--no-mic]            録音を始める
  stop                        録音を止めて、文字起こしと要約を作る
  menubar start|stop|status   メニューバーの 🎙️ を出す・消す・確かめる（start はログイン時の起動も設定する）
  process <録音>              録音を処理し直す（例: ~/recordings/20261120-140034）
  update                      最新版に更新し（git pull --ff-only）、補助プログラムを作り直す
  migrate [--dry-run]         リポジトリの data/ にある辞書をユーザーデータ（~/.config/voice-notes/）へ移す
  uninstall                   アンインストール（uninstall.sh）
  version                     版を出す
  help                        この一覧
TXT
