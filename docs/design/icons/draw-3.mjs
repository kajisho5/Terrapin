// E「HEAD の亀」の仕上げ 3 案（E1〜E3）の SVG を書き出す。
// 使い方: node docs/design/icons/draw-3.mjs && node docs/design/icons/render-3.mjs
//
// 各案のフォルダ（option-e1 / -e2 / -e3）に次を書く。
//   app.svg          アプリアイコン（1024×1024、角なし）。128px 以上はこれを縮小する
//   app-64.svg       64px 専用（線 4px。腹の線と足は画素の境目にそろえる）
//   app-32.svg       32px 専用（線 2px。同上）
//   app-16.svg       16px 専用（1px の画素の絵）
//   menubar.svg      メニューバー用（黒と透明だけ。20×16pt。2x の 40×32 画素に合わせた線画、線 3〜4px）
//   menubar-1x.svg   メニューバー用の 1x（20×16px。16px の絵と同じ形）
//   construction.svg 格子と比率の構成図（比較用の画像に使う）
//
// 座標の決め方（3 案共通）
//   格子 u = 32。亀は「局所座標」で描く。原点は甲羅の中心の真下で、履歴の線（腹の線）の上。
//   最後に translate と scale で枠の中に置く（1024 では 0.86〜0.88 倍。線の太さもそのまま縮む）。
//   甲羅（E1・E3）は「三心円」: 両端の小さい円（半径 4u、中心は腹の線の上）と、上の大きい円
//   （半径 9u、中心は腹の線より 3u 下）を接線でつなぐ。中心どうしの距離が 5u で、3:4:5 の直角三角形
//   で接点 (±7.2u, −2.4u) が決まる。甲羅の幅 16u・高さ 6u（高さ÷幅 = 0.375）。半円より上が平たく
//   （Terrapin ＝ 甲羅の平たい淡水の亀）、端は腹の線に垂直に降りる。
//
// 共通の考え方
//   履歴の線（幹）＝ 亀の腹の線。しっぽ → 腹 → 首 → HEAD（頭）と 1 本でつながる。
//   甲羅の弧 ＝ 幹から分かれて戻る枝。枝の上のコミットを節点の丸で示す（甲羅の模様にも見える）。
//   節点を腹の線の上（甲羅の下の角）に置くと車輪に見えたので、節点は枝の上だけに置く。
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const f = (n) => +(+n).toFixed(2);
const rad = (d) => (d * Math.PI) / 180;
const P = (cx, cy, r, deg) => [cx + r * Math.cos(rad(deg)), cy + r * Math.sin(rad(deg))];
// 円弧（角度は画面の向き: 0° が右、90° が下）。a0 から a1 へ。
const arc = (cx, cy, r, a0, a1, move = true) => {
  const [x0, y0] = P(cx, cy, r, a0), [x1, y1] = P(cx, cy, r, a1);
  const sweep = a1 > a0 ? 1 : 0, large = Math.abs(a1 - a0) > 180 ? 1 : 0;
  return `${move ? `M${f(x0)},${f(y0)} ` : ''}A${f(r)},${f(r)} 0 ${large} ${sweep} ${f(x1)},${f(y1)}`;
};
// Git の道具が道を移るときの S 字（両端で線に平行）
const flow = (ax, ay, bx, by) => { const m = (ax + bx) / 2; return `C${f(m)},${f(ay)} ${f(m)},${f(by)} ${f(bx)},${f(by)}`; };
const svg = (w, h, body, extra = '') =>
  `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}"${extra}>${body}</svg>\n`;

// ---------------------------------------------------------------- 色
export const C = {
  line: '#F2ECDF',   // 生成り
  head: '#F7CB46',   // 黄。バッジの橙 #F08A24（色相 30°）より黄側の 45°。緑・赤・青・灰とも離れる
  bgTop: '#383A41', bgBot: '#24252A', // 墨色（真っ黒にしない。暗い壁紙の Dock でも枠が溶けない明るさ）
};

const U = 32;
// 甲羅の三心円
const SH = { r: 4 * U, R: 9 * U, cy: 3 * U, a: 8 * U, tx: 7.2 * U, ty: -2.4 * U, top: -6 * U };
const shellArc = () => {
  const t = 180 + (Math.atan2(0.6, 0.8) * 180) / Math.PI; // 216.87°（3:4:5）
  return `${arc(-SH.a + SH.r, 0, SH.r, 180, t)} ${arc(0, SH.cy, SH.R, t, 540 - t, false)} ${arc(SH.a - SH.r, 0, SH.r, 540 - t, 360, false)}`;
};

// 線（stroke）と節点を重ねる。節点のまわりは線を抜く（地の色の細い隙間）。
let maskN = 0;
const mark = ({ lines, nodes }, p, col, headCol) => {
  const id = `k${maskN++}`;
  const hole = (n) => `<circle cx="${f(n.x)}" cy="${f(n.y)}" r="${f(n.r + p.g)}" fill="#000"/>`;
  return `
  <defs><mask id="${id}" maskUnits="userSpaceOnUse" x="-4000" y="-4000" width="8000" height="8000">
    <rect x="-4000" y="-4000" width="8000" height="8000" fill="#fff"/>${nodes.map(hole).join('')}</mask></defs>
  <g mask="url(#${id})" fill="none" stroke="${col}" stroke-width="${f(p.s)}" stroke-linecap="round" stroke-linejoin="round">
    ${lines.map((d) => `<path d="${d}"/>`).join('')}</g>
  ${nodes.map((n) => n.ring
    ? `<circle cx="${f(n.x)}" cy="${f(n.y)}" r="${f(n.r - n.w / 2)}" fill="none" stroke="${col}" stroke-width="${f(n.w)}"/>`
    : `<circle cx="${f(n.x)}" cy="${f(n.y)}" r="${f(n.r)}" fill="${n.head ? headCol : col}"/>`).join('')}`;
};

const bg = (id, top, bot) => `
  <defs><linearGradient id="${id}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${top}"/><stop offset="1" stop-color="${bot}"/></linearGradient></defs>
  <rect width="1024" height="1024" fill="url(#${id})"/>`;
// 小さい絵の地: 画素の行ごとに 1 色（階調を段にして、にじませない）
const bgSteps = (n, top, bot) => {
  const hex = (c, i) => parseInt(c.slice(1 + i * 2, 3 + i * 2), 16);
  let out = '';
  for (let y = 0; y < n; y++) {
    const t = y / (n - 1);
    const c = [0, 1, 2].map((i) => Math.round(hex(top, i) + (hex(bot, i) - hex(top, i)) * t).toString(16).padStart(2, '0')).join('');
    out += `<rect x="0" y="${y}" width="${n}" height="1" fill="#${c}"/>`;
  }
  return out;
};

// 画素の絵: 文字の並びを 1px の四角にする。 . 地  # 線  o 頭  + 甲羅の面
const bitmap = (rows, colors, dx = 0) => {
  const w = rows[0].length;
  let out = '';
  rows.forEach((row, y) => {
    if (row.length !== w) throw new Error(`row ${y}: width ${row.length} != ${w}`);
    for (let x = 0; x < w;) {
      let n = 1;
      while (x + n < w && row[x + n] === row[x]) n++;
      if (colors[row[x]]) out += `<rect x="${x + dx}" y="${y}" width="${n}" height="1" fill="${colors[row[x]]}"/>`;
      x += n;
    }
  });
  return out;
};

export const options = {};

// 各案の共通の書き出し。geo(p) は局所座標の線と節点を返す。p は局所座標での太さ。
//   big:   1024 の置き方 { tx, ty, k } と太さ（局所座標）
//   at64 / at32: 小さい絵の置き方（px）と太さ（px）。腹の線の y と足の x が整数の画素に乗るよう tx・ty・k を決めた
function build(id, { name, geo, big, at64, at32, atMenu, px16, colors16, bgTop, bgBot, decorate = '', fillShell }) {
  const placed = (q, col, headCol, withFill) => {
    const p = Object.fromEntries(Object.entries(q.p).map(([k, v]) => [k, v / (q.px ? q.k : 1)]));
    const g = geo(p);
    return `<g transform="translate(${q.tx},${q.ty}) scale(${q.k})">${withFill && fillShell ? fillShell(q) : ''}${mark(g, p, col, headCol)}</g>`;
  };
  const small = (q, n) => svg(n, n, `${bgSteps(n, bgTop, bgBot)}${placed({ ...q, px: true }, C.line, C.head, true)}`);
  const tpl = (q) => svg(20, 16, `<g transform="scale(0.5)">${placed({ ...q, px: true }, '#000', '#000', false)}</g>`);
  options[id] = {
    name, geo, big,
    files: {
      'app.svg': svg(1024, 1024, `${bg('bg', bgTop, bgBot)}${decorate}${placed(big, C.line, C.head, true)}`),
      'app-64.svg': small(at64, 64),
      'app-32.svg': small(at32, 32),
      'app-16.svg': svg(16, 16, `${bgSteps(16, bgTop, bgBot)}${bitmap(px16, colors16)}`),
      'menubar.svg': tpl(atMenu),
      'menubar-1x.svg': svg(20, 16, bitmap(px16, { '#': '#000', o: '#000' }, 2)),
    },
    // 構成図用: 線だけの絵
    markOnly: (col, headCol) => placed(big, col, headCol, false),
  };
}

// ================================================================ E1 幾何の徹底
// 線は 1 種類（56 = 1.75u）、端は丸。節点は線の 1.7 倍の直径（半径 48 = 1.5u）、まわりに 16（0.5u）の抜き。
// 甲羅は三心円。節点は三心円の継ぎ目（接点 (±7.2u, −2.4u)）と頂上 (0, −6u) の 3 つ。
// 足は甲羅の端から 1.5u 内側で腹の線から出て、3:8 の傾きで外へ開く短い線（高さ 2u）。
// （甲羅の端の真下にまっすぐ置くと、長椅子の脚に見えた）
// 首は甲羅の右端から半径 5u の円で持ち上がり、その円の上（26° の位置）に HEAD の丸（半径 58）を置く。
// しっぽは左端から半径 2u の円で下へ巻く（70°）。
build('e1', {
  name: 'E1 幾何の徹底',
  bgTop: C.bgTop, bgBot: C.bgBot,
  geo: (p) => {
    const neck = { cx: 256, cy: -160, r: 160 };
    const [hx, hy] = P(neck.cx, neck.cy, neck.r, 26);
    return {
      lines: [
        `${arc(-256, 64, 64, 200, 270)} L256,0`,      // しっぽ → 腹の線（幹）
        shellArc(),                                   // 甲羅（枝）
        'M-208,0 L-232,64', 'M208,0 L232,64',         // 足（3:8 の傾きで外へ開く）
        arc(neck.cx, neck.cy, neck.r, 90, 26),        // 首
      ],
      nodes: [
        { x: -SH.tx, y: SH.ty, r: p.rn }, { x: 0, y: SH.top, r: p.rn }, { x: SH.tx, y: SH.ty, r: p.rn },
        { x: hx, y: hy, r: p.rh, head: true },
      ],
    };
  },
  big: { tx: 476, ty: 582, k: 0.88, p: { s: 56, rn: 48, rh: 58, g: 16 } },
  // 64px: k = 7/128 で甲羅の幅がちょうど 28px（両端 x = 16 と 44）、腹の線は y = 36（線 4px が 34〜38 に乗る）
  at64: { tx: 30, ty: 36, k: 7 / 128, p: { s: 4, rn: 3.5, rh: 4.5, g: 1 } },
  at32: { tx: 15, ty: 18, k: 7 / 256, p: { s: 2, rn: 2.1, rh: 2.6, g: 0.7 } },
  // メニューバー 2x（40×32）: k = 1/25 で幅 36px。線 3px なので腹の線の中心を .5 に置く
  atMenu: { tx: 18, ty: 19.5, k: 1 / 25, p: { s: 3, rn: 2.6, rh: 4, g: 1.5 } },
  colors16: { '#': C.line, o: C.head },
  px16: [
    '................',
    '................',
    '................',
    '................',
    '................',
    '.....####.......',
    '...##....##..oo.',
    '..#........#.oo.',
    '.############...',
    '...#......#.....',
    '................',
    '................',
    '................',
    '................',
    '................',
    '................',
  ],
});

// ================================================================ E2 Git のグラフに寄せる
// 縦に流れる Git のグラフ（線に丸、枝が隣の道へ移って戻る）を 90° 寝かせた形。
// コミットは Git の道具でよく見る「中の抜けた輪」、HEAD だけ塗りの黄色い丸。
// 道の移り方はすべて Git の道具と同じ 3 次曲線（両端で線に平行に出入りする S 字）。
//   甲羅 = 幹から 1 段上の道（5u 上）へ移って戻る枝。枝の上のコミットの輪が 1 つ
//   首   = 幹が半段上の道へ移る S 字（首を別の形として描かない）
//   しっぽ = 下の道から幹へ入ってくる過去の履歴（S 字の途中で切る）
//   足   = 幹から下へ短く出る線（分かれ目の真下から 10u ずつ離して左右対称）
build('e2', {
  name: 'E2 Git のグラフに寄せる',
  bgTop: C.bgTop, bgBot: C.bgBot,
  geo: (p) => {
    const x1 = -288, x2 = 224, lane = -160, w = 208;
    const hx = 376, hy = -112, tx = -344, ty = 56;
    return {
      lines: [
        `M${tx},${ty} ${flow(tx, ty, -288, 0)} L264,0 ${flow(264, 0, hx, hy)}`, // しっぽ → 幹 → 首 → HEAD
        `M${x1},0 ${flow(x1, 0, x1 + w, lane)} L${x2 - w},${lane} ${flow(x2 - w, lane, x2, 0)}`, // 枝（甲羅）
        'M-192,0 L-192,64', 'M128,0 L128,64',                                     // 足
      ],
      nodes: [
        { x: (x1 + x2) / 2, y: lane, r: p.ring, w: p.ringW, ring: true },
        { x: hx, y: hy, r: p.rh, head: true },
      ],
    };
  },
  big: { tx: 500, ty: 574, k: 0.86, p: { s: 44, ring: 42, ringW: 24, rh: 48, g: 12 } },
  // 64px: k = 1/20 で枝の高さ 8px・足の間 16px。tx の端数 .6 で足を画素の境目に乗せる
  at64: { tx: 31.6, ty: 37, k: 1 / 20, p: { s: 4, ring: 4, ringW: 2, rh: 4.5, g: 1 } },
  at32: { tx: 15.8, ty: 18, k: 1 / 40, p: { s: 2, ring: 2.5, ringW: 1.2, rh: 2.6, g: 0.6 } },
  // メニューバー 2x: k = 7/160 で枝の高さ 7px・足の間 14px。線 3px の中心を .5 に置く
  atMenu: { tx: 18.9, ty: 18.5, k: 7 / 160, p: { s: 3, ring: 3.6, ringW: 2, rh: 4, g: 1 } },
  colors16: { '#': C.line, o: C.head },
  px16: [
    '................',
    '................',
    '................',
    '................',
    '......#.........',
    '...###.###......',
    '..#...#...#..oo.',
    '.#.........#.oo.',
    '.############...',
    '#..#.....#......',
    '................',
    '................',
    '................',
    '................',
    '................',
    '................',
  ],
});

// ================================================================ E3 量感と層
// 太い線（72 = 2.25u）と甲羅の面で量感を出す。甲羅は E1 と同じ三心円で、内側を地より少し明るい面で塗る。
// 節点は甲羅の頂上の 1 つだけ（線が太いので、両端にも置くと頭の丸と並んで車の灯りや双眼鏡に見えた）。半径 56、抜き 16。
// 足は太く短く、甲羅の端から 1/4 ずつ内側。首は E1 と同じ半径 5u の円。
// 背景は上から下への浅い階調と、絵の下のやわらかい影（ぼかした楕円 1 つ）だけ。光沢は付けない。
const E3legs = 8 * 128 / 7; // 64px でちょうど 8px（足の位置を画素に乗せるため）
build('e3', {
  name: 'E3 量感と層',
  bgTop: '#3C3E46', bgBot: '#202126',
  geo: (p) => {
    const neck = { cx: 256, cy: -160, r: 160 };
    const [hx, hy] = P(neck.cx, neck.cy, neck.r, 24);
    return {
      lines: [
        `${arc(-256, 56, 56, 210, 270)} L256,0`,
        shellArc(),
        `M${-E3legs},0 L${-E3legs},72`, `M${E3legs},0 L${E3legs},72`,
        arc(neck.cx, neck.cy, neck.r, 90, 24),
      ],
      nodes: [
        { x: 0, y: SH.top, r: p.rn },
        { x: hx, y: hy, r: p.rh, head: true },
      ],
    };
  },
  fillShell: () => `<path d="${shellArc()} Z" fill="#4E5059"/>`,
  decorate: `<defs><filter id="sh" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="22"/></filter></defs>
  <ellipse cx="512" cy="696" rx="300" ry="30" fill="#000" opacity=".32" filter="url(#sh)"/>`,
  big: { tx: 478, ty: 590, k: 0.88, p: { s: 72, rn: 56, rh: 66, g: 16 } },
  at64: { tx: 30, ty: 37, k: 7 / 128, p: { s: 4, rn: 3.5, rh: 5, g: 1 } },
  at32: { tx: 15, ty: 18, k: 7 / 256, p: { s: 2, rn: 2.1, rh: 2.8, g: 0.7 } },
  // メニューバー 2x: 線 3px（4px では塊になった）。k = 1/25
  atMenu: { tx: 18, ty: 19.5, k: 1 / 25, p: { s: 3, rn: 3.4, rh: 4.4, g: 1.2 } },
  colors16: { '#': C.line, o: C.head, '+': '#555761' },
  px16: [
    '................',
    '................',
    '................',
    '................',
    '................',
    '.....####.......',
    '...##++++##..oo.',
    '..#++++++++#.oo.',
    '.############...',
    '...##....##.....',
    '................',
    '................',
    '................',
    '................',
    '................',
    '................',
  ],
});

// 書き出し
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  for (const [id, o] of Object.entries(options)) {
    const dir = join(HERE, `option-${id}`);
    mkdirSync(dir, { recursive: true });
    for (const [name, text] of Object.entries(o.files)) writeFileSync(join(dir, name), text.replace(/\n\s*\n/g, '\n'));
  }
  console.log('svg written');
}
export { SH, U, svg };
