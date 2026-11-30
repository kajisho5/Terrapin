// アイコンの新しい 4 案（D〜G）の SVG を書き出す。
// 使い方: node docs/design/icons/draw-2.mjs   （続けて render-2.mjs で PNG と比較用の画像を作る）
//
// 各案のフォルダ（option-d / -e / -f / -g）に次を書く。
//   app.svg       アプリアイコン（1024×1024、角なし）
//   app-16.svg    16px（と、案によっては 32px）専用に単純化した絵
//   menubar.svg   メニューバー用のテンプレート画像（黒と透明だけ）
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const f = (n) => +n.toFixed(2);

// Finder のバッジと同じ「幅と高さが等しい六角形」（上下がとがる）
const hex = (cx, cy, r) =>
  `M${f(cx)},${f(cy - r)} L${f(cx + r)},${f(cy - r / 2)} L${f(cx + r)},${f(cy + r / 2)} L${f(cx)},${f(cy + r)} L${f(cx - r)},${f(cy + r / 2)} L${f(cx - r)},${f(cy - r / 2)} Z`;

// 上下に流れる線（節点で縦向きに出入りする曲線）。Git の履歴の線の描き方。
const flow = ([x1, y1], [x2, y2]) => {
  const m = (y1 + y2) / 2;
  return `M${x1},${y1} C${x1},${m} ${x2},${m} ${x2},${y2}`;
};

const svg = (w, h, body, vb = `0 0 ${w} ${h}`) =>
  `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="${vb}">${body}</svg>\n`;

const files = {};

// ================================================================ D フォルダの印
// Finder のフォルダに、このアプリが付けるバッジ（白フチの六角形）が付いた絵。
// アプリの働き＝「フォルダに状態の印を付ける」をそのまま見せる。
{
  const folder = (x0, y0, x1, y1, tabW, tabH, r) =>
    `M${x0},${y0 + r} Q${x0},${y0} ${x0 + r},${y0} L${x0 + tabW - tabH},${y0} Q${x0 + tabW - tabH * 0.55},${y0} ${x0 + tabW - tabH * 0.3},${y0 + tabH * 0.45} L${x0 + tabW},${y0 + tabH} L${x1 - r},${y0 + tabH} Q${x1},${y0 + tabH} ${x1},${y0 + tabH + r} L${x1},${y1 - r} Q${x1},${y1} ${x1 - r},${y1} L${x0 + r},${y1} Q${x0},${y1} ${x0},${y1 - r} Z`;
  // アプリの「変更なし」バッジと同じもの。白フチ → 緑の六角形 → 白のチェック
  const badge = (cx, cy, r, ring, inner = true) => `
    <path d="${hex(cx, cy, r + ring)}" fill="#FFFFFF" stroke="#FFFFFF" stroke-width="${ring * 0.9}" stroke-linejoin="round"/>
    <path d="${hex(cx, cy, r)}" fill="#2FA84F" stroke="#2FA84F" stroke-width="${ring * 0.6}" stroke-linejoin="round"/>
    ${inner ? `<path d="M${f(cx - r * 0.42)},${f(cy + r * 0.02)} L${f(cx - r * 0.1)},${f(cy + r * 0.32)} L${f(cx + r * 0.44)},${f(cy - r * 0.3)}"
      fill="none" stroke="#FFFFFF" stroke-width="${f(r * 0.2)}" stroke-linecap="round" stroke-linejoin="round"/>` : ''}`;
  files.d = {
    'app.svg': svg(1024, 1024, `
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#F6F3EC"/><stop offset="1" stop-color="#E4DED1"/></linearGradient>
    <linearGradient id="front" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#3C5F96"/><stop offset="1" stop-color="#2D4A7A"/></linearGradient>
  </defs>
  <rect width="1024" height="1024" fill="url(#bg)"/>
  <path d="${folder(128, 214, 814, 750, 300, 64, 44)}" fill="#22385E"/>
  <rect x="128" y="330" width="686" height="420" rx="44" fill="url(#front)"/>
  ${badge(744, 724, 150, 26)}`),
    'app-16.svg': svg(16, 16, `
  <rect width="16" height="16" fill="#EDE8DD"/>
  <path d="${folder(1.5, 3, 13.5, 12.5, 5.5, 1.5, 1)}" fill="#22385E"/>
  <rect x="1.5" y="5.5" width="12" height="7" rx="1" fill="#2F4D7E"/>
  ${badge(11.6, 11.8, 3.2, 0.9, false)}`),
    'menubar.svg': svg(16, 16, `
  <defs><mask id="m"><rect width="16" height="16" fill="#fff"/><path d="${hex(11.8, 11.6, 4.6)}" fill="#000" stroke="#000" stroke-width="1" stroke-linejoin="round"/></mask></defs>
  <g mask="url(#m)" fill="none" stroke="#000" stroke-width="1.3" stroke-linejoin="round">
    <path d="${folder(1.15, 2.4, 14.85, 13.4, 5.6, 1.6, 1.4)}"/>
    <line x1="1.15" y1="5.4" x2="14.85" y2="5.4"/>
  </g>
  <path d="${hex(11.8, 11.6, 3.3)}" fill="#000" stroke="#000" stroke-width="0.6" stroke-linejoin="round"/>`),
  };
}

// ================================================================ E HEAD の亀（記号）
// 1 本の太い線で描く記号。まっすぐな履歴の線から枝が分かれて合流する弧が甲羅、
// 線の先の最新のコミット（Git でいう HEAD）が亀の頭、短い線が足。
// 亀の「頭」と Git の「HEAD」を掛けている。
{
  const mark = ({ sw = 44, head = 66, inner = true, nodes = 50, col = '#F3EEE2', headCol = '#F4C430' }) => `
  <g fill="none" stroke="${col}" stroke-width="${sw}" stroke-linecap="round" stroke-linejoin="round">
    <path d="M210,640 L724,640"/>
    <path d="M300,640 C300,250 724,250 724,640"/>
    ${inner ? '<path d="M412,640 C412,470 612,470 612,640"/>' : ''}
    <path d="M724,640 C790,640 812,612 826,570"/>
    <path d="M392,640 L370,734"/><path d="M632,640 L654,734"/>
  </g>
  ${nodes ? [300, 724].map((x) => `<circle cx="${x}" cy="640" r="${nodes}" fill="${col}"/>`).join('') : ''}
  <circle cx="842" cy="${f(560 - head * 0.45)}" r="${head}" fill="${headCol}"/>`;
  files.e = {
    'app.svg': svg(1024, 1024, `
  <defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#36383E"/><stop offset="1" stop-color="#202126"/></linearGradient></defs>
  <rect width="1024" height="1024" fill="url(#bg)"/>
  <g transform="translate(512,512) scale(1.1) translate(-548,-530)">${mark({})}</g>`),
    // 16・32px: 内側の弧とコミットの丸を省き、線を太くする
    'app-16.svg': svg(1024, 1024, `
  <rect width="1024" height="1024" fill="#2B2C31"/>
  <g transform="translate(512,512) scale(1.12) translate(-550,-512)">${mark({ sw: 100, head: 96, inner: false, nodes: 0 })}</g>`),
    // 横長なので 20×16pt
    'menubar.svg': svg(20, 16, `
  <g transform="scale(0.025) translate(-145,-215)">${mark({ sw: 74, head: 84, inner: false, nodes: 0, col: '#000', headCol: '#000' })}</g>`),
  };
}

// ================================================================ F 網目の甲羅（抽象）
// 甲羅の模様を、分かれては合流する履歴の線の網目で描く。藍の地に琥珀の線。
{
  const N = {
    T: [512, 176],
    a: [392, 296], b: [632, 296],
    c: [292, 430], d: [512, 430], e: [732, 430],
    g: [292, 594], h: [512, 594], i: [732, 594],
    j: [392, 728], k: [632, 728],
    B: [512, 848],
  };
  const E = [['T', 'a'], ['T', 'b'], ['a', 'c'], ['a', 'd'], ['b', 'd'], ['b', 'e'], ['c', 'g'], ['d', 'h'], ['e', 'i'],
    ['g', 'j'], ['h', 'j'], ['h', 'k'], ['i', 'k'], ['j', 'B'], ['k', 'B']];
  const net = (sw, nodes, col) => `
  <g fill="none" stroke="${col}" stroke-width="${sw}" stroke-linecap="round">${E.map(([p, q]) => `<path d="${flow(N[p], N[q])}"/>`).join('')}</g>
  ${nodes.map(([k, r]) => `<circle cx="${N[k][0]}" cy="${N[k][1]}" r="${r}" fill="${col}"/>`).join('')}`;
  const small16 = (col, sw) => `
  <g fill="none" stroke="${col}" stroke-width="${sw}" stroke-linecap="round" stroke-linejoin="round">
    <path d="M8,1.5 L12.5,4.4 L12.5,11.6 L8,14.5 L3.5,11.6 L3.5,4.4 Z"/>
    <path d="M5.75,2.95 L8,6.2 L10.25,2.95 M5.75,13.05 L8,9.8 L10.25,13.05"/>
  </g>
  <rect x="7" y="6" width="2" height="4" fill="${col}"/>`;
  files.f = {
    'app.svg': svg(1024, 1024, `
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#25336A"/><stop offset="1" stop-color="#151D44"/></linearGradient>
    <linearGradient id="ln" gradientUnits="userSpaceOnUse" x1="0" y1="170" x2="0" y2="860"><stop offset="0" stop-color="#F6C768"/><stop offset="1" stop-color="#E39A3B"/></linearGradient>
  </defs>
  <rect width="1024" height="1024" fill="url(#bg)"/>
  <ellipse cx="512" cy="512" rx="292" ry="366" fill="#2E3E7C"/>
  ${net(40, [['T', 46], ['d', 34], ['h', 34], ['B', 46]], 'url(#ln)')}`),
    // 16px とメニューバー: 同じ網目を 16 の格子に合わせて描き直す（縮小するとにじんで塊になるため）
    'app-16.svg': svg(16, 16, `
  <rect width="16" height="16" fill="#1D2756"/>${small16('#F2B655', 1.15)}`),
    'menubar.svg': svg(16, 16, small16('#000', 1.3)),
  };
}

// ================================================================ G 顔を出す亀（親しみ＋奥行き）
// 正面から見た、甲羅から顔を出した亀。甲羅は丸みのある陰影で立体に。砂色の地に深緑。
{
  // 頭と前足は甲羅の縁の下から出ている（縁を後から重ねる）
  const leg = (x, dir) => `<path d="M${x - 58},660 L${x - 64},800 Q${x - 64},836 ${x - 28},836 L${x + 44},836 Q${x + 72},836 ${x + 66},806 L${x + 56},660 Z" fill="url(#skin)"/>
    <g stroke="#4F7A3C" stroke-width="10" stroke-linecap="round"><line x1="${x - 24 + dir * 4}" y1="812" x2="${x - 24 + dir * 4}" y2="834"/><line x1="${x + 4 + dir * 4}" y1="812" x2="${x + 4 + dir * 4}" y2="834"/><line x1="${x + 32 + dir * 4}" y1="812" x2="${x + 32 + dir * 4}" y2="834"/></g>`;
  const body = () => `
  <ellipse cx="512" cy="846" rx="350" ry="34" fill="#A98A58" opacity=".35"/>
  ${leg(300, -1)}${leg(724, 1)}
  <path d="M432,640 L432,720 A80,80 0 0 0 592,720 L592,640 Z" fill="url(#skin)"/>
  <ellipse cx="512" cy="736" rx="112" ry="104" fill="url(#skin)"/>
  <path d="M172,630 C172,370 330,226 512,226 C694,226 852,370 852,630 Z" fill="url(#shell)"/>
  <path d="M512,292 L604,344 L604,448 L512,500 L420,448 L420,344 Z" fill="#2B7449" stroke="#2B7449" stroke-width="22" stroke-linejoin="round"/>
  <g fill="none" stroke="#205E3A" stroke-width="16" stroke-linecap="round">
    <path d="M420,448 L318,530"/><path d="M604,448 L706,530"/><path d="M420,344 L336,290"/><path d="M604,344 L688,290"/>
    <path d="M318,530 L280,630"/><path d="M706,530 L744,630"/><path d="M512,500 L512,630"/>
  </g>
  <path d="M306,332 C356,284 414,266 474,262" fill="none" stroke="#FFFFFF" stroke-width="22" stroke-linecap="round" opacity=".25"/>
  <rect x="150" y="606" width="724" height="64" rx="32" fill="#1C4D31"/>
  <circle cx="470" cy="742" r="24" fill="#1B2A20"/><circle cx="554" cy="742" r="24" fill="#1B2A20"/>
  <circle cx="478" cy="734" r="8" fill="#fff"/><circle cx="562" cy="734" r="8" fill="#fff"/>
  <circle cx="500" cy="784" r="5" fill="#3E6A30"/><circle cx="524" cy="784" r="5" fill="#3E6A30"/>
  <path d="M478,806 Q512,820 546,806" fill="none" stroke="#3E6A30" stroke-width="9" stroke-linecap="round"/>`;
  const defs = `
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#F3E6C9"/><stop offset="1" stop-color="#DFC89C"/></linearGradient>
    <radialGradient id="shell" cx="0.38" cy="0.22" r="0.9"><stop offset="0" stop-color="#4FA06A"/><stop offset="0.55" stop-color="#2E7A4C"/><stop offset="1" stop-color="#1C5636"/></radialGradient>
    <linearGradient id="skin" gradientUnits="userSpaceOnUse" x1="0" y1="660" x2="0" y2="840"><stop offset="0" stop-color="#7FA85F"/><stop offset="1" stop-color="#9CC57A"/></linearGradient>
  </defs>`;
  files.g = {
    'app.svg': svg(1024, 1024, `${defs}
  <rect width="1024" height="1024" fill="url(#bg)"/><g transform="translate(0,-24)">${body()}</g>`),
    // 16・32px: 足と頭を左右に離して 3 つの出っ張りにする（縮小すると傘と柄、つまりキノコに見えたため）
    'app-16.svg': svg(16, 16, `
  <rect width="16" height="16" fill="#EBDBB8"/>
  <path d="M1.5,9 C1.5,4.6 4.5,2.5 8,2.5 C11.5,2.5 14.5,4.6 14.5,9 Z" fill="#2B7448"/>
  <rect x="2" y="9.5" width="2.2" height="3.5" rx=".6" fill="#5F8F45"/><rect x="11.8" y="9.5" width="2.2" height="3.5" rx=".6" fill="#5F8F45"/>
  <rect x="5.5" y="9.5" width="5" height="4.5" rx="1.6" fill="#86B266"/>
  <rect x="1" y="8.5" width="14" height="1.5" rx=".75" fill="#1C4D31"/>
  <rect x="6.3" y="11" width="1.2" height="1.2" fill="#1B2A20"/><rect x="8.5" y="11" width="1.2" height="1.2" fill="#1B2A20"/>`),
    'menubar.svg': svg(16, 16, `
  <path d="M1.3,8.4 C1.3,4.4 4.4,2 8,2 C11.6,2 14.7,4.4 14.7,8.4 Z" fill="#000"/>
  <rect x="1.8" y="9.4" width="1.8" height="3.4" rx=".6" fill="#000"/><rect x="12.4" y="9.4" width="1.8" height="3.4" rx=".6" fill="#000"/>
  <defs><mask id="m"><rect width="16" height="16" fill="#fff"/><circle cx="6.5" cy="10.8" r=".75" fill="#000"/><circle cx="9.5" cy="10.8" r=".75" fill="#000"/></mask></defs>
  <rect x="4.6" y="9.4" width="6.8" height="5.6" rx="2.8" fill="#000" mask="url(#m)"/>`),
  };
}

for (const [id, set] of Object.entries(files)) {
  const dir = join(HERE, `option-${id}`);
  mkdirSync(dir, { recursive: true });
  for (const [name, text] of Object.entries(set)) writeFileSync(join(dir, name), text.replace(/\n\s*\n/g, '\n'));
}
console.log('svg written');
