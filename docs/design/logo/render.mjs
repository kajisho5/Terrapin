// ロゴ 3 案の見本の画像を作る。
// 使い方: node docs/design/logo/render.mjs （先に build.py で SVG を作っておく）
// 必要なもの: Playwright と Chromium（アイコンの render-s.mjs と同じ）。説明の日本語は端末の Noto Sans CJK JP で描く。
// 見本の中の英語の仮の文（説明文・メニュー）は端末の Inter で描く（ロゴの文字ではない。ロゴの文字はすべて SVG のパス）。
//
// 書き出すもの（どれも deviceScaleFactor 2）
//   docs/design/logo-options.png      3 案の見比べ（明るい地・暗い地・README の冒頭・サイトの上部・小さいサイズ）
//   docs/design/logo-option-l1.png    案ごとの詳しい見本（横組み・縦組み・文字だけ・記号だけ・単色・余白・最小サイズ・使う場所）
//   docs/design/logo-option-l2.png
//   docs/design/logo-option-l3.png
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const DESIGN = join(HERE, '..');
const GEO = JSON.parse(readFileSync(join(HERE, 'geometry.json'), 'utf8'));
const FONT = `'Noto Sans CJK JP', 'Hiragino Sans', sans-serif`;
const UI = `'Inter', 'Noto Sans CJK JP', sans-serif`;
const C = { ink: '#25262B', ground: '#1E2026', cream: '#F2ECDF', yellow: '#F7CB46', paper: '#FFFFFF', muted: '#5C606B', mutedDark: '#AEB4BF' };

const OPTS = {
  l1: {
    name: 'L1 甲板の字',
    tag: '甲羅の甲板の角度（60°・73°）だけで作図した大文字',
    idea: ['曲線を使わず、丸みや頂を甲板の辺の角度で折った独自の大文字。', 'R の右の輪郭は、甲羅の背の継ぎ目と同じ「60° で入って 73° で出る」折れ。A は前の甲板を伏せた形。'],
    clear: { frac: 1 / 3, text: '四方に、記号（甲羅）の高さの 1/3' },
    min: '横組みは高さ 24px 以上（それより小さいところは記号だけ）',
  },
  l2: {
    name: 'L2 git log',
    tag: '等幅の書体の小文字。i の点が HEAD の黄の甲板',
    idea: ['ターミナルや git log の空気をそのまま持ち込む。送りは書体の等幅のまま変えない。', 'i の点だけを、記号の前の甲板と同じ黄の六角形にした（名前の中の HEAD）。'],
    clear: { frac: 1 / 3, text: '四方に、記号（甲羅）の高さの 1/3' },
    min: '横組みは高さ 20px 以上',
  },
  l3: {
    name: 'L3 甲羅の a',
    tag: '甲羅を名前の中の a として組み込む',
    idea: ['1 階建ての a（丸い膨らみ＋右の幹）の膨らみを甲羅に置き換え、記号と名前を 1 つにした。', '縦組みでは甲羅を上に出し、名前の a はふつうの字に戻す（甲羅が 2 回出ないように）。'],
    clear: { frac: 1 / 2, text: '四方に、a の甲羅の高さの 1/2' },
    min: '横組みは高さ 24px 以上（16px では a が点に見える）',
  },
};

const svgURL = (o, f) => `data:image/svg+xml;base64,${readFileSync(join(HERE, `option-${o}`, `${f}.svg`)).toString('base64')}`;
const img = (o, f, h, extra = '') => `<img src="${svgURL(o, f)}" style="height:${h}px;display:block;${extra}">`;
const appIcon = `data:image/png;base64,${readFileSync(join(DESIGN, 'icons', 'final', 'app-512.png')).toString('base64')}`;
// 高さ 32px 以下は小さい用の絵（継ぎ目を太くした甲羅）を使う
const horiz = (o, mode, h) => img(o, h <= 32 ? `horizontal-small-${mode}` : `horizontal-${mode}`, h);

const label = (t, dark = true) => `<div style="font-size:26px;font-weight:700;color:${dark ? C.mutedDark : C.muted};margin:34px 0 12px">${t}</div>`;
const note = (t) => `<div style="font-size:24px;color:${C.mutedDark};margin-top:10px;line-height:1.5">${t}</div>`;
const panel = (dark, inner, pad = 36, extra = '') => `<div style="background:${dark ? C.ground : C.paper};border-radius:14px;padding:${pad}px;${extra}">${inner}</div>`;
const pair = (a, b) => `<div style="display:grid;grid-template-columns:1fr 1fr;gap:16px">${a}${b}</div>`;

// ---------------------------------------------------------------- 使う場所の見本
function readme(o, dark) {
  const bg = dark ? '#0D1117' : '#FFFFFF', fg = dark ? '#E6EDF3' : '#1F2328', line = dark ? '#30363D' : '#D1D9E0', pill = dark ? '#30363D' : '#E6E9ED';
  return `<div style="background:${bg};border:1px solid ${line};border-radius:12px;overflow:hidden;font-family:${UI}">
    <div style="padding:12px 18px;border-bottom:1px solid ${line};color:${fg};font-size:18px;font-weight:600">README.md</div>
    <div style="padding:30px 24px 26px;display:flex;flex-direction:column;align-items:center;gap:16px">
      ${horiz(o, dark ? 'dark' : 'light', 56)}
      <div style="display:flex;gap:8px"><span style="width:70px;height:20px;border-radius:4px;background:${pill}"></span><span style="width:110px;height:20px;border-radius:4px;background:${pill}"></span></div>
      <div style="color:${fg};font-size:17px;line-height:1.5;text-align:center;max-width:440px">A Git client for macOS that shows Git status badges on files in Finder.</div>
    </div></div>`;
}
function siteHeader(o, dark) {
  const bg = dark ? C.ground : '#FBFAF7', fg = dark ? C.cream : C.ink, line = dark ? '#34363D' : '#E3E0D8';
  return `<div style="background:${bg};border:1px solid ${line};border-radius:12px;overflow:hidden;font-family:${UI}">
    <div style="display:flex;align-items:center;justify-content:space-between;padding:16px 22px;border-bottom:1px solid ${line}">
      ${horiz(o, dark ? 'dark' : 'light', 28)}
      <div style="display:flex;gap:18px;color:${fg};font-size:16px;opacity:.85"><span>Features</span><span>Download</span><span>GitHub</span></div></div>
    <div style="padding:26px 22px 22px;color:${fg}"><div style="font-size:30px;font-weight:700;line-height:1.2">Git, right in Finder.</div>
      <div style="height:12px;width:70%;background:${fg};opacity:.12;border-radius:6px;margin-top:16px"></div>
      <div style="height:12px;width:52%;background:${fg};opacity:.12;border-radius:6px;margin-top:10px"></div></div>
    <div style="display:flex;align-items:center;justify-content:space-between;padding:14px 22px;border-top:1px solid ${line}">
      ${horiz(o, dark ? 'dark' : 'light', 20)}<span style="color:${fg};opacity:.6;font-size:14px">Apache-2.0 · Source on GitHub</span></div></div>`;
}
function ogp(o, w) {
  const k = w / 1200;
  return `<div style="width:${w}px;height:${630 * k}px;background:${C.ink};border-radius:10px;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:${34 * k}px;font-family:${UI}">
    ${img(o, 'horizontal-dark', 150 * k)}
    <div style="color:${C.cream};opacity:.8;font-size:${40 * k}px">A Git client for macOS, right in Finder</div></div>`;
}
function about(o, dark) {
  const bg = dark ? '#2B2C31' : '#ECECEE', fg = dark ? '#E6E6E8' : '#26262A', mut = dark ? '#9A9CA3' : '#6E6F75';
  const dot = (c) => `<span style="width:12px;height:12px;border-radius:6px;background:${c};display:inline-block"></span>`;
  return `<div style="background:${bg};border-radius:12px;box-shadow:0 10px 30px rgba(0,0,0,.35);width:300px;padding:12px 0 26px;font-family:${UI};display:flex;flex-direction:column;align-items:center">
    <div style="align-self:flex-start;padding:0 12px;display:flex;gap:8px">${dot('#FF5F57')}${dot('#FEBC2E')}${dot('#28C840')}</div>
    <img src="${appIcon}" style="width:96px;height:96px;margin-top:8px">
    <div style="margin-top:10px">${img(o, `wordmark-${dark ? 'dark' : 'light'}`, 22)}</div>
    <div style="color:${mut};font-size:12px;margin-top:10px">Version 0.1.0</div>
    <div style="color:${mut};font-size:11px;margin-top:10px">Apache License 2.0</div></div>`;
}

// ---------------------------------------------------------------- 小さいサイズ
function smallRow(o, dark, kind = 'small') {
  const mode = dark ? 'dark' : 'light';
  const f = kind === 'small' ? `horizontal-small-${mode}` : `horizontal-${mode}`;
  const cells = [32, 24, 16].map((h) => `<div style="display:flex;flex-direction:column;gap:8px"><div style="height:32px;display:flex;align-items:center">${img(o, f, h)}</div>
    <div style="font-size:22px;color:${dark ? C.mutedDark : C.muted}">${h}px</div></div>`).join('');
  return panel(dark, `<div style="display:flex;gap:34px;align-items:flex-end">${cells}</div>`, 24);
}

// ---------------------------------------------------------------- 余白の決まり
function clearSpace(o, dark) {
  const H = 80;
  const unitFrac = GEO.aspect[o]['horizontal-unit'];
  const u = H * unitFrac * OPTS[o].clear.frac;           // 余白（CSS 画素）
  const w = H * GEO.aspect[o].horizontal;
  const fg = dark ? C.cream : C.ink;
  const tick = `<div style="position:absolute;left:0;top:${u + H / 2 - 1}px;width:${u}px;height:2px;background:#E5484D"></div>
    <div style="position:absolute;left:${u + w / 2 - 1}px;top:0;width:2px;height:${u}px;background:#E5484D"></div>`;
  return panel(dark, `<div style="position:relative;width:${w + 2 * u}px;height:${H + 2 * u}px;margin:0 auto">
      <div style="position:absolute;inset:0;border:2px dashed ${fg};opacity:.45"></div>
      <div style="position:absolute;left:${u}px;top:${u}px">${img(o, `horizontal-${dark ? 'dark' : 'light'}`, H)}</div>${tick}</div>`, 30);
}

// ---------------------------------------------------------------- 1 倍の画面での見え方（実際の画素を拡大）
async function pixelPeek(browser, o) {
  const shots = {};
  for (const mode of ['light', 'dark']) {
    const page = await browser.newPage({ viewport: { width: 200, height: 30 }, deviceScaleFactor: 1 });
    await page.setContent(`<body style="margin:0;background:${mode === 'dark' ? C.ground : C.paper}"><div style="padding:3px 4px;display:inline-block">${img(o, `horizontal-small-${mode}`, 16)}</div></body>`);
    const el = await page.$('div');
    shots[mode] = `data:image/png;base64,${(await el.screenshot()).toString('base64')}`;
    await page.close();
  }
  return shots;
}

// ---------------------------------------------------------------- 1 枚の見比べ
function overview() {
  const W = 1200;
  const sec = (o) => {
    const m = OPTS[o];
    return `<div style="margin-top:60px;padding-top:40px;border-top:2px solid #3A3D45">
      <div style="font-size:44px;font-weight:700">${m.name}</div>
      <div style="font-size:28px;color:#D5D9E0;margin-top:8px;line-height:1.45">${m.tag}</div>
      ${label('明るい地 ／ 暗い地')}
      ${pair(panel(false, horiz(o, 'light', 84), 40), panel(true, horiz(o, 'dark', 84), 40))}
      ${label('README の冒頭 ／ サイトの上部とフッター')}
      ${pair(readme(o, false), siteHeader(o, true))}
      ${label('小さいサイズ（実寸。32px 以下は継ぎ目を太くした甲羅）')}
      ${pair(smallRow(o, false), smallRow(o, true))}
    </div>`;
  };
  return `<div style="background:#2B2E35;width:${W}px;padding:48px 48px 64px;color:#fff;font-family:${FONT}">
    <div style="font-size:54px;font-weight:700">Terrapin のロゴ 3 案</div>
    <div style="font-size:28px;color:#D5D9E0;margin-top:12px;line-height:1.5">記号は確定済みの S2「甲板の履歴」（地の四角を外して甲羅だけ）。3 案の違いは文字と組み方。</div>
    <div style="font-size:28px;margin-top:18px;line-height:1.5;background:#3A3D45;border-radius:12px;padding:18px 22px">
      <span style="color:${C.yellow};font-weight:700">おすすめ: L1 甲板の字</span><br>記号と字が同じ角度（甲板の 60°・73°）からできていて、3 案でいちばん「Terrapin だけの形」になる。書体に頼らないので、書体のライセンスにも縛られない。次点は L2（小さいサイズに強い）。</div>
    ${['l1', 'l2', 'l3'].map(sec).join('')}
  </div>`;
}

// ---------------------------------------------------------------- 案ごとの詳しい見本
function detail(o, peek) {
  const m = OPTS[o];
  const W = 1200;
  const unitNote = o === 'l3' ? ' ― 名前そのもの。甲羅は a の位置にある' : '';
  return `<div style="background:#2B2E35;width:${W}px;padding:48px 48px 64px;color:#fff;font-family:${FONT}">
    <div style="font-size:52px;font-weight:700">${m.name}</div>
    <div style="font-size:28px;color:#D5D9E0;margin-top:10px;line-height:1.5">${m.idea.join('<br>')}</div>
    ${label(`横組み（記号＋文字）${unitNote}`)}
    ${pair(panel(false, horiz(o, 'light', 96), 40), panel(true, horiz(o, 'dark', 96), 40))}
    ${label('縦組み（記号の下に文字）')}
    ${pair(panel(false, `<div style="display:flex;justify-content:center">${img(o, 'stacked-light', 210)}</div>`), panel(true, `<div style="display:flex;justify-content:center">${img(o, 'stacked-dark', 210)}</div>`))}
    ${label('文字だけ ／ 記号だけ')}
    ${pair(panel(false, `<div style="display:flex;flex-direction:column;gap:28px;align-items:center">${img(o, 'wordmark-light', 60)}${img(o, 'symbol-light', 120)}</div>`),
           panel(true, `<div style="display:flex;flex-direction:column;gap:28px;align-items:center">${img(o, 'wordmark-dark', 60)}${img(o, 'symbol-dark', 120)}</div>`))}
    ${label('単色（黒 1 色 ／ 白 1 色）')}
    ${pair(panel(false, `<div style="display:flex;flex-direction:column;gap:24px">${img(o, 'horizontal-black', 72)}${img(o, 'stacked-black', 120)}</div>`, 36),
           `<div style="background:#3C6FD1;border-radius:14px;padding:36px"><div style="display:flex;flex-direction:column;gap:24px">${img(o, 'horizontal-white', 72)}${img(o, 'stacked-white', 120)}</div></div>`)}
    ${note('白 1 色は、色の付いた地や写真の上に置く場合の例（青い地は見本のための仮の色）。')}
    ${label(`余白の決まり: ${m.clear.text}（赤い線が 1 単位）`)}
    ${pair(clearSpace(o, false), clearSpace(o, true))}
    ${label(`最小サイズ: ${m.min}`)}
    ${note('上: 32px 以下用の絵（継ぎ目を太くした甲羅）。下: ふつうの絵をそのまま縮めたもの（比較用。継ぎ目がつぶれる）。')}
    <div style="display:grid;gap:12px;margin-top:12px">${pair(smallRow(o, false), smallRow(o, true))}${pair(smallRow(o, false, 'big'), smallRow(o, true, 'big'))}</div>
    ${note('1 倍の画面（Retina でない画面）での 16px を、画素のまま 5 倍に拡大:')}
    <div style="display:flex;gap:16px;margin-top:12px">
      <img src="${peek.light}" style="height:110px;image-rendering:pixelated;border-radius:8px">
      <img src="${peek.dark}" style="height:110px;image-rendering:pixelated;border-radius:8px"></div>
    ${label('使う場所: SNS の共有用の画像（OGP 1200×630 を縮小） ／ このアプリについて')}
    <div style="display:grid;grid-template-columns:auto 1fr;gap:16px;align-items:center">
      ${ogp(o, 640)}
      <div style="display:flex;gap:14px;justify-content:center">${about(o, false)}</div></div>
    ${label('使う場所: README の冒頭（GitHub の明るい表示 ／ 暗い表示）')}
    ${pair(readme(o, false), readme(o, true))}
    ${label('使う場所: サイトの上部とフッター（明るい地 ／ 暗い地）')}
    ${pair(siteHeader(o, false), siteHeader(o, true))}
  </div>`;
}

async function main() {
  const { chromium } = createRequire(import.meta.url)('playwright');
  const browser = await chromium.launch();
  const shoot = async (html, path) => {
    const page = await browser.newPage({ viewport: { width: 1200, height: 800 }, deviceScaleFactor: 2 });
    await page.setContent(`<!doctype html><meta charset="utf-8"><style>*{box-sizing:border-box;margin:0;padding:0}body{background:#2B2E35}</style>${html}`);
    await page.evaluate(() => document.fonts.ready);
    await page.screenshot({ path, fullPage: true });
    await page.close();
  };
  await shoot(overview(), join(DESIGN, 'logo-options.png'));
  for (const o of ['l1', 'l2', 'l3']) await shoot(detail(o, await pixelPeek(browser, o)), join(DESIGN, `logo-option-${o}.png`));
  await browser.close();
  console.log('done');
}

await main();
