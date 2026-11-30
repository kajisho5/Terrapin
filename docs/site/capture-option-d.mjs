// 紹介サイトの統合案 D の見本（mockups/option-d.html）を撮って、見本の画像 7 枚を作る。
// 使い方: node docs/site/capture-option-d.mjs
// 必要なもの: Playwright と Chromium（docs/design/logo/render.mjs と同じ）。日本語は端末の Noto Sans CJK JP、
// 見本の英語は Inter と JetBrains Mono（mockups/option-d.html の書体の指定のとおり。端末に入っているもの）。
//
// 撮る条件（どれも deviceScaleFactor 2）
//   パソコン幅 1440×900、スマートフォン幅 390×844。明暗は端末の設定（Playwright の colorScheme）で、暗い表示が既定。
//   動きの途中は「Diff の節の上端が画面の上から 30% に来た所」、読み終わりはページの終わり。
//
// 書き出すもの（docs/site/）
//   option-d-desktop.png      パソコン幅のページ全体（英語）。縦が長いので、上半分と下半分を横に並べる
//   option-d.png              スマートフォン幅のページ全体（英語）。同じく上下 2 つを横に並べる
//   option-d-desktop-ja.png   パソコン幅の最初の画面（日本語）
//   option-d-ja.png           スマートフォン幅の最初の画面（日本語）
//   option-d-light.png        明るい表示の最初の画面（パソコン幅・スマートフォン幅）
//   option-d-motion.png       動き（読み始め・途中・読み終わり。上がパソコン幅、下がスマートフォン幅）
//   option-d-overview.png     1 枚で分かる見本
// 最後に、どの撮り方でも横のはみ出し（scrollWidth が画面の幅を超える）が無いことを確かめる（あれば終了コード 1）。
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const PAGE = pathToFileURL(join(HERE, 'mockups', 'option-d.html')).href;
const FONT = `'Noto Sans CJK JP', 'Hiragino Sans', sans-serif`;
const BG = '#ECE7DC';
const DESK = { width: 1440, height: 900 };
const PHONE = { width: 390, height: 844 };

const { chromium } = createRequire(import.meta.url)('playwright');
const browser = await chromium.launch();
const overflow = [];

async function open(viewport, query) {
  // 明暗は端末の設定（prefers-color-scheme）で切り替える。切り替えのボタンは「Auto」のまま写る
  const colorScheme = query.includes('light') ? 'light' : 'dark';
  query = query.replace(/(^|&)(dark|light)/, '');
  const page = await browser.newPage({ viewport, deviceScaleFactor: 2, colorScheme });
  await page.goto(`${PAGE}?${query}`);
  await page.evaluate(() => document.fonts.ready);
  await page.waitForLoadState('networkidle');
  const sw = await page.evaluate(() => document.documentElement.scrollWidth);
  if (sw > viewport.width) overflow.push(`${viewport.width}px ${query}: scrollWidth ${sw}`);
  return page;
}
async function at(page, where) {
  await page.evaluate((w) => {
    const d = document.documentElement;
    let y = 0;
    if (w === 'end') y = d.scrollHeight;
    else if (w === 'rig') y = document.querySelector('.rig').getBoundingClientRect().top + scrollY - 150;
    else if (w) y = document.getElementById(w).getBoundingClientRect().top + scrollY - innerHeight * 0.3;
    scrollTo(0, y);
    dispatchEvent(new Event('scroll'));
  }, where);
  await page.waitForTimeout(500);   // 甲板の色の切り替え（0.35 秒）を待つ
}
const png = (buf) => `data:image/png;base64,${buf.toString('base64')}`;
async function view(viewport, query, where = null) {
  const page = await open(viewport, query);
  await at(page, where);
  const buf = await page.screenshot();
  await page.close();
  return buf;
}
async function full(viewport, query) {
  const page = await open(viewport, query);
  const h = await page.evaluate(() => document.documentElement.scrollHeight);
  const buf = await page.screenshot({ fullPage: true });
  await page.close();
  return { buf, h };
}
// 合成用のページ（1 倍の CSS 画素で組み、2 倍で書き出す）
async function compose(html, path, width) {
  const page = await browser.newPage({ viewport: { width, height: 600 }, deviceScaleFactor: 2 });
  await page.setContent(`<!doctype html><meta charset="utf-8"><style>*{box-sizing:border-box;margin:0;padding:0}body{background:${BG};font-family:${FONT};color:#25262B}
    .f{border:1px solid rgba(37,38,43,.25);display:block}</style>${html}`);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path, fullPage: true });
  await page.close();
}
// ページ全体を上下 2 つに分けて横に並べる（縦が 7800px を超えないように）
async function halves(viewport, query, path) {
  const { buf, h } = await full(viewport, query);
  const half = Math.ceil(h / 2), w = viewport.width, gap = 24;
  const cell = (top) => `<div style="width:${w}px;height:${half}px;background:url(${png(buf)}) 0 ${-top}px / ${w}px ${h}px no-repeat"></div>`;
  await compose(`<div style="display:flex;gap:${gap}px;background:${BG}">${cell(0)}${cell(half)}</div>`, path, w * 2 + gap);
}

const shot = (buf, w) => `<img class="f" src="${png(buf)}" style="width:${w}px">`;
const cap = (t, s = '') => `<div style="font-size:22px;font-weight:700;margin-top:12px">${t}</div>${s ? `<div style="font-size:18px;color:#5B5C63;line-height:1.55;margin-top:4px">${s}</div>` : ''}`;

// ---------------------------------------------------------------- 撮影
const deskTop = await view(DESK, 'dark');
const phoneTop = await view(PHONE, 'dark');
const deskJa = await view(DESK, 'dark&lang=ja');
const phoneJa = await view(PHONE, 'dark&lang=ja');
const lightDesk = await view(DESK, 'light');
const lightPhone = await view(PHONE, 'light');
const motionDesk = [await view(DESK, 'dark'), await view(DESK, 'dark', 'diff'), await view(DESK, 'dark', 'end')];
const motionPhone = [await view(PHONE, 'dark', 'rig'), await view(PHONE, 'dark', 'diff'), await view(PHONE, 'dark', 'end')];

await halves(DESK, 'dark', join(HERE, 'option-d-desktop.png'));
await halves(PHONE, 'dark', join(HERE, 'option-d.png'));
const plain = async (buf, w, h, path) => compose(`<img src="${png(buf)}" style="width:${w}px;height:${h}px;display:block">`, path, w);
await plain(deskJa, DESK.width, DESK.height, join(HERE, 'option-d-desktop-ja.png'));
await plain(phoneJa, PHONE.width, PHONE.height, join(HERE, 'option-d-ja.png'));

const MOTION = [
  ['1. 読み始め', '後ろの 1 枚と Control-click の行が黄（HEAD）。ほかはまだ暗い。'],
  ['2. 途中（Diff の節）', '読んだ 3 枚は生成り、いま読んでいる 4 枚目と Diff の行が黄。'],
  ['3. 読み終わり', '7 枚すべてが灯り、いちばん前の 1 枚が黄。アイコンと同じ姿になる。'],
];
const PHONE_NOTE = ['甲羅とメニューは最初の画面の中にある。', '最初の画面を過ぎると、上に 1 行の帯（小さな甲羅・HEAD・いまの項目）が固定される。', '帯の甲羅も完成する。帯は本文の上に重なるだけで、本文は欠けない。'];
await compose(`<div style="padding:28px 24px 40px;width:2000px">
  <div style="font-size:30px;font-weight:700">案 D の動き: 読んでいる節の項目と甲板が黄（HEAD）に灯り、読んだ甲板は生成りになる</div>
  <div style="display:grid;grid-template-columns:repeat(3,1fr);gap:24px;margin-top:20px">${motionDesk.map((b, i) => `<div>${shot(b, 626)}${cap(`${MOTION[i][0]}（パソコン幅）`, MOTION[i][1])}</div>`).join('')}</div>
  <div style="display:grid;grid-template-columns:repeat(3,1fr);gap:24px;margin-top:40px">${motionPhone.map((b, i) => `<div style="display:flex;gap:16px">${shot(b, 286)}<div>${cap(MOTION[i][0], `（スマートフォン幅）<br>${PHONE_NOTE[i]}`)}</div></div>`).join('')}</div>
</div>`, join(HERE, 'option-d-motion.png'), 2000);

await compose(`<div style="padding:28px 32px 32px;width:1240px">
  <div style="font-size:26px;font-weight:700">案 D の明るい表示（最初の画面）: 生成りの地に墨の文字。黄は HEAD の 1 か所だけ</div>
  <div style="display:flex;gap:20px;margin-top:20px;align-items:flex-start">
    <div>${shot(lightDesk, 1440 * 0.6)}${cap('パソコン幅 1440px')}</div><div>${shot(lightPhone, 390 * 0.65)}${cap('スマートフォン幅 390px')}</div></div>
</div>`, join(HERE, 'option-d-light.png'), 1240);

await compose(`<div style="padding:36px 32px 40px;width:1316px">
  <div style="display:flex;align-items:baseline;gap:20px"><div style="font-size:44px;font-weight:700">Terrapin 紹介サイト 案 D</div><div style="font-size:26px;color:#5B5C63">A を土台に B の動きを合わせた案</div></div>
  <div style="font-size:24px;line-height:1.6;margin-top:10px">メニューの項目＝節＝甲羅の甲板 1 枚。いま読んでいる項目と甲板が黄（HEAD）に灯り、読み終わるとアイコンが完成する。上部とフッターは確定したロゴ（L2）。</div>
  <div style="display:flex;gap:24px;margin-top:20px;align-items:flex-start">
    <div>${shot(deskTop, 930)}${cap('パソコン幅 1440px・最初の画面（英語・墨の地）')}</div>
    <div>${shot(phoneTop, 270)}${cap('スマートフォン幅 390px')}</div></div>
  <div style="font-size:32px;font-weight:700;margin-top:36px">動き（読み始め → 途中 → 読み終わり）</div>
  <div style="display:grid;grid-template-columns:repeat(3,1fr);gap:18px;margin-top:14px">${motionDesk.map((b, i) => `<div>${shot(b, 392)}${cap(MOTION[i][0], MOTION[i][1])}</div>`).join('')}</div>
  <div style="font-size:32px;font-weight:700;margin-top:36px">明るい表示</div>
  <div style="display:flex;gap:24px;margin-top:14px;align-items:flex-start">${shot(lightDesk, 810)}${shot(lightPhone, 236)}</div>
  <div style="font-size:20px;color:#5B5C63;line-height:1.6;margin-top:14px">生成りの地に墨の文字。読んだ甲板は墨、まだの甲板は薄い色。黄は HEAD の 1 か所だけ。ロゴは明るい表示で角丸の地つき、暗い表示で生成りの甲羅だけ。<br>見本: docs/site/mockups/option-d.html（?lang=ja で日本語、?still=1 で動きの無い表示）。画面の絵は本物のみ。</div>
</div>`, join(HERE, 'option-d-overview.png'), 1316);

await browser.close();
if (overflow.length) { console.error(`横にはみ出している: ${overflow.join(' / ')}`); process.exitCode = 1; } else console.log('done（横のはみ出しなし）');
