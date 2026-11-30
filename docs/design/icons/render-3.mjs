// E の仕上げ 3 案（E1〜E3）の描き出し。作法は render-2.mjs と同じ。
// 使い方: node docs/design/icons/draw-3.mjs && node docs/design/icons/render-3.mjs
//
// 各案のフォルダ（option-e1 / -e2 / -e3）に app-*.png・menubar-16*.png・construction.svg を作り、
// 次の比較用の画像を作る（元の E の素材は読むだけで、書き換えない）。
//   docs/design/icon-options-e.png         元の E と E1〜E3 の比較（2×2）
//   docs/design/icon-option-e1/e2/e3.png   各案の詳細（大きな絵と構成図）
import { createRequire } from 'node:module';
import { readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { options, SH, U, C } from './draw-3.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');

const HERE = dirname(fileURLToPath(import.meta.url));
const DESIGN = join(HERE, '..');
const SIZES = [16, 32, 64, 128, 256, 512, 1024];
const FONT = `'Noto Sans CJK JP', 'Hiragino Sans', 'Hiragino Kaku Gothic ProN', sans-serif`;

// 案ごとの説明（比較用の画像と README で同じ言い方をする）
const INFO = {
  e: {
    name: 'E HEAD の亀（元）',
    fix: '元の案。継ぎ目の 2 つの丸がこぶに見え、甲羅・内側の弧・足が A やテントに見えた。首は取って付けたよう',
  },
  e1: {
    name: 'E1 幾何の徹底',
    fix: '曲線をすべて 32 の格子の円と接線で組んだ。甲羅は上の平たい三心円、節点は線の 1.7 倍の丸を細い抜きで離し、枝（甲羅）の上だけに置いた',
  },
  e2: {
    name: 'E2 Git のグラフに寄せる',
    fix: 'Git のグラフの描き方だけで描いた。道を移る S 字の線が甲羅と首、コミットは中の抜けた輪、HEAD は幹の先の黄色い丸',
  },
  e3: {
    name: 'E3 量感と層',
    fix: '太い線と、甲羅の内側の少し明るい面で量感を出した。背景はごく浅い階調と、絵の下のやわらかい影だけ',
  },
};
const IDS = ['e1', 'e2', 'e3'];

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
async function full(html, width, path) {
  const page = await browser.newPage({ viewport: { width, height: 800 }, deviceScaleFactor: 2 });
  await page.setContent(`<!doctype html><meta charset="utf-8"><style>*{box-sizing:border-box;margin:0;padding:0}body{font-family:${FONT};background:#2B2E35}</style>${html}`);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path, fullPage: true });
  await page.close();
}

// ---------------------------------------------------------------- 構成図（格子と比率）
function construction(id) {
  const o = options[id], { tx, ty, k } = o.big;
  const st = `fill="none" stroke="#7DB8F0" stroke-width="${2.2 / k}" stroke-dasharray="${10 / k} ${7 / k}"`;
  const dot = (x, y) => `<circle cx="${x}" cy="${y}" r="${5 / k}" fill="#7DB8F0"/>`;
  const txt = (x, y, t, anchor = 'start') => `<text x="${x}" y="${y}" fill="#A9D2F7" font-size="${26 / k}" font-family="${FONT}" text-anchor="${anchor}">${t}</text>`;
  let grid = '';
  for (let i = -24; i <= 24; i++) {
    const v = i * U, major = i % 4 === 0;
    const c = `stroke="${major ? '#FFFFFF22' : '#FFFFFF0E'}" stroke-width="${1.2 / k}"`;
    grid += `<line x1="${v}" y1="-800" x2="${v}" y2="800" ${c}/><line x1="-800" y1="${v}" x2="800" y2="${v}" ${c}/>`;
  }
  let cons = '';
  if (id === 'e1' || id === 'e3') {
    cons += `<circle cx="${-SH.a + SH.r}" cy="0" r="${SH.r}" ${st}/><circle cx="${SH.a - SH.r}" cy="0" r="${SH.r}" ${st}/>
      <circle cx="0" cy="${SH.cy}" r="${SH.R}" ${st}/>
      <path d="M0,${SH.cy} L${-SH.tx},${SH.ty} M0,${SH.cy} L${SH.tx},${SH.ty} M0,${SH.cy} L${-SH.a + SH.r},0" ${st}/>
      ${dot(0, SH.cy)}${dot(-SH.a + SH.r, 0)}${dot(SH.a - SH.r, 0)}
      ${txt(-SH.a + SH.r - 12, 56, '4u', 'end')}${txt(0, SH.cy + 48, '9u（3:4:5）', 'middle')}`;
  }
  if (id === 'e1') {
    cons += `<circle cx="256" cy="-160" r="160" ${st}/>${dot(256, -160)}${txt(272, -176, '5u')}
      <circle cx="-256" cy="64" r="64" ${st}/>${txt(-330, 150, '2u', 'middle')}
      ${txt(0, -290, '線 1.75u ／ 節点の直径 = 線 × 1.7 ／ 抜き 0.5u', 'middle')}`;
  }
  if (id === 'e3') {
    cons += `<circle cx="256" cy="-160" r="160" ${st}/>${dot(256, -160)}${txt(272, -176, '5u')}
      ${txt(0, -290, '線 2.25u ／ 甲羅の面 ＋ 影', 'middle')}`;
  }
  if (id === 'e2') {
    const lane = (y, t) => `<line x1="-420" y1="${y}" x2="460" y2="${y}" ${st}/>${txt(-430, y + 9, t, 'end')}`;
    cons += `${lane(0, '幹')}${lane(-160, '枝の道')}${lane(-112, '首の道')}
      <path d="M-288,0 L-184,0 L-184,-160 L-80,-160 M16,-160 L120,-160 L120,0 L224,0" fill="none" stroke="#F0A0A0" stroke-width="${1.6 / k}"/>
      ${[[-184, 0], [-184, -160], [120, -160], [120, 0]].map(([x, y]) => `<circle cx="${x}" cy="${y}" r="${5 / k}" fill="#F0A0A0"/>`).join('')}
      ${txt(-32, -250, 'S 字 = 両端で線に平行な 3 次曲線（制御点は中央）', 'middle')}`;
  }
  const body = `<rect width="1024" height="1024" fill="#25262B"/>
    <g transform="translate(${tx},${ty}) scale(${k})">${grid}</g>
    <g opacity=".55">${o.markOnly(C.line, C.head)}</g>
    <g transform="translate(${tx},${ty}) scale(${k})">${cons}</g>`;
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
  await shot(`<img src="${svgURL(read(join(dir, 'menubar-1x.svg')))}" width="20" height="16" style="display:block">`, 20, 16, join(dir, 'menubar-16.png'), { transparent: true });
  await shot(`<img src="${svgURL(read(join(dir, 'menubar.svg')))}" width="20" height="16" style="display:block">`, 20, 16, join(dir, 'menubar-16@2x.png'), { transparent: true, scale: 2 });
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
    <img src="${src}" style="width:${20 * z}px;height:${16 * z}px;filter:${dark ? 'invert(1)' : 'none'};opacity:.92;image-rendering:${z > 1 ? 'pixelated' : 'auto'}">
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
  return `<div style="background:${bg};border-radius:12px;padding:14px;display:flex;align-items:center;justify-content:center;gap:12px">
    ${masked(p(64), 'width:32px;height:32px')}${masked(p(32), 'width:16px;height:16px')}${masked(p(16), 'width:8px;height:8px')}
    <span style="width:6px"></span>
    ${[64, 32, 16].map((s) => masked(p(s), `width:${s === 64 ? 128 : 96}px;height:${s === 64 ? 128 : 96}px;image-rendering:pixelated`)).join('')}</div>`;
}

const label = (t) => `<div style="font-size:24px;color:#AEB4BF;margin:24px 0 10px;font-weight:600">${t}</div>`;
function cell(id, big) {
  const dir = join(HERE, `option-${id}`);
  const p128 = pngURL(join(dir, 'app-128.png'));
  const cur = id !== 'e';
  return `<div style="background:#24272E;border-radius:22px;padding:32px 32px 36px;width:${big + 64}px;${cur ? '' : 'opacity:.92'}">
    <div style="font-size:44px;font-weight:700;color:${cur ? '#fff' : '#C9CDD4'}">${INFO[id].name}</div>
    <div style="font-size:26px;line-height:1.5;color:#D5D9E0;margin-top:8px;min-height:117px">${INFO[id].fix}</div>
    <div style="margin-top:22px;display:flex;justify-content:center">${masked(pngURL(join(dir, 'app-1024.png')), `width:${big}px;height:${big}px`)}</div>
    ${label('Dock（128px）明るい壁紙 / 暗い壁紙')}
    <div style="display:flex;gap:10px">${dock(p128, true)}${dock(p128, false)}</div>
    ${label('64・32・16px（実寸 → 拡大）')}
    <div style="display:grid;gap:8px">${smallRow(id, false)}${smallRow(id, true)}</div>
    ${label('メニューバー（実寸 / 2 倍に拡大）')}
    <div style="display:grid;gap:8px">${menubar(id, false)}${menubar(id, true)}${menubar(id, false, 2)}${menubar(id, true, 2)}</div>
  </div>`;
}

// ---------------------------------------------------------------- 比較用の 1 枚（2×2）
{
  const big = 520, W = 48 * 2 + 2 * (big + 64) + 30;
  await full(`<div style="background:#2B2E35;width:${W}px;padding:44px 48px 48px">
    <div style="color:#fff;font-size:50px;font-weight:700">E「HEAD の亀」の仕上げ 3 案</div>
    <div style="font-size:26px;color:#AEB4BF;margin-top:10px;line-height:1.5">元の E（左上）の発想（亀の頭 ＝ Git の HEAD、履歴の線と枝で亀を描く、墨色・生成り・黄）はそのままに、仕上げの方針を変えた 3 案。採用は未定（角の丸みは見本用の近似）</div>
    <div style="display:grid;grid-template-columns:repeat(2,${big + 64}px);gap:30px;margin-top:34px">${['e', ...IDS].map((id) => cell(id, big)).join('')}</div></div>`,
  W, join(DESIGN, 'icon-options-e.png'));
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
    <div style="font-size:24px;color:#D5D9E0;margin-top:8px;line-height:1.5">${INFO[id].fix}</div>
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
