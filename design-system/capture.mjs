// design-system/index.html を撮り、確認用の画像を 2 枚作る（Playwright と Chromium）。
//   docs/design/design-system.png        パソコン幅 1440px・明るい表示・上から 2400px（倍率 1）
//   docs/design/design-system-phone.png  スマートフォン幅 390px・暗い表示・上から 3600px（倍率 2）
// どちらも数百 KB に収まる大きさにしてある。ページ全体を見るときは index.html をブラウザで開く。
// 使い方: node design-system/capture.mjs
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// playwright は環境にあらかじめ入っているものを使う（import では見つからない場所にあるため require で読む）。
const { chromium } = createRequire(import.meta.url)('playwright');

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '..');
const PAGE = 'file://' + join(HERE, 'index.html');
const SHOTS = [
  { file: 'design-system.png', width: 1440, scheme: 'light', scale: 1, height: 2400 },
  { file: 'design-system-phone.png', width: 390, scheme: 'dark', scale: 2, height: 3600 },
];

const browser = await chromium.launch();
let failed = false;
for (const shot of SHOTS) {
  const context = await browser.newContext({
    viewport: { width: shot.width, height: 900 },
    deviceScaleFactor: shot.scale,
    colorScheme: shot.scheme,
  });
  const page = await context.newPage();
  await page.goto(PAGE, { waitUntil: 'load' });
  const full = await page.evaluate(() => document.documentElement.scrollHeight);
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth > innerWidth);
  if (overflow) {
    console.error(`${shot.file}: 幅 ${shot.width}px で横にはみ出している`);
    failed = true;
  }
  await page.screenshot({
    path: join(ROOT, 'docs', 'design', shot.file),
    clip: { x: 0, y: 0, width: shot.width, height: Math.min(full, shot.height) },
  });
  await context.close();
}
await browser.close();
process.exit(failed ? 1 : 0);
