# Work Log

## 2026-12-15 旧 llama-openai-proxy の片付け

- 旧 `~/src/llama-openai-proxy` に残っていた作業を、ブランチ `archive/llama-openai-proxy-wip-2026-10` に入れて push してから、旧フォルダと symlink `~/.local/bin/llama-openai-proxy.rb` を消した。旧ユニット（`llama-openai-proxy.service`、`llama-openai-proxy-dict.{path,service}`）も止めて消した。
- ブランチの中身（main には入っていない。名前を変えたときに移しそびれた）:
  - `75d8056`（2026-10-02、push していなかったコミット）: `XTRANSLATOR_KEEPALIVE`。訳が終わらないうちに 200 と chunked のヘッダーを返し、空白を流して xTranslator の約 20 秒の切断を避ける。実機で 32〜33 秒の本が反映された。
  - `62bf38a`（2026-10-03 の未コミット分）: 長い行の分割（`translate_chunked`）、タグや混在文の扱い（`translate_tagged`・`translate_mixed`）、用語の保護（`protect_terms`）、HUD への進み具合の表示、`test/long_translation_test.rb`。作りかけで、動作は未確認。
- いまの main は、長文をクラウドに回す（`XTRANSLATOR_LONG_*`）ので 20 秒の切断に当たりにくい。ただ、クラウドがエラーのときやクラウドを使わない設定では、ローカルの長文で同じ切断が起きうる。必要になったら、keep-alive から main に移す。

## 2026-10-14 本編の固有名詞3件

- `Evette San` は `エヴェット・サン`、`Dainty Sload` は `デインティ・スロード号`、`Wolfskull Cave` は `ウルフスカル洞窟` に統一。手動TSVに追加する。
- 本編SSTの6行と非公式パッチSSTの1行を修正し、共有辞書の再生成時にも補正する。元SSTは `~/.local/share/xtranslator-llm-proxy/sst-backups/20261014-three-terms/` に保存。共有辞書は83,658行のまま、7行の訳文だけ変更。短い用例の訳語抜けは3語とも0件。

## 2026-10-14 Vominheim系辞書の一時除外

- 訳質を見直すまで、`vominheim`・`vominfrost`・`valefrost` の3 SSTをxTranslatorのiniで無効化し、共有辞書の再生成からも除外する。元SSTは残す。
- プロキシの手動TSVから、これらのSSTを出典とする20語を削除した。共有・実運用辞書は88,910行から83,658行へ。5,252行が消え、重複していた13行は他のSSTの訳に切り替わる。
- iniと共有辞書関連ファイルの変更前コピーは `~/.local/share/xtranslator-llm-proxy/sst-backups/20261014-vominheim-disabled/`。再有効化する際はiniと辞書再生成スクリプトの両方を戻す。

## 2026-10-14 用語の追加統一

- 対象: `Temple of Vuldur`、`Honningbrew Meadery`、`Thari-Ma`、`Fort Volmin`、`Desolate Veil`、`Viggo Seawarden`、`Imperial Legion`、`Hwen Frost`、`Banefrost Isle`、`White Arbiter`。
- `Honningbrew Meadery` は文中の既存訳に合わせて `ホニングブリュー醸造所`。`Fort Volmin` も文中の多数派に合わせて `ヴォルミン砦`。`Restore Health` は薬・魔法で訳し分けるため、単独項目 `体力治癒` を維持し、文中へ一律適用しない。
- 手動 TSV に基準訳を追加。元SSTの5ファイル87行、共有辞書の66行を修正した。バックアップは `~/.local/share/xtranslator-llm-proxy/sst-backups/20261014-listed-terms/` と `20261014-listed-terms-long-text/`。辞書再生成時の補正ルールを辞書リポジトリに追加。
- 元SSTの単独項目は10語とも各1訳。実運用と共有辞書は88,910行で SHA256 が一致。長文を含む全用例で固有名詞9件の訳語抜け0件。`Imperial Legion` の「帝国の全軍」は文脈に合う言い換えとして維持した。

## 2026-10-14 Lady Mara の表記統一

- `Lady Mara` の基準訳を本編SSTの用例に合わせて `聖女マーラ` に変更。非公式パッチSSTに残っていた逆順の1件も修正し、辞書再生成時の補正ルールに記録した。元ファイルは `~/.local/share/xtranslator-llm-proxy/sst-backups/20261014-lady-mara/` に保存。
- 実運用辞書と共有辞書を再生成し、SHA256 の一致を確認。短い用例の監査では、訳語あり17件・訳語なし0件。

## 2026-10-14 辞書の表記揺れを探す

- `scripts/audit-dictionary-terms.rb` を追加。実運用スナップショットと手動 TSV の固有名詞を基準に、例文中の訳語抜け・別表記を候補として集計する。`--term` で1語を詳しく見る。
- `scripts/audit-sst-conflicts.rb` を追加。スナップショット化で隠れる、元SST内・SST間の同一原文に対する異なる訳を調べる。
- 自動一覧は複合固有名詞と文章中の用例に絞り、アイテム名の語順違いによる候補の増加を抑えた。候補は自動修正せず、文脈を確認してから辞書を直す。

## 2026-10-14 Temple of Mara の表記統一

Plan:

- 用語・例文の変更と `Temple of Mara` の表記統一を検証し、関連する変更だけを両リポジトリにコミットして push する。

Record:

- `Temple of Mara` は `マーラの聖堂` に統一。手動 TSV の該当行をタブ区切りに修正し、有効な非公式パッチ SST にあった `マーラ聖堂` の 1 件を修正した。
- SST の元ファイルは `~/.local/share/xtranslator-llm-proxy/sst-backups/20261014-temple-of-mara/` に保存。path unit が実運用の `dictionary.jsonl` を再生成した。共有用 `xtranslator-llm-proxy-dict/dictionary.jsonl` の同じ 1 行も、既存変更を保って更新した。

Handoff:

- SST 本体は Git 管理外。別環境で元SSTから辞書を再生成するときは、辞書リポジトリの `Temple of Mara` 補正ルールを使う。
- 近似率は実験用で既定無効。50件の比較では明確な改善がなかったため、有効化の判断は追加評価後に行う。

## 2026-10-14 類似例文の近似率を試す

- `XTRANSLATOR_EXAMPLE_SIMILARITY=1` で、既存の類似例文に原文との文字単位の編集距離から計算した近似率を添えるようにした。候補選択は変えず、既定は無効。キャッシュキーは有効時だけ分ける。
- RTX 4070 / `gemma-4-12B-it-qat-ja-UD-Q4_K_XL.gguf` / 辞書あり / `scripts/bench-short.txt` 50 件 / キャッシュ・session・再試行なし / 各 1 回で比較。数字だけを加えた場合、訳が変わったのは 9 件。#8 と #19 は原文にない表現や余分な意味が減った一方、#2 は `ask for Tolfdir` を「トルフディルに会うように頼め」と誤読した。全体として改善は確認できない。#45 は両条件とも応答エラー。
- 次に試すなら、近似率を付けるだけでなく候補の順位や採用閾値を変えて、同じ条件で比較する。
- 長文での例文選出を確認したところ、2748 文字の本文にも 45〜145 文字の例文が 3 件出ていた（近似率 2〜5%）。翻訳対象が 600 文字を超える場合は例文を出さないようにした。短文の候補選出はそのまま。

## 2026-10-05 RTX 4070 の計測と訳の比較（辞書なし）

Record:

- 自宅機（RTX 4070）で `scripts/bench.sh` と短文 50 件を測り、README の 4070 列を埋めた。2748 字で 8.3 秒、短文 50 件は合計 17.0 秒（3060 は 14.2 秒・30.5 秒）。
- 3060 と同じ条件にした: GGUF を `gemma-4-12B-it-qat-ja-Q4_K_M.gguf` に、llama.cpp を b11223 に揃えた（AUR の `llama.cpp-cuda-git` を `#tag=b11223` に固定してビルド）。MTP（`mtp-gemma-4-12B-it.gguf`）を付けた単体の `llama-server` を 8085 番で立てて測った。`spec-draft-n-max 4` は 3060 側の記録がなく推定。
- 計測用サーバー（`M` は dahara1 の Q4_K_M、`D` は unsloth の `mtp-gemma-4-12B-it.gguf`。どちらも `~/.cache/huggingface/hub` 配下）:
  `llama-server --host 127.0.0.1 --port 8085 -m "$M" --alias gemma-4-12b-it-qat-imatrix -ngl all -c 32768 -np 1 --jinja --reasoning off --temp 1.0 --top-p 0.95 --top-k 64 --min-p 0.0 -md "$D" --spec-type draft-mtp --spec-draft-n-max 4`
  ベンチは `XTRANSLATOR_UPSTREAM=http://127.0.0.1:8085/v1/chat/completions` で流す。
- 自宅機の router（`/etc/llama.cpp/models.ini`）の `gemma-4-12b-it-qat-imatrix` は `UD-Q4_K_XL`・MTP なしのまま。実運用はベンチと条件が違う。
- 同じ 55 件の訳を 3060 と比べた。38 件が一致、17 件で言い回しが変わった（`docs/quality/no-dictionary/rtx4070-vs-3060.md`）。意味の崩れはなし。固有名詞の公式訳どおりは 2 か所で同じ。
- 辞書ありも 4070 で測った（README の Quality（辞書あり）節、`docs/quality/dictionary/comparison.md`）。固有名詞は 9 か所全部が公式訳どおり（辞書なしは 2）。短文 50 件の合計は 17.0 → 25.1 秒。#45 にハングル（「높은」）が混ざった。
- 辞書（92949 行、sha256 `0cb174ef…d5ec`）を非公開リポジトリ `kusanaginoturugi/xtranslator-llm-proxy-dict` に置いた。4070 の訳の生データも `results/` に入れた。
- 未対応: プロキシの検証がハングルの混入を検出しない（タイ文字と同じ問題）。

Handoff:

- 職場で同じ辞書を使って辞書ありを測る。辞書と 4070 の結果は非公開リポジトリ `kusanaginoturugi/xtranslator-llm-proxy-dict` にある（手順はその README）。
- Benchmark は辞書ありを主にする（実運用は辞書あり。辞書を共有したので機材間で条件を揃えられる）。3060 の辞書ありがそろったら README の Benchmark を辞書ありの表に組み替え、辞書なしは素のモデル比較として残す。Cloudflare / Flash-Lite も職場にキーがあれば辞書ありで測る。
- `llama.cpp-cuda-git` は b11223 固定版を入れている。`yay -Syu` で最新版に上がる。
- ~~名前変更の移行が途中~~ → 2026-12-15 に片付けた（「2026-12-15 旧 llama-openai-proxy の片付け」）。

## 2026-10-05 名前を xtranslator-llm-proxy に変更

Record:

- リポジトリ名・本体・systemd ユニット・データのパスを `llama-openai-proxy` から `xtranslator-llm-proxy` に変えた。xTranslator 専用（実質 Bethesda ゲーム向け）であることが名前からわからなかったため。
- 本体: `xtranslator-llm-proxy.rb`。ユニット: `xtranslator-llm-proxy.service` / `xtranslator-llm-proxy-dict.{path,service}`。
- データ: `~/.local/share/xtranslator-llm-proxy/`（辞書スナップショット・作業中辞書）、`~/.cache/xtranslator-llm-proxy/`（訳キャッシュ）。旧パスへのフォールバックはない。
- 環境変数（`XTRANSLATOR_*`）とポート（8091）は変えていない。
- README に ollama で使う場合の節を足した（上流と model 名の差し替え、`num_ctx` と keep-alive の設定）。ollama での動作は未検証。
- ベンチマークを追加した（`scripts/bench.sh`）。RTX 3060 と Cloudflare Workers AI（`@cf/google/gemma-4-26b-a4b-it`）の結果を README に載せた。RTX 4070 は未計測。
- `models.ini` の `reasoning = on` で gemma-4 が思考してしまい、訳が空や遅延になっていた。上流へのリクエストに `chat_template_kwargs: {enable_thinking: false}` を付けた（Cloudflare でも有効）。
- 上流の https と `XTRANSLATOR_API_KEY`（Bearer）に対応した。
- 辞書なしで訳の質を比べた（README の Quality 節）。短文はローカルが安定、Cloudflare は 50 件中 4 件で意味崩れ・内容の追加・タイ文字混入。辞書ありの比較は、自宅機の `dictionary.jsonl` をこのマシンにコピーしてから `BENCH_DICTIONARY=1` でやる（未実施）。
- 辞書なしの固有名詞を公式訳（日本語版 Wikipedia で確認できた 9 か所）と照合した（`docs/quality/no-dictionary/proper-nouns.md`）。公式訳どおりはローカル 2、Cloudflare 3。どちらも公式訳はほぼ知らず、音写どおりの名前だけ当たる。
- Google AI Studio を比較に足した。`gemini-3.5-flash-lite` は長文が速く安定（2748 字で 4.0 秒）、固有名詞は 9 か所中 8 か所が公式訳どおり。AI Studio の `gemma-4-26b-a4b-it` は思考を止められず（1 文で 12〜20 秒）測っていない。
- Google の API が `chat_template_kwargs` を 400 で弾くため、上流に足すフィールドを `XTRANSLATOR_EXTRA_BODY`（JSON）で変えられるようにした。既定は従来どおり。
- 未対応: プロキシの検証がラテン文字以外の外国文字（タイ文字など）の混入を検出しない。
- 未対応: 検証は小文字始まりのラテン文字の単語しか見ないので、Flash-Lite が残した「Jarl」は通った。
- 長文だけ別の上流へ送れるようにした（`XTRANSLATOR_LONG_*`）。辞書で引けなかった残りが 1000 字以上なら長文。エラー（429 など）ならローカルで訳し直す。振り分け前のローカルのキャッシュも使う。8093 番の一時プロキシで、振り分け・キャッシュ・無効なキーでのフォールバックを確認した（429 そのものは未確認）。
- README の冒頭で「短文はローカル LLM、長文はクラウド LLM」の構成を前に出した。長文の送り先は「クラウド LLM」と呼ぶことにした。
- MIT ライセンスを付けた。動作環境は「Linux 向け。Windows は未検証」と README に明記した（Nexus Mods での公開を検討中。公開するなら AI-Generated Content のタグを付ける）。Windows の既知の問題: `XTRANSLATOR_GLOSSARY_PREPEND` を `:` で分割しているので `C:\...` が割れる。
- `docs/spec.md` の古い記述を直した（`max_tokens` の上限 4096 → 8192、キャッシュは問題が残った訳も保存する）。
- 今後の課題: 訳す前に一言コンテキストを渡したい（例: 「発話者は女性」）。案は、プロキシが毎回読むファイル（`~/.local/share/xtranslator-llm-proxy/context.txt` など）をプロンプトに足す方式。xTranslator は話者情報を API に送らないので、1 行ごとの自動付与は無理そう。キャッシュのキーにコンテキストを含める必要がある。
- 以下のエントリは当時の名前のまま残している。

Handoff（サービスを動かしている自宅機での移行手順。未実施）:

```sh
# 1. 旧サービスを止めて外す
systemctl --user disable --now llama-openai-proxy llama-openai-proxy-dict.path
rm ~/.config/systemd/user/llama-openai-proxy{.service,-dict.path,-dict.service}

# 2. 作業ツリーとデータを新しい名前に移す
mv ~/src/llama-openai-proxy ~/src/xtranslator-llm-proxy
mv ~/.local/share/llama-openai-proxy ~/.local/share/xtranslator-llm-proxy
mv ~/.cache/llama-openai-proxy ~/.cache/xtranslator-llm-proxy

# 3. 最新を取り込み、remote を新しい URL にする
cd ~/src/xtranslator-llm-proxy
git remote set-url origin git@github.com:kusanaginoturugi/xtranslator-llm-proxy.git
git pull

# 4. symlink を貼り直す（旧 symlink はリンク切れになる）
rm ~/.local/bin/llama-openai-proxy.rb
ln -s ~/src/xtranslator-llm-proxy/xtranslator-llm-proxy.rb ~/.local/bin/

# 5. 新しいユニットを入れて起動
cp systemd/* ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now xtranslator-llm-proxy-dict.path xtranslator-llm-proxy
journalctl --user -u xtranslator-llm-proxy -f -o cat
```

- 確認: xTranslator から 1 件訳して、ログに出ること、`~/.cache/xtranslator-llm-proxy/translations.jsonl` に追記されること。
- xTranslator 側の設定（`127.0.0.1:8091`）は変更不要。
- 自宅機（RTX 4070）: pull 後に `systemctl --user restart xtranslator-llm-proxy`（思考無効化の反映）。`scripts/bench.sh` と `BENCH_RUNS=1 BENCH_SUMMARY=1 scripts/bench.sh scripts/bench-short.txt` を流して README の 4070 列を埋める。

## 2026-10-01 実運用ログの分析と検証の改善

Findings（812 リクエスト / 1620 行）:

- 内訳: LLM 548、辞書+LLM 195、辞書のみ 30、問題あり 39（4.8%）。
- 問題ありの大半は検証側の誤検出だった: タイトルケースのパーク名で 1 語の用語（`Your = あなたの`、`Fire = 発射`）を強制していた。2 行目の行頭を文中と誤判定していた。`(Laughing.)` のようなセリフ断片が用語になっていた。タグ内の英字を未翻訳と数えていた。
- 逆に、訳文に混ざった外国語（`At will` → `voluntadで` ×6、`wielderに`）は見逃していた。
- 作業中辞書の用語が後続の行で同じ訳になったのは 122 回中 103 回（84%）。`Dragonbone = ドラゴンボーン` のような 1 語の誤訳も広がっていた。

Record:

- 1 語の用語はカタカナ訳の固有名詞だけにした。全部小文字の句は用語にしない。セリフ断片は用語にしない。
- 作業中辞書からは 2 語以上の用語だけを使う。
- 未翻訳判定で `<...>` と `[...]` の中は数えない。混入した小文字のラテン文字の単語を問題として検出する。
- 同じログを再判定した結果: 問題あり 39 件（大半が誤検出）→ 10 件（9 件は本物、1 件は `Spiders = クモ` の誤検出）。

Handoff:

- 未確認: `voluntad` がリトライで直るか（再現できなかった）。`At will` は「意志で」と訳されがちなので、気になるなら `xtranslator-glossary.local.tsv` に `At will<TAB>任意で` を足す。

## 2026-09-30 作業中辞書（session）

Plan:

- SST を保存するのは mod を訳し終えてからなので、それまでのプロキシの訳を一時的な辞書として使い回し、似た文や mod 固有の名前の訳を揃える。

Record:

- `lib/dictionary.rb` に作業中辞書の層（優先度最低）を追加した。`remember` で 1 件ずつ差分追加し、`session.jsonl` に追記する。
- 類似例文は、作業中辞書から最大 2 件を優先して入れる。見出しは公式訳だけではないことが分かる文言に変えた。
- スナップショットの中身の SHA256 が変わったら（SST が保存されたら）作業中辞書を空にする。再起動による同じ内容の書き出し直しでは消さない。
- 架空の mod で確認した: NPC 名 → 場所名 → それを含む文 → 似た文 の順に流すと、3 件目以降は名前が用語として強制され、4 件目は 3 件目の訳を例文として使った。再起動しても保持され、スナップショットを変えると空になり、`session.jsonl` を手動で消すと次のリクエストで捨てられた。

Handoff:

- 未確認: 実際の mod 1 本分でどれだけ表記が揃うか。作業中辞書の訳を用語として強制するので、LLM の最初の訳が悪いとそれが広まる。気になったら xTranslator で直して SST を保存する（保存で作業中辞書は空になる）。

## 2026-09-30 辞書をスナップショット方式に変更

Plan:

- プロキシが SST を直接読むのをやめ、書き出したスナップショットを読む形に分ける。
- SST の更新をスナップショットに自動で反映する。

Record:

- `xtranslator_sst_glossary.rb` に `--format jsonl` を追加した。全件を優先順・原文ごとに先勝ちで、一時ファイル経由で書き出す。既定の出力先は `~/.local/share/llama-openai-proxy/dictionary.jsonl`（7.8 万件、21MB、約 1 秒）。
- `lib/dictionary.rb` はスナップショットと local TSV だけを読むようにした（読み込み 1.3 秒）。SST への依存は書き出しツール側だけ。
- プロキシの `XTRANSLATOR_ROOT` / `GAME` / `SOURCE_LANG` / `DEST_LANG` をやめて、`XTRANSLATOR_DICTIONARY` にした。
- `llama-openai-proxy-dict.path` を追加した。`PathChanged` で SST のディレクトリと `prefs_vocab` ini を監視し、変更があれば `.service` が 2 秒待ってから書き出す。プロキシのユニットは起動前に 1 回書き出す（`Wants=`）。
- 事前の実験で、`PathChanged` がディレクトリ内の既存ファイルの上書き・追記でも発火することを確認した。テスト用ファイルの作成と削除では、書き出しは 1 回だけ走った。

Handoff:

- 未確認: xTranslator で実際に辞書を保存したときに、path unit が発火するか（保存方式が上書きか置き換えかは未確認。どちらでも `PathChanged` で拾える想定）。確認するには `journalctl --user -u llama-openai-proxy-dict -f`。

## 2026-09-30 llama.cpp router 対応と精度向上

Plan:

- ollama 時代の設定（port 18080、`translategemma-4B/12B`、`/tmp` の TSV）を今の llama.cpp router 構成に合わせる。
- SST を直接読み、翻訳メモリ・用語・類似例文で LLM に基準データを渡す。
- 検証と再試行、キャッシュで品質と速度を上げる。

Findings（着手時の状態）:

- router の model ID は小文字（`translategemma-12b`）で、旧設定の `translategemma-12B` は `model not found` になっていた。
- `/tmp/xtranslator-glossary.tsv` は再起動で消えていて、実際に効いていたのは手動 TSV の 14 件だけだった。
- router は `--models-max 1` なので、4B と 12B を振り分けるとモデルの載せ替えが頻発する。timeout の原因である可能性が高い。
- `8090` は voicenews の http.server と tailscale serve が使っているので、`8091` にした。

Record:

- `lib/sst.rb`: SST リーダを切り出した。ini にない SST も読み、`name|1` だけを除外、ini 順を優先順にした。
- `lib/dictionary.rb`: 翻訳メモリ（77k）、用語（20k）、類似例文（57k）。起動 2 秒、照合は数 ms。mtime を見て自動で再読込する。
- `llama-openai-proxy.rb`:
  - port 8091
  - 既定モデルを `gemma-4-12b-it-qat-imatrix` に（比較結果は `docs/spec.md`）
  - temperature 0、行単位の部分解決、検証と再試行、JSONL キャッシュ、warmup、`--dump` を追加
- `xtranslator_sst_glossary.rb` は `lib/sst.rb` を使うようにした。生成物の `xtranslator-glossary.tsv` は追跡から外した。
- `scripts/try.sh` と `scripts/samples.txt` を追加。
- `README.md` を書き直し、`docs/spec.md` を新規作成。

Record（xTranslator 実機確認）:

- `commonApiPrefs.ini` は GUI から変えられず、xTranslator を閉じて編集した（`OpenAI_URL=http://127.0.0.1:8091/...`）。
- `--dump` の結果: 配列の要素は `\r\n` 区切りで 1 リクエストにまとまる。応答を `\n` で返していたので、受け取った改行コードで返すようにした。
- 「4 件中 2 件で止まる」: xTranslator が `OpenAI_CharLimit=1500` を超える文字列を送らずに捨てていた（警告が出る）。`Misc/ApiTranslator.txt` を 6000 に上げた（要 xTranslator 再起動）。改行コードの件が止まった原因にどこまで関わっていたかは未確定。
- 長文向け: `max_tokens` の上限を 8192 にし、read timeout を `UPSTREAM_TIMEOUT + max_tokens/25` 秒に。約 3100 文字の本で 35 秒（再試行 1 回を含む）。
- 用語照合と例文検索で `<img src=...>` などのタグの中を無視するようにした（`Books` → `本` の誤検出）。

- 長文が「21 秒で終わるのに反映されない」: xTranslator が約 20 秒で切断していた（`EPIPE`）。1 回 17 秒のところを、用語の誤検出（`an Imperial sword` → `Imperial Sword = 帝国軍の剣`）でリトライして 34 秒かかっていた。
  - 2 語以上の用語は、2 語目以降の大文字小文字が一致したときだけ採用するようにした。
  - 再試行は `XTRANSLATOR_CLIENT_BUDGET`（18 秒）に収まりそうなときだけにした。
  - 問題が残った訳もキャッシュするようにした（temperature 0 なので再実行しても同じ）。切断された長文も、再翻訳で即座に返る。
  - 同じ日記（2702 文字）: 1 回目 16.5 秒（問題なし）、2 回目はキャッシュから 0 秒。
- systemd user サービス `llama-openai-proxy.service` を作って有効化した（`After=llama.cpp.service`、`XTRANSLATOR_WARMUP=0`、`--brief`）。定義は `systemd/` にも置いた。

Handoff:

- プロキシは `systemctl --user` で常駐中。コードを変えたら `systemctl --user restart llama-openai-proxy`。ログは `journalctl --user -u llama-openai-proxy -f -o cat`。
- 約 2700 文字を超える文は、1 回目は xTranslator の timeout に間に合わない。再翻訳すればキャッシュから返る。根本的に直すなら、応答を chunked で少しずつ送って接続を保つ方法がある（Delphi 側で効くかは未検証）。
- 未検証: `prefs_vocab_*.ini` の `|1` が「無効」を意味するという前提（旧実装からの引き継ぎ）。
- `~/.local/bin/llama-openai-proxy.rb` はリポジトリへの symlink にした（7/13 の古い版は置き換え済み）。
- 今後の候補: 類似例文の選び方を embedding（`embeddinggemma-300M` が router にある）に置き換える。キャッシュのキーに辞書の版を含める。

## 2026-07-15 xTranslator proxy hardening

Plan:

- Keep xTranslator API prompts minimal and move translation control into the proxy.
- Bypass llama.cpp when glossary entries fully cover the request.
- Add response cleanup for common LLM formatting drift.
- Add brief translation logs for bulk translation checks.
- Route short requests to `translategemma-4B` and longer requests to `translategemma-12B`.

Record:

- Added glossary direct responses, including `Spell Tome: <spell>` handling.
- Added proxy-side prompt injection even when no glossary term matches.
- Added cleanup for Markdown/code fences, extra tags, added terminal periods, and line count drift.
- Added `--brief` / `-b` logging with source, translation, and selected model.
- Added short/long model routing with environment overrides:
  - `XTRANSLATOR_SHORT_MODEL`
  - `XTRANSLATOR_LONG_MODEL`
  - `XTRANSLATOR_SHORT_MODEL_MAX_LINES`
  - `XTRANSLATOR_SHORT_MODEL_MAX_CHARS`
- Added local glossary overrides for observed bad translations.
- Updated `README.md` with current proxy behavior and xTranslator settings.

Handoff:

- Restart the proxy after `llama-openai-proxy.rb` changes.
- Restart xTranslator after changing `Misc/ApiTranslator.txt`.
- Restart llama.cpp after changing `/etc/llama.cpp/models.ini`.
- Current recommended xTranslator API batch settings are `OpenAI_CharLimit=2000` and `OpenAI_ArrayLimit=2`.
- `--brief` logs should show `モデル: translategemma-4B`, `モデル: translategemma-12B`, or `モデル: glossary`.

## 2026-10-13 翻訳への異種文字混入防止

Plan:

- 辞書スナップショットでハングル・タイ文字・キリル文字を除外し、プロキシが返す訳文も検証する。

Record:

- 辞書側で混入訳31件を除外し、常用辞書を91,671件に再生成した。
- LLM 出力を再試行しても混入が残る場合は502を返す。既存キャッシュの混入訳も再利用しない。サービスを再起動し、模擬上流でハングル混入を返すテストで502を確認した。
- 元SSTのハングル33行・キリル文字10行は辞書側の一覧に記録した。翻訳済みプラグイン本体は未修正。

Handoff:

- 元SSTと翻訳済みプラグインに残る混入訳は、出典と文脈を確認して個別に修正する。辞書とプロキシの検証だけでは xTranslator が直接使う訳を変更できない。

## 2026-10-13 簡体字ガードとOrdinatorの隔離

- Unicode 18.0のUnihanから、日本語の出典・読み・字体情報がない簡体字6,085文字を抽出し、LLM出力と既存キャッシュの検証に追加した。模擬上流の `死亡之岛` に対して502を確認した。
- Vominheim SSTの `Isle Of Death → 死亡之岛` を削除した。Ordinator SSTは品質再点検までxTranslatorの設定で無効化し、辞書を88,910件に再生成した。元SSTと設定のバックアップは辞書リポジトリの作業記録を参照。
- `xtranslator-glossary.local.tsv` の追加5行は空白区切りで無効だったため、訳語を保ったままタブ区切りに修正した。

## 2026-12-12：プラグインからセリフのコンテキストを取る（`scripts/esp-context.rb`）

- xTranslator は話者を API に送らないので、プラグイン（.esp）を直接読んで、原文ごとのコンテキスト表（JSONL）を作るようにした。
  `lib/esp.rb` はレコードとサブレコードを読むだけの最小の読み手（書き込みはしない）。
- 1 行ごとに：レコードと欄（`INFO:NAM1` は NPC のセリフ、`INFO:RNAM` と `DIAL:FULL` は主人公の選択肢）、
  話者（`CTDA` の `GetIsID`・`GetIsSex`・`GetIsVoiceType`・`GetInFaction`。話す側＝subject に掛かる条件だけ）、
  NPC の性別（`ACBS` の印）と声の種類（`VTCK` → `VTYP`）、話題（`DIAL`）、同じ話題の前後のセリフ。`--translated` で訳したあとの文字も並べる。
- 本編の NPC は `--master Skyrim.esm` で引く（`NPC_`・`VTYP` だけ読むので 1 秒かからない）。
- 『Sofia Follower』2.51 のセリフ 1,464 行：Sofia の `GetIsID` 1,220 行、Sofia の声の種類 103 行、Sofia を含む複数 38 行、本編の NPC 99 行、手がかりなし 4 行。
  10 月の訳（コンテキストなし）では、女性の Sofia のセリフ 165 行に「俺」「〜ぜ」「〜だぞ」などの男言葉が入っていた（正規表現で数えた目安）。

## 2026-12-12：セリフのコンテキストをプロキシに入れた（`lib/context.rb`）

- コンテキスト表（`plugins/*.jsonl`）を原文で引いて、話者・性別・前後のセリフ・キャラ設定をプロンプトに足す。セリフは辞書の完全一致を返さない。女性の話者の訳に男言葉が出たら直させる。仕様は docs/spec.md の「セリフのコンテキスト」。
- 人の訳（`overrides.jsonl`）を最優先で返す。Sofia の掛け言葉 108 行のうち 107 行（制作者が 16 行、残りを Claude が制作者の選び方に合わせて）。
- 確認：別ポートのプロキシ（キャッシュと作業中辞書なし）で Sofia の行・Lars（少年）の行・主人公の選択肢・掛け言葉の行・普通の名前を訳した。
  「Don't look at me. I'm not taking the blame.」→「私を見ないで。責任を取るつもりはないわ。」、掛け言葉の行は override、「Iron Sword」は glossary。
- `scripts/match-terms.rb`：プロキシの用語集を外のスクリプトから引く（候補作りで Dragonborn を「ドニズド」と作られたため）。
- 本番のプロキシで Sofia の全文字列（1,564）を訳し直した（`local-llm-video/episodes/ep14/demo/retranslate.py`）。LLM 1,390・人の訳 106・辞書 67。
  Sofia のセリフ 1,295 行で、男言葉は 10 月の訳の 179 行 → 4 行。残った 3 行は `GetIsID` の中身が空（formid 0）の条件が並んでいて話者が「2 人」になり、検査が効かなかった。
  `esp-context.rb` で空の条件を飛ばすようにして解消（もう 1 行は再試行でも「貴様」が残ったので人の訳）。
