// 甲羅の 3 案（S1〜S3）の描き出し。作法は render-3.mjs と同じ。
// 使い方: node docs/design/icons/draw-s.mjs && node docs/design/icons/render-s.mjs
//
// 各案のフォルダ（option-s1 / -s2 / -s3）に app-*.png・menubar-16*.png・construction.svg を作り、
// 次の比較用の画像を作る（前回までの案の素材は読むだけで、書き換えない）。
//   docs/design/icon-options-shell.png     S1〜S3 の比較（縦に 3 段）。いちばん下に前回の E と E3
//   docs/design/icon-option-s1/s2/s3.png   各案の詳細（大きな絵と構成図）
import { createRequire } from 'node:module';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { options, C } from './draw-s.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');

const HERE = dirname(fileURLToPath(import.meta.url));
const DESIGN = join(HERE, '..');
const SIZES = [16, 32, 64, 128, 256, 512, 1024];
const FONT = `'Noto Sans CJK JP', 'Hiragino Sans', 'Hiragino Kaku Gothic ProN', sans-serif`;
const U = 32;

// 案ごとの説明（比較用の画像と README で同じ言い方をする）
const INFO = {
  s1: {
    name: 'S1 甲羅の合流',
    aim: '上から見た甲羅を線で。背の六角形の甲板が「分かれて合流する枝」、合流点が HEAD（黄）',
  },
  s2: {
    name: 'S2 甲板の履歴',
    aim: '上から見た甲羅を面で。背に並ぶ 3 枚の甲板がコミットで、いちばん前の 1 枚が HEAD（黄）',
  },
  s3: {
    name: 'S3 甲板ひとつ',
    aim: 'Finder のバッジと同じ六角形を甲板 1 枚として大きく。中に合流を 1 つ、合流点が HEAD（黄）',
  },
};
const IDS = ['s1', 's2', 's3'];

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
    pts.push(`${(r + r * Math.sign(c) * Math.abs(c) ** (2 / n)).toFixed(2)},${(r + r * Math.sign(s) * Math.abs(s) ** (2 / n)).toFixed(2)}`);
  }
  return `M${pts.join(' L')} Z`;
}
const MASK = svgURL(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><path d="${squirclePath(100)}"/></svg>`);
const masked = (src, css) =>
  `<img src="${src}" style="${css};-webkit-mask-image:url('${MASK}');-webkit-mask-size:100% 100%;mask-image:url('${MASK}');mask-size:100% 100%">`;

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
async function full(html, width, path) {
  const page = await browser.newPage({ viewport: { width, height: 800 }, deviceScaleFactor: 2 });
  await page.setContent(`<!doctype html><meta charset="utf-8"><style>*{box-sizing:border-box;margin:0;padding:0}body{font-family:${FONT};background:#2B2E35}</style>${html}`);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path, fullPage: true });
  await page.close();
}

// ---------------------------------------------------------------- 構成図（格子と比率）
function construction(id) {
  const o = options[id], q = o.sizes.big;
  const st = `fill="none" stroke="#7DB8F0" stroke-width="2.4" stroke-dasharray="10 7"`;
  const dot = (x, y) => `<circle cx="${x}" cy="${y}" r="6" fill="#7DB8F0"/>`;
  const txt = (x, y, t, anchor = 'start') => `<text x="${x}" y="${y}" fill="#A9D2F7" font-size="28" font-weight="600" font-family="${FONT}" text-anchor="${anchor}" paint-order="stroke" stroke="#25262B" stroke-width="8">${t}</text>`;
  let grid = '';
  for (let i = -16; i <= 16; i++) {
    const v = i * U, major = i % 4 === 0;
    const c = `stroke="${major ? '#FFFFFF2A' : '#FFFFFF10'}" stroke-width="1.4"`;
    grid += `<line x1="${v}" y1="-600" x2="${v}" y2="600" ${c}/><line x1="-600" y1="${v}" x2="600" y2="${v}" ${c}/>`;
  }
  let cons = '';
  if (id === 's1') {
    const { rx, ry, ryb, R } = q;
    const c30 = Math.cos(Math.PI / 6);
    cons += `<line x1="${-rx}" y1="0" x2="${rx}" y2="0" ${st}/><line x1="0" y1="${-ry}" x2="0" y2="${ryb}" ${st}/>
      <circle cx="0" cy="0" r="${R}" ${st}/>
      ${[[1, -1], [1, 1], [-1, -1], [-1, 1]].map(([sx, sy]) => `<line x1="0" y1="0" x2="${sx * R * c30 * 1.6}" y2="${sy * R * 0.5 * 1.6}" ${st}/>`).join('')}
      ${dot(0, 0)}
      ${txt(rx * 0.77, -14, '9u', 'middle')}${txt(36, -270, '10.75u')}${txt(36, 270, '10u')}
      ${txt(R * c30 + 30, -R / 2 - 30, '30°')}${txt(-24, 60, 'R 5.75u', 'end')}
      ${txt(0, -ry - 56, '線 1.625u ／ 節点の直径 = 線 × 1.7 ／ 抜き 0.5u', 'middle')}`;
  }
  if (id === 's2') {
    const { rx, ry, ryb, a, b, yj, ym } = q;
    for (const y of [-ym, -yj, 0, yj, ym]) cons += `<line x1="${-rx - 30}" y1="${y}" x2="${rx + 30}" y2="${y}" ${st}/>`;
    for (const x of [-b, -a, a, b]) cons += `<line x1="${x}" y1="${-ry}" x2="${x}" y2="${ryb}" ${st}/>`;
    cons += `${txt(rx + 40, -ym + 10, '6.75u')}${txt(rx + 40, -yj + 10, '3.375u')}${txt(rx + 40, 10, '0')}
      ${txt(0, ryb + 64, '背の列の幅: 継ぎ目 4.75u ／ 甲板の中央 8.5u', 'middle')}
      ${txt(0, -ry - 56, '横 9.5u ／ 縦 前 11.25u・後ろ 10.5u ／ 抜き 1.125u', 'middle')}`;
  }
  if (id === 's3') {
    const { A, a } = q;
    cons += `<path d="M0,${-A} L${A},${-A / 2} L${A},${A / 2} L0,${A} L${-A},${A / 2} L${-A},${-A / 2} Z" ${st}/>
      <path d="M0,${-A} L${A},${-A} L${A},${-A / 2}" ${st}/>
      ${txt(A / 2, -A - 16, '2', 'middle')}${txt(A + 16, -A * 0.75 + 10, '1')}
      <line x1="${-A}" y1="0" x2="${A}" y2="0" ${st}/>${dot(0, 0)}
      <path d="M0,${-a} L${a},${-a / 2} L${a},${a / 2} L0,${a} L${-a},${a / 2} L${-a},${-a / 2} Z" ${st}/>
      ${txt(-A + 40, -14, 'A 10u')}${txt(a + 24, -14, 'a 4u')}
      ${txt(0, A + 70, '斜めの辺はすべて 1:2（バッジと同じ）／ 線 1.75u ／ 角の丸み 1.75u', 'middle')}`;
  }
  const body = `<rect width="1024" height="1024" fill="#25262B"/>
    <g transform="translate(${q.tx},${q.ty})">${grid}</g>
    <g opacity=".5">${o.markOnly(C.line, C.head)}</g>
    <g transform="translate(${q.tx},${q.ty})">${cons}</g>`;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">${body}</svg>\n`;
}

// ---------------------------------------------------------------- 各案の素材
for (const id of IDS) {
  const dir = join(HERE, `option-${id}`);
  writeFileSync(join(dir, 'construction.svg'), construction(id));
  for (const s of SIZES) {
    const file = s <= 64 ? `app-${s}.svg` : 'app.svg';
    await shot(`<img src="${svgURL(read(join(dir, file)))}" width="${s}" height="${s}" style="display:block">`, s, s, join(dir, `app-${s}.png`));
  }
  await shot(`<img src="${svgURL(read(join(dir, 'menubar-1x.svg')))}" width="16" height="16" style="display:block">`, 16, 16, join(dir, 'menubar-16.png'), { transparent: true });
  await shot(`<img src="${svgURL(read(join(dir, 'menubar.svg')))}" width="16" height="16" style="display:block">`, 16, 16, join(dir, 'menubar-16@2x.png'), { transparent: true, scale: 2 });
}

// メニューバーの見本。テンプレート画像は黒い部分にシステムが色を塗るので、ダークでは白にする。
function menubar(id, dark, zoom = 1) {
  const src = pngURL(join(HERE, `option-${id}`, 'menubar-16@2x.png'));
  const bg = dark ? '#2B2C31' : '#ECECEE';
  const fg = dark ? 'rgba(255,255,255,0.92)' : 'rgba(0,0,0,0.85)';
  const z = zoom;
  const ph = (w) => `<span style="display:inline-block;width:${w * z}px;height:${12 * z}px;border-radius:${3 * z}px;background:${fg};opacity:.28"></span>`;
  return `<div style="height:${24 * z}px;background:${bg};display:flex;align-items:center;justify-content:flex-end;gap:${14 * z}px;padding:0 ${12 * z}px;color:${fg};font-size:${13 * z}px;border-radius:${6 * z}px;overflow:hidden">
    ${ph(16)}${ph(16)}
    <img src="${src}" style="width:${16 * z}px;height:${16 * z}px;filter:${dark ? 'invert(1)' : 'none'};opacity:.92;image-rendering:${z > 1 ? 'pixelated' : 'auto'}">
    ${ph(16)}<span style="white-space:nowrap">10:24</span></div>`;
}
function dock(src, light) {
  const bg = light ? 'linear-gradient(160deg,#E9E4D8,#CFD8E0)' : 'linear-gradient(160deg,#20263A,#0F1118)';
  const bar = light ? 'rgba(255,255,255,0.45)' : 'rgba(255,255,255,0.12)';
  const ph = (c) => `<div style="width:64px;height:64px;-webkit-mask-image:url('${MASK}');-webkit-mask-size:100% 100%;background:${c}"></div>`;
  const phc = light ? '#B9BEC6' : '#4A4F5C';
  return `<div style="background:${bg};border-radius:14px;padding:18px 0;display:flex;justify-content:center;flex:1">
    <div style="background:${bar};border-radius:22px;padding:8px 10px;display:flex;gap:10px">
      ${ph(phc)}${masked(src, 'width:64px;height:64px')}${ph(phc)}</div></div>`;
}
// 64・32・16px: 実寸（Retina で 1 画素 = 0.5 の CSS 画素）と、画素のまま拡大したもの
function smallRow(id, dark) {
  const dir = join(HERE, `option-${id}`);
  const p = (s) => pngURL(join(dir, `app-${s}.png`));
  const bg = dark ? '#1E2026' : '#F2F2F4';
  return `<div style="background:${bg};border-radius:12px;padding:14px;display:flex;align-items:center;justify-content:center;gap:14px">
    ${masked(p(64), 'width:32px;height:32px')}${masked(p(32), 'width:16px;height:16px')}${masked(p(16), 'width:8px;height:8px')}
    <span style="width:6px"></span>
    ${[64, 32, 16].map((s) => masked(p(s), `width:${s === 64 ? 128 : 112}px;height:${s === 64 ? 128 : 112}px;image-rendering:pixelated`)).join('')}</div>`;
}

// ---------------------------------------------------------------- 比較用の 1 枚（縦に 3 段）
{
  const W = 1100;
  const label = (t) => `<div style="font-size:22px;color:#AEB4BF;margin:18px 0 8px;font-weight:600">${t}</div>`;
  const row = (id) => {
    const dir = join(HERE, `option-${id}`);
    const p128 = pngURL(join(dir, 'app-128.png'));
    return `<div style="background:#24272E;border-radius:24px;padding:30px;margin-top:28px">
      <div style="font-size:44px;font-weight:700;color:#fff">${INFO[id].name}</div>
      <div style="font-size:27px;line-height:1.5;color:#D5D9E0;margin-top:6px">${INFO[id].aim}</div>
      <div style="display:flex;gap:28px;margin-top:20px;align-items:flex-start">
        <div>${masked(pngURL(join(dir, 'app-1024.png')), 'width:400px;height:400px')}</div>
        <div style="flex:1;min-width:0">
          ${label('Dock（128px）明るい壁紙 / 暗い壁紙')}
          <div style="display:grid;gap:8px">${dock(p128, true)}${dock(p128, false)}</div>
          ${label('64・32・16px（実寸 → 拡大）')}
          ${smallRow(id, true)}
        </div></div>
      ${label('メニューバー（実寸 / 2 倍に拡大）')}
      <div style="display:grid;grid-template-columns:1fr 1fr;gap:8px">${menubar(id, false)}${menubar(id, true)}${menubar(id, false, 2)}${menubar(id, true, 2)}</div>
    </div>`;
  };
  const prev = (id, name) => `<div style="text-align:center;color:#C9CDD4;font-size:24px">
      ${masked(pngURL(join(HERE, `option-${id}`, 'app-256.png')), 'width:150px;height:150px;display:block;margin:0 auto 8px')}${name}</div>`;
  await full(`<div style="background:#2B2E35;width:${W}px;padding:44px 40px 48px">
    <div style="color:#fff;font-size:50px;font-weight:700">甲羅を主役にした 3 案</div>
    <div style="font-size:27px;color:#AEB4BF;margin-top:10px;line-height:1.5">E の作風（墨色の地・生成り・黄 1 色・HEAD）のまま、亀の全身ではなく甲羅を描いた 3 案。採用は未定（角の丸みは見本用の近似）</div>
    ${IDS.map(row).join('')}
    <div style="background:#24272E;border-radius:24px;padding:26px 30px;margin-top:28px">
      <div style="font-size:26px;color:#AEB4BF;font-weight:600;margin-bottom:16px">比べるための前回の案</div>
      <div style="display:flex;gap:40px">${prev('e', 'E HEAD の亀（元）')}${prev('e3', 'E3 量感と層')}</div></div>
  </div>`, W, join(DESIGN, 'icon-options-shell.png'));
}

// ---------------------------------------------------------------- 各案の詳細
const label2 = (t) => `<div style="font-size:21px;color:#AEB4BF;margin:22px 0 10px;font-weight:600">${t}</div>`;
for (const id of IDS) {
  const dir = join(HERE, `option-${id}`);
  const big = pngURL(join(dir, 'app-1024.png'));
  const sizesRow = (bg, fg) => `<div style="background:${bg};border-radius:16px;padding:22px;display:flex;align-items:flex-end;gap:22px">
      ${[256, 128, 64, 32, 16].map((s) => `<div style="text-align:center;color:${fg};font-size:18px">
        ${masked(pngURL(join(dir, `app-${s}.png`)), `width:${s / 2}px;height:${s / 2}px;display:block;margin:0 auto 8px`)}${s}px</div>`).join('')}</div>`;
  const W = 1560;
  await full(`<div style="background:#2B2E35;width:${W}px;padding:44px 48px;color:#fff">
    <div style="font-size:46px;font-weight:700">${INFO[id].name}</div>
    <div style="font-size:24px;color:#D5D9E0;margin-top:8px;line-height:1.5">${INFO[id].aim}</div>
    <div style="display:flex;gap:40px;margin-top:30px">
      <div>${masked(big, 'width:720px;height:720px')}
        <div style="font-size:19px;color:#AEB4BF;margin-top:12px">1024px（角の丸みは見本用の近似）</div>
        ${label2('構成図（細い線が 1u = 32 の格子、太い線が 4u ごと）')}
        <img src="${svgURL(read(join(dir, 'construction.svg')))}" style="width:720px;height:720px;border-radius:8px;display:block"></div>
      <div style="flex:1;min-width:0">
        ${label2('実寸（Retina で見たときの大きさ）')}
        <div style="display:grid;gap:12px">${sizesRow('#ECEDEF', '#333')}${sizesRow('#15171C', '#AEB4BF')}</div>
        ${label2('Dock（128px）明るい壁紙 / 暗い壁紙')}
        <div style="display:flex;gap:10px">${dock(pngURL(join(dir, 'app-128.png')), true)}${dock(pngURL(join(dir, 'app-128.png')), false)}</div>
        ${label2('64・32・16px（実寸 → 画素のまま拡大）')}
        <div style="display:grid;gap:8px">${smallRow(id, false)}${smallRow(id, true)}</div>
        ${label2('メニューバー（実寸 / 3 倍に拡大）')}
        <div style="display:grid;gap:8px">${menubar(id, false)}${menubar(id, true)}${menubar(id, false, 3)}${menubar(id, true, 3)}</div>
      </div></div></div>`,
  W, join(DESIGN, `icon-option-${id}.png`));
}

await browser.close();
console.log('done');
