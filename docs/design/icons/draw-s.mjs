// 甲羅を主役にした 3 案（S1〜S3）の SVG を書き出す。
// 使い方: node docs/design/icons/draw-s.mjs && node docs/design/icons/render-s.mjs
//
// 各案のフォルダ（option-s1 / -s2 / -s3）に次を書く。
//   app.svg          アプリアイコン（1024×1024、角なし）。128px 以上はこれを縮小する
//   app-64.svg       64px 専用（線 4px・抜き 2px。縦と横の線は画素の境目にそろえる）
//   app-32.svg       32px 専用（線 2px・抜き 1px。同上）
//   app-16.svg       16px 専用（1px の画素の絵を手で並べたもの）
//   menubar.svg      メニューバー用の 2x（黒と透明だけ。16pt ＝ 32×32 画素）
//   menubar-1x.svg   メニューバー用の 1x（16×16 画素。16px の絵と同じ形）
//
// 共通の決まり（E の作風を引き継ぐ）
//   地は墨色の浅い階調（#393B42 → #25262B。真っ黒にしない）、線は生成り #F2ECDF、
//   差し色は黄 #F7CB46 を HEAD の 1 か所だけに使う。甲羅の面に地より 1 段明るい墨色 #45474F を使う案がある。
//   単位 u = 32（1024 の枠が 32u）。線は案ごとに 1 種類の太さで、端と角は丸。
//   節点の直径は線の 1.7 倍前後、まわりに地の色の抜き（16 = 0.5u）を入れ、線のこぶではなく節点に見せる。
//   局所座標（原点 = 甲羅の中心）で描き、translate で枠に置く。小さい絵は縮尺と太さを大きさごとに決め直す。
//   絵の外寸は枠の 62〜70%。上下の外寸の中心を枠の中心にそろえる。
//
// 画像を見て捨てた方向（README に記録）: 横から見たドーム（帽子・ニット帽・唇・かまくらに見えた）、
// 頭を出した面の甲羅（甲虫に見えた）、六角形の中に片側だけの枝（「i」「b」の文字に見えた）。
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const f = (n) => +(+n).toFixed(2);
export const svg = (w, h, body, size = '') =>
  `<svg xmlns="http://www.w3.org/2000/svg" width="${size || w}" height="${size || h}" viewBox="0 0 ${w} ${h}">${body}</svg>\n`;

// ---------------------------------------------------------------- 色
export const C = {
  line: '#F2ECDF',  // 生成り
  head: '#F7CB46',  // 黄（色相 45°）。Finder のバッジの橙 #F08A24（30°）とぶつからない
  face: '#45474F',  // 甲羅の面（地より 1 段明るい墨色）
  bgTop: '#393B42', bgBot: '#25262B',
};

// 線・節点・面を重ねる。節点のまわりは線を抜く（mask）。
// 面（fills）の中の LINE・HEAD・FACE は、そのときの色に置き換える（メニューバーでは FACE を塗らない）。
let maskN = 0;
const mark = ({ lines = [], nodes = [], fills = '' }, p, col, headCol, faceCol) => {
  const id = `k${maskN++}`;
  const hole = (n) => `<circle cx="${f(n.x)}" cy="${f(n.y)}" r="${f(n.r + p.g)}" fill="#000"/>`;
  const body = fills.replaceAll('FACE', faceCol ?? 'none').replaceAll('LINE', col).replaceAll('HEAD', headCol);
  if (!lines.length) return body;
  return `${body}
  <defs><mask id="${id}" maskUnits="userSpaceOnUse" x="-4000" y="-4000" width="8000" height="8000">
    <rect x="-4000" y="-4000" width="8000" height="8000" fill="#fff"/>${nodes.map(hole).join('')}</mask></defs>
  <g mask="url(#${id})" fill="none" stroke="${col}" stroke-width="${f(p.s)}" stroke-linecap="round" stroke-linejoin="round">
    ${lines.map((d) => `<path d="${d}"/>`).join('')}</g>
  ${nodes.map((n) => `<circle cx="${f(n.x)}" cy="${f(n.y)}" r="${f(n.r)}" fill="${n.head ? headCol : col}"/>`).join('')}`;
};

const bg = (top, bot) => `
  <defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${top}"/><stop offset="1" stop-color="${bot}"/></linearGradient></defs>
  <rect width="1024" height="1024" fill="url(#bg)"/>`;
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
// 画素の絵: 文字の並びを 1px の四角にする。 . 地  # 生成り  o 黄  + 甲羅の面
const bitmap = (rows, colors) => {
  const w = rows[0].length;
  let out = '';
  rows.forEach((row, y) => {
    if (row.length !== w) throw new Error(`row ${y}: width ${row.length} != ${w}`);
    for (let x = 0; x < w;) {
      let n = 1;
      while (x + n < w && row[x + n] === row[x]) n++;
      if (colors[row[x]]) out += `<rect x="${x}" y="${y}" width="${n}" height="1" fill="${colors[row[x]]}"/>`;
      x += n;
    }
  });
  return out;
};

// 卵形の輪郭（上半分は縦の半径 ry、下半分は ryb の楕円。前が少し長く、後ろが丸い）
const oval = (rx, ry, ryb) => `M${-rx},0 A${rx},${ry} 0 0 1 ${rx},0 A${rx},${ryb} 0 0 1 ${-rx},0 Z`;
// 頂点が上下にある六角形の頂点。w は中心から左右の頂点までの横の距離
const hexV = (A, w) => [[0, -A], [w, -A / 2], [w, A / 2], [0, A], [-w, A / 2], [-w, -A / 2]];
// 角を丸めた多角形（中心線の上で、各頂点を半径 r の円弧で丸める）
const rounded = (V, r) => {
  let d = '';
  V.forEach((v, i) => {
    const p = V[(i + V.length - 1) % V.length], n = V[(i + 1) % V.length];
    const u1 = [p[0] - v[0], p[1] - v[1]], u2 = [n[0] - v[0], n[1] - v[1]];
    const l1 = Math.hypot(...u1), l2 = Math.hypot(...u2);
    const t = r / Math.tan(Math.acos((u1[0] * u2[0] + u1[1] * u2[1]) / (l1 * l2)) / 2);
    const a = [v[0] + (u1[0] / l1) * t, v[1] + (u1[1] / l1) * t], b = [v[0] + (u2[0] / l2) * t, v[1] + (u2[1] / l2) * t];
    d += `${i ? 'L' : 'M'}${f(a[0])},${f(a[1])} A${r},${r} 0 0 1 ${f(b[0])},${f(b[1])} `;
  });
  return `${d}Z`;
};

export const options = {};

function build(id, { name, geo, sizes, px16 }) {
  const at = (q, col, headCol, faceCol) =>
    `<g transform="translate(${q.tx},${q.ty})">${mark(geo(q), q, col, headCol, faceCol)}</g>`;
  const small = (q, n) => svg(n, n, `${bgSteps(n, C.bgTop, C.bgBot)}${at(q, C.line, C.head, C.face)}`);
  options[id] = {
    name, geo, sizes,
    files: {
      'app.svg': svg(1024, 1024, `${bg(C.bgTop, C.bgBot)}${at(sizes.big, C.line, C.head, C.face)}`),
      'app-64.svg': small(sizes.at64, 64),
      'app-32.svg': small(sizes.at32, 32),
      'app-16.svg': svg(16, 16, `${bgSteps(16, C.bgTop, C.bgBot)}${bitmap(px16, { '#': C.line, o: C.head, '+': C.face })}`),
      'menubar.svg': svg(32, 32, at(sizes.menu, '#000', '#000', null), 16),
      'menubar-1x.svg': svg(16, 16, bitmap(px16, { '#': '#000', o: '#000' })),
    },
    // 構成図用
    markOnly: (col, headCol) => at(sizes.big, col, headCol, null),
  };
}

// ================================================================ S1 甲羅の合流（継ぎ目＝枝）
// 上から見た甲羅を線で描く。輪郭は卵形（横の半径 9u、縦は前 10.75u・後ろ 10u。縦÷横 ≒ 1.15）。
// 中央の甲板は頂点が上下にある正六角形（外接円の半径 5.75u。Finder のバッジと同じ向き）。
// 履歴として読むと: 後ろ（下）から来た幹が六角形の下の頂点で左右に分かれ、上の頂点で合流して前へ抜ける。
//   合流点が HEAD（黄）、分かれ目は生成りの節点。
// 甲羅として読むと: 六角形が背の甲板、上下の幹が背の継ぎ目、左右の 4 本が肋の甲板の継ぎ目。
//   左右の 4 本は甲羅の中心から六角形の頂点への向き（水平から 30°）をそのまま輪郭まで延ばす。
//   （水平に引くと照準器や浮き輪に、甲板が小さいと舵輪に見えた。甲板を大きくして継ぎ目を短くした）
// 線 52（1.625u）、節点の半径 44・HEAD 50、抜き 16。
build('s1', {
  name: 'S1 甲羅の合流',
  geo: (q) => {
    const { rx, ry, ryb, R } = q;
    const V = hexV(R, R * Math.cos(Math.PI / 6));
    const toRim = ([x, y]) => {
      const l = Math.hypot(x, y), dx = x / l, dy = y / l, s = 1 / Math.hypot(dx / rx, dy / (dy < 0 ? ry : ryb));
      return [dx * s, dy * s];
    };
    const spoke = (v) => { const [ex, ey] = toRim(v); return `M${f(v[0])},${f(v[1])} L${f(ex)},${f(ey)}`; };
    return {
      lines: [
        oval(rx, ry, ryb),
        `M${V.map(([x, y]) => `${f(x)},${f(y)}`).join(' L')} Z`,
        `M0,${-R} L0,${-ry}`, `M0,${R} L0,${ryb}`,
        ...[1, 2, 4, 5].map((i) => spoke(V[i])),
      ],
      nodes: [{ x: 0, y: R, r: q.rn }, { x: 0, y: -R, r: q.rh, head: true }],
    };
  },
  sizes: {
    big: { tx: 512, ty: 524, rx: 288, ry: 344, ryb: 320, R: 184, s: 52, rn: 44, rh: 50, g: 16 },
    // 64px: 幹（x = 32）は線 4px で 30〜34 に乗る
    at64: { tx: 32, ty: 33, rx: 18, ry: 21.5, ryb: 20, R: 11.5, s: 4, rn: 3.4, rh: 4.2, g: 1 },
    at32: { tx: 16, ty: 16.5, rx: 9, ry: 11, ryb: 10, R: 6, s: 2, rn: 1.9, rh: 2.4, g: 0.6 },
    menu: { tx: 16, ty: 16.5, rx: 11, ry: 13.5, ryb: 12.5, R: 7, s: 2, rn: 2.6, rh: 3, g: 1 },
  },
  // 16px: 輪郭・六角形・左右の継ぎ目は 1px、幹は 2px（x = 7〜8 が中心）。HEAD は 2×2 の黄。
  // 六角形の上下は 1 画素ずつ斜めにして「^」「V」にする（平らにすると四角い窓や電池に見えた）
  px16: [
    '................',
    '.....######.....',
    '...##..##..##...',
    '..##...oo...##..',
    '..#.#.#oo#.#.#..',
    '..#..#....#..#..',
    '..#..#....#..#..',
    '..#..#....#..#..',
    '..#..#....#..#..',
    '..#..#....#..#..',
    '..#.#.#..#.#.#..',
    '..##...##...##..',
    '...##..##..##...',
    '.....######.....',
    '................',
  ],
});

// ================================================================ S2 甲板の履歴（甲板＝コミット）
// 上から見た甲羅を面で描く。継ぎ目は地の色の抜き（線ではなく、甲板と甲板のすき間）。
// 背の真ん中の 3 枚（頂点が左右にある六角形の列）が履歴のコミットで、前（上）の 1 枚が HEAD（黄）。
// 左右の肋の甲板は 2 枚ずつで、継ぎ目を背の真ん中の甲板の中央の高さから水平に引く（背の継ぎ目と互い違い ＝ 本物の甲羅の並び）。
// （肋を 3 枚ずつにすると前と後ろの角に小さいくさびの甲板ができた。背の端を太くするとHEAD が盾や桶の形になった）
// 輪郭は S1 と同じ比率の卵形（横 9.5u、縦は前 11.25u・後ろ 10.5u）。
// 背の列: 継ぎ目の高さ ±yj（3.375u）で幅 ±a（2.375u）、甲板の中央の高さ 0・±ym（6.75u）で幅 ±b（4.25u）。
// 抜き 36（線ではないので S1 の線より細い。128px で 4.5px）。
// （頭を甲羅の前に出すと、甲虫や人の形に見えたので、頭は描かず前の甲板を黄にした）
build('s2', {
  name: 'S2 甲板の履歴',
  geo: (q) => {
    const { rx, ry, ryb, a, b, yj, ym, gap } = q;
    const id = `s2m${maskN++}`;
    const o = oval(rx, ry, ryb);
    const pl = (pts) => `M${pts.map(([x, y]) => `${f(x)},${f(y)}`).join(' L')}`;
    const zig = (sx) => [[sx * a, -ry - gap * 2], [sx * b, -ym], [sx * a, -yj], [sx * b, 0], [sx * a, yj], [sx * b, ym], [sx * a, ryb + gap * 2]];
    const far = rx + gap * 2;
    const seams = [pl(zig(1)), pl(zig(-1)),
      `M${-a},${-yj} L${a},${-yj}`, `M${-a},${yj} L${a},${yj}`,
      ...q.lat.flatMap((y) => [`M${b},${y} L${far},${y}`, `M${-b},${y} L${-far},${y}`])];
    const top = pl([[-a, -ry - gap * 2], [a, -ry - gap * 2], [b, -ym], [a, -yj], [-a, -yj], [-b, -ym]]) + 'Z';
    return {
      fills: `<defs><mask id="${id}" maskUnits="userSpaceOnUse" x="-2000" y="-2000" width="4000" height="4000">
      <path d="${o}" fill="#fff"/>
      <g fill="none" stroke="#000" stroke-width="${gap}" stroke-linejoin="round">${seams.map((d) => `<path d="${d}"/>`).join('')}</g></mask></defs>
      <g mask="url(#${id})"><path d="${o}" fill="LINE"/><path d="${top}" fill="HEAD"/></g>`,
    };
  },
  sizes: {
    big: { tx: 512, ty: 524, rx: 304, ry: 360, ryb: 336, a: 76, b: 136, yj: 108, ym: 216, lat: [0], gap: 36, s: 0, g: 0 },
    at64: { tx: 32, ty: 32.5, rx: 19, ry: 22.5, ryb: 21, a: 5, b: 9, yj: 7, ym: 14, lat: [0], gap: 2, s: 0, g: 0 },
    at32: { tx: 16, ty: 16.5, rx: 9.5, ry: 11.5, ryb: 10.5, a: 2.5, b: 4.5, yj: 3.5, ym: 7, lat: [0], gap: 1, s: 0, g: 0 },
    menu: { tx: 16, ty: 16.5, rx: 11.5, ry: 14, ryb: 13, a: 3, b: 5.5, yj: 4.5, ym: 9, lat: [0], gap: 2, s: 0, g: 0 },
  },
  // 16px: 背の列は横 4 画素、すき間は 1px。肋は左右 2 枚ずつ（真ん中の高さで分ける）
  px16: [
    '................',
    '......oooo......',
    '....#.oooo.#....',
    '...##.oooo.##...',
    '..###.oooo.###..',
    '..###......###..',
    '..###.####.###..',
    '......####......',
    '..###.####.###..',
    '..###.####.###..',
    '..###......###..',
    '..###.####.###..',
    '...##.####.##...',
    '....#.####.#....',
    '......####......',
    '................',
  ],
});

// ================================================================ S3 甲板ひとつ（バッジの六角形）
// Finder のバッジと同じ六角形（頂点が上下、幅 ＝ 高さ、斜めの辺は 1:2 の傾き。BadgeIcon.swift の Hexagon）を
// 甲羅の甲板 1 枚として大きく置き、面は地より 1 段明るい墨色で塗る。中には合流を 1 つだけ描く。
// 合流の輪もバッジと同じ形（縦の辺と 1:2 の斜めの辺）で、外の六角形と辺が平行。
// 幹は外の六角形の下の頂点から入り、輪の下の節点で分かれ、上の節点（HEAD・黄）で合流し、上の頂点へ抜ける。
// 1:2 の傾きは小さい絵でも画素の階段がそろう（2 画素進んで 1 画素上がる）。
// 外の六角形 A = 10u（中心から上下の頂点まで）、角の丸み 1.75u、輪 a = 4u、線 56（1.75u）。
build('s3', {
  name: 'S3 甲板ひとつ',
  geo: (q) => {
    const { A, r, a } = q;
    const outer = rounded(hexV(A, A), r);
    // 幹の端は、丸めた上下の角の頂点で止める（頂点 A から内側へ r / sin θ − r。θ は辺と縦の線の角 = atan 2）
    const tip = A - (r / Math.sin(Math.atan(2)) - r);
    return {
      lines: [outer, `M0,${f(-tip)} L0,${-a}`, `M0,${f(tip)} L0,${a}`,
        `M${hexV(a, a).map(([x, y]) => `${f(x)},${f(y)}`).join(' L')} Z`],
      nodes: [{ x: 0, y: a, r: q.rn }, { x: 0, y: -a, r: q.rh, head: true }],
      fills: `<path d="${outer}" fill="FACE"/>`,
    };
  },
  sizes: {
    big: { tx: 512, ty: 512, A: 320, r: 56, a: 128, s: 56, rn: 46, rh: 52, g: 16 },
    // 64px: 外の六角形の縦の辺 x = 32 ± 20 が線 4px で 10〜14・50〜54 に乗る
    at64: { tx: 32, ty: 32, A: 20, r: 3, a: 8, s: 4, rn: 3.4, rh: 4, g: 1 },
    at32: { tx: 16, ty: 16, A: 10, r: 1.5, a: 4, s: 2, rn: 1.9, rh: 2.2, g: 0.6 },
    menu: { tx: 16, ty: 16, A: 13, r: 2, a: 5, s: 2, rn: 2.6, rh: 3, g: 1 },
  },
  // 16px: 外の六角形（幅 14・高さ 14、斜めは 2 画素ごとに 1 段 ＝ 1:2）と、幹・輪（2×2 の HEAD）
  px16: [
    '................',
    '.......##.......',
    '.....######.....',
    '...##++##++##...',
    '.##++++oo++++##.',
    '.#++++#oo#++++#.',
    '.#+++#++++#+++#.',
    '.#+++#++++#+++#.',
    '.#+++#++++#+++#.',
    '.#+++#++++#+++#.',
    '.#++++#++#++++#.',
    '.##++++##++++##.',
    '...##++##++##...',
    '.....######.....',
    '.......##.......',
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
