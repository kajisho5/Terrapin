// @ts-check
import { defineConfig } from 'astro/config';

// GitHub Pages（https://kajisho5.github.io/Terrapin/）に出す。
// 手順: https://docs.astro.build/en/guides/deploy/github/
export default defineConfig({
  site: 'https://kajisho5.github.io',
  base: '/Terrapin',
  trailingSlash: 'always',
  // 英語が既定で /Terrapin/、日本語は /Terrapin/ja/。端末の言語で自動では移さない（設計書 1.5）。
  i18n: {
    defaultLocale: 'en',
    locales: ['en', 'ja'],
    routing: { prefixDefaultLocale: false },
  },
  build: {
    // CSS は 1 ページ分だけなので、別のファイルにせず HTML に入れる（往復を 1 回減らす）。
    inlineStylesheets: 'always',
  },
  devToolbar: { enabled: false },
  // ロゴなどの小さな絵も HTML に埋め込まず、別のファイルにする（2 ページで共有でき、差し替えが分かりやすい）。
  vite: { build: { assetsInlineLimit: 0 } },
});
