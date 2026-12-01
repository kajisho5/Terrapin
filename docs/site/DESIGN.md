# Terrapin 紹介サイト 詳細設計書（GitHub Pages）

更新日: 2026-11-30 ／ 状態: **統合案 D（3.6）を持ち主が承認し、`site/` に実装した**（10 章。公開は持ち主が Pages の設定を押してから）。

実装の確認用の画像: [`built/overview.png`](built/overview.png)（パソコン幅とスマートフォン幅の最初の画面・動きの 3 つの瞬間・明るい表示・日本語）

今回の見直し（2026-11-30、3 回目）: 3 案を見た持ち主の「デザインは A に B の案にしてみたらどうかしら」を受けて、A を土台に B の動きを取り入れた **統合案 D** を作った（3.6）。A・B・C の記録はそのまま残す。
- 案 D を 1 枚で: [`option-d-overview.png`](option-d-overview.png)（パソコン幅の最初の画面・スマートフォン幅・動きの 3 つの瞬間・明るい表示）
- 案 D のページ全体: [`option-d-desktop.png`](option-d-desktop.png)（パソコン幅 1440px・英語）／ [`option-d.png`](option-d.png)（スマートフォン幅 390px・英語）。どちらも deviceScaleFactor 2 のまま、縦が 7800px を超えないよう **ページを上下 2 つに分けて横に並べた**（左が上半分、右が下半分）
- 案 D の最初の画面（日本語）: [`option-d-desktop-ja.png`](option-d-desktop-ja.png) ／ [`option-d-ja.png`](option-d-ja.png)
- 案 D の動き: [`option-d-motion.png`](option-d-motion.png)（上がパソコン幅、下がスマートフォン幅。読み始め・途中・読み終わり）
- 案 D の明るい表示: [`option-d-light.png`](option-d-light.png)
- 見本の HTML: [`mockups/option-d.html`](mockups/option-d.html)（`?lang=ja` で日本語、`?theme=light|dark` で明暗を固定、`?still=1` で動きの無い表示）
- 見本の画像の撮り方: [`capture-option-d.mjs`](capture-option-d.mjs)（`node docs/site/capture-option-d.mjs` で 7 枚を撮り直す。上部とフッターは確定したロゴ L2）

前回の見直し（2026-11-30、2 回目）: 持ち主の指摘 3 つに合わせて、3 案の見本と画像と、この文書を作り直した。
1. Mac の操作の呼び方（Apple の呼び方にそろえる。1.4）
2. 既定の言語を英語にする（1.5、5.5）
3. パソコン幅もページ全体を設計する（3 章の各案、5.8）

- 3 案の見比べ: [`options.png`](options.png)（各案ごとに、上がパソコン幅 1440px の最初の画面・英語、下がスマートフォン幅 390px の最初の画面の英語と日本語）
- 案ごとのページ全体（パソコン幅 1440px・英語）: [`option-a-desktop.png`](option-a-desktop.png) ／ [`option-b-desktop.png`](option-b-desktop.png) ／ [`option-c-desktop.png`](option-c-desktop.png)
- 案ごとのページ全体（スマートフォン幅 390px・英語）: [`option-a.png`](option-a.png) ／ [`option-b.png`](option-b.png) ／ [`option-c.png`](option-c.png)
- 案ごとの最初の画面（パソコン幅・英語）: [`option-a-desktop-top.png`](option-a-desktop-top.png) ／ [`option-b-desktop-top.png`](option-b-desktop-top.png) ／ [`option-c-desktop-top.png`](option-c-desktop-top.png)
- 案ごとの最初の画面（スマートフォン幅・日本語）: [`option-a-ja.png`](option-a-ja.png) ／ [`option-b-ja.png`](option-b-ja.png) ／ [`option-c-ja.png`](option-c-ja.png)
- 動きの代表的な瞬間（パソコン幅）: [`option-a-motion.png`](option-a-motion.png) ／ [`option-b-motion.png`](option-b-motion.png)（C は動きを使わない）
- 見本の HTML: [`mockups/`](mockups/)（`option-a.html` など。ブラウザでそのまま開ける。既定は英語で、`?lang=ja` を付けると日本語。画像は `mockups/img/`）

この文書の書き方は `docs/DESIGN.md` に合わせる。確かめたことは出典の URL を付け、確かめていないことは **未確認** と書く。

---

## 1. 要件

### 1.1 誰が、何のために見るか
| 見る人 | 知りたいこと |
|---|---|
| Mac で Git を使う開発者（Finder から操作したい人、Windows で TortoiseGit を使っていた人）。**主に英語で読む** | 何ができるか、どんな見た目か、自分の Mac で動くか、いつ使えるか |
| リポジトリを見に来た人（GitHub から） | 製品の全体像を 1 ページで。ソースと変更履歴への道 |
| 持ち主（スマートフォンとパソコンの両方で確認する。日本語で読む） | 製品の顔として恥ずかしくないか。事実と違うことが書かれていないか |

### 1.2 載せる内容（すべて事実。出典は README.md・README.en.md・CHANGELOG.md・docs/DESIGN.md）
1. 製品名と一言（Finder から使う Mac の Git クライアント）、説明文（README の冒頭と同じ内容）。
2. 公開の状態: 最初のバージョン 0.1.0 は**未公開**。ダウンロードは「**coming soon** ／ 準備中」（押せない表示。リンクにしない）。対応は macOS 14 以降。
3. Finder のバッジ 6 種（競合・変更・追加・未追跡・無視・変更なし）。色は `App/Sources/UI/Theme.swift` の値と同じ。親フォルダへの伝わり方（docs/DESIGN.md 4.1）。
4. ショートカットメニューの項目（docs/DESIGN.md 7.1 の文言のまま。項目名は製品でも英語）。
5. できること 4 分類（README の「できること」の表と同じ）。
6. 実際の画面（4 章の撮影の仕組みから取る。描いた偽の画面は載せない）。
7. 動く環境: 対応の下限は macOS 14。確認済みは macOS 26.7.2 と 15.8.2（GitHub Actions の実行機）。**macOS 14 は未確認**。Git が必要。
8. まだ確かめていないこと（CHANGELOG の「既知の制限」から利用者に関係するもの）。
9. 通信について（新しいバージョンの確認だけ、1 日 1 回まで、止められる）。
10. ライセンス Apache-2.0、ソースコード（GitHub）、変更履歴への道。TortoiseGit とは無関係であること。
11. 言語の切り替え（English ／ 日本語。既定は English）。
12. **アプリの画面の言葉**: 今は日本語だけで、英語の画面は準備中（項目名は英語）。英語の読者が入れてから驚かないよう、各案に 1 か所、正直に書く（A は Commit の節の注記、B は commit の節の注記、C は II の節の凡例の下）。`App/Resources/Info.plist` の `CFBundleDevelopmentRegion` が `ja` で、画面の文言が日本語であることは確かめた。英語の画面を作る予定の時期は決まっていないので、日付は書かない。
    - **案 D では書き方を変える**: アプリの画面はいま英語化の作業中で、日本語の Mac では日本語、それ以外では英語で出るようにする予定。案 D の見本は最初の画面に "English and Japanese interface"（日本語は「アプリの画面は英語と日本語に対応します。」）と書き、A・B・C にあった「今は日本語だけ」の注記を外した。**これは 0.1.0 の公開までに英語化が入ることを前提にした書き方**で、英語化が 0.1.0 に間に合わなければ、この 1 行を前の注記に戻す（`release.json` の `uiLanguages` で切り替える。5.6）。画面の絵は今は日本語の画面なので、英語のページでは絵の説明に "captured with the Japanese interface" と添える。英語の画面ができたら、英語のページの絵は英語の画面で撮り直す（4.2）。

### 1.3 載せないもの
- 星の数、ダウンロード数、利用者の声、推薦の言葉、「〇〇社も採用」の類（無いものは作らない）。
- 公開日の予告、価格、ロードマップ（決まっていない）。
- 動いていない機能の約束（例: 自動アップデート。CHANGELOG のとおり無い）。
- アクセス解析・広告・外部の埋め込み（製品の「自分から通信しない」方針に合わせ、サイトも外部へ送らない。Cookie も使わない）。
- 偽の画面や、作った数字のグラフ。
- 実在の人名・社名（見本の文の例は sample-shop、feature/payment など架空のもの）。

### 1.4 Mac の操作の呼び方（ショートカットメニュー）
Mac の操作は Apple の呼び方にそろえる。Apple の Mac ユーザガイド（https://support.apple.com/guide/mac-help/right-click-mh35853/mac ）は "On your Mac, a right-click is called a secondary click or Control-click." とし、開くメニューを "shortcut menu" と呼ぶ。日本語のページ（https://support.apple.com/ja-jp/guide/mac-help/mh35853/mac ）は「副ボタンのクリックまたは Control を押しながらクリック」「ショートカットメニュー」。Apple Style Guide（https://support.apple.com/guide/applestyleguide/r-apsgccfa0219/web ）は right-click を "For Windows only" とし、"For Mac, use Control-click instead." と書く。そこでサイトでは、英語は **Control-click** と **shortcut menu**、日本語は **Control キーを押しながらクリック** と **ショートカットメニュー** に統一する。操作の説明は本文に置き、見出しには操作の名前を入れない（"Control-click" は見出しにすると硬い）。見本・この文書・画像の説明には、Windows の呼び方を残していない（README.en.md など、`docs/site/` の外の文書は今回は触っていない。8 章）。

### 1.5 言語
- **既定は英語**。URL は英語が `https://kajisho5.github.io/Terrapin/`、日本語が `https://kajisho5.github.io/Terrapin/ja/`。言語の切り替えは "English / 日本語" の 2 つのリンク（いまの言語に `aria-current`）。各ページに `<html lang>` と、`hreflang="en"`・`hreflang="ja"`・`hreflang="x-default"`（英語のページを指す）の `<link rel="alternate">` を付ける。
- **ブラウザの言語が日本語でも、自動では `/ja/` へ移さない**（おすすめ）。代わりに、英語のページの一番上に 1 行の案内「このページは日本語でも読めます。日本語で読む →」を出す（`navigator.languages` に `ja` があるときだけ。閉じたら `localStorage` に 1 つだけ覚える。見本は `?hint=1` でも出る）。理由:
  1. GitHub Pages は静的な配信だけで、サーバーで `Accept-Language` を見て振り分けられない。移すなら JavaScript で読み込み後に移すことになり、英語の画面が一瞬出てから切り替わる。
  2. 共有された URL や検索の結果を開いた人が、送った人と違うページを見ることになる（英語のページを紹介したのに日本語が出る）。
  3. 日本語の環境でも英語で読みたい人（英語の文書に慣れた開発者）がいる。案内なら選べる。
  4. JavaScript が無くても困らない（案内が出ないだけ）。
- 英語の文は翻訳調にしない。事実だけを短く書き、宣伝の誇張（"blazing fast" の類）を使わない。日本語の文は英語から訳さず、同じ事実を日本語として書く（5.6）。
- 日本語の文は、推敲の手順「yomiyasu」（3.4.1）で整えた（9.2）。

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
| A メニューの目次（Menu as Contents） | 抽象的なヒーロー画像＋機能カードの格子（Bento） | **道具の UI をそのまま情報の構造にする**。ページの目次が Finder のショートカットメニューそのもの。飾りの代わりに、本物の項目名と操作の順序で語る |
| B 甲板の履歴（The Shell Log） | 意味のないスクロール演出・3D の塊・グラデーション | **データとして正しい動き**。甲羅の甲板 1 枚＝コミット 1 つ、黄の 1 枚＝HEAD というアイコンの意味を、読む順序（git log の新しい順）と動きで示す |
| C 状態の図鑑（A Field Guide to Status） | 磨かれた汎用の SaaS 風・手書き風の安易な「手作り感」 | **欧文の伝統的な文字組みの手仕事**。博物図鑑の扉と口絵、図の番号、欄外の注、巻末の索引、奥付。動かさず、印刷物のように止まっていることを長所にする |

3 案とも、アイコン S2 の色（墨 `#25262B` 系・生成り `#F2ECDF`・黄 `#F7CB46`）とバッジの六角形を土台にするが、**主役の色と書体が違う**（A は黄の面と太いサンセリフ、B は墨の地と等幅の見出し、C は紙の白とセリフ体 Charter）。

---

## 3. 3 案

共通: 切り替わる幅は **1024px**（これ未満はスマートフォンの組み、以上はパソコンの組み）。768〜1023px のタブレットの縦向きはスマートフォンの組みのまま、文の幅の上限（英語 約 34em、日本語 36em）で読みやすさを保つ（820px で崩れないことを撮って確かめた）。1600px 以上では、余白と段の幅だけを少し広げる。

### 3.1 案 A「メニューの目次」（Menu as Contents）
![案 A（パソコン幅・最初の画面）](option-a-desktop-top.png)

- **考え方**: Terrapin の入り口は、Finder でリポジトリの中を Control キーを押しながらクリックしたときのショートカットメニュー。最初の画面に、実物と同じ文言の項目（`Git Commit -> "main"...`・`Git Sync (Pull / Push)...`・`Diff`・`Terrapin ▸`）を大きな等幅の文字で置き、各項目がページ内の節へのリンクになる。**ページの節の順も、メニューの項目の順と同じ**にした（Commit → Sync → Diff → Terrapin ▸）。`Diff` の節はバッジ（Diff は変更のバッジが付いたファイルを選んだときに出る）、`Terrapin ▸` の節はすべての操作と動く環境。
- **見出し（英語）**: 候補を 5 つ比べた。
  | 候補 | 評価 |
  |---|---|
  | Git starts in Finder. | **採用**。4 語で製品の要点（Finder が入り口）を言い切る。メニューの説明は本文と、メニューの上の 1 行に回せる |
  | Finder is your front door to Git. | 比喩が 1 つ挟まり、少し長い |
  | Your Git menu is already in Finder. | メニューの話に寄りすぎ、バッジが抜ける |
  | Git, right where your files are. | "right" が Windows の操作の名前と紛らわしい |
  | Start every Git task in Finder. | 命令形で、宣伝の調子が強い |
  日本語は「Git は Finder から始まる。」。
- **パソコン幅の組み**（[全体](option-a-desktop.png)）: 最初の画面は黄の面を画面の幅いっぱいに敷き、左に大見出し（112px まで）と説明、右にショートカットメニューとサブメニューの中身。黄の面の下は **2 段**: 左の 300px の列に、同じショートカットメニューを小さく **固定した目次**（`position: sticky`）として置き、右の段に本文。画面の絵（Commit の画面）は本文の段の幅いっぱい（約 880px）に出し、Finder の画面も Diff の節で幅いっぱいにする。文の幅は 34em まで。
- **スマートフォン幅の組み**（[全体](option-a.png)）: 1 段。黄の面の中に見出し → 説明 → メニュー → サブメニュー。目次の列は出さない（最初の画面のメニューが目次を兼ねる）。
- **最大幅**: 内容は 1360px まで（1920px でも段が間延びしない。黄の面と区切りの線だけが画面の端まで届く）。
- **配色**: 最初の画面は黄 `#F7CB46` の面に墨の文字（対比 約 10:1）。本文は生成りの地。ハイライトは macOS の青ではなく墨。
- **書体**: 見出しと本文はシステムの書体（Apple の端末では SF Pro。読み込み 0 バイト）の 800 の太さで、字間を詰める（-0.035〜-0.045em）。メニューの項目は等幅の JetBrains Mono（5.3）。日本語の見出しは同じ太さで字間を詰めず、約物だけ `palt` で詰める。
- **動き**（[`option-a-motion.png`](option-a-motion.png)）: 読んでいる節の項目が、左の目次で墨に変わる（`animation-timeline: view()` で各節の入りを拾い、ハイライトを段階で動かす。動かすのは背景の位置だけ）。スマートフォンでは動かさない。`prefers-reduced-motion: reduce` では最初の項目に固定。
- **長所**: 最初の画面だけで、何の製品か（Finder から使う Git）と、どう使うか（メニュー）が伝わる。英語を既定にしたとき、見出しの強さが 3 案でいちばん素直に効く。文字だけで組むので軽い。
- **弱点**: 黄の面が強く、好みが分かれる。太いサンセリフの大見出しは 2024〜2026 年の製品サイトで多く使われた型で、黄の面とメニューの組みが無ければ量産型に寄る（メニューを主役から外さないこと）。`Git Sync` の節は文だけで、画面の絵が無い（Pull・Push の画面を 4.2 で撮れたら足す）。最初の画面と左の列に同じメニューが 2 回出る。
- **実装の難しさ**: 低〜中。動きは CSS だけで書ける。

### 3.2 案 B「甲板の履歴」（The Shell Log）
![案 B（パソコン幅・最初の画面）](option-b-desktop-top.png)

- **考え方**: アイコン S2 は「背に並ぶ甲板がコミットの列で、いちばん前の 1 枚が HEAD（黄）」。ページを `git log` と同じ向き（上が新しい）で組み、最初の画面が **HEAD → main 0.1.0**、下へ読むほど古いコミットへ下り、最後の節が `first`（はじまり: ライセンスと由来）。各節は 1 枚の甲板に対応する。
- **見出し（英語）**: "One plate, one commit. The yellow one is HEAD."（日本語は「甲板の 1 枚がコミット 1 つ。黄の 1 枚が HEAD。」）。製品の説明ではなくアイコンの説明なので、すぐ下の説明文が "Terrapin is a Git client for the Mac." で始まるようにした。
- **パソコン幅の組み**（[全体](option-b-desktop.png)）: **本文の段と、右の 300px の固定の列**。右の列には大きな甲羅と「N / 7 plates lit」、7 つの節の一覧（`git log --oneline` のような等幅の一覧）を固定し、読み進めると甲板が灯る。本文の段の左に履歴の線と、各節の節点の小さな甲羅。画面の絵は本文の段の幅いっぱい（約 840px）。最初の画面は画面の高さいっぱい（`min-height: 100vh`）。
- **スマートフォン幅の組み**（[全体](option-b.png)）: 1 段。最初の画面の上に大きな甲羅（幅 220px まで）。最初の画面を過ぎると、右上に 44px の甲羅を固定して進み具合を示す（最初の画面にいる間は隠す。大きな甲羅と重ならないように）。
- **最大幅**: 1320px（1600px 以上では 1440px）。右の列の幅を固定したまま本文の段だけが広がるので、1920px でも本文が狭くならない。
- **配色**: 墨の地 `#1C1D21`、生成りの文字、黄は HEAD の 1 か所と強調だけ。灯っていない甲板は `#3B3D45`。
- **書体**: 英語の見出しは等幅の JetBrains Mono の ExtraBold（コミットの件名のように読める。A のサンセリフ、C のセリフと分ける）。本文はシステムの書体。日本語の見出しは等幅に日本語の字形が無いので、システムのゴシックの太字。
- **動き**（[`option-b-motion.png`](option-b-motion.png)）: 各節が画面に入ると（`animation-timeline: view()`、範囲 `entry 20% cover 40%`）、対応する甲板の `fill` が暗い灰から生成りへ 0.4 秒で変わる。最後の節で 7 枚すべてが灯り、アイコンと同じ姿になる。動かすのは SVG の `fill` と、固定した甲羅の `opacity` だけ。`prefers-reduced-motion: reduce` では最初から 7 枚すべて灯った完成形。
- **長所**: アイコンの意味と製品の領分（Git の履歴）を、サイトの構造そのもので説明できる。3 案でいちばん「この製品のためだけのサイト」。
- **弱点**: 見出しがアイコンの説明で、英語の初めての読者には「何の製品か」が A より 1 拍遅れる。「上が新しい」という順序は Git を知らない人には説明が要る。暗い地なので、明るい表示を別に作る必要がある。パソコン幅の右の列は、甲羅が灯る動きが無い環境（Safari 26 未満）では止まった飾りに近くなる。
- **実装の難しさ**: 中。甲羅は 1 つの SVG（`<symbol>`）を節ごとに `<use>` で使い、灯す甲板を CSS の変数で指定する（見本と同じ作り）。

### 3.3 案 C「状態の図鑑」（A Field Guide to Status）
![案 C（パソコン幅・最初の画面）](option-c-desktop-top.png)

- **考え方**: 6 種のバッジを標本として並べる図鑑（紙の白、動きなし）はそのままに、表紙を**欧文の博物図鑑の組み方**で作り直した。前の見本の核だった縦書きの表紙は、英語では成り立たないため使わない。
  - 扉: 中央揃え、短い罫、叢書名のような 1 行（スモールキャップの TERRAPIN と斜体の説明）、題「A Field Guide to the Marks of Git」（Marks に黄の下線）、副題の斜体「as they appear in the macOS Finder」、刊記（Version 0.1.0 · not yet released · Apache License 2.0）。
  - 口絵: 「Plate I」として 6 種のバッジを Fig. 1〜6 の番号付きで並べる。
  - 本文: 節番号はローマ数字（I.〜IV.）。I は標本の表（No. 1〜6 は強さの順。意味、親フォルダへの伝わり方）、II は Commit の画面のつくり（番号付きの凡例）、III は**本の巻末の索引の組み方**で操作を A〜Z に並べ、分類を斜体で添える、IV は動く環境と脚注（*、†、‡、§）。最後に奥付（Colophon）。
- **見出し（英語）**: 題は「A Field Guide to the Marks of Git」。節は The Six Badges ／ Anatomy of the Commit Window ／ Index of Operations ／ Habitat。日本語は「Finder に付く Git の印の図鑑」「状態の図鑑」「Commit の画面のつくり」「操作の索引」「動く環境と、まだ確かめていないこと」。
- **日本語での縦書き**: **使わない**。日本語も英語と同じ横組みの扉にする。理由: (1) 表紙を 2 種類持つと、組みと確認が倍になる。(2) 前の見本では「Finder」「Git」が縦書きの中で横倒しになり、読みにくかった（縦中横にできるのは数文字まで）。(3) 図鑑の扉という考え方は横組みでも保てる。日本語の見出しは明朝（ヒラギノ明朝）にし、欧文は Charter のまま混ぜる。
- **パソコン幅の組み**（[全体](option-c-desktop.png)）: 最初の画面は**見開き**（左頁が口絵、右頁が扉。真ん中に 1px の罫）。本文は**左に 220px の欄外**（節番号と、斜体の傍注）、右に本文。標本は 6 列、索引は 3 段組み。動く環境は表と脚注の 2 段。
- **スマートフォン幅の組み**（[全体](option-c.png)）: 1 段。扉 → 口絵（3 列 × 2 行）→ 節。欄外の傍注は出さない（本文に同じ事実がある）。標本は 2 列、索引は 1 段。
- **最大幅**: 1240px。本の頁のように、1920px では左右の余白を広く取る（紙の地は画面の端まで同じ色）。
- **配色**: 紙の白 `#F6F3EA` に墨。色はバッジの 6 色と、題の黄の下線 1 か所だけ。線は 1px の罫線。
- **書体**: 本文も見出しも **Charter**（macOS に入っている。読み込み 0 バイト）。旧体の数字（`font-variant-numeric: oldstyle-nums`）、スモールキャップの代わりに大文字を小さく字間を空けて組む（Charter に本物のスモールキャップは無い）、斜体を注と分類に使う。見本の画像は Linux で撮ったので、同じ字形の Bitstream Charter で表示している。iOS に Charter が入っているかは **未確認**（入っていなければ Iowan Old Style、Georgia の順に落ちる）。
- **動き**: 使わない。言語の切り替えだけ、ページ間の View Transitions を使う。
- **長所**: 3 案でいちばん軽く、読みやすい。英語の本の組み方の伝統（扉・口絵・索引・奥付）をきちんとやると、量産型の製品サイトから最も遠い。バッジの意味という「使う人がいちばん知りたい事実」が主役。
- **弱点**: 製品の「Git らしさ」「道具らしさ」は A・B より弱い。題の "Field Guide" は比喩で、何の製品かは副題と説明文を読んで分かる。セリフ体で揃えたので、等幅の項目名（Git の操作）が少なく、開発者向けの道具としては柔らかく見える。
- **実装の難しさ**: 低。

### 3.4 おすすめ（2 回目の時点）: **A メニューの目次**（前回の B から変える）
3 回目で、持ち主の意見を受けて A と B を合わせた **案 D**（3.6）を作り、こちらを採用の候補にした。以下は 2 回目の時点の記録。
- 英語が既定になると、最初の画面を読む人の多くは「この製品は何か」を初めて知る人になる。A の "Git starts in Finder." は 4 語で答え、その下のショートカットメニューが、どう使うかを実物の文言で示す。B の見出しはアイコンの説明で、製品の説明が 1 拍遅れる。C の題は比喩で、さらに遠い。
- Mac の言葉（Control-click、shortcut menu）に直したことで、A の「本物の項目名で語る」考え方は弱まらなかった。むしろ、操作の説明を本文に置き、見出しを製品の要点にしたことで、英語の読者に向けて強くなった。
- パソコン幅では、左に固定したメニューの目次が「ページの目次がメニュー」という考え方をそのまま形にでき、読んでいる節が墨に変わる動きにも意味がある。
- 気になる点は 3.1 の弱点のとおり（黄の面の好み、太いサンセリフの型に寄る心配、Sync の節の薄さ）。B の甲羅（アイコンの意味の説明）は、A の最後の節か `Terrapin ▸` の節に小さく取り込める。C の標本の表は、A の Diff の節のバッジの一覧を置き換えられる。
- B を選ぶなら、見出しの下に製品の一言をもっと大きく置くこと。C を選ぶなら、副題に "a Git client" を入れること。

### 3.5 見本を画像で確かめて直したこと（2 回目）
Playwright（Chromium）で、各案の「スマートフォン幅 390px の全体・英語」「パソコン幅 1440px の全体・英語」「パソコン幅の最初の画面・英語」「スマートフォン幅の最初の画面・日本語」を撮り、確認のために「パソコン幅の全体・日本語」「スマートフォン幅の全体・日本語」「1920px の全体」「820px の最初の画面」も撮って、目で見て次を直した。横にはみ出す箇所（`scrollWidth` が画面の幅を超える）は、どの幅・どの言語でも無い。
1. A・C: 英語の小見出しを大文字にする指定で「macOS」が「MACOS」になった → 大文字にする指定を外し、文字のとおりに組んだ。
2. A: 日本語の小見出しを等幅の書体で組むと、かなの字間が不揃いだった → 日本語のときだけゴシックの太字にした。
3. A: 書体の並びの先頭の `-apple-system`・`BlinkMacSystemFont` を、Linux の Chromium が Noto Sans に読み替え、SF の代わりの Inter が効かなかった → 見本だけ Inter を先頭にした（本番は `-apple-system` が先頭。Inter は配らない）。
4. A: パソコン幅で Diff の節の Finder の画面が 2 段の片側に入り、小さかった → この節だけ 1 段にして、本文の幅いっぱいに出した。
5. A・C: 日本語で「macOS 14 / 以降」が行をまたいだ → 句ごとに折り返さない単位にした。
6. B: スマートフォン幅で、上部の「English / 日本語」「Theme: auto」が 2 行に割れた → 折り返さない指定にし、520px 未満では明暗の切り替えを隠した（本番では明暗はアイコン 1 つにする）。
7. B: スマートフォン幅で、右上に固定した小さな甲羅が、最初の画面の大きな甲羅と並んで出た → 最初の画面にいる間は小さな甲羅を隠した。大きな甲羅も小さくし、最初の画面に見出しが入るようにした。
8. B: 英語の見出しが "The / yellow one / is HEAD." と不自然に割れた → 句ごとに折り返さない単位にした。最後の節の "Apache-2.0" がハイフンで割れたのも同じく直した。
9. B: 1920px で右の列が広がった分だけ本文の段が 1440px のときより狭くなり、メニューの項目 `Git Commit -> "main"...` が 2 行に割れた → 1600px 以上では最大幅を広げ、メニューの項目は折り返さない指定にした。
10. C: 6 列の標本で "CONFLICTED" "UNCHANGED" が語の途中で割れた → 6 列のときだけ字の大きさと字間を小さくした。
11. 比べる画像: 説明の文の行頭に「。」「、」が来た → 行頭に来ないようにした。動きの画像の説明で「▸」が □ になった（Noto Sans CJK に無い字）→ 文字で書いた。
- 日本語はどの画像でも Noto Sans CJK JP ／ Noto Serif CJK JP で表示され、□ になっていないことを確かめた（メニューの「▸」は JetBrains Mono の字で出ている）。
- 3 案が似ていないかを見比べた（[`options.png`](options.png)）: 主役の色（黄の面・墨の地・紙の白）、見出しの書体（太いサンセリフ・等幅・セリフ）、パソコン幅の組み（左の固定の目次・右の固定の甲羅・見開きと欄外の注）がそれぞれ違う。気になる点: A と B はどちらも「固定の列」を持つ。A は文字の一覧、B は図（甲羅）で、左右も違うが、構造は似ている。

### 3.6 統合案 D「メニューと甲羅」（Menu and Shell）— **採用の候補**
![案 D（1 枚で分かる見本）](option-d-overview.png)

持ち主の「デザインは A に B の案にしてみたらどうかしら」を受けた案。A を土台にし、B の動きと配色を取り入れた。

#### 3.6.1 考え方: 1 つの仕組みにまとめる
**メニューの項目＝節＝甲羅の甲板 1 枚**。
- ページの目次は、A と同じく Finder のショートカットメニューの本物の文言。
- 目次の項目 1 つが本文の節 1 つで、甲羅（アイコン S2）の甲板 1 枚に対応する。
- いま読んでいる節の項目と甲板が、同時に黄（HEAD）に灯る。読んだ甲板は生成り、まだの甲板は暗い灰。
- 甲板は**後ろ（尾の側）から前へ**灯る。最後の節で、いちばん前の 1 枚が黄になり、残り 6 枚が生成りになる。これはアイコン S2 と同じ姿で、「読み終わるとアイコンが完成する」。Git の言葉で言えば、読んだ節が 1 つずつコミットになり、いちばん新しいコミット（いま読んでいる所）が HEAD。B の「黄＝HEAD」はそのままに、B では固定だった黄を「いま読んでいる所」として動かした。
- 甲板は 7 枚なので、節（と項目）を 7 つにした:

  | 順 | メニューの項目（実物の文言） | 節の中身 | 甲板 |
  |---|---|---|---|
  | 1 | （Control-click。メニューを開く操作。行は文字を小さく、項目と区別する） | 最初の画面（見出し・説明・coming soon） | いちばん後ろ（f7） |
  | 2 | `Git Commit -> "main"...` | Commit の画面（実物の画像） | 左下（f6） |
  | 3 | `Git Sync (Pull / Push)...` | Mac の git を呼ぶこと | 右下（f5） |
  | 4 | `Diff` | 6 種のバッジ・親フォルダへの伝わり方・Finder（実物の画像） | 中央（f2） |
  | 5 | `Terrapin ▸` | すべての操作（4 分類） | 左上（f4） |
  | 6 | `Terrapin ▸` の中の `Show Log` | 履歴と、途中で止まった操作（Log の実物の画像） | 右上（f3） |
  | 7 | `Terrapin ▸` の中の `Settings...` | 自分から通信するのは 1 日 1 回までで止められること・動く環境・まだ確かめていないこと | いちばん前（f1、最後に黄） |

  A の節の順（Commit → Sync → Diff → Terrapin ▸）は保った。A の 4 節では甲板が 3 枚余るので、(1) メニューを開く操作を最初の画面に、(2) A で `Terrapin ▸` の節に詰め込んでいた「履歴」と「動く環境」を、サブメニューの実在の項目 `Show Log` と `Settings...` の節に分けた。`Show Log` と `Settings...` は docs/DESIGN.md 7.1 のサブメニューに実在し（調べる・設定のまとまり）、メニューではサブメニューの中として字下げして見せる。`Resolve Conflicts...` も実在の項目だが、競合のあるファイルを選んだときだけ出て、途中の操作の欄に出ているときは重ねない（7.1・7.3）ため、常に見える目次の行にすると事実とずれやすく、使わなかった。
- 解いた前回の弱点:
  | 前回の弱点 | 案 D での解き方 |
  |---|---|
  | A: 黄の面が好みを分ける | 黄の面をやめた。墨の地に生成りの文字で、黄は HEAD（いま読んでいる項目と甲板）の 1 か所だけ |
  | A: 太い見出しが量産型に寄る | 見出しの太さを 800 → 600 に下げ、最大の大きさも 112px → 104px にした。最初の画面の主役は見出しではなく、右の「メニューと甲羅」の部品 |
  | A: 最初の画面と左の列に同じメニューが 2 回出る | メニューは 1 回だけ。最初の画面の右にある部品が、そのまま下まで付いてきて目次になる |
  | B: 製品の説明が遅れる | 見出しは A の "Git starts in Finder."。最初の 4 語で何の製品か分かる |
  | B: 暗い地だけ | 明るい表示を設計した（3.6.5） |
  | A と B を並べると固定の列が 2 本になる | パソコン幅で固定するのは右の 1 列（メニューと甲羅を 1 つの部品にまとめたもの）だけ |

#### 3.6.2 A・B から取ったもの、捨てたもの
| | 取ったもの | 捨てたもの |
|---|---|---|
| A | 見出し "Git starts in Finder."、本物のメニューの文言の目次、節の順、節の頭の項目名の札（等幅）、最初の画面の説明文と coming soon、6 種のバッジの一覧、操作の 4 分類 | 黄の面、800 の太い見出し、左の列の 2 つ目のメニュー、サブメニューの中身の一覧の箱（目次と重なる） |
| B | 甲板が 1 枚ずつ灯って最後にアイコンになる動き、黄＝HEAD、墨の地 `#1C1D21` と生成りの文字、Log の実物の画像 | 見出し "One plate, one commit."（アイコンの説明が先に来る）、等幅の見出し、`git log` の向き（上が新しい）の説明、履歴の線と節ごとの小さな甲羅（部品が増えてうるさい）、「N / 7 plates lit」と 7 節の一覧（メニューが一覧を兼ねる） |

#### 3.6.3 画面構成
- **パソコン幅**（1024px〜。[全体](option-d-desktop.png)）: **左に本文の段、右に 392px の固定の列（1 本だけ）**。
  - 右の列の部品: 上に甲羅（幅 150px）と短い説明（"The shortcut menu Finder shows inside a repository, word for word. …"）、その下に "HEAD → Commit · 2/7" の 1 行、さらに下にメニュー（macOS のメニューのような角丸 10px の面に、等幅 16.5px の項目。区切り線もメニューと同じ位置）。各項目の頭に小さな六角形（甲板と同じ状態の色）を付け、項目と甲板の対応を目で追えるようにした。
  - この部品は最初の画面から右にあり（`position: sticky; top: 28px`）、最初の画面では「Finder に出るメニュー」の見本、読み進めると目次と進み具合になる。高さは約 560px で、900px の画面に収まる。
  - 最初の画面: 左に小さな説明の 1 行（等幅）、見出し（Inter 600、最大 104px）、説明文、Download coming soon と事実の 1 行。高さは画面の高さから 150px 引いた分で、下に次の節の区切り線が見える（下へ読めることが分かる）。
  - 節: 本文の段は約 770px（1440px のとき）。画面の絵（Commit・Finder）は段の幅いっぱい。Sync は 2 段、Show Log は絵と文の 2 段、Settings... は動く環境の表とまだ確かめていないことの 2 段（1.25:1）。文の幅は 34em まで。
  - 最大幅 1360px（1600px 以上は 1520px、右の列は 420px、間は 120px）。1920px でも内容が中央にまとまり、間延びしないことを撮って確かめた。
- **スマートフォン幅**（〜1023px。[全体](option-d.png)）: 1 段。ヘッダー → 最初の画面（説明・見出し・説明文・coming soon・事実）→ メニューと甲羅の部品（甲羅 112px を左に、説明を右に。メニューは幅いっぱい、最大 560px）→ 節。
  - 部品を過ぎると、上に **1 行の帯**（高さ 46px）を固定する: 小さな甲羅（24px）・黄の HEAD の札・いま読んでいる項目の文言（等幅 13px、長いときは省略）・"4/7"。最初の画面で大きな甲羅が見えている間は出さない（大小の甲羅を並べない）。帯は本文の上に重なるだけで、節の見出しへのリンクで飛んだときは `scroll-margin-top` で帯の下に見出しが来る。
  - 768〜1023px（タブレットの縦向き）はスマートフォンの組みのまま、メニューの幅を 560px までにした（820px で撮って確かめた）。
- 上部: 確定したロゴ（L2。`docs/design/logo/final/` の高さ 32px 以下用の横組み、高さ 28px）。明るい表示は角丸の地つき（`horizontal-small-light.svg`）、暗い表示は生成りの甲羅だけ（`horizontal-small-dark.svg`）を、明暗の切り替えと同じ条件で CSS で出し分ける。右に言語（English / 日本語）と明暗（Auto / Light / Dark）。
- フッター: 先頭に同じロゴ（高さ 22px）、続けてライセンスとリンク。
- favicon・OGP: `docs/site/assets/`（`favicon.svg`・`favicon-32.png`・`apple-touch-icon.png`・`ogp.png`。作り方は `docs/design/logo/render-final.mjs`）。見本の `<head>` から参照している。

#### 3.6.4 動きの仕様
- 状態は 3 つ: まだ（`--dim`）、いま（`--head`、黄）、読んだ（`--lit`、生成り）。対象は甲板 7 枚の `fill`、メニューの項目の背景（いまの項目だけ黄の面に墨の文字。macOS のメニューで選んだ項目が色の帯になるのと同じ見え方）、項目の頭の六角形、"HEAD → …" の文言、スマートフォンの帯。
- 「いま読んでいる節」は、節の上端が画面の上から 45% の線を越えた最後の節。ページの終わりまで来たら最後の節にする（最後の節が短くても、7 枚目が灯るように）。
- 切り替わりは甲板の `fill` を 0.35 秒で変える（スクロールに連動する部分は「どの節にいるか」だけ。動かすのは色だけで、位置や大きさは動かさない）。
- **本番は CSS だけで書く**（見本は確かめやすさのため、数行の JavaScript で同じ状態を作っている）。案:
  ```css
  @supports (animation-timeline: view()) {
    body { timeline-scope: --s0, --s1, --s2, --s3, --s4, --s5, --s6; }
    #commit { view-timeline: --s1 block; }            /* 節ごとに名前を付ける（最初の画面は --s0） */
    .pl-f6 {                                           /* 2 つ目の節の甲板 */
      fill: var(--dim);
      animation: plate-on linear both, plate-off linear forwards;
      animation-timeline: --s1, --s1;
      animation-range: cover 55vh cover calc(55vh + 4vh),            /* 節の上端が 45% の線に来たら黄 */
                       cover calc(100% - 45vh) cover calc(100% - 41vh); /* 節の下端が同じ線を過ぎたら生成り */
    }
  }
  @keyframes plate-on  { from { fill: var(--dim);  } to { fill: var(--head); } }
  @keyframes plate-off { from { fill: var(--head); } to { fill: var(--lit);  } }
  ```
  2 つ目の動き（`plate-off`）は `forwards` だけにして、範囲の前は 1 つ目の動きの値（まだ／いま）が見えるようにする。メニューの項目の背景と帯の文言（7 つを重ねて `opacity` で 1 つだけ見せる）も同じ時間軸で動かす。最後の節が短いときのため、最後の節だけ範囲を `contain` に寄せる。**未確認**: iOS の Safari 26 で `timeline-scope` と、1 つの要素に 2 つの範囲付きの動きを重ねる書き方が、Chromium と同じに動くか。実装の最初に iPhone で確かめ、だめなら最後の手段として見本と同じ JavaScript（約 20 行）を使う。
- **動かさない表示**: `@supports` が効かない環境（iOS の Safari 26 未満など）と `prefers-reduced-motion: reduce` では、**完成した甲羅（前の 1 枚が黄、残りが生成り）と全項目**を最初から見せる。項目の色の帯は出さず、スマートフォンの帯も出さない。内容は欠けない（見本は `?still=1` で同じ表示になる）。

#### 3.6.5 色と書体、明暗
| 役割 | 暗い表示（既定の見本） | 明るい表示 |
|---|---|---|
| 地 | 墨 `#1C1D21` | 生成り `#F2ECDF` |
| 面（メニュー） | `#24252A` | `#FAF7F0` |
| 文字 | 生成り `#F2ECDF`（地との対比 約 14:1） | 墨 `#25262B`（約 13:1） |
| 補助の文字 | `#B4AEA2`（約 7.6:1） | `#5B5C63`（約 5.7:1） |
| 甲板: まだ／読んだ／いま | `#383A41` ／ `#F2ECDF` ／ 黄 `#F7CB46` | `#D8D0BF` ／ `#25262B` ／ 黄 `#F7CB46` |
| いまの項目 | 黄の面に墨の文字（約 11:1） | 黄の面に墨の文字（約 10:1） |

- 黄は文字の色には使わない（明るい表示で生成りの地に黄の文字は読めないため）。黄は面（いまの項目・HEAD の札）と甲板だけ。
- 明るい表示では、読んだ甲板が墨、まだの甲板が薄い色になる（アイコンの色を反転した姿）。最後は前の 1 枚が黄、残り 6 枚が墨で、アイコンの形と黄の位置は同じ。
- 明暗は端末の設定に従い（`color-scheme`）、上部の切り替えで Auto / Light / Dark を選べる（5.5）。
- 書体: 見出しと本文はシステムの書体（Apple の端末では SF Pro。見本は Linux で撮ったので Inter）。見出しは 600 の太さで字間 -0.04〜-0.045em。メニューの項目、節の頭の札、説明の 1 行は JetBrains Mono（5.3。A と同じく、最初の画面にメニューが出るので preload する）。日本語の見出しはゴシックの 600、約物だけ `palt`。
- ロゴと書体の使い分け（ロゴを L2 に差し替えたときに確かめた）: ロゴの字は JetBrains Mono Bold のアウトラインで、メニューと札の等幅の字と同じ書体になる。ロゴは上部の左端とフッターにだけ置き、見出し（Inter の 600）と同じ行や同じ塊に並べない。パソコン幅・スマートフォン幅、明暗の両方で撮って見たところ、ロゴの等幅の小文字と見出しのサンセリフは大きさと位置が離れていてぶつからず、ロゴとメニューは同じ書体なので並んでも別の書体に見えなかった。そのため見本の書体の使い分けは変えていない。ロゴを画像（SVG）にしているので、本番で Web フォントの JetBrains Mono の読み込みが遅れても、ロゴの字形は変わらない。

#### 3.6.6 気になる点
- 甲板の数（7）に合わせて節を 7 つにしたため、A の 4 項目のメニューより項目が多い。`Show Log` と `Settings...` はサブメニューの中の項目で、実物のメニューでは `Terrapin ▸` を開いてから出る。見本では字下げと "in the submenu" の札で示したが、「最初に開くメニューと同じ」とは言い切れなくなった（説明の文は "word for word" で、文言は実物と同じ）。
- 1 つ目の行「Control-click」はメニューの項目ではなく、メニューを開く操作。行の文字を小さく補助の色にして区別したが、項目と同じ列に並ぶ。
- `Settings...` の節に「動く環境」と「まだ確かめていないこと」も入れた。設定の画面の話ではない内容が混ざる。節の見出しは、設定で止められる通信の話にした。
- 動きの意味（後ろから前へ灯り、最後にアイコンになる）は、説明の 1 文と "HEAD → …" の 1 行で示すだけ。読まない人には飾りに見えるかもしれない（内容には影響しない）。
- パソコン幅のページ全体の画像では、右の部品が最初の画面の高さにだけ写り、その下の右の列が空いて見える。実際の画面では部品が付いてくる（[動きの画像](option-d-motion.png)で分かる）。
- 英語化が 0.1.0 に間に合う前提の 1 行（1.2 の 12）。
- `Git Sync` の節は文だけで、画面の絵が無い（A と同じ。4.2）。

#### 3.6.7 見本を画像で確かめて直したこと
Playwright（Chromium）で、パソコン幅 1440px・1920px、820px、スマートフォン幅 390px を、英語と日本語、暗い表示と明るい表示、読み始め・途中・読み終わりで撮って目で見た。横のはみ出し（`scrollWidth` が画面の幅を超える）はどれにも無い。
1. 読み始めなのに、最後の項目 `Settings...` の六角形が黄だった（動きの無い表示用の色の指定が、動きの指定より強かった）→ 動きの無い表示のときだけに絞った。
2. 最初の画面が画面の高さいっぱいで、見出しの下が大きく空き、下に続きがあることが分からなかった → 高さを画面の高さから 150px 引いた分にし、次の節の区切り線が見えるようにした。
3. 見出しが太く重く、A の弱点の「量産型の太い見出し」に見えた → 太さを 700 → 600、大きさを 116px → 104px にした。
4. 右の部品の説明が 6 行になり、甲羅の横で長かった → 文を短くした（英語は 3 文、日本語は 2 文）。
5. "HEAD → Terrapin ▸ Settings..." が 2 行に割れた → この 1 行は短い名前（Commit、Sync、Diff など）にし、全部の文言はメニューの側に任せた。
6. 日本語の表示で、最初の画面の "HEAD → Control-click" が英語のままだった → 最初の画面は「はじめ」／"start" にした（「Control キーを押しながらクリック」は長く、この 1 行に入らないため。操作の名前を勝手に略さない）。
7. スマートフォン幅で、帯（小さな甲羅）が最初の画面の大きな甲羅のすぐ下に並んで出た → 最初の画面にいる間は帯を出さない。
8. 明るい表示で、言語の切り替えの「English」が、墨の面に墨の文字で読めなかった → 選んでいる側を、どちらの表示でも墨の面に生成りの文字にした。
9. スマートフォン幅の日本語で、動く環境の表の「画面操作」「疎通確認」「コマンドラインツール」が語の途中で割れた → 表の見出しの列を内容の幅にし、語を折り返さない単位にした。
10. 日本語の見出し「自分から通信するのは」と「1 日 1 回まで」の間に空白が無かった → 半角の空白を入れた。
11. 820px（タブレットの縦向き）で、メニューが画面の幅いっぱいに広がった → 部品の幅を 560px までにした。
12. Sync の節の英語に、確かめていない事実（認証の情報も含めて何も写さない）を書いていた → 消して、A と同じ事実だけにした。
- 動きの途中の状態が意味として読めるかを、[`option-d-motion.png`](option-d-motion.png) で確かめた: 途中（Diff の節）では、読んだ 3 枚が生成り、4 枚目と `Diff` の行が黄、残りが暗い。スマートフォン幅の帯は「HEAD Diff 4/7」と読める。
- 日本語はどの画像でも Noto Sans CJK JP で表示され、□ になっていない（メニューの「▸」は JetBrains Mono の字で出ている）。
- 2026-11-30: 上部とフッターの仮の組み（アイコン＋ "Terrapin" の文字）を確定したロゴ（L2）に差し替え、見本の画像 7 枚を `docs/site/capture-option-d.mjs` で撮り直した（同じ幅、明暗は端末の設定（`prefers-color-scheme`）で切り替え、deviceScaleFactor 2）。撮り直したときもどの幅・言語・明暗でも横のはみ出しは無い（スクリプトで確かめる）。

---

## 4. 実際の画面の絵（スクリーンショット）

### 4.1 取れたもの
- GitHub Actions の「画面一覧」の成果物（PR #65 の実行 46321243887、成果物 `gallery`、id 15335465351、11.6MB）は `gh api` で取得できた。中身は 62 画面 × ライト・ダークの 124 枚の PNG と `index.html`・`uitest.log`。
- **問題: ほぼすべての画像の中央に、macOS のシステムの確認窓「Allow "Terrapin" to find devices on local networks?」が重なっている**。重なっていないのは `request-pull`（ライト・ダーク）だけ。このままではサイトに使えない（製品側では「Daemon の窓を開くだけでローカルネットワークの許可ダイアログが出るのを直す」が入った。撮り直しはまだ）。
- そこで見本では、次の本物の画像だけを使った（描いた画面は 1 枚も無い）。
  | 見本の画像 `mockups/img/` | 元 |
  |---|---|
  | `finder-badges.png` | `docs/design/phase2-ci-badges.png`（CI で撮った Finder のバッジ）からファイルの並びを切り出し |
  | `commit-light.png`・`commit-light-crop.png` | `docs/design/phase3-ci-commit.png`（CI で撮った Commit の画面）から窓と、その左上を切り出し |
  | `log-graph-dark.png` | 成果物の `log--dark.png` の左側（確認窓が重なっていない部分）を切り出し（B で使用） |
- 成果物の画像は 1 倍（例: Commit は 976×658）で、パソコン幅で大きく出すと少しにじむ（A・B のパソコン幅の画像で分かる）。
- 画面の文言は日本語（1.2 の 12）。英語のページでも、画面の絵は日本語のまま載せ、そのことを注記で書く。

### 4.2 実装の前に必要なこと（製品側。今回は触っていない）
1. 画面一覧のジョブで、ローカルネットワークの確認窓が出ないことを確かめてから撮り直す。
2. サイト用に 2 倍（Retina）で撮る。パソコン幅では画面の絵を 840〜880px で出すので、2 倍なら 1,700px 前後の幅が要る。
3. A の `Git Sync` の節に使える Pull・Push の画面を撮る。
4. 撮った画像を `site/public/screens/` に入れる手順（手で選んで入れる。毎回の自動の差し替えはしない）。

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
- 表示中心のサイトで、出力は静的な HTML・CSS。動く部分（言語の案内・明暗の切り替え、A・B のスクロール連動）は CSS と数十行の素の JavaScript だけで足り、UI の部品の仕組み（React など）は入れない。
- 英語と日本語の 2 つのページを、同じ部品と別々の文言データから作れる（5.6）。i18n routing の設定は `defaultLocale: 'en'`、`locales: ['en', 'ja']`、`routing.prefixDefaultLocale: false`（英語を `/Terrapin/`、日本語を `/Terrapin/ja/` にする）。
- 公開の手順が Astro の公式の文書にあり（6 章）、GitHub の公式の手順と合う。
- 使う Node.js は 24 系（Astro の公式の GitHub Actions の既定が 24。6 章の出典）。

### 5.3 文字（書体と組み方）
**書体の方針**: 欧文も和文も、まず端末に入っている書体を使う（読み込み 0 バイト）。Web フォントは、案の顔になる等幅の 1 書体だけ。

| 案 | 見出し | 本文 | 等幅 | 読み込み |
|---|---|---|---|---|
| A | システムのサンセリフ（Apple では SF Pro Display）800、字間 -0.035〜-0.045em | システムのサンセリフ 17〜19px、行間 1.5〜1.55 | JetBrains Mono（メニューの項目） | 等幅だけ |
| B | JetBrains Mono ExtraBold、字間 -0.035〜-0.05em | システムのサンセリフ 17〜18.5px、行間 1.6 | JetBrains Mono（件名・一覧） | 等幅だけ（可変フォント 1 つで太さを兼ねる） |
| C | Charter 400（大きく、細く） | Charter 18〜19px、行間 1.55、旧体の数字 | ほぼ使わない（識別子だけ） | 0 |

- **JetBrains Mono**: SIL Open Font License 1.1（https://github.com/JetBrains/JetBrainsMono の `OFL.txt`）。自前で配ってよく、サブセットにしてよい（予約された名前（Reserved Font Name）の宣言は `OFL.txt` に無い。2026-11-30 に確認。配るときは著作権表示とライセンスを添える。`docs/THIRD_PARTY.md`）。可変フォントを英数字と記号（Basic Latin・矢印・▸）だけに絞り、woff2 で目安 30〜45KB。`font-display: swap`。`<link rel="preload">` は最初の画面にメニューが出る A だけ付ける。
- **Charter**: macOS に入っている（Font Book で確認できる名前は Charter）。iOS に入っているかは **未確認**。並びは `"Charter", "Bitstream Charter", "Iowan Old Style", Georgia, serif`。Web フォントとして配る場合、Bitstream が X Consortium に寄贈した Charter の使用条件を読む必要がある（**未確認**: 文面）。今の方針では配らない。
- **SF Pro**: Apple の端末のシステムの書体として `-apple-system` で使う。Web フォントとしては配らない（Apple が配る SF のフォントは Apple の製品の UI を作るための使用許諾。https://developer.apple.com/fonts/ 。文面は実装前に読み直す）。ほかの端末ではその端末のサンセリフになる（Windows は Segoe UI、Android は Roboto）。見本の画像の Inter は、Linux に SF が無いための代わり。
- **日本語の Web フォントは読み込まない**。iPhone・iPad・Mac には ヒラギノ角ゴシック・ヒラギノ明朝 が入っている。ほかの端末は Noto Sans／Serif CJK JP・游ゴシック・游明朝に落ちる。理由: 日本語のフォントは 1 書体で数 MB あり、分割して読んでもスマートフォンで重くなる。
- **英語の組み方**:
  - 文の幅（行長）は 60〜70 字（`max-width: 32〜34em`）。パソコン幅でも本文の段を広げすぎない（A・B は段の幅が 880px あっても文は 34em で止める）。
  - 大見出しは字間を詰め（サンセリフ・等幅）、行間を 0.96〜1.1 にする。C のセリフ体は詰めない。
  - 見出しの折り返し: `text-wrap: balance` を見出しに、`text-wrap: pretty` を本文に。意味の句で割りたい見出し（B の "One plate, / one commit."）は、文言データに区切りを持たせて折り返さない単位で出す（日本語と同じ仕組み）。
  - 大文字だけの小見出しは使わない（"macOS" のような大文字と小文字の決まった語が崩れるため。3.5 の 1）。
- **日本語の組み方**（前回から変えない）:
  - 行間は本文 1.85〜1.95、見出し 1.25〜1.45。`line-break: strict`。
  - 見出しの約物は `font-feature-settings: "palt"` で詰める（本文は詰めない）。
  - 日本語と英数字の間の空き: 文言には半角の空白を入れて書く。`text-autospace` は `normal` のまま。
  - 見出しの折り返し: `word-break: auto-phrase` は Safari で使えない（MDN の互換性データで `safari: preview`）ため、**見出しの文言データに区切り（文節）を持たせ**、部品で `<span>` に分けて出す。
  - `hanging-punctuation` は C の本文だけに付ける（Safari 26.5 以降。効かなくても崩れない）。

### 5.4 使う CSS・API と、iOS の Safari での対応（確認した資料）
2026-11-30 に、MDN のブラウザ互換性データ（`@mdn/browser-compat-data` 8.1.11）と WebKit のブログで確かめた。

| 機能 | 使う案 | iOS の Safari | 根拠 | 未対応のときの見せ方 |
|---|---|---|---|---|
| スクロール連動アニメーション（`animation-timeline: view()` / `scroll()`） | A・B | 26 以降 | https://developer.mozilla.org/en-US/docs/Web/CSS/animation-timeline 、https://webkit.org/blog/17333/webkit-features-in-safari-26-0/ | `@supports (animation-timeline: view())` の中だけに書く。未対応では A は目次のハイライトを最初の項目に固定、B は完成形の甲羅 |
| `position: sticky` | A・B（パソコン幅の固定の列） | 長く対応済み | https://developer.mozilla.org/en-US/docs/Web/CSS/position | ― |
| ページ間の View Transitions（`@view-transition`） | C（言語の切り替え） | 18.2 以降 | https://caniuse.com/cross-document-view-transitions | 普通のページ移動 |
| `prefers-reduced-motion` | 全案 | 10.3 以降 | https://developer.mozilla.org/en-US/docs/Web/CSS/@media/prefers-reduced-motion | ― |
| `light-dark()` と `color-scheme` | 全案（明暗） | 17.5 以降 | https://developer.mozilla.org/en-US/docs/Web/CSS/color_value/light-dark | 17.5 未満は `@media (prefers-color-scheme)` で同じ値を書く |
| `text-wrap: pretty` ／ `balance` | 全案 | pretty は 26 以降、balance も対応（**未確認**: 最初の対応バージョン） | https://webkit.org/blog/17333/webkit-features-in-safari-26-0/ 、https://developer.mozilla.org/en-US/docs/Web/CSS/text-wrap | 普通の折り返し |
| `font-variant-numeric: oldstyle-nums` | C | 対応済み（書体に旧体の数字があるとき） | https://developer.mozilla.org/en-US/docs/Web/CSS/font-variant-numeric | 普通の数字 |
| `text-autospace` | 全案 | 18.4 以降 | https://developer.mozilla.org/en-US/docs/Web/CSS/text-autospace | 文言の半角空白で足りる |
| WebGL ／ WebGPU | **使わない** | WebGPU は 26 以降 | 同上 | 3D の飾りは使わない |

### 5.5 状態管理
| 状態 | 持ち方 | 決まり |
|---|---|---|
| 言語 | **URL**（`/Terrapin/` が英語、`/Terrapin/ja/` が日本語）。Astro の i18n routing | 切り替えはリンク。端末の言語を見て自動で移すことはしない（1.5）。日本語の端末で英語のページを開いたときだけ、上部に「日本語で読む」の案内を出す。案内を閉じたことは `localStorage` に 1 つだけ保存 |
| 明暗 | 既定は端末の設定（`color-scheme: light dark`）。切り替えのボタンで「自動 / 明 / 暗」 | 選んだ値は `localStorage` に 1 つだけ保存（Cookie は使わない）。`<head>` の先頭の数行の JavaScript で、描画の前に `data-theme` を付ける（ちらつき防止） |
| 動き | 端末の「視差効果を減らす」（`prefers-reduced-motion`） | サイト独自の切り替えは作らない |

### 5.6 データ構造（文言とリリース情報）
```
site/src/content/
  copy/en.yaml        # 文言（英語）。こちらが基準。節ごとのキー
  copy/ja.yaml        # 文言（日本語）。キーは en と同じ。足りないキーはビルドを失敗させる
  badges.yaml         # バッジ 6 種（名前・BadgeID・色・意味・親フォルダへの伝わり方）
  release.json        # 公開の状態
```
- 見出しは句の配列で持つ（例: `title: ["One plate,", "one commit.", "The yellow one", "is HEAD."]`、`title: ["甲板の 1 枚が", "コミット 1 つ。"]`）。部品が 1 つずつ折り返さない単位で出す（5.3）。
- 日本語の文言は英語から訳さず、同じ事実を日本語として書く。書いたら yomiyasu の手順で整える（9.2）。
- `release.json` の例（今の状態）:
  ```json
  { "version": "0.1.0", "status": "unreleased", "downloadUrl": null, "releaseNotesUrl": null, "minimumOS": "14.0", "verifiedOS": ["26.7.2", "15.8.2"], "uiLanguages": ["ja"] }
  ```
  `status` が `unreleased` の間は、ダウンロードの欄は "coming soon" ／「準備中」の表示だけ（リンクを作らない）。2026-12-01 に、`status` を `released` にするとダウンロードが GitHub の最新のリリースへのリンクになるようにした（`downloadUrl` の欄は作らず、`repoUrl` から組み立てる。今の作りは `site/README.md` の「公開の状態」）。`uiLanguages` に `en` が無い間は、英語のページに「アプリの画面は今は日本語だけ」の注記を出す。

### 5.7 部品の分割（A を採った場合。B・C も同じ分け方で、中身だけ違う）
| 部品 | 役割 |
|---|---|
| `BaseLayout.astro` | `<head>`（題名・説明・OGP・`hreflang`・明暗の初期化）、ヘッダー（アイコン・言語・明暗）、日本語の案内、フッター |
| `LangHint.astro` | 「日本語で読む」の案内（英語のページだけ。素の JavaScript 15 行ほど） |
| `ShortcutMenu.astro` | ショートカットメニューの項目（文言は製品と同じ）。最初の画面の大きな形と、パソコン幅の左の列の小さな形を `size` で切り替える |
| `Hero.astro` | 最初の画面（見出し、説明、"coming soon"、メニュー） |
| `Section.astro` | 1 節（メニューの項目の札・見出し・本文のスロット） |
| `BadgeList.astro` | バッジ 6 種（`badges.yaml` から） |
| `Screenshot.astro` | 実際の画面（スマートフォン用の切り出しと全体、`alt`、撮影元と画面の言葉の注記） |
| `EnvTable.astro` | 動く環境と未確認のこと |
| `ThemeToggle.astro` | 明暗の切り替え（素の JavaScript 20 行ほど） |

### 5.8 画面構成（上から順）
切り替わる幅: **1024px**（未満はスマートフォンの組み、以上はパソコンの組み）。1600px 以上は余白だけ広げる。

| 案 | スマートフォン幅（〜1023px） | パソコン幅（1024px〜） | 最大幅 |
|---|---|---|---|
| A | 1 段: ヘッダー → 黄の面（見出し・説明・coming soon・メニュー・サブメニュー）→ Commit → Sync → Diff（バッジと Finder）→ Terrapin ▸（操作・動く環境・未確認）→ フッター | 黄の面は 2 段（左に見出し、右にメニュー）。その下は 2 段: 左 300px に固定のメニューの目次と "coming soon"、右に節（Commit の画面と Finder の画面は段の幅いっぱい、Sync と動く環境は 2 段） | 1360px |
| B | 1 段: ヘッダー → 甲羅 → HEAD の行・見出し・説明 → badge → menu → commit → log → env → first → フッター。最初の画面を過ぎると右上に小さな甲羅を固定 | 2 段: 左に本文（最初の画面は高さいっぱい、節は履歴の線と節点の甲羅）、右 300px に固定の大きな甲羅と 7 節の一覧。log の節の操作は 4 段 | 1320px（1600px〜は 1440px） |
| C | 1 段: ヘッダー → 扉 → 口絵（3 列）→ I 標本（2 列）→ II Commit → III 索引（1 段）→ IV 動く環境 → 奥付 | 最初の画面は見開き（左に口絵、右に扉）。節は左 220px の欄外（節番号・傍注）と右の本文。標本 6 列、索引 3 段、動く環境 2 段 | 1240px |
| **D** | 1 段: ヘッダー → 最初の画面（見出し・説明・coming soon）→ メニューと甲羅の部品 → （ここから上に 1 行の帯を固定）Commit → Sync → Diff → Terrapin ▸ → Show Log → Settings... → フッター | 2 段: 左に最初の画面と節、右 392px に固定のメニューと甲羅の部品（固定の列はこの 1 本だけ）。Sync・Show Log・Settings... は 2 段 | 1360px（1600px〜は 1520px） |

### 5.9 フォルダ構成
```
site/                      # 紹介サイトの Astro のプロジェクト（実装時に作る）
  package.json, package-lock.json, astro.config.mjs
  src/pages/index.astro, src/pages/ja/index.astro
  src/components/…, src/content/…
  public/fonts/…           # JetBrains Mono のサブセット（A・B）
  public/screens/…         # 実際の画面（4.2 で選んだもの）
docs/site/                 # 設計と案（この文書・見本の HTML と画像）
.github/workflows/pages.yml  # 公開のワークフロー（実装時に作る）
```
- アプリのビルド・テスト（`.github/workflows/ci.yml`）を遅くしないために:
  - `pages.yml` は `paths: ['site/**', '.github/workflows/pages.yml']` の変更と手動の実行だけで動かす。実行機は `ubuntu-latest`。
  - 今の `ci.yml` は、すべてのプルリクエストと main への push で Mac の実行機を使う。実装時に `ci.yml` へ `paths-ignore: ['site/**', 'docs/**']` を足すことを提案する。**注意**: ブランチの保護で ci.yml のジョブを「必須」にしている場合、走らなかったジョブが「待ち」のままになり合流できなくなることがある。その場合は、必須のジョブを変えずにジョブの中で変更の場所を見て早く終える形にする（**未確認**: 今のブランチの保護の設定）。
  - `site/` は XcodeGen（`project.yml`）の対象外なので、アプリのプロジェクトには入らない。

---

## 6. 公開の方法（GitHub Pages、GitHub Actions から公開）

### 6.1 公式の手順（2026-11-30 に確認）
- GitHub Docs「Configuring a publishing source for your GitHub Pages site」 https://docs.github.com/en/pages/getting-started-with-github-pages/configuring-a-publishing-source-for-your-github-pages-site
  - 「Settings」→ 左の「Code, planning, and automation」の下の「Pages」→「Build and deployment」の「Source」で **GitHub Actions** を選ぶ。
- Astro Docs「Deploy your Astro Site to GitHub Pages」 https://docs.astro.build/en/guides/deploy/github/
  - `astro.config.mjs` に `site: 'https://kajisho5.github.io'` と `base: '/Terrapin'`。
  - ワークフローの例: `actions/checkout@v7` → `withastro/action@v6`（`path: ./site`。Node.js の既定は 24）→ 別のジョブで `actions/deploy-pages@v5`（`environment: github-pages`）。権限は `contents: read`・`pages: write`・`id-token: write`。ロックファイルをコミットする。
  - **未確認**: 各アクションのタグの一覧を GitHub で直接見ること。実装時に、使うタグが存在することを確かめてから書く。
- GitHub Docs「GitHub Pages limits」 https://docs.github.com/en/pages/getting-started-with-github-pages/github-pages-limits
  - 公開するサイトは 1GB まで。公開の処理は 10 分で時間切れ。帯域の目安は月 100GB。
  - GitHub Pages は静的な配信だけで、言語による振り分けをサーバーではできない（1.5）。

### 6.2 持ち主が 1 回だけ押す設定
1. https://github.com/kajisho5/Terrapin/settings/pages を開く。
2. 「Build and deployment」の「Source」のプルダウンで **「GitHub Actions」** を選ぶ（保存のボタンは無く、選んだ時点で決まる）。
3. 以後は `site/` の変更が main に入るたびに、`pages.yml` が公開する。URL は https://kajisho5.github.io/Terrapin/ （英語）と https://kajisho5.github.io/Terrapin/ja/ （日本語）。

この設定は、実装のプルリクエストが合流する前後どちらでもよいが、設定する前に `pages.yml` が動くと公開の手順で失敗する。

---

## 7. 表示の速さと使いやすさの目標

| 項目 | 目標 |
|---|---|
| 最初の画面の重さ | HTML・CSS・JavaScript 合わせて 60KB 以下（圧縮後）。フォント 45KB 以下（C は 0）。最初の画面に出る画像 150KB 以下。合計 250KB 以下 |
| ページ全体 | 1MB 以下（スクリーンショットは `loading="lazy"`、AVIF か WebP、幅ごとに `srcset`。パソコン幅の大きな絵も含めて） |
| JavaScript | 明暗の切り替えと日本語の案内だけ（約 2KB）。動きは CSS だけ。外部のスクリプトは 0 |
| 速さ | 4G 相当のスマートフォンで、最大の要素が表示されるまで 2.0 秒以内（Lighthouse のモバイルで 95 点以上を目安。実装時と公開前に 1 回ずつ測る） |
| 明暗 | 3 案とも明と暗の両方を作る（A は暗のとき黄の面を墨にして文字を黄、B は明のとき地を生成りに、C は暗のとき地を墨に）。D は 3.6.5 |
| 色の対比 | 本文 4.5:1 以上、大きな見出し 3:1 以上（WCAG 2.2 AA）。黄 `#F7CB46` は白地の文字には使わない |
| キーボード | すべてのリンクとボタンを Tab で順に移れる。フォーカスの枠を消さない。最初に「本文へ移る」リンク。A の目次は普通のリンクの並びで、矢印キーの独自操作は作らない |
| 画像の説明 | 実際の画面には何が写っているかの `alt`（英語のページは英語、日本語のページは日本語）。飾りの SVG は `aria-hidden` |
| 動き | `prefers-reduced-motion` で止まる。動かすのは `transform`・`opacity`・SVG の `fill` だけ |
| 禁止 | カーソルに `mix-blend-mode: difference` を使う演出、スクロールを乗っ取る演出 |

---

## 8. まだ決めていないこと・未確認のこと
- 案 D で進めてよいか（持ち主が見本を見て承認する。承認が出るまで実装しない）。
- 案 D の甲板と節の対応（3.6.1 の表）と、サブメニューの項目 `Show Log`・`Settings...` を目次に入れること（3.6.6）。
- 案 D の本番の動き（`timeline-scope` と範囲付きの動きの重ね方）が iOS の Safari 26 で動くか（3.6.4。**未確認**）。
- アプリの英語化が 0.1.0 の公開までに入るか（案 D の "English and Japanese interface" の前提。1.2 の 12）。
- ロゴ（別の担当が 3 案を作成中）。決まったら上部の仮の組みを差し替える。
- 4.2 の、画面一覧のスクリーンショットの撮り直し（確認窓の件）と 2 倍での撮影。
- iOS の Safari での、スクロール連動アニメーションの見え方と速さ（持ち主の iPhone で公開前のプレビューを見てもらう）。
- iOS に Charter が入っているか（C）。
- `ci.yml` に `paths-ignore` を足してよいか（ブランチの保護の設定による。5.9）。
- 英語の文言は見本の段階のもの。実装時に持ち主が確かめる（英語の画面が準備中であることの書き方を含む）。
- `docs/site/` の外にある README.en.md は、まだ Windows の呼び方でメニューを書いている（今回は触っていない。直すなら別の作業で "shortcut menu"・"Control-click" に）。
- 6.1 の各アクションのタグの実在（実装時に確かめる）。

## 9. 見本の作り方

### 9.1 画像
見本は `docs/site/mockups/option-*.html`（外部の読み込み無し。案 D は `?theme=light|dark` で明暗、`?still=1` で動きの無い表示に固定できる。画像は `mockups/img/` と `docs/design/icons/final/app-64.png`）。既定は英語で、`?lang=ja` で日本語、`?hint=1` で「日本語で読む」の案内、`?lit=N`（B）で甲板を N 枚灯した状態に固定する。読んでいる節に合わせた A の目次の墨と B の甲板は、見本では数行の JavaScript で動かしている（本番は CSS の `animation-timeline`）。画像は Playwright（`chromium.launch()`）で撮った。
1. スマートフォン幅は 390×844、パソコン幅は 1440×900。全体の画像は、画像の縦が 7800px 以下になるよう deviceScaleFactor を 2 から下げた（A のスマートフォン 1.7・パソコン 1.75、B 1.64・1.53、C 1.47・2）。最初の画面は 2。撮るときに `document.documentElement.scrollWidth` を測り、横にはみ出していないことを確かめた。
2. 確認用に、パソコン幅とスマートフォン幅の日本語の全体、1920px の全体、820px の最初の画面も撮った（リポジトリには入れていない）。
3. 動きの画像は、パソコン幅でページを 3 か所までスクロールした画面を並べた。比べる画像は、撮った画像を Pillow で並べて作った。
4. 案 D（3 回目）: すべて deviceScaleFactor 2 で撮った。ページ全体の画像は縦が 7800px を超えるため、縮めずに上下 2 つに分けて横に並べた（パソコン幅 5808×5192、スマートフォン幅 1608×5198）。動きの画像は、パソコン幅とスマートフォン幅の両方で、最初の画面・Diff の節・ページの終わりの 3 か所を撮った。説明の文字は Noto Sans CJK JP で、スマートフォンで拡大せずに読めるよう 1 枚で分かる見本は幅 3000px に 46〜104px で組んだ。

### 9.2 日本語の文の推敲（yomiyasu）
見本の日本語の文（日本語に切り替えたときの見出し・本文・注記）は、推敲の手順 yomiyasu 3.4.1（https://github.com/nanaism/yomiyasu 、MIT）で整えた。文書の種類は「紹介記事・宣伝文（promo）」として、見出しのキャッチコピーの言い回しは残し、意味を変えない・情報を足さない範囲で直した。検査（lint と diff）の見直し候補は A 3 件 → 0 件、B 2 件 → 0 件、C 1 件 → 0 件（件数は読みやすさの点数ではない）。主な直し:
- 説明文: 「Terrapin は、〜を出し、〜から〜画面を開く、Mac 用の Git クライアントです。」→「Terrapin は Mac 用の Git クライアントです。〜を出し、〜から〜画面を開きます。」（長い修飾を前に置かず、何の製品かを先に言う）
- 「macOS 14 以降。」→「対応は macOS 14 以降です。」（句だけの文を、何についての文か分かる形に）
- 「ダウンロード ― 準備中」「実際の画面（Commit — sample-shop）」→「ダウンロードは準備中です。」「実際の画面（sample-shop の Commit の画面）」（ダッシュを外す）
- 見出しの短い主題や目的語のあとの読点を外した（「Git は、Finder から始まる。」→「Git は Finder から始まる。」など）。
- 「TortoiseGit の使い勝手を手本にした、無関係の別のソフトです。」→「TortoiseGit の使い勝手を手本にしていますが、TortoiseGit とは無関係の別のソフトです。」（何と無関係かを書く）
英語の文にも、同じ考え方（宣伝文句の調子を抑え、事実を短く書く）を当てた。

案 D（3 回目）の日本語の文も同じ手順で整えた（紹介記事・宣伝文、立場は勧め）。検査の見直し候補は 0 件 → 0 件、差分の意味が変わる恐れは 0 件。直した 2 か所:
- 「画面は英語と日本語で使えます。」→「アプリの画面は英語と日本語に対応します。」（「画面」がこのページの画面とも読めるので、アプリの画面と書く。「使えます」は利用者が選べるように読めるが、言語は Mac の設定で決まるので「対応します」）
- メニューの説明に「Control キーを押しながらクリックしたときに」と「甲羅の」を補った（どの操作で出るメニューか、何の甲板かを、この文だけで分かるように）。
記録はスクラッチパッドに置き、リポジトリには入れていない。

---

## 10. 実装した結果（2026-11-30）

持ち主の承認（「D でおけ」）を受けて、案 D を `site/` に実装した。作り方・動かし方・文言と素材の直し方・公開の流れは [`site/README.md`](../../site/README.md)。確認用の画像は [`built/overview.png`](built/overview.png)。

### 10.1 使ったもの
- Astro **7.4.13**（2026-11-30 に npm の `latest` を確認。https://www.npmjs.com/package/astro ）。Node.js は 22.23.4 以上（https://docs.astro.build/en/install-and-setup/ 。公開のワークフローは 24）。依存は `astro` の 1 つだけ（画像の変換に使う sharp は Astro の依存として入る）。UI の仕組み・Tailwind・アクセス解析は無し。
- JetBrains Mono 2.304 の可変フォントを、太さ 400〜700・英数字と記号だけに絞った woff2（8.5KB）を自前で配る（5.3 の目安の 30〜45KB より小さい）。ライセンスの本文も一緒に配る。
- 公開: `.github/workflows/pages.yml`。`actions/checkout@v7`（最新 v7.0.1）・`withastro/action@v6`（v6.1.4）・`actions/deploy-pages@v5`（v5.0.1）・PR の確認に `actions/setup-node@v7`（v7.1.0）。タグが実在することを `git ls-remote --tags` と各リポジトリのリリースの一覧で確かめた（6.1 の未確認を解消）。

### 10.2 設計との差（と理由）
1. **動きは CSS の `animation-timeline` ではなく、`IntersectionObserver` を使う素の JavaScript（約 20 行）にした**（3.6.4）。
   - MDN の互換性データ（`@mdn/browser-compat-data` 8.1.11）では、`animation-timeline`・`view-timeline`・`timeline-scope`・`animation-range` はどれも Safari・iOS の Safari 26 から対応（https://developer.mozilla.org/en-US/docs/Web/CSS/animation-timeline 、https://developer.mozilla.org/en-US/docs/Web/CSS/timeline-scope ）。一方、WebKit の公式の資料（https://webkit.org/blog/17333/webkit-features-in-safari-26-0/ ）は `animation-timeline: view()` と `animation-range` には触れているが、`timeline-scope` と `view-timeline` には触れていない。3.6.4 の書き方（`timeline-scope` で節の時間軸を甲羅とメニューに渡し、1 つの要素に範囲付きの動きを 2 つ重ねる）が iOS の Safari 26 で Chromium と同じに動くかは、公式の資料からは確実と言えず、iPhone の実機も無い。
   - また「ページの終わりまで来たら最後の節にする」決まり（最後の節が短くても 7 枚目が灯る）は、節ごとの時間軸だけでは書けない。
   - そこで、節が画面の上から 45% の線をまたいだときだけ（`IntersectionObserver`。対応は Safari 12.1 以降、https://developer.mozilla.org/en-US/docs/Web/API/IntersectionObserver ）「いまの節」を数え直し、CSS の変数で色だけを変える形にした。スクロールのたびの計算はしない。設計書の決まり（45% の線、ページの終わり、後ろから前へ灯る順、色だけを 0.35 秒で変える）はそのまま。
   - JavaScript が無い・`IntersectionObserver` が無い・`prefers-reduced-motion: reduce` のときは、完成したアイコンの姿と全項目を最初から出す（3.6.4 の「動かさない表示」）。Safari 26 未満でも JavaScript があれば動く点が設計と違う（動かない理由が無くなったため）。
2. **最初の 1 回だけ、動きの意味を 1 行で示す**: 読み始め（最初の画面）の間だけ、"HEAD → start · 1/7" の下に "Scroll down. The plates light up one by one and end as the app icon." ／「下へ読み進めると甲羅の甲板が 1 枚ずつ灯り、最後に甲羅がアプリのアイコンと同じ姿になります。」を出す（3.6.6 の「読まない人には飾りに見える」への手当て）。読み始めると消える。
3. **アプリの画面の言葉**: 見本の "English and Japanese interface." は、英語化がまだアプリに入っていないため、今は "Japanese interface. English is in progress." ／「アプリの画面は今は日本語だけで、英語の画面は準備中です。」を出す。`site/src/content/release.json` の `uiLanguages` に `"en"` を足すと、見本の文に切り替わる（1.2 の 12、5.6）。
4. **文言のデータ**は YAML ではなく JSON（`site/src/content/copy/en.json`・`ja.json`）。Astro は JSON を追加の部品なしで読めるため。キーが食い違うとビルドを止める仕組みは 5.6 のとおり（`site/src/lib/copy.ts`）。
5. **動く環境の表**: macOS 26.7.2 の行を "tests, build, smoke test, UI tests" ／「テスト・ビルド・疎通確認・画面操作」にした（見本は smoke test が抜けていた。`README.md` と `docs/VERIFICATION.md` に合わせた）。
6. **画面の絵**: Commit の画面は `docs/screenshots/` の新しい絵（ライト・ダーク）に替え、ページの明暗に合わせて出し分ける。スマートフォン幅ではその左上 620×300 を切り出して出す（見本と同じ考え方）。Finder と Log は見本と同じ絵。どれも 1 倍の絵なので、元の幅より大きくは出さない（CSS で `width: fit-content` と `max-width: 100%`）。WebP に変換して配る。描いた画面は無い。
7. **ロゴ・favicon・OGP**: 確定した L2（`docs/design/logo/final/`、`docs/site/assets/`）を `site/src/assets/brand/` に写して使う。上部は高さ 28px、フッターは 22px、明暗で出し分け（3.6.3 の見本どおり）。
8. **OGP の書体**: OGP 画像（`docs/site/assets/ogp.png`）の見出しは Inter で描かれている。サイトの見出しは、Apple の端末ではシステムの書体（SF Pro）で、SF は画像に焼き込んで配れない（5.3）。Inter は見本で SF の代わりに使ってきた書体で、太さと字間も見本の見出しに近いので、**OGP は今のまま Inter にそろえておく**（撮り直さない）。
9. **書体の並び**: `-apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Inter, "Helvetica Neue", "Hiragino Sans", …`。Inter は配らない（入っている端末だけで効く）。確認の画像は Linux で撮ったので、見本と同じく Inter を当てて撮った。
10. **明暗の切り替えのボタン**は JavaScript が無いと動かないので、そのときは出さない（明暗は端末の設定に従う）。
11. **フォーカスの枠**: 暗い表示は黄、明るい表示は墨にした（生成りの地に黄の枠は 1.31:1 で見えないため）。

### 10.3 確かめたこと
- **リンクと画像**: ビルドした `dist/` を `/Terrapin/` の下で配信し、Playwright で 2 ページを開いて、全部の `a`・`img`・`source` の `srcset`・`link`・`og:image`/`og:url` を集め、内部の 15 件を取り直した。200 以外は 0 件、読み込み中の 400 以上の応答も 0 件、ページ内のリンク先（`#commit` など）も全部ある。外のリンクは GitHub のリポジトリ（200）と `CHANGELOG.md`（`main` にまだ無いので今は 404。この変更が `main` に入ると有効になる）。
- **見た目**: 幅 390・820・1440・1920px × 英語・日本語 × 明・暗 × 読み始め・途中・読み終わり（48 枚）と、各組みのページ全体を撮って見た。横のはみ出しは 0。直したこと: 日本語の動く環境の表で「コマンドラインツー／ル」と語の途中で割れた → 句で折り返す単位にした。スマートフォン幅の「日本語で読む」の案内で「読／む」「閉じ／る」と割れた → 折り返さない指定にした。
- **JavaScript を無効**にした表示（全部の文が出る。甲羅は完成形、メニューは全部の項目）、**動きを減らす設定**の表示（同じく完成形で、帯も出ない）を撮った。
- **日本語の端末**で英語のページを開くと、上に案内が出て、移動はしない。閉じると次から出ない。
- **キーボード**: Tab の順は「本文へ移る」→ ロゴ → English → 日本語 → 明暗 → メニューの 7 項目 → フッターのリンク。どれも 2px の枠が見える。「本文へ移る」で `#main` へ、メニューの項目で各節へ移り、その節の甲板が灯る。明暗のボタンは Enter で 自動 → 明 → 暗 と変わり、読み上げの名前も "Appearance: Light" のように変わる。見出しは h1 が 1 つ、各節が h2、動く環境の中が h3。画像の代替の文は英語のページは英語、日本語のページは日本語。飾りの SVG は `aria-hidden`。
- **色の対比**（WCAG 2.x の式で計算）: 暗い表示は文字 14.30、補助の文字 7.63（面の上 6.93）、いまの項目（黄に墨）10.89、札 11.20。明るい表示は文字 12.83、補助の文字 5.65（面の上 6.22）、いまの項目 9.77、札 12.83。どれも AA（4.5:1）以上。フォーカスの枠は暗い表示 10.89、明るい表示 12.83。明るい表示の「まだの甲板」と黄の甲板の明暗の差は小さい（1.01）が、甲板は継ぎ目の線で形が分かれ、いまの節は "HEAD → …" の文字とメニューの黄の行でも示している（3.6.5 の配色のまま）。
- **重さ**（最初の表示に読むもの。HTML は gzip した大きさ）: 英語・暗い表示・390px で 7 ファイル 56KB（HTML 9.8KB、CSS は HTML の中、JavaScript も HTML の中で約 2.5KB、書体 8.5KB、ロゴ 2 枚、画面の絵 3 枚）。1440px で 59KB、ページ全体でも 69KB。7 章の目標（最初の画面 250KB 以下、全体 1MB 以下、HTML・CSS・JS 60KB 以下、書体 45KB 以下）に収まる。
- **Lighthouse 13.6.0**（Chromium、`--headless --no-sandbox`、手元の配信）: モバイル・パソコンとも、英語・日本語とも、性能 100・アクセシビリティ 100・ベストプラクティス 100・SEO 100。モバイルの最大の要素の表示は 0.8 秒（7 章の目標 2.0 秒以内）。

### 10.4 未確認のこと
- iPhone・iPad・Mac の Safari での実際の見え方と動き（実機が無い）。Linux の Chromium で撮った画像だけで確かめた。
- SF Pro・ヒラギノでの組み（Linux には無い。Inter と Noto Sans CJK JP で代わりに確かめた）。
- 公開のワークフローを GitHub の上で動かすこと（Pages の設定がまだで、push もしていない）。PR の確認のジョブで Node 24 を使うこと（手元は Node 22.23.5 でビルドした）。
- `ci.yml` に `paths-ignore` を足すかどうか（5.9。今のブランチの保護の設定を見られなかった）。
