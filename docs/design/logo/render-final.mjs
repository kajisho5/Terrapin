// 確定したロゴ（L2）の PNG と見本を作る。
// 使い方: node docs/design/logo/render-final.mjs （先に build.py で final/ と trials-l2/ の SVG を作っておく）
// 必要なもの: Playwright と Chromium（render.mjs と同じ）。説明の日本語は端末の Noto Sans CJK JP、
// 見本の中の英語の文と OGP の文は端末の Inter で描く（ロゴの文字ではない。ロゴの文字はすべて SVG のパス）。
//
// 書き出すもの
//   docs/design/logo/final/png/horizontal-light@2x.png  README 用（表示 320px 幅の 2 倍。明るい表示）
//   docs/design/logo/final/png/horizontal-dark@2x.png   README 用（暗い表示）
//   docs/site/assets/ogp.png              SNS の共有用（1200×630。墨の地、ロゴ、見出し、事実の一言）
//   docs/site/assets/favicon.svg          final/symbol-small-light.svg の写し（角丸の地があるので、明るいタブにも暗いタブにも置ける）
//   docs/site/assets/favicon-32.png       32×32
//   docs/site/assets/apple-touch-icon.png 180×180（四角の墨の地。角は端末が丸める）
//   docs/design/logo-final.png            確定の見本 1 枚
//   docs/design/logo-l2-trials.png        明るい地の記号で試した案の見比べ
// OGP は、文字が枠の内側（四方 48px）に収まっているかを確かめ、はみ出していれば終了コード 1。
import { createRequire } from 'node:module';
import { copyFileSync, mkdirSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const DESIGN = join(HERE, '..');
const FINAL = join(HERE, 'final');
const TRIALS = join(HERE, 'trials-l2');
const SITE = join(DESIGN, '..', 'site', 'assets');
const GEO = JSON.parse(readFileSync(join(FINAL, 'geometry.json'), 'utf8'));
const FONT = `'Noto Sans CJK JP', 'Hiragino Sans', sans-serif`;
const UI = `'Inter', 'Noto Sans CJK JP', sans-serif`;
const C = { ink: '#25262B', site: '#1C1D21', cream: '#F2ECDF', yellow: '#F7CB46', paper: '#FFFFFF', gh: '#0D1117', muted: '#5C606B', mutedDark: '#AEB4BF', sub: '#B4AEA2' };

const url = (dir, f) => `data:image/svg+xml;base64,${readFileSync(join(dir, `${f}.svg`)).toString('base64')}`;
const img = (f, h, extra = '') => `<img src="${url(FINAL, f)}" style="height:${h}px;display:block;${extra}">`;
// 高さ 32px 以下は小さい用の絵
const horiz = (mode, h) => img(h <= 32 ? `horizontal-small-${mode}` : `horizontal-${mode}`, h);

const label = (t) => `<div style="font-size:26px;font-weight:700;color:${C.mutedDark};margin:34px 0 12px">${t}</div>`;
const note = (t) => `<div style="font-size:23px;color:${C.mutedDark};margin-top:10px;line-height:1.55">${t}</div>`;
const panel = (bg, inner, pad = 36, extra = '') => `<div style="background:${bg};border-radius:14px;padding:${pad}px;${extra}">${inner}</div>`;
const pair = (a, b) => `<div style="display:grid;grid-template-columns:1fr 1fr;gap:16px">${a}${b}</div>`;
const center = (inner, gap = 28) => `<div style="display:flex;flex-direction:column;gap:${gap}px;align-items:center">${inner}</div>`;

// ---------------------------------------------------------------- OGP
function ogpHTML() {
  return `<div id="ogp" style="width:1200px;height:630px;background:${C.site};position:relative;overflow:hidden;font-family:${UI}">
    <div id="o-logo" style="position:absolute;left:88px;top:84px">${img('horizontal-dark', 96)}</div>
    <div id="o-h" style="position:absolute;left:84px;top:262px;color:${C.cream};font-size:104px;font-weight:600;letter-spacing:-.045em;line-height:1;white-space:nowrap">Git starts in Finder.</div>
    <div id="o-f" style="position:absolute;left:88px;top:418px;color:${C.sub};font-size:31px;line-height:1.4;white-space:nowrap">A Git client for macOS, with status badges and a shortcut menu.</div>
    <div style="position:absolute;left:88px;right:88px;bottom:76px;height:2px;background:rgba(242,236,223,.14)"></div>
    <div id="o-u" style="position:absolute;left:88px;bottom:30px;color:${C.sub};font-family:'JetBrains Mono',monospace;font-size:24px;white-space:nowrap">macOS 14 or later · github.com/kajisho5/Terrapin</div></div>`;
}

// ---------------------------------------------------------------- 使う場所の見本
function readme(dark) {
  const bg = dark ? C.gh : '#FFFFFF', fg = dark ? '#E6EDF3' : '#1F2328', line = dark ? '#30363D' : '#D1D9E0', pill = dark ? '#30363D' : '#E6E9ED';
  return `<div style="background:${bg};border:1px solid ${line};border-radius:12px;overflow:hidden;font-family:${UI}">
    <div style="padding:12px 18px;border-bottom:1px solid ${line};color:${fg};font-size:18px;font-weight:600">README.md</div>
    <div style="padding:30px 24px 26px;display:flex;flex-direction:column;align-items:center;gap:16px">
      <img src="${url(FINAL, `horizontal-${dark ? 'dark' : 'light'}`)}" style="width:320px;display:block">
      <div style="display:flex;gap:8px"><span style="width:70px;height:20px;border-radius:4px;background:${pill}"></span><span style="width:110px;height:20px;border-radius:4px;background:${pill}"></span></div>
      <div style="color:${fg};font-size:17px;line-height:1.5;text-align:center;max-width:440px">A Git client for macOS that shows Git status badges on files in Finder.</div>
    </div></div>`;
}
function siteHeader(dark) {
  const bg = dark ? C.site : C.cream, fg = dark ? C.cream : C.ink, line = dark ? 'rgba(242,236,223,.14)' : 'rgba(37,38,43,.16)';
  return `<div style="background:${bg};border:1px solid ${line};border-radius:12px;overflow:hidden;font-family:${UI}">
    <div style="display:flex;align-items:center;justify-content:space-between;padding:14px 22px;border-bottom:1px solid ${line}">
      ${horiz(dark ? 'dark' : 'light', 30)}
      <div style="display:flex;gap:10px;color:${fg};font-size:14px;opacity:.8"><span>English</span><span>日本語</span><span>Auto</span></div></div>
    <div style="padding:26px 22px 22px;color:${fg}"><div style="font-size:34px;font-weight:600;letter-spacing:-.04em;line-height:1.1">Git starts in Finder.</div>
      <div style="height:12px;width:70%;background:${fg};opacity:.12;border-radius:6px;margin-top:16px"></div></div>
    <div style="display:flex;align-items:center;gap:14px;padding:14px 22px;border-top:1px solid ${line}">
      ${horiz(dark ? 'dark' : 'light', 22)}<span style="color:${fg};opacity:.6;font-size:14px">Apache License 2.0 · Source code (GitHub)</span></div></div>`;
}
function tab(dark) {
  const bar = dark ? '#202124' : '#DEE1E6', t = dark ? '#35363A' : '#FFFFFF', fg = dark ? '#E8EAED' : '#1F1F1F';
  return `<div style="background:${bar};border-radius:10px;padding:8px 10px 0;font-family:${UI}">
    <div style="background:${t};border-radius:8px 8px 0 0;width:240px;padding:9px 12px;display:flex;gap:9px;align-items:center;color:${fg};font-size:14px">
      <img src="${url(FINAL, 'symbol-small-light')}" style="width:16px;height:16px">Terrapin — Git starts in…</div></div>`;
}

// ---------------------------------------------------------------- 小さいサイズ
function smallRow(mode) {
  const dark = mode === 'dark';
  const cells = [32, 24, 20].map((h) => `<div style="display:flex;flex-direction:column;gap:8px"><div style="height:32px;display:flex;align-items:center">${horiz(mode, h)}</div>
    <div style="font-size:22px;color:${dark ? C.mutedDark : C.muted}">${h}px</div></div>`).join('');
  const sym = `<div style="display:flex;flex-direction:column;gap:8px"><div style="height:32px;display:flex;align-items:center">${img(`symbol-small-${mode}`, 16)}</div>
    <div style="font-size:22px;color:${dark ? C.mutedDark : C.muted}">16px</div></div>`;
  return panel(dark ? C.gh : C.paper, `<div style="display:flex;gap:30px;align-items:flex-end">${cells}${sym}</div>`, 24);
}
async function pixelPeek(browser) {
  const shots = {};
  for (const mode of ['light', 'dark']) {
    const page = await browser.newPage({ viewport: { width: 200, height: 30 }, deviceScaleFactor: 1 });
    await page.setContent(`<body style="margin:0;background:${mode === 'dark' ? C.gh : C.paper}"><div style="padding:3px 4px;display:inline-block">${horiz(mode, 20)}</div></body>`);
    shots[mode] = `data:image/png;base64,${(await (await page.$('div')).screenshot()).toString('base64')}`;
    await page.close();
  }
  return shots;
}

// ---------------------------------------------------------------- 余白
function clearSpace(mode) {
  const dark = mode === 'dark';
  const H = 80, u = H * GEO.clear, w = H * GEO.horizontal;
  const fg = dark ? C.cream : C.ink;
  return panel(dark ? C.gh : C.paper, `<div style="position:relative;width:${w + 2 * u}px;height:${H + 2 * u}px;margin:0 auto">
      <div style="position:absolute;inset:0;border:2px dashed ${fg};opacity:.45"></div>
      <div style="position:absolute;left:${u}px;top:${u}px">${img(`horizontal-${mode}`, H)}</div>
      <div style="position:absolute;left:0;top:${u + H / 2 - 1}px;width:${u}px;height:2px;background:#E5484D"></div>
      <div style="position:absolute;left:${u + w / 2 - 1}px;top:0;width:2px;height:${u}px;background:#E5484D"></div></div>`, 30);
}

const swatch = (hex, name, use) => `<div style="display:flex;gap:14px;align-items:center"><span style="width:54px;height:54px;border-radius:10px;background:${hex};border:1px solid #555"></span>
  <div><div style="font-size:24px;font-weight:700">${name} <span style="font-family:'JetBrains Mono',monospace;font-weight:400">${hex}</span></div><div style="font-size:21px;color:${C.mutedDark}">${use}</div></div></div>`;

function finalSheet(peek) {
  return `<div style="background:#2B2E35;width:1200px;padding:48px 48px 64px;color:#fff;font-family:${FONT}">
    <div style="font-size:52px;font-weight:700">Terrapin のロゴ（L2 git log に確定）</div>
    <div style="font-size:27px;color:#D5D9E0;margin-top:12px;line-height:1.55">JetBrains Mono Bold の小文字 <span style="font-family:'JetBrains Mono',monospace">terrapin</span>。i の点が HEAD の黄の六角形。<br>明るい地の記号は、アプリのアイコンと同じ「墨色の角丸の地＋生成りの甲羅」。暗い地は生成りの甲羅だけ。</div>
    ${label('横組み（明るい地 ／ 暗い地）')}
    ${pair(panel(C.paper, horiz('light', 96), 40), panel(C.gh, horiz('dark', 96), 40))}
    ${label('縦組み ／ 文字だけ ／ 記号だけ')}
    ${pair(panel(C.paper, center(`${img('stacked-light', 190)}<div style="display:flex;gap:96px;align-items:center">${img('wordmark-light', 52)}${img('symbol-light', 96)}</div>`)),
           panel(C.gh, center(`${img('stacked-dark', 190)}<div style="display:flex;gap:96px;align-items:center">${img('wordmark-dark', 52)}${img('symbol-dark', 96)}</div>`)))}
    ${label('1 色（黒 ／ 白）')}
    ${pair(panel(C.paper, center(`${img('horizontal-black', 72)}<div style="display:flex;gap:40px;align-items:center">${img('stacked-black', 120)}${img('symbol-black', 72)}</div>`, 24)),
           panel('#3C6FD1', center(`${img('horizontal-white', 72)}<div style="display:flex;gap:40px;align-items:center">${img('stacked-white', 120)}${img('symbol-white', 72)}</div>`, 24)))}
    ${note('黒 1 色は角丸の地から甲羅を抜いた形（明るい地と同じ姿）。白 1 色は地の無い甲羅（暗い地と同じ姿）。青い地は見本のための仮の色。')}
    ${label('余白: 四方に、高さの 1/4（赤い線が 1 単位）')}
    ${pair(clearSpace('light'), clearSpace('dark'))}
    ${label('最小サイズ: 横組みは高さ 20px 以上。それより小さい所は記号だけ（16px まで）')}
    ${pair(smallRow('light'), smallRow('dark'))}
    ${note('高さ 32px 以下は小さい用の絵（継ぎ目を太くした甲羅、縁を太くした i の点）。下: 1 倍の画面での 20px を、画素のまま 5 倍に拡大。')}
    <div style="display:flex;gap:16px;margin-top:12px"><img src="${peek.light}" style="height:140px;image-rendering:pixelated;border-radius:8px"><img src="${peek.dark}" style="height:140px;image-rendering:pixelated;border-radius:8px"></div>
    ${label('色')}
    <div style="display:grid;grid-template-columns:1fr 1fr;gap:18px">${swatch(C.ink, '墨', '明るい地の文字と記号の地、黒の代わり')}${swatch(C.cream, '生成り', '甲羅の甲板、暗い地の文字')}${swatch(C.yellow, '黄', 'HEAD（前の甲板と i の点）。文字には使わない')}${swatch(C.site, '墨の地', 'サイトの暗い表示と OGP の地')}</div>
    ${label('使う場所: README の冒頭（GitHub の明るい表示 ／ 暗い表示）')}
    ${pair(readme(false), readme(true))}
    ${label('使う場所: サイトの上部とフッター（明るい表示 ／ 暗い表示）')}
    ${pair(siteHeader(false), siteHeader(true))}
    ${label('使う場所: SNS の共有用の画像（1200×630 を縮小） ／ ブラウザのタブ')}
    <div style="display:grid;grid-template-columns:auto 1fr;gap:20px;align-items:center">
      <img src="data:image/png;base64,${readFileSync(join(SITE, 'ogp.png')).toString('base64')}" style="width:640px;border-radius:10px;display:block">
      <div style="display:flex;flex-direction:column;gap:16px">${tab(false)}${tab(true)}</div></div>
  </div>`;
}

const TRIAL_TEXT = {
  A: ['A 今まで', '墨の甲板・白い継ぎ目。遠目に白い線の網が目立ち、サッカーボールに見える。32px 以下は黄の頭と黒い胴で顔・人の形に見える'],
  B: ['B 角丸の地＋生成りの甲羅（採用）', 'アプリのアイコンと同じ姿。継ぎ目が墨の線になり、甲羅の絵として読める。小さくてもアイコンとして見分けられる'],
  C: ['C 縁取りの輪', '外形ははっきりするが、輪が付いてかえって球（ボール）らしくなった'],
  D: ['D 甲板の明度差', '背の列が縦に通って見え、ボールらしさは減る。ただ灰の肋は白い地で弱く、小さいと黄と墨の点の集まりに見える'],
  E: ['E 甲羅の形の墨の地', '甲羅の線画としては読めるが、円い枠に網目でボールに近い。角丸の地より小さいサイズで崩れやすい'],
};
function trialsSheet() {
  const u = (f) => url(TRIALS, f);
  const row = (k) => `<div style="display:grid;grid-template-columns:360px 1fr;gap:24px;align-items:center;padding:22px 0;border-top:2px solid #3A3D45">
    <div style="background:#fff;border-radius:12px;padding:20px;display:flex;gap:18px;align-items:flex-end">
      <img src="${u(`${k}-big`)}" style="height:120px"><img src="${u(`${k}-small`)}" style="height:32px"><img src="${u(`${k}-small`)}" style="height:20px">
      <img src="${u(`${k}-big`)}" style="height:40px;filter:blur(2.4px)"></div>
    <div><div style="font-size:30px;font-weight:700;${k === 'B' ? `color:${C.yellow}` : ''}">${TRIAL_TEXT[k][0]}</div><div style="font-size:23px;color:#D5D9E0;margin-top:6px;line-height:1.55">${TRIAL_TEXT[k][1]}</div></div></div>`;
  return `<div style="background:#2B2E35;width:1200px;padding:48px 48px 56px;color:#fff;font-family:${FONT}">
    <div style="font-size:46px;font-weight:700">明るい地の記号で試した案</div>
    <div style="font-size:25px;color:#D5D9E0;margin:12px 0 18px;line-height:1.55">左から 120px、32px と 20px（小さい用の絵）、遠目（40px をぼかしたもの）。白い地に置いて比べた。</div>
    ${['A', 'B', 'C', 'D', 'E'].map(row).join('')}</div>`;
}

async function main() {
  const { chromium } = createRequire(import.meta.url)('playwright');
  const browser = await chromium.launch();
  mkdirSync(join(FINAL, 'png'), { recursive: true });
  mkdirSync(SITE, { recursive: true });
  const shot = async (html, path, { w = 1200, h = 800, scale = 2, el = null, bg = 'transparent', full = true } = {}) => {
    const page = await browser.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: scale });
    await page.setContent(`<!doctype html><meta charset="utf-8"><style>*{box-sizing:border-box;margin:0;padding:0}html,body{background:${bg}}</style>${html}`);
    await page.evaluate(() => document.fonts.ready);
    if (el) await (await page.$(el)).screenshot({ path, omitBackground: bg === 'transparent' });
    else await page.screenshot({ path, fullPage: full, omitBackground: bg === 'transparent' });
    await page.close();
  };
  // README 用（表示 320px の 2 倍。背景は透明）
  for (const mode of ['light', 'dark']) {
    await shot(`<img id="l" src="${url(FINAL, `horizontal-${mode}`)}" style="width:320px;display:block">`, join(FINAL, 'png', `horizontal-${mode}@2x.png`), { el: '#l' });
  }
  // favicon
  copyFileSync(join(FINAL, 'symbol-small-light.svg'), join(SITE, 'favicon.svg'));
  await shot(`<img id="f" src="${url(FINAL, 'symbol-small-light')}" style="width:32px;height:32px;display:block">`, join(SITE, 'favicon-32.png'), { scale: 1, el: '#f' });
  // apple-touch-icon: 四角の墨の地に、角丸の地と同じ記号を重ねる（角の外も同じ墨なので、四角の 1 枚になる）
  await shot(`<div id="a" style="width:180px;height:180px;background:${C.ink}">
      <img src="${url(FINAL, 'symbol-light')}" style="width:180px;height:180px;display:block"></div>`, join(SITE, 'apple-touch-icon.png'), { scale: 1, el: '#a' });
  // OGP（1 倍で 1200×630）と、はみ出しの確認
  {
    const page = await browser.newPage({ viewport: { width: 1200, height: 630 }, deviceScaleFactor: 1 });
    await page.setContent(`<!doctype html><meta charset="utf-8"><style>*{box-sizing:border-box;margin:0;padding:0}</style>${ogpHTML()}`);
    await page.evaluate(() => document.fonts.ready);
    const bad = await page.evaluate(() => ['o-logo', 'o-h', 'o-f', 'o-u'].map((id) => {
      const el = document.getElementById(id);
      const r = el.getBoundingClientRect();
      const range = document.createRange(); range.selectNodeContents(el);
      const t = range.getBoundingClientRect();
      const box = { l: Math.min(r.left, t.left), t: Math.min(r.top, t.top), r: Math.max(el.scrollWidth + r.left, t.right), b: Math.max(r.bottom, t.bottom) };
      return { id, ...box, ok: box.l >= 48 && box.t >= 24 && box.r <= 1200 - 48 && box.b <= 630 - 24 };
    }));
    console.log(JSON.stringify(bad));
    if (bad.some((b) => !b.ok)) { console.error('OGP の文字が枠からはみ出している'); process.exitCode = 1; }
    await (await page.$('#ogp')).screenshot({ path: join(SITE, 'ogp.png') });
    await page.close();
  }
  await shot(finalSheet(await pixelPeek(browser)), join(DESIGN, 'logo-final.png'), { bg: '#2B2E35' });
  await shot(trialsSheet(), join(DESIGN, 'logo-l2-trials.png'), { bg: '#2B2E35' });
  await browser.close();
  console.log('done');
}

await main();
