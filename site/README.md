# Terrapin 紹介サイト（GitHub Pages）

Terrapin の紹介サイトの本体。設計は [`docs/site/DESIGN.md`](../docs/site/DESIGN.md)（統合案 D「メニューと甲羅」、3.6）、見本は [`docs/site/mockups/option-d.html`](../docs/site/mockups/option-d.html)。

- 公開先: https://kajisho5.github.io/Terrapin/ （英語、既定）／ https://kajisho5.github.io/Terrapin/ja/ （日本語）
- アプリのビルドとは無関係（`project.yml` の対象外。`ci.yml` も見ない）。
- 外への計測（アクセス解析）・Cookie・外部の CDN の読み込みは無い。書体も絵も全部このサイトから配る。

## 使っているもの

| もの | バージョン | 根拠 |
|---|---|---|
| Astro | **7.4.13**（2026-11-18 公開。npm の `latest`。beta・RC ではない） | https://www.npmjs.com/package/astro （`npm view astro dist-tags.latest` で 2026-11-30 に確認） |
| Node.js | **22.23.4 以上**（v23 のような奇数のメジャーバージョンは不可）。公開のワークフローは 24 | Astro の文書 https://docs.astro.build/en/install-and-setup/ と、`astro` の `engines`（`node >=22.23.4`）。手元の確認は 22.23.5 |
| sharp 0.35.6 | Astro の依存として自動で入る（画像を WebP にする）。自分では足していない | `package-lock.json` |
| JetBrains Mono 2.304 | 可変フォントを太さ 400〜700、英数字と記号（Basic Latin・`·`・`…`・矢印・`▸`・ダッシュ）だけに絞った woff2（8.5KB） | 公式の配布 https://github.com/JetBrains/JetBrainsMono/releases/tag/v2.304 の `fonts/variable/JetBrainsMono[wght].ttf`。SIL Open Font License 1.1（予約された書体名の宣言なし）。ライセンスの本文を `public/fonts/JetBrainsMono-OFL.txt` として一緒に配る |

`package.json` の依存は `astro` の 1 つだけ（バージョンは固定。`package-lock.json` もコミットする）。React などの UI の仕組み、Tailwind、アクセス解析は入れていない。動きは CSS と素の JavaScript（約 2.5KB、HTML に直接書いている）。

サブセットの作り方（書体を差し替えるとき。fonttools 4.60.1 と brotli 1.1.0 を一時的な venv に入れて実行した）:

```sh
fonttools varLib.instancer "JetBrainsMono[wght].ttf" wght=400:700 -o jbm-400-700.ttf
pyftsubset jbm-400-700.ttf --unicodes="U+0020-007E,U+00A0,U+00B7,U+2026,U+2190-2193,U+25B8,U+2014,U+2013" \
  --layout-features="kern" --flavor=woff2 --output-file=src/assets/fonts/JetBrainsMono-subset.woff2
```

## 動かし方

```sh
cd site
npm ci            # 依存を入れる（package-lock.json のとおり）
npm run dev       # 手元で開く（http://localhost:4321/Terrapin/）
npm run build     # dist/ に静的なファイルを作る
npm run preview   # dist/ を手元で配信して確かめる
```

`base` が `/Terrapin` なので、手元でも URL は `/Terrapin/` から始まる。

## つくり

```
site/
  astro.config.mjs            # site・base（/Terrapin）・言語（en が既定、ja は /ja/）
  src/content/copy/en.json    # 文言（英語。基準）
  src/content/copy/ja.json    # 文言（日本語。キーは en と同じ）
  src/content/menu.json       # ショートカットメニューの項目（製品と同じ文言）と甲板の対応
  src/content/release.json    # 公開の状態・対応 OS・アプリの画面の言葉
  src/lib/copy.ts             # 文言の読み込み。en と ja のキーが食い違うとビルドを止める
  src/lib/screens.ts          # 画面の絵をページの言語で選ぶ（英語の絵がそろっていなければ日本語の絵）
  src/layouts/BaseLayout.astro# <head>（題名・説明・canonical・hreflang・OGP）、上部、日本語の案内、フッター
  src/components/Home.astro   # 1 ページの本体（最初の画面・メニューと甲羅・7 つの節）と、動きの JavaScript
  src/components/Shot.astro   # 実際の画面の絵（明暗の出し分け・スマートフォンの切り出し・WebP）
  src/styles/site.css         # 見た目のすべて（色・明暗・組み・動き）
  src/assets/brand/           # ロゴ・favicon・OGP（差し替えはここだけ）
  src/assets/screens/         # 実際の画面の絵（日本語の画面。英語の画面は en/ の下に同じ名前で置く）
  src/assets/fonts/           # JetBrains Mono のサブセット
  public/fonts/               # 書体のライセンス
```

### 動き（甲羅とメニュー）
- メニューの項目＝節＝甲羅の甲板 1 枚。いま読んでいる節（節の上端が画面の上から 45% の線を越えた最後の節。ページの終わりでは最後の節）の項目と甲板が黄（HEAD）、読んだ甲板は生成り（明るい表示では墨）、まだの甲板は暗い。
- 「いまの節」は `IntersectionObserver` で、節が 45% の線をまたいだときだけ数え直す（`Home.astro` の最後の `<script>`）。色は CSS の変数（`--f1`〜`--f7`）で、変わるのは色だけ。
- JavaScript が無い・`IntersectionObserver` が無い・「視差効果を減らす」（`prefers-reduced-motion: reduce`）のときは `live` の印が付かず、完成したアイコンの姿と全項目を最初から出す（内容は欠けない）。
- CSS だけのスクロール連動（`animation-timeline` など）にしなかった理由は `docs/site/DESIGN.md` の「実装した結果」。

## 文言の直し方
1. `src/content/copy/en.json` と `ja.json` の同じキーを直す。キーを足すときは両方に足す（片方だけだとビルドが止まる）。
2. 文字列の配列（見出しなど）は句ごとに分けたもの。句の中では折り返さない。英語は句の間に空白が入る。
3. 文の中の `` `git` `` のようにバッククォートで囲んだ所は等幅（`<code>`）になる。ほかの HTML は書けない（文字のまま出る）。
4. 日本語は英語から訳さず、同じ事実を日本語として書く。足す・変える日本語は、推敲の手順 yomiyasu（`/home/user/nanaism/yomiyasu/skills/yomiyasu/SKILL.md`）で整え、検査は `python3 …/scripts/yomiyasu_check.py run …` で行う。記録はリポジトリに入れない。
5. 言葉の決まり: Mac の操作は "Control-click"・"shortcut menu"／「Control キーを押しながらクリック」「ショートカットメニュー」。version は「バージョン」と書く（漢字 1 字の言い方は禁止。`docs/` の決まりと同じ）。実在の人名を書かない。
6. 事実は `README.md`・`CHANGELOG.md`・`docs/VERIFICATION.md` と合わせる。

### アプリの画面の言葉（英語化の切り替え）
`src/content/release.json` の `"uiLanguages": ["ja"]` を `["ja", "en"]` にすると、最初の画面の 1 行が "Japanese interface. English is in progress." ／「アプリの画面は今は日本語だけで、英語の画面は準備中です。」から "English and Japanese interface." ／「アプリの画面は英語と日本語に対応します。」に変わる（`src/lib/copy.ts` の `uiLanguageFact`）。英語化がアプリに入ってから切り替える。英語のページの絵の説明の "captured with the Japanese interface" は、英語の絵がそろうと外れる（`src/lib/screens.ts`）。

### 公開の状態
`release.json` の `status` は `unreleased` か `released`（ほかの値はビルドを失敗させる。`src/lib/copy.ts`）。`unreleased` の間、Download は押せない表示（"coming soon"／「準備中」）で、最初の画面とページの説明（meta description）に「未公開」の文が出る。`released` にすると、Download が GitHub の最新のリリース（`<repoUrl>/releases/latest`）へのリンクになり、「未公開」の文が消える。リンクにバージョンの番号は入れていないので、バージョンが上がっても変わらない。`status` と `version` は手で書き換えず、公開の準備の `python3 Scripts/bump-version.py`（リポジトリの最上位で実行。`docs/RELEASING.md`）で直す。

## 素材の差し替え
すべて `src/assets/brand/` にある。同じ名前で上書きすれば、ビルドで新しいファイル名（中身のハッシュ付き）になり、HTML の参照も変わる。

| ファイル | 今の中身（出どころ） | 使う所 |
|---|---|---|
| `horizontal-small-dark.svg` | 確定したロゴ L2 の横組み・高さ 32px 以下用・暗い地用（`docs/design/logo/final/horizontal-small-dark.svg` の写し） | 上部（高さ 28px）とフッター（22px）。暗い表示 |
| `horizontal-small-light.svg` | 同じく明るい地用（`docs/design/logo/final/horizontal-small-light.svg`） | 同じ。明るい表示 |
| `favicon.svg` | `docs/site/assets/favicon.svg`（`symbol-small-light.svg` の写し） | `<link rel="icon">` |
| `favicon-32.png` | `docs/site/assets/favicon-32.png` | SVG の favicon を使えないブラウザ |
| `apple-touch-icon.png` | `docs/site/assets/apple-touch-icon.png`（180×180） | ホーム画面に追加したとき |
| `ogp.png` | `docs/site/assets/ogp.png`（1200×630。作り方は `docs/design/logo/render-final.mjs`） | `og:image`（英語・日本語のページで共通） |

ロゴの使い方の決まり（余白は高さの 1/4、横組みは高さ 20px 以上、明るい地は角丸の地つき）は `docs/design/logo/README.md`。

実際の画面の絵は `src/assets/screens/`。どれも本物（偽の画面は使わない）で、1 倍で撮った絵なので、元の幅より大きくは出さない。

| ファイル | 出どころ |
|---|---|
| `commit-light.png`・`commit-dark.png` | `docs/screenshots/`（Mac の実行機で撮った画面。実行 46395316112 の画面一覧の成果物） |
| `commit-light-crop.png`・`commit-dark-crop.png` | 上の 2 枚の左上 620×300 を切り出したもの（スマートフォン用） |
| `finder-badges.png` | `docs/site/mockups/img/finder-badges.png`（CI で撮った Finder のバッジ。`docs/design/phase2-ci-badges.png` から切り出し） |
| `log-graph-dark.png` | 画面一覧の成果物（実行 46395316112）の `log--dark.png` の左上 352×194（x 0・y 72 から）。HEAD は黄の地に墨の文字 |

撮り直した絵を使うときは、ここを差し替える（2 倍で撮った絵なら、`Shot.astro` で幅を半分にして出す）。

英語の画面の絵は `src/assets/screens/en/` に同じ名前で置く（今は無い）。5 枚がそろっていれば英語のページに英語の絵が出て、欠けていれば日本語の画面の絵が出る（`src/lib/screens.ts`）。写す手順は `docs/LOCALIZATION.md` の「README と紹介サイトの画面の絵」。

## 公開の流れ
1. 持ち主が 1 回だけ: https://github.com/kajisho5/Terrapin/settings/pages の「Build and deployment」→「Source」を「GitHub Actions」にする。
2. `main` に `site/**` か `.github/workflows/pages.yml` の変更が入ると、`.github/workflows/pages.yml` が動く: `withastro/action@v6` でビルドして成果物を上げ、`actions/deploy-pages@v5` で公開する（Linux の実行機、Node 24）。
3. プルリクエストでは公開せず、同じ変更の範囲のときだけ、`npm ci` と `npm run build` が通るかを確かめる。
4. 手で動かすときは Actions の「Pages」→「Run workflow」。
