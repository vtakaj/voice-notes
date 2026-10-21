# 置き場所・使う機器・使うモデルをまとめて決める。
#
# bin/ と lib/ のシェルスクリプトが、自分の位置からリポジトリのルートを
# 割り出した上でこれを読み込む。読み込む側が $ROOT を決めてから
#   . "$ROOT/config.sh"
# と呼ぶ約束になっている。
#
# どの値も環境変数で一時的に上書きできる。
#   VAULT=~/別のvault bin/rec-stop.sh

# GUI(SwiftBar)から呼ばれると PATH が最小になるため明示する。
# このファイルより前に走るのはルート解決だけで、そこでは
# /usr/bin/readlink と /usr/bin/dirname を絶対パスで呼んでいる。
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

# リポジトリ内の置き場所。Python 側（ヒアドキュメント）にも渡すので export する。
export ROOT
export DATA="$ROOT/data"     # 辞書・プロンプト
export LIB="$ROOT/lib"       # 文字起こしの後処理と要約

# --- 置き場所 ---
# Obsidian vault。デイリーノート(daily_notes/)と全文文字起こし(transcripts/)の保存先。
export VAULT="${VAULT:-$HOME/vtakaj/haru}"
# 録音した wav の置き場所。
# ※ rec-start.sh / rec-stop.sh は野良 ffmpeg の検出に
#   "ffmpeg.*avfoundation.*recordings/" というパターンを使っている。
#   ここを変えるなら、その2箇所も合わせて直すこと。
export REC_DIR="${REC_DIR:-$HOME/recordings}"

# --- 録音に使う入力デバイス ---
# ffmpeg -f avfoundation -list_devices true -i "" で出る名前と一致させる。
MIC_NAME="${MIC_NAME:-MacBook Proのマイク}"   # 自分の声
SYS_NAME="${SYS_NAME:-BlackHole 2ch}"          # 相手の声/PC音

# --- モデル ---
# whisper.cpp のモデル。
WHISPER_MODEL="${WHISPER_MODEL:-$HOME/whisper-models/ggml-large-v3-turbo.bin}"
# VAD（無音スキップ）用。既定では使わない。理由は process-audio.sh の該当箇所に書いてある。
VAD_MODEL="${VAD_MODEL:-$HOME/whisper-models/ggml-silero-v5.1.2.bin}"
# 要約に使う Ollama のモデル。lib/summarize.py が SUM_MODEL を読む。
export SUM_MODEL="${SUM_MODEL:-gemma4:latest}"

# --- 要約の推敲（yomiyasu） ---
# 要約を Claude Code（~/.local/bin/claude）でヘッドレスに動かし、
# /yomiyasu スキルで読みやすい日本語に整えてからノートへ追記する。
# ※ このステップだけは要約の本文を Anthropic の API に送る（音声と文字起こしは送らない）。
#   送りたくないときは YOMIYASU=0。claude が無い・失敗したときは推敲前の要約をそのまま使う。
export YOMIYASU="${YOMIYASU:-1}"
export YOMIYASU_MODEL="${YOMIYASU_MODEL:-sonnet}"   # 推敲は定型作業。高いモデルは要らない
