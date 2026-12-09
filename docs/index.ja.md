# voice-notes

Mac の会議を録音し、macOS の音声認識で文字起こしし、AI で議事録に要約して、Obsidian の vault かふつうのフォルダにノートとして書き出す。
操作はメニューバー（SwiftBar）の 🔴 と ⏹ だけ。Teams の会議に合わせて自動で録音することもできる。

```
🎤 マイク（自分の声）──────────┐                                                   ┌→ 要約のノート
                               ├→ 録音 → 文字起こし（macOS）→ 要約（AI）→ 推敲（任意）┤
🔊 Mac が鳴らす音（相手の声）──┘                                                   └→ 全文文字起こしのノート
```

- 自分の声と相手の声を別々に録るので、文字起こしの話者が「自分／相手」に分かれる。相手が複数なら声で「相手A」「相手B」…に分けられる（任意）
- 要約 AI は、この Mac の中で動く Ollama か、API（Claude / OpenAI / OpenAI 互換）から選ぶ
- 要約の形はテンプレート（議事録・1on1・商談・講演・シンプル）で選べ、自分で作れる

## 必要なもの

- macOS 26 以降（音声認識に macOS 26 の機能を使う）
- Apple Silicon の Mac を推奨（Intel でも動くが、Ollama の要約と話者分離が遅い）
- [Homebrew](https://brew.sh)（インストーラは入れない。先に入れておく）
- Xcode Command Line Tools（無ければインストーラが導入画面を開く）
- Ollama を使うなら、ディスクの空き約 10GB。メモリは 16GB 以上を推奨（未満なら軽いモデルを提案する）

**BlackHole は不要になった**。相手の声は macOS の機能（Core Audio のプロセスタップ）で直接録る。
BlackHole は、うまく録れない Mac のための保険として選べる。

## インストール

Terminal（標準の「ターミナル」）で次の 1 行を実行する。中身を確かめてから実行できるよう、いったんファイルに保存してから動かす。

```sh
curl -fsSL -o /tmp/voice-notes-install.sh https://raw.githubusercontent.com/vtakaj/voice-notes/main/install.sh && bash /tmp/voice-notes-install.sh
```

clone 済みなら、その中で `./install.sh`。何度実行してもよい（入っているものは飛ばし、更新だけする）。
最後に初期設定（`voice-notes setup`）が始まる。

新しい Mac にゼロから入れて最初のノートができるまでの手順書: [install.md](install.md)

## 初期設定

`voice-notes setup` が 9 つのことを聞く。答えは `~/.config/voice-notes/` に保存され、何度でもやり直せる（一部だけなら `voice-notes setup --only llm`）。

1. ノートの保存先（Obsidian の vault かフォルダ）と、日付ノートに追記するか会議ごとに 1 ファイルにするか
2. マイクと、相手の声の録り方（おすすめは `tap`。2 秒の試し録りをする）
3. 業種・役割と、会議での自分の呼ばれ方
4. 要約 AI（ollama / anthropic / openai / OpenAI 互換）
5. 要約の推敲（既定は off）
6. 要約テンプレート
7. 任意の機能（Teams の自動録音、会議名の取得、話者分離）
8. 辞書の雛形づくり
9. 仕上げ（SwiftBar の起動、診断、残っている手作業の表示）

所要時間は、要約に API を使うなら数分。Ollama を使うならモデルの取得（約 10GB）に 10〜30 分かかる。

> **API を選ぶと、会議のたびに文字起こしの全文が社外へ送られる**（要約・タグの候補・用語集とプロファイルの文も。画面の説明を ON にすれば画像も）。
> 録音の音声は送らない。ウィザードは送るものを示し、会社の規程を確認したかを聞く。送りたくなければ ollama を選ぶ。
> API キーは macOS のキーチェーンに保存する（ファイルには書かない）。

## ふだんの使い方

1. メニューバーの 🎙️ →「🔴 録音開始」（Terminal のウィンドウが開き、その中で録音が始まる）
2. 会議をする
3. 「⏹ 停止して文字起こし」→ 裏で処理が進み、終わると通知が出る
4. メニューの「📝 最後のノートを開く」でノートを見る

- 最初の録音で、マイクとシステムオーディオの録音の許可を求められる（[install.md](install.md) の手順 19・22）
- 聞くだけの会議は「🔴 録音開始（マイクなし）」
- 「🤖 Teams 会議の自動録音」を ON にすると、Teams がマイクを使い始めたら録音し、終われば止めて処理する
- 「📸 画面のスクショ」を ON にすると、画面に出た資料をノートに埋め込む（録音ヘルパー「voice-notes」に画面収録の許可が要る）

詳しい機能（話者に名前を付ける、会議名、スクショ、古い録音の片付け、手で動かす、辞書の育て方）: [usage.md](usage.md)

## 設定の変え方

```sh
voice-notes config list                        # 今の設定と出どころ
voice-notes config set SUM_TEMPLATE oneonone   # 1 つ変える（unset で既定に戻る）
voice-notes setup --only llm                   # 要約 AI を選び直す（API キーもここで入れ直す）
```

| 変えたいこと | やり方 |
|---|---|
| 要約テンプレート | メニューの「📝 要約テンプレート」、または `voice-notes templates list` → `config set SUM_TEMPLATE 名前` |
| 自分のテンプレートを作る | `voice-notes templates new 名前 --from minutes` → `~/.config/voice-notes/templates/名前.md` を編集 → `voice-notes templates check 名前` |
| 業種・役割 | `voice-notes profiles list` → `voice-notes profiles use 名前` → `~/.config/voice-notes/profile.txt` を書き足す |
| 要約 AI | `voice-notes setup --only llm`、またはメニューの「🤖 要約 AI」→「変更する」 |
| 出力形式 | `OUTPUT_TARGET`（`obsidian` / `folder`）、`OUTPUT_LAYOUT`（`daily` / `meeting`）、`OUTPUT_TRANSCRIPT`（`1` / `0`） |
| 用語の聞き間違い | `~/.config/voice-notes/terms.tsv` に正しい表記を足す |

全変数の一覧: [config.md](config.md)

## 困ったとき

```sh
voice-notes doctor            # 依存・権限・デバイス・要約 AI・テンプレートを 1 行ずつ確かめる（✅ / ⚠️ / ❌ と直し方）
voice-notes doctor --report   # 診断・設定・ログを 1 つの txt にまとめる（API キーは伏せる。共有前に中身を確かめる）
```

- 権限は、録音が動く小さなヘルパーアプリ「voice-notes」（`bin/voice-notes.app`）に付く。どの端末やメニューから始めても同じ。後から直す場所は システム設定 > プライバシーとセキュリティ の「マイク」「画面収録とシステムオーディオ録音」「アクセシビリティ」
- 相手の声が入らない、ノートができないなどの症状別の対処: [install.md](install.md) の「例外・異常時」
- 停止後の処理のログは `/tmp/rec-stop.log`
- 更新は `voice-notes update`、削除は `voice-notes uninstall`（設定と録音は残すか聞く）

## 開発者向け

- [architecture.md](architecture.md) … 設計と、そうなっている理由
- [distribution-design.md](distribution-design.md) … 配布・設定・テンプレート・AI 切替・出力形式・BlackHole なし録音の設計
- テスト: `tests/run.sh`

## ライセンス

MIT License — [LICENSE](https://github.com/vtakaj/voice-notes/blob/main/LICENSE)
