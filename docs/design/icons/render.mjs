// アイコン 3 案の描き出し。
// 使い方: node docs/design/icons/render.mjs   （Playwright と Chromium が入っていること）
//
// 各案のフォルダ（option-a / -b / -c）にある SVG から次を作る。
//   app-16.png … app-1024.png   アプリアイコン（角を丸める前の正方形。角はシステムが付ける）
//   menubar-16.png / menubar-16@2x.png   メニューバー用のテンプレート画像（黒と透明だけ）
//   preview-menubar.png   ライト・ダークのメニューバーに載せた見本
//   preview-small.png     16px・32px を拡大して潰れを見るための画像
// あわせて docs/design/icon-options.png（3 案の比較）と icon-option-a/b/c.png（各案の詳細）を作る。
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// Playwright は全体に入っているものを使う（NODE_PATH も見るよう require で読む）
const { chromium } = createRequire(import.meta.url)('playwright');

const HERE = dirname(fileURLToPath(import.meta.url));
const DESIGN = join(HERE, '..');
const SIZES = [16, 32, 64, 128, 256, 512, 1024];
const FONT = `'Noto Sans CJK JP', 'Hiragino Sans', 'Hiragino Kaku Gothic ProN', sans-serif`;

// 案ごとの説明（比較用の画像と README で同じ言い方をする）
const OPTIONS = [
  {
    id: 'a', name: 'A 六角の甲羅',
    aim: 'バッジと同じ六角形を 7 枚組み、1 枚だけ「変更あり」の橙にした甲羅',
    // 大きさ専用の絵（ここに無い大きさは app.svg から描く）
    small: { 16: 'app-16.svg' },
  },
  {
    id: 'b', name: 'B 枝分かれの甲羅',
    aim: '甲羅の継ぎ目を Git の枝分かれと合流に見立てた、上から見た甲羅',
    small: { 16: 'app-16.svg', 32: 'app-16.svg' },
  },
  {
    id: 'c', name: 'C 横向きの亀',
    aim: '横を向いた淡水の亀を少ない形で描いた、親しみのある絵',
    small: { 16: 'app-16.svg' },
  },
];

const read = (p) => readFileSync(p, 'utf8');
const b64 = (buf) => Buffer.from(buf).toString('base64');
const svgURL = (text) => `data:image/svg+xml;base64,${b64(text)}`;
const pngURL = (path) => `data:image/png;base64,${b64(readFileSync(path))}`;

// 角の丸め（見本用の近似）。実際の形はシステムがかけるマスクで決まる。
function squirclePath(size, n = 5, steps = 256) {
  const r = size / 2;
  const pts = [];
  for (let i = 0; i < steps; i++) {
    const t = (i / steps) * Math.PI * 2;
    const c = Math.cos(t), s = Math.sin(t);
    const x = Math.sign(c) * Math.abs(c) ** (2 / n);
    const y = Math.sign(s) * Math.abs(s) ** (2 / n);
    pts.push(`${(r + r * x).toFixed(2)},${(r + r * y).toFixed(2)}`);
  }
  return `M${pts.join(' L')} Z`;
}
const MASK = svgURL(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><path d="${squirclePath(100)}"/></svg>`);
const masked = (src, css, extra = '') =>
  `<img src="${src}" style="${css};-webkit-mask-image:url('${MASK}');-webkit-mask-size:100% 100%;mask-image:url('${MASK}');mask-size:100% 100%" ${extra}>`;

const browser = await chromium.launch();

async function shot(html, width, height, path, { scale = 1, transparent = false } = {}) {
  const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: scale });
  await page.setContent(`<!doctype html><html><head><meta charset="utf-8"><style>
    *{box-sizing:border-box;margin:0;padding:0} html,body{width:${width}px;height:${height}px;overflow:hidden;
    background:${transparent ? 'transparent' : '#fff'};font-family:${FONT}}</style></head><body>${html}</body></html>`);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path, omitBackground: transparent, clip: { x: 0, y: 0, width, height } });
  await page.close();
}

// ---------------------------------------------------------------- 各案の素材
for (const o of OPTIONS) {
  const dir = join(HERE, `option-${o.id}`);
  for (const s of SIZES) {
    const src = svgURL(read(join(dir, o.small[s] ?? 'app.svg')));
    await shot(`<img src="${src}" width="${s}" height="${s}" style="display:block">`, s, s, join(dir, `app-${s}.png`));
  }
  // 高さは 16pt。幅は絵に合わせる（C は横長なので 20pt）
  const tpl = read(join(dir, 'menubar.svg'));
  const w = o.tplWidth = Number(/width="([\d.]+)"/.exec(tpl)[1]);
  const img = `<img src="${svgURL(tpl)}" width="${w}" height="16" style="display:block">`;
  await shot(img, w, 16, join(dir, 'menubar-16.png'), { transparent: true });
  await shot(img, w, 16, join(dir, 'menubar-16@2x.png'), { transparent: true, scale: 2 });
}

// メニューバーの見本。テンプレート画像は黒い部分にシステムが色を塗るので、ダークでは白にする。
function menubar(o, dark, zoom = 1) {
  const dir = join(HERE, `option-${o.id}`);
  const src = pngURL(join(dir, 'menubar-16@2x.png'));
  const bg = dark ? '#2B2C31' : '#ECECEE';
  const fg = dark ? 'rgba(255,255,255,0.92)' : 'rgba(0,0,0,0.85)';
  const filter = dark ? 'invert(1)' : 'none';
  const z = zoom;
  const ph = (w) => `<span style="display:inline-block;width:${w * z}px;height:${12 * z}px;border-radius:${3 * z}px;background:${fg};opacity:.28"></span>`;
  return `<div style="height:${24 * z}px;background:${bg};display:flex;align-items:center;justify-content:flex-end;gap:${14 * z}px;padding:0 ${12 * z}px;color:${fg};font-size:${13 * z}px;border-radius:${6 * z}px;overflow:hidden">
    ${ph(16)}${ph(16)}
    <img src="${src}" style="width:${o.tplWidth * z}px;height:${16 * z}px;filter:${filter};opacity:.92;image-rendering:${z > 1 ? 'pixelated' : 'auto'}">
    ${ph(16)}<span style="white-space:nowrap">10:24</span></div>`;
}

for (const o of OPTIONS) {
  const dir = join(HERE, `option-${o.id}`);
  // メニューバー（等倍と 3 倍）
  await shot(`<div style="padding:16px;display:grid;gap:12px;background:#fff">
      ${menubar(o, false)}${menubar(o, true)}${menubar(o, false, 3)}${menubar(o, true, 3)}</div>`,
    560, 16 * 2 + 24 * 2 + 72 * 2 + 12 * 3, join(dir, 'preview-menubar.png'), { scale: 2 });
  // 16px・32px の拡大（1 画素を 12 / 6 倍。ぼかさずに拡大する）
  const p16 = pngURL(join(dir, 'app-16.png')), p32 = pngURL(join(dir, 'app-32.png'));
  const cell = (bg) => `<div style="background:${bg};padding:20px;display:flex;gap:20px;align-items:center;border-radius:12px">
      ${masked(p16, 'width:192px;height:192px;image-rendering:pixelated')}
      ${masked(p32, 'width:192px;height:192px;image-rendering:pixelated')}
      <div style="display:flex;gap:10px;align-items:center">${masked(p16, 'width:16px;height:16px')}${masked(p32, 'width:32px;height:32px')}</div></div>`;
  await shot(`<div style="padding:16px;display:grid;gap:12px;background:#fff">${cell('#F2F2F4')}${cell('#1E2026')}</div>`,
    540, 16 * 2 + 232 * 2 + 12, join(dir, 'preview-small.png'));
}

// ---------------------------------------------------------------- 比較用の 1 枚
const label = (t) => `<div style="font-size:19px;color:#AEB4BF;margin:22px 0 10px;font-weight:600;letter-spacing:.02em">${t}</div>`;
function dock(src, light) {
  const bg = light ? 'linear-gradient(160deg,#E9E4D8,#CFD8E0)' : 'linear-gradient(160deg,#20263A,#0F1118)';
  const bar = light ? 'rgba(255,255,255,0.45)' : 'rgba(255,255,255,0.12)';
  const ph = (c) => `<div style="width:64px;height:64px;-webkit-mask-image:url('${MASK}');-webkit-mask-size:100% 100%;background:${c}"></div>`;
  const phc = light ? '#B9BEC6' : '#4A4F5C';
  return `<div style="background:${bg};border-radius:14px;padding:18px 0;display:flex;justify-content:center">
    <div style="background:${bar};border-radius:22px;padding:8px 10px;display:flex;gap:10px">
      ${ph(phc)}${masked(src, 'width:64px;height:64px')}${ph(phc)}</div></div>`;
}
function smallRow(o) {
  const dir = join(HERE, `option-${o.id}`);
  const p16 = pngURL(join(dir, 'app-16.png')), p32 = pngURL(join(dir, 'app-32.png'));
  const one = (bg) => `<div style="background:${bg};border-radius:12px;padding:12px;display:flex;align-items:center;gap:12px;flex:1">
      ${masked(p16, 'width:8px;height:8px')}${masked(p32, 'width:16px;height:16px')}
      ${masked(p16, 'width:64px;height:64px;image-rendering:pixelated')}${masked(p32, 'width:64px;height:64px;image-rendering:pixelated')}</div>`;
  return `<div style="display:flex;gap:10px">${one('#F2F2F4')}${one('#1E2026')}</div>`;
}

function column(o, bigSize) {
  const dir = join(HERE, `option-${o.id}`);
  const big = pngURL(join(dir, 'app-1024.png'));
  const p128 = pngURL(join(dir, 'app-128.png'));
  return `<div style="background:#24272E;border-radius:22px;padding:30px 30px 34px;width:${bigSize + 60}px">
    <div style="font-size:36px;font-weight:700;color:#fff">${o.name}</div>
    <div style="font-size:21px;line-height:1.5;color:#D5D9E0;margin-top:8px;min-height:63px">${o.aim}</div>
    <div style="margin-top:22px;display:flex;justify-content:center">${masked(big, `width:${bigSize}px;height:${bigSize}px`)}</div>
    ${label('Dock（128px）明るい壁紙 / 暗い壁紙')}
    <div style="display:grid;gap:10px">${dock(p128, true)}${dock(p128, false)}</div>
    ${label('16px・32px（実寸 → 8 倍・4 倍に拡大）')}
    ${smallRow(o)}
    ${label('メニューバー（実寸 / 2 倍に拡大）')}
    <div style="display:grid;gap:8px">${menubar(o, false)}${menubar(o, true)}${menubar(o, false, 2)}${menubar(o, true, 2)}</div>
  </div>`;
}

{
  const colBig = 440, W = 48 * 2 + 3 * (colBig + 60) + 2 * 30;
  const html = `<div style="background:#2B2E35;width:${W}px;padding:44px 48px 48px">
    <div style="display:flex;align-items:baseline;gap:22px;color:#fff">
      <div style="font-size:44px;font-weight:700">Terrapin アイコン 3 案</div>
      <div style="font-size:22px;color:#AEB4BF">Issue #23 の比較用。採用は未定（角の丸みは見本用の近似）</div></div>
    <div style="display:flex;gap:30px;margin-top:34px">${OPTIONS.map((o) => column(o, colBig)).join('')}</div></div>`;
  const page = await browser.newPage({ viewport: { width: W, height: 800 }, deviceScaleFactor: 2 });
  await page.setContent(`<!doctype html><meta charset="utf-8"><style>*{box-sizing:border-box;margin:0;padding:0}body{font-family:${FONT};background:#2B2E35}</style>${html}`);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: join(DESIGN, 'icon-options.png'), fullPage: true });
  await page.close();
}

// ---------------------------------------------------------------- 各案の詳細
for (const o of OPTIONS) {
  const dir = join(HERE, `option-${o.id}`);
  const big = pngURL(join(dir, 'app-1024.png'));
  const sizesRow = (bg, fg) => `<div style="background:${bg};border-radius:16px;padding:22px;display:flex;align-items:flex-end;gap:22px">
      ${[256, 128, 64, 32, 16].map((s) => `<div style="text-align:center;color:${fg};font-size:17px">
        ${masked(pngURL(join(dir, `app-${s}.png`)), `width:${s / 2}px;height:${s / 2}px;display:block;margin:0 auto 8px`)}${s}px</div>`).join('')}</div>`;
  const W = 1500;
  const html = `<div style="background:#2B2E35;width:${W}px;padding:44px 48px;color:#fff">
    <div style="font-size:44px;font-weight:700">${o.name}</div>
    <div style="font-size:23px;color:#D5D9E0;margin-top:8px">${o.aim}</div>
    <div style="display:flex;gap:40px;margin-top:30px">
      <div>${masked(big, 'width:640px;height:640px')}
        <div style="font-size:18px;color:#AEB4BF;margin-top:14px">1024px（角の丸みは見本用の近似）</div>
        <div style="display:flex;gap:16px;margin-top:22px;align-items:flex-start">
          <img src="${big}" style="width:200px;height:200px;border-radius:4px">
          <div style="font-size:18px;color:#AEB4BF;line-height:1.6">左: 書き出した元の正方形。<br>角はシステムが丸めるので、<br>素材は角を付けずに渡す。</div></div></div>
      <div style="flex:1;min-width:0">
        ${label('実寸（Retina で見たときの大きさ）')}
        <div style="display:grid;gap:12px">${sizesRow('#ECEDEF', '#333')}${sizesRow('#15171C', '#AEB4BF')}</div>
        ${label('16px・32px の拡大')}
        <img src="${pngURL(join(dir, 'preview-small.png'))}" style="width:540px">
        ${label('メニューバー')}
        <img src="${pngURL(join(dir, 'preview-menubar.png'))}" style="width:560px">
      </div></div></div>`;
  const page = await browser.newPage({ viewport: { width: W, height: 800 }, deviceScaleFactor: 2 });
  await page.setContent(`<!doctype html><meta charset="utf-8"><style>*{box-sizing:border-box;margin:0;padding:0}body{font-family:${FONT};background:#2B2E35}</style>${html}`);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: join(DESIGN, `icon-option-${o.id}.png`), fullPage: true });
  await page.close();
}

await browser.close();
console.log('done');
