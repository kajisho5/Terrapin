# Terrapin 紹介サイト 詳細設計書（GitHub Pages）

更新日: 2026-11-30 ／ 状態: **案の段階（未実装）**。持ち主が 3 案から 1 つを選んでから実装する。

- 3 案の見比べ: [`options.png`](options.png)（スマートフォン幅の最初の画面と、パソコン幅の最初の画面）
- 案ごとの全体（スマートフォン幅 390px）: [`option-a.png`](option-a.png) ／ [`option-b.png`](option-b.png) ／ [`option-c.png`](option-c.png)
- 案ごとのパソコン幅（1440px）の最初の画面: [`option-a-desktop.png`](option-a-desktop.png) ／ [`option-b-desktop.png`](option-b-desktop.png) ／ [`option-c-desktop.png`](option-c-desktop.png)
- 動きの代表的な瞬間: [`option-a-motion.png`](option-a-motion.png) ／ [`option-b-motion.png`](option-b-motion.png)（C は動きを使わない）
- 見本の HTML: [`mockups/`](mockups/)（`option-a.html` など。ブラウザでそのまま開ける。画像は `mockups/img/`）

この文書の書き方は `docs/DESIGN.md` に合わせる。確かめたことは出典の URL を付け、確かめていないことは **未確認** と書く。

---

## 1. 要件

### 1.1 誰が、何のために見るか
| 見る人 | 知りたいこと |
|---|---|
| Mac で Git を使う開発者（Finder から操作したい人、Windows で TortoiseGit を使っていた人） | 何ができるか、どんな見た目か、自分の Mac で動くか、いつ使えるか |
| リポジトリを見に来た人（GitHub から） | 製品の全体像を 1 ページで。ソースと変更履歴への道 |
| 持ち主（スマートフォンで確認する） | 製品の顔として恥ずかしくないか。事実と違うことが書かれていないか |

### 1.2 載せる内容（すべて事実。出典は README.md・CHANGELOG.md・docs/DESIGN.md）
1. 製品名と一言（Finder から使う Mac の Git クライアント）、説明文（README の冒頭と同じ内容）。
2. 公開の状態: 最初のバージョン 0.1.0 は**未公開**。ダウンロードは「**準備中**」（押せない表示。リンクにしない）。
3. Finder のバッジ 6 種（競合・変更・追加・未追跡・無視・変更なし）。色は `App/Sources/UI/Theme.swift` の値と同じ。親フォルダへの伝わり方（docs/DESIGN.md 4.1）。
4. 右クリックのメニューの項目（docs/DESIGN.md 7.1 の文言のまま）。
5. できること 4 分類（README の「できること」の表と同じ）。
6. 実際の画面（3.4 の撮影の仕組みから取る。描いた偽の画面は載せない）。
7. 動く環境: 対応の下限は macOS 14。確認済みは macOS 26.7.2 と 15.8.2（GitHub Actions の実行機）。**macOS 14 は未確認**。Git が必要。
8. まだ確かめていないこと（CHANGELOG の「既知の制限」から利用者に関係するもの）。
9. 通信について（新しいバージョンの確認だけ、1 日 1 回まで、止められる）。
10. ライセンス Apache-2.0、ソースコード（GitHub）、変更履歴への道。TortoiseGit とは無関係であること。
11. 言語の切り替え（日本語 ／ English）。

### 1.3 載せないもの
- 星の数、ダウンロード数、利用者の声、推薦の言葉、「〇〇社も採用」の類（無いものは作らない）。
- 公開日の予告、価格、ロードマップ（決まっていない）。
- 動いていない機能の約束（例: 自動アップデート。CHANGELOG のとおり無い）。
- アクセス解析・広告・外部の埋め込み（製品の「自分から通信しない」方針に合わせ、サイトも外部へ送らない。Cookie も使わない）。
- 偽の画面や、作った数字のグラフ。
- 実在の人名・社名（見本の文の例は sample-shop、feature/payment など架空のもの）。

---

## 2. 2026 年後半の Web デザインの動向と、この 3 案の立ち位置

### 2.1 調べたこと（2026-11-30）
| 出典 | 要点 |
|---|---|
| Nielsen Norman Group「Handmade Designs」2026-04-10 https://www.nngroup.com/articles/handmade-designs/ | 生成 AI の画像があふれて「磨かれていること」が品質の印にならなくなった（"polish stops being a quality signal"）。人が手をかけた跡が信頼の印になる |
| Graphic Design Junction「Did the 2026 Web Design Trends Predictions Come True?」2026-08 https://graphicdesignjunction.com/2026/08/did-the-2026-web-design-trends-predictions-come-true/ | 定着: 文字を主役にする、説明のための短い動き（"Storytelling replaced decoration"）。下火: 過剰なガラス風・飾りの 3D・複雑なスクロール演出・AI の汎用ひな形。次: 速さ優先、アクセシビリティが当たり前 |
| Bubble「Web Design Trends 2026」https://bubble.io/blog/web-design-trends/ | Bento グリッドとスクロールの物語は「確立した型」。AI が読める構造（MX）が新しい論点 |
| DesignRush「16 Website Design Trends Proving That Polished Is the New Generic」https://www.designrush.com/trends/design-trends | 「磨かれた見た目こそ量産型」。崩した格子・手触りのある表現 |
| WebKit「WebKit Features in Safari 26.0」https://webkit.org/blog/17333/webkit-features-in-safari-26-0/ | Safari 26 でスクロール連動アニメーション、WebGPU、`text-wrap: pretty`、アンカー配置、`contrast-color()` に対応 |

まとめ: 2026 年に量産されている型は「紫〜青のグラデーション」「ガラス風カードの格子」「片側に色の帯があるカード」「大きな角丸と影」「Bento グリッド」「意味のない 3D の塊」「AI が作った汎用の LP」。その次として評価が上がっているのは、**(1) 製品そのものの言葉で組み立てた見た目、(2) 意味を説明するためだけの動き、(3) 文字組みの手仕事、(4) 軽さと読みやすさ**。

### 2.2 3 案はそれぞれ別の「次」を取る
| 案 | 避ける量産型 | その先として採るもの |
|---|---|---|
| A 右クリックの目次 | 抽象的なヒーロー画像＋機能カードの格子（Bento） | **道具の UI をそのまま情報の構造にする**。ページの目次が Finder の右クリックメニューそのもの。飾りの代わりに、本物の項目名と操作の順序で語る |
| B 甲板の履歴 | 意味のないスクロール演出・3D の塊・グラデーション | **データとして正しい動き**。甲羅の甲板 1 枚＝コミット 1 つ、黄の 1 枚＝HEAD というアイコンの意味を、読む順序（git log の新しい順）と動きで示す。動きはすべて意味に対応する |
| C 状態の図鑑 | 磨かれた汎用の SaaS 風・手書き風の安易な「手作り感」 | **日本語の文字組みの手仕事**。縦書きの表紙、明朝体、約物の詰め、図鑑の標本のような格子。動かさず、印刷物のように止まっていることを長所にする |

3 案とも、アイコン S2 の色（墨 `#25262B` 系・生成り `#F2ECDF`・黄 `#F7CB46`）とバッジの六角形を土台にするが、**主役の色が違う**（A は黄の面、B は墨の地、C は紙の白とバッジの 6 色）。

---

## 3. 3 案

### 3.1 案 A「右クリックの目次」
![案 A](option-a-desktop.png)

- **考え方**: Terrapin の入り口は Finder の右クリック。サイトの最初の画面に、実物と同じ文言のメニュー（`Git Commit -> "main"...`・`Git Sync (Pull / Push)...`・`Diff`・`Terrapin ▸`）を大きな等幅の文字で置き、各項目がページ内の節へのリンクになる。`Terrapin ▸` の中身（サブメニュー）が「すべての操作」の一覧を兼ねる。各節の見出しにも、その節に対応するメニュー項目を墨の札で付ける。
- **配色**: 最初の画面は黄 `#F7CB46` の面に墨の文字（対比 約 10:1）。本文は生成りの地。ハイライトは macOS の青ではなく墨（製品の配色に合わせる）。
- **動き**（[`option-a-motion.png`](option-a-motion.png)）:
  1. 読み始めは `Git Commit -> "main"...` の行に墨のハイライト。
  2. スクロールに合わせて、ハイライトが「いま読んでいる節」の項目へ移る（`scroll-timeline` ではなく `view()` の時間軸で各節の入りを拾い、ハイライトの `translate` を段階で動かす。動かすのは `transform` だけ）。
  3. `Terrapin ▸` まで来ると、サブメニューが上から開く（`clip-path: inset()` を 0.25 秒）。
  - `prefers-reduced-motion: reduce` では、ハイライトは最初の行に固定、サブメニューは最初から開いた状態。
  - スマートフォンでは、最初の画面を過ぎたらメニューを画面上部に 1 行の「いまの項目」として固定するか（`position: sticky`）、固定しないかは実装時に実機で決める（**未確認**: iOS の Safari でアドレスバーの伸び縮みと重ならないか）。
- **長所**: 製品の使い方（右クリックから始まる）が、説明を読まずに伝わる。文字だけで組むので軽い（画像はスクリーンショットだけ）。TortoiseGit を知る人には一目で「あの種類の道具」と分かる。
- **弱点**: 黄の面が強く、好みが分かれる。メニューの文言が英語なので、日本語の読者には最初の画面がやや硬い。macOS のメニューに似せすぎると「偽の画面」に見える心配があり、枠や影を付けず「大きな文字の一覧」に留める必要がある（見本はそうしている）。
- **実装の難しさ**: 低〜中。動きは CSS だけで書ける。Safari 26 より前ではハイライトを動かさない（2.4 の代わりの見せ方）。

### 3.2 案 B「甲板の履歴」
![案 B](option-b-desktop.png)

- **考え方**: アイコン S2 は「背に並ぶ甲板がコミットの列で、いちばん前の 1 枚が HEAD（黄）」。ページを `git log` と同じ向き（上が新しい）で組み、最初の画面が **HEAD → main 0.1.0**、下へ読むほど古いコミットへ下り、最後の節が `first`（はじまり: ライセンスと由来）。各節は 1 枚の甲板に対応し、左の線（履歴の線）の上に、その節の甲板だけが灯った小さな甲羅を節点として置く。節の見出しの上には、コミットの件名のような短い英字（`badge`・`menu`・`commit`・`log`・`env`・`first`）。
- **配色**: 墨の地 `#1C1D21`、生成りの文字、黄は HEAD の 1 か所と強調だけ。灯っていない甲板は `#3B3D45`。
- **動き**（[`option-b-motion.png`](option-b-motion.png)）:
  1. 読み始め: 最初の画面の大きな甲羅は、HEAD の 1 枚だけ黄で、ほかは暗い。
  2. 各節が画面に入ると（`animation-timeline: view()`、範囲 `entry 20% cover 40%`）、対応する甲板の `fill` が暗い灰から生成りへ 0.4 秒で変わる。大きな甲羅はスマートフォンでは画面右上に小さく固定（`position: sticky`、48px）して、進み具合を示す。
  3. 最後の節で 7 枚すべてが灯り、アイコンと同じ姿になる。
  - 動かすのは SVG の `fill` と、固定した甲羅の `opacity` だけ。WebGL・canvas・JavaScript のアニメーションの部品は使わない。
  - `prefers-reduced-motion: reduce` では、最初から 7 枚すべて灯った完成形を表示し、節点の小さな甲羅（どの節がどの甲板か）だけで対応を示す。
- **長所**: アイコンの意味（甲板＝コミット、黄＝HEAD）と製品の領分（Git の履歴）を、サイトの構造そのもので説明できる。3 案でいちばん「この製品のためだけのサイト」になる。暗い地は、Log・差分のダーク表示の画面と並べても浮かない。持ち主の仕事（映像・音・コード）にも通じる「時間軸で見せる」設計。
- **弱点**: 「上が新しい」という順序は Git を知らない人には説明が要る（最初の画面の注記で補う）。動きに頼る部分があり、Safari 26 未満では完成形の静止画になる（意味は節点で伝わるが、楽しさは減る）。暗い地なので、明るい表示（明暗の切り替え）を別に作る必要がある。
- **実装の難しさ**: 中。甲羅は 1 つの SVG（`<symbol>`）を節ごとに `<use>` で使い、灯す甲板を CSS の変数で指定する（見本と同じ作り）。スクロール連動の範囲の調整を、実機の Safari で確かめる必要がある。

### 3.3 案 C「状態の図鑑」
![案 C](option-c-desktop.png)

- **考え方**: 表紙は縦書きの明朝体「Finder に、Git の印を。」（「印」だけ黄の面）。本文は図鑑の体裁で、第一節「状態の図鑑」に 6 種のバッジを標本として並べる（番号＝強さの順、意味、親フォルダへの伝わり方。どれも docs/DESIGN.md 4.1 の事実）。Finder の実際の画面は「採集地」として、どのファイルにどの印が付いているかを文で添える。第二節は Commit の画面の「つくり」（番号付きの凡例）、第三節は「操作の目録」、第四節は「動く環境」と ※ の注記、最後に「奥付」。
- **配色**: 紙の白 `#F6F3EA` に墨。色はバッジの 6 色と、表紙の黄 1 か所だけ。線は 1px の罫線。
- **動き**: 使わない（印刷物のように止まっている）。言語の切り替えだけ、ページ間の View Transitions（同じ場所の要素がそのまま入れ替わる）を使う。対応していないブラウザでは普通のページ移動になるだけ。
- **長所**: 3 案でいちばん軽く、いちばん読みやすい。バッジの意味という「使う人がいちばん知りたい事実」が主役。縦書きと明朝体は日本語のサイトでしかできない表現で、英語の切り替え時は横組みの別の表紙にする。
- **弱点**: 製品の「Git らしさ」「道具らしさ」は A・B より弱い（静かで上品な分、印象に残りにくい）。縦書きの表紙は、英語の切り替えでレイアウトを別に作る必要がある。明朝体は Windows・Android では端末により字形が変わる（日本語の Web フォントを読み込まない方針のため。5.3）。
- **実装の難しさ**: 低。動きが無く、縦書きは `writing-mode: vertical-rl`（主要なブラウザで長く対応済み）。

### 3.4 おすすめ: **B 甲板の履歴**
- 持ち主の注文「今のはやりより少し先」に、3 案でいちばんまっすぐ答える。2026 年の流れ（飾りの動きから、意味を説明する動きへ）の先として、**動きがすべてデータ（甲板＝コミット）に対応する**という一貫した決まりを持っている。
- アイコン S2 で決めた意味を、そのままサイトの構造にできる。アイコン・Finder のバッジ（六角形）・サイトが一つの言葉で話す。
- 動きは CSS だけで、Safari 26 以降は滑らか、それより前と「動きを減らす」設定では完成形の静止画になり、内容は欠けない。
- 読みやすさを最優先するなら C、使い方の伝わりやすさを最優先するなら A。A の「メニューの文言をそのまま見せる」部分（B の `menu` の節）と、C の「標本の表」（B の `badge` の節）は、B の中に取り込める。

### 3.5 見本を画像で確かめて直したこと
Playwright（Chromium 158）で、スマートフォン幅 390px の全体とパソコン幅 1440px の最初の画面を deviceScaleFactor 2 で撮り、目で見て次を直した。
1. B: 甲羅の SVG を `<symbol>` と `<use>` で使い回したら、甲羅の右上の 4 分の 1 しか出なかった（`<use>` に位置と大きさを渡していなかった）→ `x`・`y`・`width`・`height` を指定した。C のバッジの六角形も同じ原因で欠けていたので同じく直した。
2. B: 甲板ごとの図形に地の色の線を付けて継ぎ目にしたが、隣の甲板の塗りに上書きされて継ぎ目が消えた → アイコンと同じ継ぎ目の線を、甲板の上に別に重ねた。
3. A・B: 見出しが「右ク / リック」「六角 / 形」「メッ / セージ」のように語の途中で折り返した → 文節ごとに折り返さない単位（`inline-block`）にした（本番は `word-break: auto-phrase` が Safari で使えないため、文言のデータに区切りを持たせる。5.3）。
4. A・B: 3. の直しで「そこが」と「Git」の間の空きが消えて「そこがGit」とくっついた → 日本語と英字の境目では区切りを入れないようにした。
5. A: 等幅フォントの合字で、メニューの `->` が矢印 1 文字に変わり、実物の文言と違って見えた → 合字を切った（`font-variant-ligatures: none`）。
6. A: パソコン幅で大見出しが「Finder で右ク / リック。」と 3 行に割れた → 文字の大きさの上限を下げ、文節で区切った。
7. A・B・C: Commit の画面のスクリーンショットが、スマートフォン幅では小さすぎて読めなかった → スマートフォンでは左上（ファイルの一覧と差分の始まり）を切り出した絵を出し、広い画面では全体を出す（`<picture>`）。
8. C: パソコン幅で縦書きの表紙が右端に寄りすぎて、真ん中が大きく空いた → 表紙の列の中央に置いた。
9. A の動きの見本: ハイライトが移る途中で撮ってしまい、項目の文字が墨に埋もれていた → 動きが終わってから撮った。
10. 「Repo-browser」が行末でハイフンの位置で割れた → 割れない単位にした。
- 日本語はどの画像でも Noto Sans CJK JP ／ Noto Serif CJK JP で表示され、□ になっていないことを確かめた。横にはみ出す（横スクロールが出る）箇所は、3 案とも 390px で無いことを、撮影のスクリプトで `scrollWidth` を測って確かめた。
- 3 案が似ていないかを見比べた（[`options.png`](options.png)）: 主役の色（黄の面・墨の地・紙の白）、文字（等幅とゴシック・ゴシックの太字・明朝の縦書き）、構造（メニュー・履歴の線・図鑑の格子）がそれぞれ違うことを確かめた。

---

## 4. 実際の画面の絵（スクリーンショット）

### 4.1 取れたもの
- GitHub Actions の「画面一覧」の成果物（PR #65 の実行 46321243887、成果物 `gallery`、id 15335465351、11.6MB）は `gh api` で取得できた。中身は 62 画面 × ライト・ダークの 124 枚の PNG と `index.html`・`uitest.log`。スクラッチパッドの新しい空のフォルダに展開し、PNG であることを確かめてから見た。
- **問題: ほぼすべての画像の中央に、macOS のシステムの確認窓「Allow "Terrapin" to find devices on local networks?」が重なっている**（ローカルネットワークの利用許可。中央の約 260×250px を隠す）。重なっていないのは `request-pull`（ライト・ダーク）だけ。このままではサイトに使えない。
- そこで見本では、次の本物の画像だけを使った（描いた画面は 1 枚も無い）。
  | 見本の画像 `mockups/img/` | 元 |
  |---|---|
  | `finder-badges.png` | `docs/design/phase2-ci-badges.png`（CI で撮った Finder のバッジ）からファイルの並びを切り出し |
  | `commit-light.png`・`commit-light-crop.png` | `docs/design/phase3-ci-commit.png`（CI で撮った Commit の画面）から窓と、その左上を切り出し |
  | `log-graph-dark.png` | 成果物の `log--dark.png` の左側（確認窓が重なっていない部分）を切り出し（B で使用） |
- 確認窓が重なっていない成果物の画像は `request-pull--dark.png`・`request-pull--light.png` だけで、ほかに使えるのは `merge-editor--*.png` の下半分など、窓の外を切り出せる部分に限られる。
- 成果物の画像は 1 倍（例: Commit は 976×658）で、高精細の画面では少しにじむ。

### 4.2 実装の前に必要なこと（製品側。今回は触っていない）
1. 画面一覧のジョブで、ローカルネットワークの確認窓が出ないようにする（または出た窓を閉じてから撮る）。なぜアプリがローカルネットワークの利用を求めるのかを先に調べる（**未確認**。Daemon の画面など、ローカルの通信を使う部分が起点かもしれない。README の「通信について」と食い違わないかも確かめる）。
2. サイト用に 2 倍（Retina）で撮る。
3. 撮った画像を `site/public/screens/` に入れる手順（手で選んで入れる。毎回の自動の差し替えはしない。画面が変わったら選び直す）。

---

## 5. 技術選定

### 5.1 候補の比較
バージョンは 2026-11-30 に npm の公式の登録簿で確かめた最新の安定したバージョン（`latest` の印。beta・rc・alpha は除外）。

| | **Astro（おすすめ）** | Eleventy | 手書きの HTML（ビルドなし） |
|---|---|---|---|
| バージョン | **7.4.13**（2026-11-18） | 3.1.8（2026-11-03） | ― |
| 根拠 | https://www.npmjs.com/package/astro ／ https://github.com/withastro/astro/releases | https://www.npmjs.com/package/@11ty/eleventy ／ https://github.com/11ty/eleventy/releases | ― |
| 軽さ（表示） | ◎ 出力は静的な HTML と CSS。JavaScript は書いた分だけ | ◎ 同じ | ◎ 同じ |
| 配布サイズ | ◎ 画像の最適化（`astro:assets`）が標準 | ○ 画像は別の部品が要る | △ 画像の最適化は手作業 |
| 作りやすさ | ◎ 部品（`.astro`）と、文言データの型チェック（content collections）。多言語の URL（i18n routing）が標準 | ○ テンプレートの言語を選ぶ自由がある分、決めごとが増える | △ 2 言語・同じ部品の繰り返しを手で保つのがつらい |
| 対応 OS（作る側） | Linux・macOS・Windows。Node.js 22.23.4 以上（`npm view astro engines` で確認） | Linux・macOS・Windows。Node.js 18 以上 | どこでも |
| 将来性 | ○ 利用が多く、GitHub Pages への公開手順が公式の文書にある | ○ 長く続いている | ◎ 依存が無い |
| AI での書きやすさ | ◎ 情報が多く、型があるので間違いに気づきやすい | ○ | ○ 単純だが、繰り返しの手直しで崩れやすい |

### 5.2 結論: Astro 7.4.13
- 表示中心のサイトで、出力は静的な HTML・CSS。動く部分（言語・明暗の切り替え、B のスクロール連動）は CSS と数十行の素の JavaScript だけで足り、UI の部品の仕組み（React など）は入れない。
- 日本語と英語の 2 つのページを、同じ部品と別々の文言データから作れる（5.5）。
- 公開の手順が Astro の公式の文書にあり（6 章）、GitHub の公式の手順と合う。
- 使う Node.js は 24 系（Astro の公式の GitHub Actions の既定が 24。6 章の出典）。

### 5.3 文字（Web フォント）
- **日本語の Web フォントは読み込まない**。iPhone・iPad・Mac には ヒラギノ角ゴシック・ヒラギノ明朝 が入っているので、読み込みは 0 バイト。ほかの端末は Noto Sans／Serif CJK JP・游ゴシック・游明朝に落ちる（`font-family` の並び）。理由: 日本語のフォントは 1 書体で数 MB あり、分割して読んでもスマートフォンで重くなる。
- 英字の等幅（A・B の見出しとメニューの文言）は、SIL Open Font License の可変フォントを 1 つ、英数字と記号だけに絞って（`unicode-range`）自前で配る。目安 30〜40KB（woff2）。`font-display: swap`。可変フォント（`font-variation-settings`）は Safari 11 以降で対応（MDN の互換性データ 8.1.11 で確認。https://developer.mozilla.org/en-US/docs/Web/CSS/font-variation-settings ）。
- 日本語の文字組み:
  - 行間は本文 1.85〜1.95、見出し 1.3〜1.45。`line-break: strict`（行頭の小さい「ゃ」「ー」や約物を禁則）。
  - 見出しの約物は `font-feature-settings: "palt"` で詰める（本文は詰めない）。
  - 日本語と英数字の間の空き: 文言には半角の空白を入れて書く（README と同じ書き方）。`text-autospace` は Safari 18.4 以降で対応するが、文言の空白と二重にならないよう `normal` のままにし、空白の無い文言だけに効かせる。
  - `text-wrap: pretty`（最後の行に 1〜2 文字だけ残るのを避ける）は Safari 26 以降。未対応のブラウザでは普通の折り返しになるだけ。
  - 見出しの折り返し: `word-break: auto-phrase`（文節で折り返す）は Chrome だけで、Safari は開発中のプレビュー（Technology Preview）にだけ入っている（MDN の互換性データで `safari: preview`）。そのため**見出しの文言データに区切り（文節）を持たせ**、部品で `<span>` に分けて出す（見本と同じ。3.5 の 3・4）。
  - `text-spacing-trim`（約物の詰めの自動化）は Safari で未対応。使わない。
  - `hanging-punctuation`（行末の句読点のぶら下げ）は Safari 26.5 以降・Chrome 未対応。C の本文だけに付け、効かなくても崩れない。

### 5.4 使う CSS・API と、iOS の Safari での対応（確認した資料）
2026-11-30 に、MDN のブラウザ互換性データ（`@mdn/browser-compat-data` 8.1.11、MDN の各ページの「ブラウザーの互換性」の元データ）と WebKit のブログで確かめた。

| 機能 | 使う案 | iOS の Safari | 根拠 | 未対応のときの見せ方 |
|---|---|---|---|---|
| スクロール連動アニメーション（`animation-timeline: view()` / `scroll()`） | A・B | 26 以降 | https://developer.mozilla.org/en-US/docs/Web/CSS/animation-timeline （Baseline 2026）、https://webkit.org/blog/17333/webkit-features-in-safari-26-0/ | `@supports (animation-timeline: view())` の中だけに書く。未対応では A はハイライト固定・サブメニューは開いたまま、B は完成形の甲羅 |
| ページ間の View Transitions（`@view-transition`） | C（言語の切り替え） | 18.2 以降 | https://caniuse.com/cross-document-view-transitions | 普通のページ移動 |
| `prefers-reduced-motion` | 全案 | 10.3 以降 | https://developer.mozilla.org/en-US/docs/Web/CSS/@media/prefers-reduced-motion | ― |
| `light-dark()` と `color-scheme` | 全案（明暗） | 17.5 以降 | https://developer.mozilla.org/en-US/docs/Web/CSS/color_value/light-dark | 17.5 未満は `@media (prefers-color-scheme)` で同じ値を書く |
| `text-wrap: pretty` | 全案 | 26 以降 | https://webkit.org/blog/17333/webkit-features-in-safari-26-0/ | 普通の折り返し |
| `text-autospace` | 全案 | 18.4 以降 | https://developer.mozilla.org/en-US/docs/Web/CSS/text-autospace | 文言の半角空白で足りる |
| `writing-mode: vertical-rl` | C | 対応済み（長く使われている） | https://developer.mozilla.org/en-US/docs/Web/CSS/writing-mode | ― |
| WebGL ／ WebGPU | **使わない** | WebGPU は 26 以降 | https://webkit.org/blog/17333/webkit-features-in-safari-26-0/ | 3D の飾りは「意味のない 3D の塊」になりやすく、スマートフォンで電池も食うため使わない |

### 5.5 状態管理
| 状態 | 持ち方 | 決まり |
|---|---|---|
| 言語 | **URL**（`/Terrapin/` が日本語、`/Terrapin/en/` が英語）。Astro の i18n routing | 切り替えはリンク。最初の訪問で端末の言語を見て自動で飛ばすことはしない（検索や共有の URL が揺れないように）。`<html lang>` と `hreflang` を付ける |
| 明暗 | 既定は端末の設定（`color-scheme: light dark`）。切り替えのボタンで「自動 / 明 / 暗」 | 選んだ値は `localStorage` に 1 つだけ保存（Cookie は使わない）。`<head>` の先頭の数行の JavaScript で、描画の前に `data-theme` を付ける（ちらつき防止）。JavaScript が無くても端末の設定どおりに表示される |
| 動き | 端末の「視差効果を減らす」（`prefers-reduced-motion`） | サイト独自の切り替えは作らない |

### 5.6 データ構造（文言とリリース情報）
```
site/src/content/
  copy/ja.yaml        # 文言（日本語）。節ごとのキー
  copy/en.yaml        # 文言（英語）。キーは ja と同じ。足りないキーはビルドを失敗させる
  release.json        # 公開の状態
```
- 見出しは文節の配列で持つ（例: `title: ["甲板の 1 枚が、", "コミット 1 つ。"]`）。部品が 1 つずつ折り返さない単位で出す（5.3）。
- バッジの 6 種（名前・BadgeID・色・意味・親フォルダへの伝わり方）は 1 つの表（`badges.yaml`）にまとめ、A・B・C のどれでも同じデータを使う。色は `Theme.swift` と同じ値。
- `release.json` の例（今の状態）:
  ```json
  { "version": "0.1.0", "status": "unreleased", "downloadUrl": null, "releaseNotesUrl": null, "minimumOS": "14.0", "verifiedOS": ["26.7.2", "15.8.2"] }
  ```
  `status` が `unreleased` の間は、ダウンロードの欄は「準備中」の表示だけ（リンクを作らない）。公開したら手で `released` と dmg の URL に書き換える（公開と同じプルリクエストで）。ビルド時に GitHub の API を読むことはしない（ビルドが外部の通信に左右されないように）。
- 動く環境と未確認のことは、`README.md`・`CHANGELOG.md` と食い違わないよう、実装時に `CHANGELOG.md` の「既知の制限」から手で写す（自動で読み込むと、利用者向けでない文まで出るため）。

### 5.7 部品の分割（B を採った場合。A・C も同じ分け方で、中身だけ違う）
| 部品 | 役割 |
|---|---|
| `BaseLayout.astro` | `<head>`（題名・説明・OGP・`hreflang`・明暗の初期化）、ヘッダー（アイコン・言語・明暗）、フッター |
| `Shell.astro` | 甲羅の SVG（`<symbol>` を 1 回だけ出す）と、灯す甲板を指定して使う `<use>` |
| `Hero.astro` | 最初の画面（HEAD の行、見出し、説明、「準備中」、ソースへのリンク） |
| `LogEntry.astro` | 1 節＝1 コミット（節点の甲羅・件名・見出し・本文のスロット） |
| `BadgeList.astro` | バッジ 6 種（`badges.yaml` から） |
| `MenuList.astro` | 右クリックの項目（文言は製品と同じ） |
| `Screenshot.astro` | 実際の画面（スマートフォン用の切り出しと全体、`alt`、撮影元の注記） |
| `EnvTable.astro` | 動く環境と未確認のこと |
| `ThemeToggle.astro` | 明暗の切り替え（素の JavaScript 20 行ほど） |

### 5.8 画面構成（上から順。B の場合）
1. ヘッダー: アイコン（`docs/design/icons/final/app-64.png` と同じ絵）、名前、言語、明暗。
2. HEAD: `HEAD → main 0.1.0`、見出し、説明文、「ダウンロード — 準備中」、ソースコード、読み方の注記。大きな甲羅（HEAD だけ黄）。
3. `badge`: バッジ 6 種と、Finder の実際の画面。
4. `menu`: 右クリックの項目（実物の文言）。
5. `commit`: Commit の実際の画面（スマートフォンでは切り出し）。
6. `log`: Log の実際の画面（左側）と、できること 4 分類。
7. `env`: 動く環境、まだ確かめていないこと。
8. `first`: ライセンス、由来（TortoiseGit とは無関係）、通信について。
9. フッター: ライセンス・GitHub・変更履歴。

A は「メニュー → バッジ → Commit → すべての操作 → 動く環境」、C は「表紙 → 状態の図鑑 → Commit のつくり → 操作の目録 → 動く環境 → 奥付」（見本の順）。

### 5.9 フォルダ構成
```
site/                      # 紹介サイトの Astro のプロジェクト（実装時に作る）
  package.json, package-lock.json, astro.config.mjs
  src/pages/index.astro, src/pages/en/index.astro
  src/components/…, src/content/…
  public/screens/…         # 実際の画面（4.2 で選んだもの）
docs/site/                 # 設計と案（この文書・見本の HTML と画像）
.github/workflows/pages.yml  # 公開のワークフロー（実装時に作る）
```
- アプリのビルド・テスト（`.github/workflows/ci.yml`）を遅くしないために:
  - `pages.yml` は `paths: ['site/**', '.github/workflows/pages.yml']` の変更と手動の実行だけで動かす。実行機は `ubuntu-latest`（Mac の実行機の順番待ちに加わらない）。
  - 今の `ci.yml` は、すべてのプルリクエストと main への push で Mac の実行機を使う（`paths` の絞り込みが無い）。サイトだけの変更でもアプリのテストが走るので、実装時に `ci.yml` へ `paths-ignore: ['site/**', 'docs/**']` を足すことを提案する。**注意**: ブランチの保護で ci.yml のジョブを「必須」にしている場合、走らなかったジョブが「待ち」のままになり合流できなくなることがある（GitHub の仕様）。その場合は、必須のジョブを変えずにジョブの中で変更の場所を見て早く終える形にする。どちらにするかは実装時に設定を見て決める（**未確認**: 今のブランチの保護の設定）。
  - `site/` は XcodeGen（`project.yml`）の対象外なので、アプリのプロジェクトには入らない。

---

## 6. 公開の方法（GitHub Pages、GitHub Actions から公開）

### 6.1 公式の手順（2026-11-30 に確認）
- GitHub Docs「Configuring a publishing source for your GitHub Pages site」 https://docs.github.com/en/pages/getting-started-with-github-pages/configuring-a-publishing-source-for-your-github-pages-site
  - 「Settings」→ 左の「Code, planning, and automation」の下の「Pages」→「Build and deployment」の「Source」で **GitHub Actions** を選ぶ。
- Astro Docs「Deploy your Astro Site to GitHub Pages」 https://docs.astro.build/en/guides/deploy/github/
  - `astro.config.mjs` に `site: 'https://kajisho5.github.io'` と `base: '/Terrapin'`（リポジトリ名。サイト内のリンクは `base` を前に付ける）。
  - ワークフローの例: `actions/checkout@v7` → `withastro/action@v6`（依存の導入とビルド。`path: ./site` でサブフォルダを指定できる。Node.js の既定は 24）→ 別のジョブで `actions/deploy-pages@v5`（`environment: github-pages`）。権限は `contents: read`・`pages: write`・`id-token: write`。ロックファイルをコミットする。
  - **未確認**: 各アクションのタグの一覧を GitHub で直接見ること（このセッションでは対象外のリポジトリの API が使えなかった）。実装時に、使うタグが存在することを確かめてから書く。
- GitHub Docs「GitHub Pages limits」 https://docs.github.com/en/pages/getting-started-with-github-pages/github-pages-limits
  - 公開するサイトは 1GB まで。公開の処理は 10 分で時間切れ。帯域の目安は月 100GB。

### 6.2 持ち主が 1 回だけ押す設定
1. https://github.com/kajisho5/Terrapin/settings/pages を開く。
2. 「Build and deployment」の「Source」のプルダウンで **「GitHub Actions」** を選ぶ（保存のボタンは無く、選んだ時点で決まる）。
3. 以後は `site/` の変更が main に入るたびに、`pages.yml` が公開する。URL は https://kajisho5.github.io/Terrapin/ （独自ドメインは使わない）。

この設定は、実装のプルリクエストが合流する前後どちらでもよいが、設定する前に `pages.yml` が動くと公開の手順で失敗する。

---

## 7. 表示の速さと使いやすさの目標

| 項目 | 目標 |
|---|---|
| 最初の画面の重さ | HTML・CSS・JavaScript 合わせて 60KB 以下（圧縮後）。フォント 40KB 以下。最初の画面に出る画像 150KB 以下。合計 250KB 以下 |
| ページ全体 | 1MB 以下（スクリーンショットは画面に近づいてから読む `loading="lazy"`、AVIF か WebP、幅ごとに `srcset`） |
| JavaScript | 明暗の切り替えだけ（約 1KB）。動きは CSS だけ。外部のスクリプトは 0 |
| 速さ | 4G 相当のスマートフォンで、最大の要素が表示されるまで 2.0 秒以内（目安は Lighthouse のモバイルで 95 点以上。CI では測らず、実装時と公開前に 1 回ずつ測る） |
| 明暗 | 3 案とも明と暗の両方を作る（A は暗のとき黄の面を墨にして文字を黄、B は明のとき地を生成りに、C は暗のとき地を墨に） |
| 色の対比 | 本文 4.5:1 以上、大きな見出し 3:1 以上（WCAG 2.2 AA）。黄 `#F7CB46` は白地の文字には使わない（対比が足りない。面か、墨の地の上だけ） |
| キーボード | すべてのリンクとボタンを Tab で順に移れる。フォーカスの枠を消さない（墨と黄の 2 色の枠）。最初に「本文へ移る」リンク。A のメニューは普通のリンクの並びで、矢印キーの独自操作は作らない |
| 画像の説明 | 実際の画面には何が写っているかの `alt`。飾りの SVG は `aria-hidden` |
| 動き | `prefers-reduced-motion` で止まる。動かすのは `transform`・`opacity`・SVG の `fill` だけ（再レイアウトを起こさない）。画面が揺れる・拡大する動きは使わない |
| 禁止 | カーソルに `mix-blend-mode: difference` を使う演出、スクロールを乗っ取る演出（スクロールの速さを変える・止める） |

---

## 8. まだ決めていないこと・未確認のこと
- 3 案のどれにするか（持ち主が決める）。
- 4.2 の、画面一覧のスクリーンショットに重なるローカルネットワークの確認窓（製品側か CI 側の対応が要る）。
- iOS の Safari での、スクロール連動アニメーションの見え方と速さ（実機で確かめる。手元にも CI にも iPhone は無いので、持ち主の iPhone で公開前のプレビューを見てもらう）。
- `ci.yml` に `paths-ignore` を足してよいか（ブランチの保護の設定による。5.9）。
- 英語の文言（実装時に日本語から作り、持ち主が確かめる）。
- 6.1 の各アクションのタグの実在（実装時に確かめる）。

## 9. 見本の作り方
見本は `docs/site/mockups/option-*.html`（外部の読み込み無し。画像は `mockups/img/` と `docs/design/icons/final/app-64.png`）。画像は Playwright（`require('playwright')` の `chromium.launch()`）で撮った。手順:
1. 各案を 390×844（全体）と 1440×900（最初の画面）で、deviceScaleFactor 2 で撮る。撮るときに `document.documentElement.scrollWidth` を測り、横にはみ出していないことを確かめる。
2. A はメニューのハイライトの位置（`--hl`）を、B は灯す甲板の数（`option-b.html?lit=1|4|7`）を変えて、動きの瞬間を撮る。
3. 比較用の 1 枚と動きの画像は、撮った画像を並べた HTML をもう一度撮って作る。
