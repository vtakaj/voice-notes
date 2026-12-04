#!/bin/bash
# voice-notes の初期設定ウィザード。voice-notes setup が呼ぶ（install.sh の最後にも走る）。
#   voice-notes setup                       9 つの手順を順に聞く。何度でも実行でき、今の設定を既定にする
#   voice-notes setup --only llm[,audio…]   一部の手順だけ（名前は下の一覧）
#   voice-notes setup --defaults            何も聞かずに既定で埋める（テスト用）。
#                                           保存先（VAULT）だけは環境変数 VN_SETUP_VAULT から取る
# 手順（lib/setup/NN-名前.sh。番号の順に走る）:
#   output 保存先 / audio マイクと相手の声 / profile 業種・役割と呼ばれ方 / llm 要約 AI /
#   polish 推敲 / template 要約テンプレート / options 任意の機能 / dictionary 辞書 / finish 仕上げ
# 答えは手順ごとにすぐユーザー設定ファイル（voice-notes config path）へ書く。途中でやめても、そこまでは残る。
ROOT="$(cd "$(/usr/bin/dirname "$(/usr/bin/readlink -f "${BASH_SOURCE[0]}")")/../.." && pwd)"
. "$ROOT/config.sh"
SETUP_DIR="$ROOT/lib/setup"
. "$SETUP_DIR/common.sh"

ONLY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --defaults) DEFAULTS=1 ;;
    --only) ONLY="${2:-}"; shift ;;
    --only=*) ONLY="${1#--only=}" ;;
    -h|--help) sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "使い方: voice-notes setup [--defaults] [--only 手順,…]" >&2; exit 2 ;;
  esac
  shift
done

STEPS=""
for f in "$SETUP_DIR"/[0-9][0-9]-*.sh; do
  [ -f "$f" ] || continue
  n="${f##*/}"; n="${n#[0-9][0-9]-}"; n="${n%.sh}"
  STEPS="$STEPS $n"
done
if [ -n "$ONLY" ]; then
  for n in $(printf '%s' "$ONLY" | tr ',' ' '); do
    case " $STEPS " in *" $n "*) ;; *) echo "不明な手順: ${n}（使えるもの:${STEPS}）" >&2; exit 2 ;; esac
  done
fi

trap 'echo; echo "中断しました。ここまでの答えは保存してあります（voice-notes setup でいつでもやり直せます）"; exit 130' INT

echo "🎙️ voice-notes の初期設定"
echo "   設定の保存先: $(vn_config_path)"
if [ -z "$ONLY" ]; then
  echo "   9 つの質問に答えます。[Enter で …] の値は今の設定か、おすすめの値です。"
  echo "   所要時間の目安: 要約に API（Claude / OpenAI）を使うなら数分。"
  echo "                   この Mac の Ollama を使うなら、モデルの取得（約 10GB）に 10〜30 分かかります。"
fi
[ "$DEFAULTS" -eq 1 ] && echo "   （--defaults: 何も聞かずに既定の答えで進めます）"

STEP_TOTAL=0
for n in $STEPS; do STEP_TOTAL=$((STEP_TOTAL + 1)); done
STEP_NO=0
rc=0
for f in "$SETUP_DIR"/[0-9][0-9]-*.sh; do
  [ -f "$f" ] || continue
  n="${f##*/}"; n="${n#[0-9][0-9]-}"; n="${n%.sh}"
  STEP_NO=$((STEP_NO + 1))
  if [ -n "$ONLY" ]; then
    case ",$ONLY," in *",$n,"*) ;; *) continue ;; esac
  fi
  # shellcheck source=/dev/null  # the files sourced are chosen by a glob; nothing to follow statically
  . "$f"
  "step_$n" || { rc=$?; [ "$rc" -eq 100 ] && exit 1; }
done

if [ -n "$ONLY" ] && [ -n "$TODO_LIST" ]; then
  echo
  echo "残っている手作業:"
  printf '%s' "$TODO_LIST" | sed 's/^/  ・/'
fi
exit 0
