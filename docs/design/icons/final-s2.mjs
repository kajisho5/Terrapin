// 確定したアイコン S2「甲板の履歴」を、アプリに組み込む形で描き出す。
// 使い方: node docs/design/icons/final-s2.mjs
// 必要なもの: Playwright と Chromium（render-s.mjs と同じ）。文字は端末の日本語フォント（Noto Sans CJK JP など）。
//
// 書き出すもの（どれもこのスクリプトだけから作る。手で置いた画像は無い）
//   docs/design/icons/final/                 元の SVG（app.svg・app-64.svg・app-32.svg・app-16.svg・menubar.svg・menubar-1x.svg）
//   App/Resources/Assets.xcassets/AppIcon.appiconset        アプリアイコン（16/32/128/256/512 の 1x と 2x）と Contents.json
//   App/Resources/Assets.xcassets/MenuBarIcon.imageset      メニューバーのテンプレート画像（16pt の 1x と 2x）
//   FinderSyncExtension/Resources/Assets.xcassets/toolbar-terrapin.imageset  Finder のツールバー用（メニューバーと同じ絵）
//   docs/design/icon-final.png               仕上がりの見本 1 枚
// 最後に、各 Contents.json のファイル名と PNG のピクセル寸法が合っているかを確かめる（合わなければ終了コード 1）。
//
// 形の決まり（macOS 14 以降で確実に表示するため、従来の AppIcon.appiconset に「形を描き込んだ」画像を入れる）
//   1024 の枠の中に、824×824 の角丸の四角（角の半径 185.4、四辺に 100 の余白）を置き、下向きの影
//   （ぼかし 28・下へ 12・黒 50%）を付ける。macOS 15 以前はアイコンに角丸をかけないので、形は画像の側で作る。
//   角は円弧ではなく、曲がり始めを手前に延ばした滑らかな角（Apple の角丸に近い形の近似）。
//   甲羅は S2 の 1024 の絵をそのまま 824 の本体の中へ縮める（本体に対する比率は S2 の案と同じ）。
//
// サイズごとの描き分け（S2 の案の 16・32px は、継ぎ目のすき間が 1px で格子や窓に見えた）
//   128px 以上   S2 の 1024 の絵を縮小（背 3 枚＋肋 2 枚ずつ、継ぎ目 36）
//   64px         画素に合わせた専用の絵。継ぎ目 2px、肋の水平の継ぎ目は残す
//   32px         専用の絵。継ぎ目を 2px に太くし、黄の甲板を大きく、肋の継ぎ目は左右 1 本ずつ
//   16px         手で並べた画素の絵。甲板を 6 枚に減らし、真ん中の甲板を六角形にとがらせて継ぎ目を斜めにする
//   メニューバー 黒と透明だけ。2x は 32px と同じ組み方（継ぎ目 2px）、1x は 16px の絵と同じ形
import { createRequire } from 'node:module';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { C } from './draw-s.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '..', '..', '..');
const OUT = join(HERE, 'final');
const APP_XC = join(ROOT, 'App', 'Resources', 'Assets.xcassets');
const APPICON = join(APP_XC, 'AppIcon.appiconset');
const MENUBAR = join(APP_XC, 'MenuBarIcon.imageset');
const TOOLBAR = join(ROOT, 'FinderSyncExtension', 'Resources', 'Assets.xcassets', 'toolbar-terrapin.imageset');
const FONT = `'Noto Sans CJK JP', 'Hiragino Sans', 'Hiragino Kaku Gothic ProN', sans-serif`;

const f = (n) => +(+n).toFixed(3);
const svg = (w, h, body, size = '') =>
  `<svg xmlns="http://www.w3.org/2000/svg" width="${size || w}" height="${size || h}" viewBox="0 0 ${w} ${h}">${body}</svg>\n`;
let uid = 0;
const id = (p) => `${p}${uid++}`;

// ---------------------------------------------------------------- 本体の形（角丸の四角）
// 角の半径 r の円弧の代わりに、辺から 1.528r 手前で曲がり始める 3 次曲線を使う。
// 制御点は角の頂点の方向へ 0.178 × 1.528r。曲線の中点が半径 r の円弧の中点と重なるように決めた値。
function squircle(x, y, s, r) {
  const a = 1.528 * r, k = 0.178 * a, X = x + s, Y = y + s;
  return `M${f(x + a)},${f(y)} L${f(X - a)},${f(y)} C${f(X - k)},${f(y)} ${f(X)},${f(y + k)} ${f(X)},${f(y + a)}`
    + ` L${f(X)},${f(Y - a)} C${f(X)},${f(Y - k)} ${f(X - k)},${f(Y)} ${f(X - a)},${f(Y)}`
    + ` L${f(x + a)},${f(Y)} C${f(x + k)},${f(Y)} ${f(x)},${f(Y - k)} ${f(x)},${f(Y - a)}`
    + ` L${f(x)},${f(y + a)} C${f(x)},${f(y + k)} ${f(x + k)},${f(y)} ${f(x + a)},${f(y)} Z`;
}
// 枠 n に対する本体の位置と大きさ。1024 では 100 と 824。小さい枠は画素の境目にそろえる。
const BODY = { 1024: [100, 824], 64: [6, 52], 32: [3, 26], 16: [1, 14] };
const body = (n) => {
  const [o, s] = BODY[n] ?? [n * 100 / 1024, n * 824 / 1024];
  return { o, s, r: s * 185.4 / 824 };
};

// 本体（影・地の階調・中身）を描く。中身は本体の左上を原点、本体の 1 辺を s とする座標で書く。
export function iconSVG(n, content) {
  const { o, s, r } = body(n);
  const k = n / 1024;
  const clip = id('c'), sh = id('h'), gr = id('g');
  const shape = squircle(o, o, s, r);
  return svg(n, n, `<defs>
    <filter id="${sh}" x="-20%" y="-20%" width="140%" height="140%"><feDropShadow dx="0" dy="${f(12 * k)}" stdDeviation="${f(14 * k)}" flood-color="#000" flood-opacity="0.5"/></filter>
    <clipPath id="${clip}"><path d="${shape}"/></clipPath>
    <linearGradient id="${gr}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${C.bgTop}"/><stop offset="1" stop-color="${C.bgBot}"/></linearGradient></defs>
  <path d="${shape}" fill="${C.bgBot}" filter="url(#${sh})"/>
  <g clip-path="url(#${clip})">${n <= 64 ? bgSteps(o, s) : `<rect x="${o}" y="${o}" width="${s}" height="${s}" fill="url(#${gr})"/>`}
    <g transform="translate(${o},${o})">${content(s)}</g></g>`);
}
// 小さい絵の地: 画素の行ごとに 1 色（階調を段にして、にじませない）
function bgSteps(o, s) {
  const hex = (c, i) => parseInt(c.slice(1 + i * 2, 3 + i * 2), 16);
  let out = '';
  for (let y = 0; y < s; y++) {
    const t = y / (s - 1);
    const c = [0, 1, 2].map((i) => Math.round(hex(C.bgTop, i) + (hex(C.bgBot, i) - hex(C.bgTop, i)) * t).toString(16).padStart(2, '0')).join('');
    out += `<rect x="${o}" y="${o + y}" width="${s}" height="1" fill="#${c}"/>`;
  }
  return out;
}

// ---------------------------------------------------------------- 甲羅（面と継ぎ目）
// 局所座標（原点 = 甲羅の中心、上が前）。輪郭は卵形（横 rx、前 ry、後ろ ryb）。
// 背の列: 継ぎ目の高さ cuts（前から順）で幅 ±a、各甲板の中央の高さで幅 ±b。前の 1 枚が HEAD（黄）。
// 肋の継ぎ目は lat の高さに水平に引く。継ぎ目はすべて幅 gap の抜き。
export function shell(q, line, head) {
  const { rx, ry, ryb, a, b, cuts, lat = [], gap } = q;
  const m = id('m');
  const oval = `M${-rx},0 A${rx},${ry} 0 0 1 ${rx},0 A${rx},${ryb} 0 0 1 ${-rx},0 Z`;
  const edges = [-ry, ...cuts, ryb];
  const mids = edges.slice(1).map((y, i) => (edges[i] + y) / 2);
  const zig = (sx) => {
    const p = [[sx * a, -ry - gap * 2]];
    mids.forEach((y, i) => { p.push([sx * b, y]); if (i < cuts.length) p.push([sx * a, cuts[i]]); });
    p.push([sx * a, ryb + gap * 2]);
    return p;
  };
  const zx = (y) => { // 背の列の右の縁の x（y の高さ）
    const p = zig(1);
    for (let i = 1; i < p.length; i++) if (y <= p[i][1]) return p[i - 1][0] + (p[i][0] - p[i - 1][0]) * (y - p[i - 1][1]) / (p[i][1] - p[i - 1][1]);
    return a;
  };
  const pl = (pts) => `M${pts.map(([x, y]) => `${f(x)},${f(y)}`).join(' L')}`;
  const far = rx + gap * 2;
  const seams = [pl(zig(1)), pl(zig(-1)), ...cuts.map((y) => `M${-a},${y} L${a},${y}`),
    ...lat.flatMap((y) => [`M${f(zx(y))},${y} L${far},${y}`, `M${f(-zx(y))},${y} L${-far},${y}`])];
  const top = `${pl([[-a, -ry - gap * 2], [a, -ry - gap * 2], [b, mids[0]], [a, cuts[0]], [-a, cuts[0]], [-b, mids[0]]])}Z`;
  return `<defs><mask id="${m}" maskUnits="userSpaceOnUse" x="-2000" y="-2000" width="4000" height="4000">
    <path d="${oval}" fill="#fff"/>
    <g fill="none" stroke="#000" stroke-width="${gap}" stroke-linejoin="round">${seams.map((d) => `<path d="${d}"/>`).join('')}</g></mask></defs>
    <g mask="url(#${m})"><path d="${oval}" fill="${line}"/><path d="${top}" fill="${head}"/></g>`;
}

// 1024 の絵（S2 の案の big と同じ数値。案では全面の枠の中心から (512, 524) に置いていたものを、本体 824 の中へ同じ比率で縮める）
const BIG = { rx: 304, ry: 360, ryb: 336, a: 76, b: 136, cuts: [-108, 108], lat: [0], gap: 36 };
const bigContent = (s) => `<g transform="translate(${f(s / 2)},${f(s / 2 + 12 * s / 1024)}) scale(${f(s / 1024)})">${shell(BIG, C.line, C.head)}</g>`;

// 64px（本体 52）: 継ぎ目 2px。甲羅の縦の中心線は本体の中心（26）に、背の継ぎ目の高さは画素の境目に乗せる。
const AT64 = { rx: 15, ry: 18, ryb: 17, a: 4, b: 7, cuts: [-5, 6], lat: [0.5], gap: 2 };
const content64 = () => `<g transform="translate(26,26)">${shell(AT64, C.line, C.head)}</g>`;

// 32px（本体 26）: 継ぎ目を 2px に太くし、黄の甲板を前へ大きく取る（背の継ぎ目を -3 → 前寄りから -2 → 黄が背の列の 4 割）。
// 肋の継ぎ目は真ん中の甲板の中央の高さに 1 本ずつ。中心と継ぎ目の高さは画素の境目に乗せる。
// （継ぎ目 1px の案の絵は格子に、肋の継ぎ目をやめた絵は黄の頭と生成りの胴の「人の形」に見えた）
const AT32 = { rx: 10, ry: 11, ryb: 10, a: 2, b: 5, cuts: [-2, 5], lat: [1], gap: 2 };
const content32 = () => `<g transform="translate(13,13)">${shell(AT32, C.line, C.head)}</g>`;

// 画素の絵: 文字の並びを 1px の四角にする。 . 透明（地が見える）  # 生成り  o 黄
export const bitmap = (rows, colors, dx = 0, dy = 0) => {
  const w = rows[0].length;
  let out = '';
  rows.forEach((row, y) => {
    if (row.length !== w) throw new Error(`row ${y}: width ${row.length} != ${w}`);
    for (let x = 0; x < w;) {
      let n = 1;
      while (x + n < w && row[x + n] === row[x]) n++;
      if (colors[row[x]]) out += `<rect x="${x + dx}" y="${y + dy}" width="${n}" height="1" fill="${colors[row[x]]}"/>`;
      x += n;
    }
  });
  return out;
};

// 16px（本体 14 × 14。下の並びは本体の中）: 継ぎ目は 1px しか取れないので、甲板を 7 枚（背 3・肋 2 ずつ）のまま小さく詰めず、
// 甲羅を本体より 2 画素ずつ細くして地を見せ、真ん中の甲板を左右にとがらせて（六角形）継ぎ目に斜めを入れる。
// 後ろの甲板は 2 画素の尖りで終え、箱に見せない。黄は横 4 画素 × 縦 3 段＋尖り 2 画素の、甲羅でいちばん大きな面。
// （縦と横の継ぎ目だけの絵は格子・窓・ロボットの顔に、甲羅の外周を輪にした絵や黄を冠の形にした絵は顔に見えた）
const PX16 = [
  '..............',
  '.....oooo.....',
  '...#.oooo.#...',
  '..##.oooo.##..',
  '..##..oo..##..',
  '.###......###.',
  '.###.####.###.',
  '.##.######.##.',
  '.###.####.###.',
  '..##......##..',
  '..##.####.##..',
  '...#.####.#...',
  '......##......',
  '..............',
];

// ---------------------------------------------------------------- メニューバー（黒と透明だけ）
// 2x（32 × 32 画素）は 32px のアイコンと同じ組み方を枠いっぱいに。継ぎ目 2px。
// 1x（16 × 16 画素）は 16px のアイコンと同じ形。
const MENU2X = { rx: 12, ry: 14, ryb: 13, a: 2.5, b: 6, cuts: [-3, 6], lat: [1], gap: 2 };
const MENU1X = [
  '................',
  '................',
  '......####......',
  '....#.####.#....',
  '...##.####.##...',
  '...##..##..##...',
  '..###......###..',
  '..###.####.###..',
  '..##.######.##..',
  '..###.####.###..',
  '...##......##...',
  '...##.####.##...',
  '....#.####.#....',
  '.......##.......',
  '................',
  '................',
];

export const files = {
  'app.svg': iconSVG(1024, bigContent),
  'app-64.svg': iconSVG(64, content64),
  'app-32.svg': iconSVG(32, content32),
  'app-16.svg': iconSVG(16, () => bitmap(PX16, { '#': C.line, o: C.head })),
  'menubar.svg': svg(32, 32, `<g transform="translate(16,16)">${shell(MENU2X, '#000', '#000')}</g>`, 16),
  'menubar-1x.svg': svg(16, 16, bitmap(MENU1X, { '#': '#000' })),
};

// macOS のアプリアイコンの全サイズ（pt と倍率 → 画素）。描く元の SVG は画素の大きさで選ぶ。
const ICON_SLOTS = [16, 32, 128, 256, 512].flatMap((pt) => [1, 2].map((sc) => ({ pt, sc, px: pt * sc })));
const sourceFor = (px) => (px <= 16 ? 'app-16.svg' : px <= 32 ? 'app-32.svg' : px <= 64 ? 'app-64.svg' : 'app.svg');
const iconName = ({ pt, sc }) => `icon_${pt}x${pt}${sc === 2 ? '@2x' : ''}.png`;

// ---------------------------------------------------------------- 書き出し
const b64 = (buf) => Buffer.from(buf).toString('base64');
const svgURL = (text) => `data:image/svg+xml;base64,${b64(text)}`;
const pngURL = (path) => `data:image/png;base64,${b64(readFileSync(path))}`;
const writeJSON = (path, obj) => writeFileSync(path, `${JSON.stringify(obj, null, 2)}\n`);

async function main() {
  const { chromium } = createRequire(import.meta.url)('playwright');
  const browser = await chromium.launch();
  const shot = async (html, w, h, path, { scale = 1, transparent = true } = {}) => {
    const page = await browser.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: scale });
    await page.setContent(`<!doctype html><html><head><meta charset="utf-8"><style>*{margin:0;padding:0}
      html,body{width:${w}px;height:${h}px;overflow:hidden;background:${transparent ? 'transparent' : '#fff'}}</style></head><body>${html}</body></html>`);
    await page.screenshot({ path, omitBackground: transparent, clip: { x: 0, y: 0, width: w, height: h } });
    await page.close();
  };
  const svgPNG = (name, px, path, scale = 1) =>
    shot(`<img src="${svgURL(files[name])}" width="${px / scale}" height="${px / scale}" style="display:block">`, px / scale, px / scale, path, { scale });

  mkdirSync(OUT, { recursive: true });
  for (const [name, text] of Object.entries(files)) writeFileSync(join(OUT, name), text.replace(/\n\s*\n/g, '\n'));

  // アプリアイコン
  mkdirSync(APPICON, { recursive: true });
  writeJSON(join(APP_XC, 'Contents.json'), { info: { author: 'xcode', version: 1 } });
  for (const slot of ICON_SLOTS) await svgPNG(sourceFor(slot.px), slot.px, join(APPICON, iconName(slot)));
  writeJSON(join(APPICON, 'Contents.json'), {
    images: ICON_SLOTS.map((s) => ({ filename: iconName(s), idiom: 'mac', scale: `${s.sc}x`, size: `${s.pt}x${s.pt}` })),
    info: { author: 'xcode', version: 1 },
  });

  // メニューバーと Finder のツールバー（同じ絵のテンプレート画像）
  for (const [dir, name] of [[MENUBAR, 'menubar-terrapin'], [TOOLBAR, 'toolbar-terrapin']]) {
    mkdirSync(dir, { recursive: true });
    await svgPNG('menubar-1x.svg', 16, join(dir, `${name}.png`));
    await svgPNG('menubar.svg', 32, join(dir, `${name}@2x.png`), 2);
    writeJSON(join(dir, 'Contents.json'), {
      images: [{ idiom: 'mac', scale: '1x', filename: `${name}.png` }, { idiom: 'mac', scale: '2x', filename: `${name}@2x.png` }],
      info: { author: 'xcode', version: 1 },
      properties: { 'template-rendering-intent': 'template' },
    });
  }

  // 見本用の PNG（素材ではないので final/ に置く）
  for (const px of [16, 32, 64, 128, 512, 1024]) await svgPNG(sourceFor(px), px, join(OUT, `app-${px}.png`));

  await preview(browser);
  await browser.close();
  if (!verify()) process.exit(1);
  console.log('done');
}

// ---------------------------------------------------------------- 仕上がりの見本 1 枚
async function preview(browser) {
  const P = (name) => pngURL(join(APPICON, name));
  const menuPNG = pngURL(join(MENUBAR, 'menubar-terrapin@2x.png'));
  const menu1x = pngURL(join(MENUBAR, 'menubar-terrapin.png'));
  const label = (t) => `<div style="font-size:26px;color:#AEB4BF;margin:30px 0 12px;font-weight:600">${t}</div>`;
  const pix = 'image-rendering:pixelated';
  const dock = (light) => {
    const bg = light ? 'linear-gradient(160deg,#E9E4D8,#CFD8E0)' : 'linear-gradient(160deg,#20263A,#0F1118)';
    const bar = light ? 'rgba(255,255,255,0.45)' : 'rgba(255,255,255,0.12)';
    const ph = light ? '#B9BEC6' : '#4A4F5C';
    const other = `<div style="width:104px;height:104px;display:flex;align-items:center;justify-content:center"><div style="width:84px;height:84px;border-radius:19px;background:${ph}"></div></div>`;
    return `<div style="background:${bg};border-radius:18px;padding:28px 0;display:flex;justify-content:center;flex:1">
      <div style="background:${bar};border-radius:30px;padding:10px 14px;display:flex;gap:6px">${other}
        <img src="${P('icon_128x128@2x.png')}" style="width:104px;height:104px">${other}</div></div>`;
  };
  // 実寸（Retina の 1 画素 = 0.5 の CSS 画素）と、画素のまま拡大
  const small = (dark) => {
    const bg = dark ? '#1E2026' : '#F2F2F4', fg = dark ? '#AEB4BF' : '#444';
    const cell = (src, w, t) => `<div style="text-align:center;color:${fg};font-size:22px"><div style="height:${w}px;display:flex;align-items:flex-end;justify-content:center">
      <img src="${src}" style="width:${w}px;height:${w}px;${pix}"></div><div style="margin-top:8px">${t}</div></div>`;
    return `<div style="background:${bg};border-radius:16px;padding:22px;display:flex;align-items:flex-end;justify-content:space-around">
      ${cell(P('icon_32x32@2x.png'), 32, '64px')}${cell(P('icon_32x32.png'), 16, '32px')}${cell(P('icon_16x16.png'), 8, '16px')}
      ${cell(P('icon_32x32@2x.png'), 192, '64px ×3')}${cell(P('icon_32x32.png'), 192, '32px ×6')}${cell(P('icon_16x16.png'), 192, '16px ×12')}</div>`;
  };
  const menubar = (dark, z) => {
    const bg = dark ? '#2B2C31' : '#ECECEE', fg = dark ? 'rgba(255,255,255,0.92)' : 'rgba(0,0,0,0.85)';
    const ph = (w) => `<span style="display:inline-block;width:${w * z}px;height:${12 * z}px;border-radius:${3 * z}px;background:${fg};opacity:.28"></span>`;
    const img = (src, w) => `<img src="${src}" style="width:${w}px;height:${w}px;filter:${dark ? 'invert(1)' : 'none'};opacity:.92;${z > 1 ? pix : ''}">`;
    return `<div style="height:${24 * z}px;background:${bg};display:flex;align-items:center;justify-content:flex-end;gap:${14 * z}px;padding:0 ${12 * z}px;color:${fg};font-size:${13 * z}px;border-radius:${6 * z}px">
      ${ph(16)}${img(menuPNG, 16 * z)}${ph(16)}<span>10:24</span></div>`;
  };
  const W = 1200;
  const html = `<div style="background:#2B2E35;width:${W}px;padding:48px 48px 56px;color:#fff;font-family:${FONT}">
    <div style="font-size:52px;font-weight:700">Terrapin のアイコン（S2 甲板の履歴）</div>
    <div style="font-size:28px;color:#D5D9E0;margin-top:12px;line-height:1.5">上から見た甲羅。背に並ぶ甲板がコミットで、いちばん前の 1 枚が HEAD（黄）。</div>
    <div style="display:flex;gap:36px;margin-top:28px;align-items:flex-start">
      <div><img src="${P('icon_256x256@2x.png')}" style="width:512px;height:512px;display:block;background:#3A3D45;border-radius:20px">
        <div style="font-size:22px;color:#AEB4BF;margin-top:12px">512px（AppIcon の 256pt @2x。影と余白を含む）</div></div>
      <div style="flex:1;min-width:0">
        ${label('Dock（明るい壁紙 / 暗い壁紙）')}
        <div style="display:grid;gap:12px">${dock(true)}${dock(false)}</div>
        ${label('メニューバー（実寸 / 3 倍）')}
        <div style="display:grid;gap:10px">${menubar(false, 1)}${menubar(true, 1)}${menubar(false, 3)}${menubar(true, 3)}</div>
        <div style="font-size:20px;color:#AEB4BF;margin-top:10px">1x の画像: <img src="${menu1x}" style="width:48px;height:48px;${pix};background:#ECECEE;vertical-align:middle;border-radius:4px"></div>
      </div></div>
    ${label('64・32・16px（左 3 つが実寸、右 3 つが画素のまま拡大）')}
    <div style="display:grid;gap:12px">${small(false)}${small(true)}</div>
  </div>`;
  const page = await browser.newPage({ viewport: { width: W, height: 800 }, deviceScaleFactor: 2 });
  await page.setContent(`<!doctype html><meta charset="utf-8"><style>*{box-sizing:border-box;margin:0;padding:0}body{background:#2B2E35}</style>${html}`);
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: join(HERE, '..', 'icon-final.png'), fullPage: true });
  await page.close();
}

// ---------------------------------------------------------------- 確かめ: Contents.json と PNG の寸法
function pngSize(path) {
  const b = readFileSync(path);
  if (b.toString('latin1', 1, 4) !== 'PNG') throw new Error(`not a PNG: ${path}`);
  return [b.readUInt32BE(16), b.readUInt32BE(20)];
}
function verify() {
  let ok = true;
  const check = (dir, expect) => {
    const json = JSON.parse(readFileSync(join(dir, 'Contents.json'), 'utf8'));
    for (const im of json.images) {
      const want = expect(im);
      const [w, h] = pngSize(join(dir, im.filename));
      const good = w === want && h === want;
      if (!good) ok = false;
      console.log(`${good ? 'ok ' : 'NG '} ${dir.split('/').slice(-1)[0]}/${im.filename} ${w}x${h} (want ${want})`);
    }
  };
  const scale = (im) => parseInt(im.scale, 10);
  check(APPICON, (im) => parseInt(im.size, 10) * scale(im));
  const icon = JSON.parse(readFileSync(join(APPICON, 'Contents.json'), 'utf8'));
  const need = ICON_SLOTS.map((s) => `${s.pt}x${s.pt}@${s.sc}x`).sort().join(' ');
  const have = icon.images.map((im) => `${im.size}@${im.scale}`).sort().join(' ');
  if (need !== have) { ok = false; console.log(`NG  AppIcon slots: ${have}`); }
  check(MENUBAR, (im) => 16 * scale(im));
  check(TOOLBAR, (im) => 16 * scale(im));
  return ok;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) await main();
