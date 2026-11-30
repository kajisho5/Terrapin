#!/usr/bin/env python3
"""Terrapin のロゴの SVG を作る。確定した L2（final/）と、3 案（L1〜L3）の見比べのときの記録（option-l1〜l3/）、
明るい地の記号で試した案（trials-l2/）を書き出す。

使い方:
  python3 -m venv /tmp/logo-venv && /tmp/logo-venv/bin/pip install fonttools==4.55.0 skia-pathops==0.8.0.post2
  /tmp/logo-venv/bin/python docs/design/logo/build.py            # font-glyphs.json から作る（書体のファイルは要らない）
  /tmp/logo-venv/bin/python docs/design/logo/build.py --fonts DIR # 書体から字形を読み直して font-glyphs.json も書き直す
  node docs/design/logo/render-final.mjs                          # 確定した L2 の PNG・OGP・favicon・見本を作る
  node docs/design/logo/render.mjs                                # 3 案のときの見本の PNG を作る

--fonts DIR に置くファイル（どちらも SIL Open Font License 1.1。根拠は README.md）:
  JetBrainsMono-Bold.ttf  … JetBrains Mono 2.304（https://github.com/JetBrains/JetBrainsMono/releases/download/v2.304/JetBrainsMono-2.304.zip の fonts/ttf/）
  Jost-VF.ttf             … Jost 3.710 の可変書体（https://github.com/google/fonts/blob/main/ofl/jost/Jost%5Bwght%5D.ttf）

書き出すもの（どれもこのスクリプトだけから作る。文字はすべてアウトライン化したパスで、<text> も書体の指定も無い）:
  final/      確定した L2。horizontal / stacked / wordmark / symbol × light・dark・black・white、
              horizontal-small / symbol-small × light・dark、geometry.json（寸法と字間の調整の値）
  trials-l2/  明るい地の記号で試した案 A〜E（render-final.mjs の見比べの画像に使う）
  option-l1/ option-l2/ option-l3/ の中に
    horizontal / stacked / wordmark / symbol            × light（明るい地用）・dark（暗い地用）・black・white
    horizontal-small / symbol-small                      × light・dark（高さ 32px 以下で使う、継ぎ目を太くした絵）
  font-glyphs.json   書体から読んだ字形（--fonts のときだけ書き直す）
  geometry.json      余白の決まりと、見本を作るときに使う寸法
"""
import json
import math
import sys
from pathlib import Path as FsPath

import pathops
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.svgLib.path import parse_path

HERE = FsPath(__file__).resolve().parent
GLYPHS_JSON = HERE / 'font-glyphs.json'

# 色（アイコン S2 と同じ。draw-s.mjs の C）
INK = '#25262B'     # 墨色（アイコンの地の下の色）
CREAM = '#F2ECDF'   # 生成り
YELLOW = '#F7CB46'  # 黄（HEAD）

UNION, DIFF, INTER = pathops.PathOp.UNION, pathops.PathOp.DIFFERENCE, pathops.PathOp.INTERSECTION


# ---------------------------------------------------------------- パスの道具
def poly(pts):
    p = pathops.Path()
    pen = p.getPen()
    pen.moveTo(pts[0])
    for q in pts[1:]:
        pen.lineTo(q)
    pen.closePath()
    return p


def rect(x0, y0, x1, y1):
    return poly([(x0, y0), (x1, y0), (x1, y1), (x0, y1)])


def op(a, b, o):
    return pathops.op(a, b, o, fix_winding=True, keep_starting_points=False)


def union(*ps):
    out = ps[0]
    for p in ps[1:]:
        out = op(out, p, UNION)
    return out


def xform(path, s=1.0, dx=0.0, dy=0.0, sx=None):
    """拡大と移動をかけた新しいパスを返す。"""
    out = pathops.Path()
    path.draw(TransformPen(out.getPen(), (s if sx is None else sx, 0, 0, s, dx, dy)))
    return out


def bounds(path):
    return path.bounds  # (xmin, ymin, xmax, ymax)


def svgd(path, nd=2):
    pen = SVGPathPen(None, ntos=lambda v: (f'{v:.{nd}f}').rstrip('0').rstrip('.'))
    path.draw(pen)
    return pen.getCommands()


def from_d(d):
    p = pathops.Path()
    parse_path(d, p.getPen())
    return p


# ---------------------------------------------------------------- 記号: 甲羅（S2 と同じ形を、マスクを使わない平らなパスにする）
# 局所座標（原点 = 甲羅の中心、上が前、y は下向き）。数値と作り方は final-s2.mjs の shell() と同じ。
BIG = dict(rx=304, ry=360, ryb=336, a=76, b=136, cuts=[-108, 108], lat=[0], gap=36)
# 高さ 32px 以下で使う絵（final-s2.mjs の 32px の絵 AT32 と同じ組み方。継ぎ目が太く、黄の甲板が大きい）
SMALL = dict(rx=10, ry=11, ryb=10, a=2, b=5, cuts=[-2, 5], lat=[1], gap=2)
# 字の大きさに置く甲羅（L3 の a）。final-s2.mjs の 64px の絵 AT64 と同じ組み方。
# 1024 の絵のままだと、字の中では甲板が細かく割れて a の膨らみに見えなかった。
MID = dict(rx=15, ry=18, ryb=17, a=4, b=7, cuts=[-5, 6], lat=[0.5], gap=2)


def oval(rx, ry, ryb):
    k = 0.5522847498
    p = pathops.Path()
    pen = p.getPen()
    pen.moveTo((-rx, 0))
    pen.curveTo((-rx, -k * ry), (-k * rx, -ry), (0, -ry))
    pen.curveTo((k * rx, -ry), (rx, -k * ry), (rx, 0))
    pen.curveTo((rx, k * ryb), (k * rx, ryb), (0, ryb))
    pen.curveTo((-k * rx, ryb), (-rx, k * ryb), (-rx, 0))
    pen.closePath()
    return p


def shell(q):
    """甲羅を (胴の甲板, 黄の甲板, 外形の高さ) で返す。継ぎ目は抜き（透明）。"""
    rx, ry, ryb, a, b, cuts, lat, gap = (q[k] for k in ('rx', 'ry', 'ryb', 'a', 'b', 'cuts', 'lat', 'gap'))
    edges = [-ry, *cuts, ryb]
    mids = [(edges[i] + edges[i + 1]) / 2 for i in range(len(edges) - 1)]

    def zig(sx):
        pts = [(sx * a, -ry - gap * 2)]
        for i, y in enumerate(mids):
            pts.append((sx * b, y))
            if i < len(cuts):
                pts.append((sx * a, cuts[i]))
        pts.append((sx * a, ryb + gap * 2))
        return pts

    def zx(y):
        pts = zig(1)
        for i in range(1, len(pts)):
            if y <= pts[i][1]:
                (x0, y0), (x1, y1) = pts[i - 1], pts[i]
                return x0 + (x1 - x0) * (y - y0) / (y1 - y0)
        return a

    far = rx + gap * 2
    lines = [zig(1), zig(-1)] + [[(-a, y), (a, y)] for y in cuts]
    for y in lat:
        lines += [[(zx(y), y), (far, y)], [(-zx(y), y), (-far, y)]]
    seams = pathops.Path()
    for pts in lines:
        s = pathops.Path()
        pen = s.getPen()
        pen.moveTo(pts[0])
        for pt in pts[1:]:
            pen.lineTo(pt)
        pen.endPath()
        s.stroke(gap, pathops.LineCap.BUTT_CAP, pathops.LineJoin.ROUND_JOIN, 4)
        s.convertConicsToQuads()
        seams = op(seams, s, UNION)
    o = oval(rx, ry, ryb)
    top = poly([(-a, -ry - gap * 2), (a, -ry - gap * 2), (b, mids[0]), (a, cuts[0]), (-a, cuts[0]), (-b, mids[0])])
    head = op(op(top, o, INTER), seams, DIFF)
    bodyp = op(op(o, seams, DIFF), top, DIFF)
    return bodyp, head


# ---------------------------------------------------------------- L1: 甲板の角度で作図した大文字
# 骨格: キャップの高さ 100、縦の幹 17、横の棒 15（横は目の錯覚で太く見えるので 1 割細く）。
# 曲線は使わない。丸みや頂の代わりに、甲羅の甲板の辺の角度で折る:
#   60°（中の甲板のとがった側面。(76,-108)→(136,0) は 60.9°）… R・P の膨らみの先、A の肩
#   73°（前の甲板＝HEAD の側面。(76,-432)→(136,-234) は 73.1°）… R の脚
# 斜めの線の太さは、線に直角に測って幹と同じ 17。
# R の右の輪郭（60° で入って 73° で出る折れ）は、甲羅の背の継ぎ目のジグザグと同じ折れ方になる。
V, HB = 17.0, 15.0
T60 = 1 / math.tan(math.radians(60))   # 縦 1 に対する横の進み
T73 = 1 / math.tan(math.radians(73))


def inset(pts, ds):
    """凸多角形 pts の各辺を、内側へ ds[i] だけ平行に動かした多角形（辺 i は pts[i]→pts[i+1]）。"""
    n = len(pts)
    area = sum(pts[i][0] * pts[(i + 1) % n][1] - pts[(i + 1) % n][0] * pts[i][1] for i in range(n))
    sgn = 1 if area > 0 else -1
    lines = []
    for i in range(n):
        (x0, y0), (x1, y1) = pts[i], pts[(i + 1) % n]
        dx, dy = x1 - x0, y1 - y0
        L = math.hypot(dx, dy)
        nx, ny = -dy / L * sgn, dx / L * sgn     # 内向きの法線
        lines.append(((x0 + nx * ds[i], y0 + ny * ds[i]), (dx, dy)))
    out = []
    for i in range(n):
        (p, d), (q, e) = lines[i - 1], lines[i]
        den = d[0] * e[1] - d[1] * e[0]
        t = ((q[0] - p[0]) * e[1] - (q[1] - p[1]) * e[0]) / den
        out.append((p[0] + d[0] * t, p[1] + d[1] * t))
    return out


def l1_bowl(top, bot, xr):
    """縦の幹に付く、右がとがった膨らみ（中の甲板と同じ、60° の先）。外形 − 内側。"""
    tip = xr + (bot - top) / 2 * T60
    outer = [(0, top), (xr, top), (tip, (top + bot) / 2), (xr, bot), (0, bot)]
    inner = inset(outer, [HB, V, V, HB, V])
    return op(poly(outer), poly(inner), DIFF), tip


def l1_letters():
    g = {}
    stem = rect(0, -100, V, 0)
    # T
    TW = 60
    g['T'] = (union(rect(0, -100, TW, -100 + HB), rect(TW / 2 - V / 2, -100, TW / 2 + V / 2, 0)), TW)
    # E（中の棒は高さの中央より少し上）
    g['E'] = (union(stem, rect(0, -100, 52, -100 + HB), rect(0, -58.5, 47, -58.5 + HB), rect(0, -HB, 54, 0)), 54)
    # P（膨らみは上から 58 まで）
    pb, ptip = l1_bowl(-100, -42, 38)
    g['P'] = (union(stem, pb), ptip)
    # R（P と同じ膨らみ。脚の右の縁は膨らみの下の角 (38,-42) から 73° で下りる）
    rb, rtip = l1_bowl(-100, -42, 38)
    wl = V / math.sin(math.radians(73))
    xr = lambda y: 38 + (y + 42) * T73
    y0 = -42 - HB
    leg = poly([(xr(y0) - wl, y0), (xr(y0), y0), (xr(0), 0), (xr(0) - wl, 0)])
    g['R'] = (union(stem, rb, leg), max(rtip, xr(0)))
    # A（平らな頂から 60° の肩で開き、下は縦の脚。前の甲板を伏せた形）
    AW, ft = 60, 22
    c = AW / 2
    ys = -100 + (c - ft / 2) / T60
    outer = [(c - ft / 2, -100), (c + ft / 2, -100), (AW, ys), (AW, 0), (0, 0), (0, ys)]
    upper = [(c - ft / 2, -100), (c + ft / 2, -100), (AW, ys), (AW, -30), (0, -30), (0, ys)]
    counter = inset(upper, [HB, V, V, HB, V, V])
    a = op(op(poly(outer), poly(counter), DIFF), rect(V, -30, AW - V, 0), DIFF)
    g['A'] = (a, AW)
    # I
    g['I'] = (stem, V)
    # N（斜めの帯は水平に測って 21）
    NW, dw = 62, 21
    g['N'] = (union(stem, rect(NW - V, -100, NW, 0), poly([(0, -100), (dw, -100), (NW, 0), (NW - dw, 0)])), NW)
    return g


# 字間: 各字の左右の空き（キャップの高さ 100 に対して）。縦の幹どうし（I と N の間）を 18 とし、
# 斜めや開いた形は、拡大して見て同じ面積の空きに見えるまで詰めた。
L1_SPACING = {'T': (1, -2), 'E': (9, 1), 'R': (9, 2), 'A': (8, 8), 'P': (9, 2), 'I': (9, 9), 'N': (9, 9)}
L1_KERN = {}


def l1_wordmark():
    g = l1_letters()
    x = 0
    out = pathops.Path()
    prev = None
    for ch in 'TERRAPIN':
        p, w = g[ch]
        lsb, rsb = L1_SPACING[ch]
        if prev:
            x += L1_KERN.get((prev, ch), 0)
        x += lsb
        out = op(out, xform(p, 1, x, 0), UNION)
        x += w + rsb
        prev = ch
    return out  # キャップの高さ 100、基準線 y=0


# ---------------------------------------------------------------- 書体の字形（L2・L3）
FONTS = {
    'jbm': dict(file='JetBrainsMono-Bold.ttf', name='JetBrains Mono Bold', wght=None, text='terapin'),
    'jost': dict(file='Jost-VF.ttf', name='Jost (wght 560)', wght=560, text='terapinx'),
}


def extract(fontdir):
    from fontTools.ttLib import TTFont
    out = {}
    for key, spec in FONTS.items():
        font = TTFont(str(FsPath(fontdir) / spec['file']))
        version = font['name'].getDebugName(5)
        if spec['wght']:
            from fontTools.varLib.instancer import instantiateVariableFont
            font = instantiateVariableFont(font, {'wght': spec['wght']})
        gs = font.getGlyphSet()
        cmap = font.getBestCmap()
        hmtx = font['hmtx']
        glyphs = {}
        for ch in sorted(set(spec['text'])):
            gname = cmap[ord(ch)]
            p = pathops.Path()
            gs[gname].draw(TransformPen(p.getPen(glyphSet=gs), (1, 0, 0, -1, 0, 0)))  # y を下向きに（部品は展開）
            p.simplify(fix_winding=True)
            glyphs[ch] = dict(d=svgd(p, 1), adv=hmtx[gname][0])
        os2 = font['OS/2']
        out[key] = dict(name=spec['name'], version=version, upm=font['head'].unitsPerEm,
                        xHeight=os2.sxHeight, capHeight=os2.sCapHeight, glyphs=glyphs)
    GLYPHS_JSON.write_text(json.dumps(out, ensure_ascii=False, indent=1) + '\n')
    return out


def contours(path):
    return list(path.contours)


# ---------------------------------------------------------------- L2: 等幅（git log の空気）
# JetBrains Mono Bold の小文字。送りは書体の等幅（600）のまま変えない。i の点を HEAD の黄の甲板（六角形）にする。
def l2_wordmark(F):
    f = F['jbm']
    x = 0
    letters, tittle = pathops.Path(), None
    for ch in 'terrapin':
        g = from_d(f['glyphs'][ch]['d'])
        if ch == 'i':
            cs = sorted(contours(g), key=lambda c: c.bounds[1])
            dot = cs[0]
            rest = pathops.Path()
            for c in cs[1:]:
                rest = op(rest, c, UNION)
            g = rest
            x0, y0, x1, y1 = dot.bounds
            cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
            r = (y1 - y0) * 0.62
            # 前の甲板と同じ向きの六角形（上下が平ら、左右がとがる）
            hexa = poly([(cx - r * 0.5, cy - r * 0.87), (cx + r * 0.5, cy - r * 0.87), (cx + r, cy), (cx + r * 0.5, cy + r * 0.87), (cx - r * 0.5, cy + r * 0.87), (cx - r, cy)])
            tittle = xform(hexa, 1, x, 0)
        letters = op(letters, xform(g, 1, x, 0), UNION)
        x += f['glyphs'][ch]['adv']
    return letters, tittle, f  # 字の大きさは書体の単位（1000/em）、基準線 y=0


# ---------------------------------------------------------------- L3: 甲羅を a として名前に組み込む
# Jost（1920 年代のドイツの幾何学的なサンセリフに倣った書体）の小文字。a は丸い膨らみ＋右の幹の 1 階建ての形なので、
# 膨らみを甲羅に置き換え、右の幹は n の幹と同じ太さで残す。甲羅と幹のあいだは継ぎ目と同じ幅だけ空ける。
def l3_wordmark(F, q=BIG, plain_a=False):
    f = F['jost']
    G = f['glyphs']
    xh = f['xHeight']
    n = from_d(G['n']['d'])
    # n の左の幹の太さ（x-height の半分の高さで横に切った最初の黒の幅）
    nb = n.bounds
    stem_w = _stem_width(n, -xh / 2)
    ov = xh * 0.03                # 丸い形のはみ出し。甲羅は o より細く見えるので o（約 1%）より大きく取る
    letters = pathops.Path()
    body = head = None
    x = 0
    a_info = None
    for ch in 'terrapin':
        if ch == 'a' and not plain_a:
            bp, hp = shell(q)
            # 甲羅の外形の高さ（前 ry + 後ろ ryb）を x-height + はみ出し 2 つ分にそろえる
            s = (xh + 2 * ov) / (q['ry'] + q['ryb'])
            sw = 2 * q['rx'] * s
            # 幹は甲羅の右の縁に少し食い込ませる（離すと甲羅と幹が別の字（•ı）に見えた）
            bite = stem_w * 0.4
            lsb = 26                  # 左の空き（r の後ろ）
            cx = x + lsb + sw / 2
            cy = -ov + q['ryb'] * -s + 0  # 甲羅の中心: 下端が +ov になるように
            cy = ov - q['ryb'] * s
            body = xform(bp, s, cx, cy)
            head = xform(hp, s, cx, cy)
            sx0 = cx + sw / 2 - bite
            stem = rect(sx0, -xh, sx0 + stem_w, 0)
            letters = op(letters, stem, UNION)
            a_info = dict(cx=cx, cy=cy, s=s, h=(q['ry'] + q['ryb']) * s)
            x = sx0 + stem_w + 30     # 右の空き（p の前）
            continue
        g = from_d(G[ch]['d'])
        letters = op(letters, xform(g, 1, x, 0), UNION)
        x += G[ch]['adv']
    return letters, body, head, f, a_info


def _stem_width(path, y):
    # y の高さで、左から最初に塗られている区間の幅を数値で探す
    x0, _, x1, _ = path.bounds
    step = 0.5
    xs = [x0 + i * step for i in range(int((x1 - x0) / step) + 1)]
    inside = [path.contains((xx, y)) for xx in xs]
    start = next(i for i, v in enumerate(inside) if v)
    end = next(i for i in range(start, len(inside)) if not inside[i])
    return (end - start) * step


# ---------------------------------------------------------------- 組み方と書き出し
def colors(mode):
    """mode → (文字の色, 胴の甲板の色, 黄の甲板の色)"""
    return {
        'light': (INK, INK, YELLOW),
        'dark': (CREAM, CREAM, YELLOW),
        'black': ('#000000', '#000000', '#000000'),
        'white': ('#FFFFFF', '#FFFFFF', '#FFFFFF'),
    }[mode]


class Art:
    """色ごとの層（text・body・head）を 1 つの座標で持つ。"""

    def __init__(self):
        self.layers = {'text': pathops.Path(), 'body': pathops.Path(), 'head': pathops.Path()}
        self.unit = None

    def add(self, layer, path, s=1, dx=0, dy=0):
        if path is None:
            return
        self.layers[layer] = op(self.layers[layer], xform(path, s, dx, dy), UNION)

    def bbox(self):
        bs = [p.bounds for p in self.layers.values() if p.bounds != (0, 0, 0, 0)]
        return (min(b[0] for b in bs), min(b[1] for b in bs), max(b[2] for b in bs), max(b[3] for b in bs))

    def svg(self, mode, title, height=None):
        tc, bc, hc = colors(mode)
        x0, y0, x1, y1 = self.bbox()
        # 書き出しは高さ 100 の座標に正規化する（小数 2 桁）
        k = 100 / (y1 - y0)
        w = (x1 - x0) * k
        parts = []
        for layer, col in (('text', tc), ('body', bc), ('head', hc)):
            p = self.layers[layer]
            if p.bounds == (0, 0, 0, 0):
                continue
            parts.append(f'<path fill="{col}" d="{svgd(xform(p, k, -x0 * k, -y0 * k))}"/>')
        hh = f' height="{height}"' if height else ''
        return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w:.2f} 100"{hh} role="img" aria-label="{title}">'
                f'<title>{title}</title>{"".join(parts)}</svg>\n'), w / 100


def shell_art(q):
    a = Art()
    bp, hp = shell(q)
    a.add('body', bp)
    a.add('head', hp)
    return a


def build(F):
    out = {}

    def put_shell(art, q, height, cx, top):
        bp, hp = shell(q)
        s = height / (q['ry'] + q['ryb'])
        art.add('body', bp, s, cx, top + q['ry'] * s)
        art.add('head', hp, s, cx, top + q['ry'] * s)
        art.unit = height   # 余白の決まりの単位（甲羅の高さ）
        return s

    def shell_w(q, height):
        return 2 * q['rx'] * height / (q['ry'] + q['ryb'])

    # ---- L1: 記号の高さ 100。キャップの高さ 44。字の上下の中心を、甲羅のいちばん幅の広い高さ（肋の継ぎ目）にそろえる。
    def l1(kind, q=BIG):
        wm = l1_wordmark()
        art = Art()
        H = 100
        widest = H * q['ry'] / (q['ry'] + q['ryb'])   # 甲羅の上端から、幅がいちばん広い高さまで
        if kind == 'horizontal':
            put_shell(art, q, H, shell_w(q, H) / 2, 0)
            cap = 44
            art.add('text', wm, cap / 100, shell_w(q, H) + 30, widest + cap / 2)
        elif kind == 'stacked':
            cap = 30
            ww = bounds(wm)[2] * cap / 100
            put_shell(art, q, H, ww / 2, 0)
            art.add('text', wm, cap / 100, 0, H + 26 + cap)
        elif kind == 'wordmark':
            art.add('text', wm, 1, 0, 0)
        return art

    # ---- L2: 記号の高さ 100。字の x-height の中心を甲羅の幅の広い高さにそろえる。
    def l2(kind, q=BIG):
        letters, tittle, f = l2_wordmark(F)
        art = Art()
        H = 100
        widest = H * q['ry'] / (q['ry'] + q['ryb'])
        if kind == 'horizontal':
            put_shell(art, q, H, shell_w(q, H) / 2, 0)
            k = 38 / f['xHeight']           # x-height を記号の高さの 38% に
            x0 = shell_w(q, H) + 26
            base = widest + f['xHeight'] * k / 2
            art.add('text', letters, k, x0, base)
            art.add('head', tittle, k, x0, base)
        elif kind == 'stacked':
            k = 26 / f['xHeight']
            ww = (bounds(letters)[2]) * k
            put_shell(art, q, H, ww / 2, 0)
            base = H + 24 + f['capHeight'] * k
            art.add('text', letters, k, 0, base)
            art.add('head', tittle, k, 0, base)
        elif kind == 'wordmark':
            art.add('text', letters, 1, 0, 0)
            art.add('head', tittle, 1, 0, 0)
        return art

    # ---- L3: 横組み = 甲羅を a にした名前そのもの。縦組み = 甲羅の下に、ふつうの a の名前。
    def l3(kind, q=BIG):
        art = Art()
        if kind in ('horizontal', 'wordmark'):
            letters, body, head, f, ai = l3_wordmark(F, MID if q is BIG else q)
            art.unit = ai['h']
            art.add('text', letters)
            art.add('body', body)
            art.add('head', head)
        elif kind == 'stacked':
            letters, _, _, f, _ = l3_wordmark(F, q, plain_a=True)
            H = 100
            k = 28 / f['xHeight']
            ww = bounds(letters)[2] * k
            put_shell(art, q, H, ww / 2, 0)
            art.add('text', letters, k, 0, H + 26 + f['capHeight'] * k * 1.0)
        return art

    for key, fn in (('l1', l1), ('l2', l2), ('l3', l3)):
        d = HERE / f'option-{key}'
        d.mkdir(exist_ok=True)
        ratios = {}
        for kind in ('horizontal', 'stacked', 'wordmark'):
            art = fn(kind)
            for mode in ('light', 'dark', 'black', 'white'):
                text, r = art.svg(mode, 'Terrapin')
                (d / f'{kind}-{mode}.svg').write_text(text)
            ratios[kind] = r
            if art.unit:
                bb = art.bbox()
                ratios[f'{kind}-unit'] = art.unit / (bb[3] - bb[1])   # 甲羅の高さ ÷ 全体の高さ
            if kind == 'horizontal':
                small = fn(kind, SMALL)
                for mode in ('light', 'dark'):
                    text, r2 = small.svg(mode, 'Terrapin')
                    (d / f'horizontal-small-{mode}.svg').write_text(text)
                ratios['horizontal-small'] = r2
        for name, q in (('symbol', BIG), ('symbol-small', SMALL)):
            art = shell_art(q)
            for mode in (('light', 'dark', 'black', 'white') if name == 'symbol' else ('light', 'dark')):
                text, r = art.svg(mode, 'Terrapin')
                (d / f'{name}-{mode}.svg').write_text(text)
            ratios[name] = r
        out[key] = ratios
    return out


# ================================================================ 確定: L2（final/）
# 3 案の見比べのときの L2（option-l2/）から、次を直したもの。理由と試した案は README.md の「L2 に確定」。
#   明るい地の記号 … 墨の甲羅（白い継ぎ目）をやめ、アプリのアイコンと同じ「墨色の角丸の地＋生成りの甲羅」にした
#   暗い地の記号   … 生成りの甲羅のまま。角丸の地の高さと同じ高さに置き、明るい地の組みと文字の位置をそろえる
#   字間           … 等幅の送りを基本に、r の腕の下と i の脚の横に空く所だけ詰めた（FINAL_KERN）
#   i の点         … 六角形を少し大きく、少し下げた（FINAL_TITTLE）
FINAL = HERE / 'final'
# 角丸の地の中の甲羅（アイコンと同じ比率）。大きい絵: 本体 824 に 1024 の絵を縮めて、中心を 12 下げる（final-s2.mjs の bigContent）。
# 小さい絵（高さ 32px 以下）: 32px のアイコン（本体 26・甲羅の高さ 21）と同じ比率。
# ratio は 甲羅の高さ ÷ 本体の 1 辺（大きい絵 696/1024 = 0.68、小さい絵 21/26 = 0.81）、dy は中心の下げ（本体の 1 辺に対する比）。
TILE = {'big': dict(q=BIG, ratio=(BIG['ry'] + BIG['ryb']) / 1024, dy=12 / 1024),
        'small': dict(q=SMALL, ratio=21 / 26, dy=0.0)}
# 字間の調整（書体の単位 1000/em。負で詰める）。前の字との組で引く。
FINAL_KERN = {('e', 'r'): -12, ('r', 'r'): -46, ('r', 'a'): -52, ('a', 'p'): -6, ('p', 'i'): -8, ('i', 'n'): 4}
# i の点: 六角形の外接円の半径（元の点の高さに対する比）と、元の点の中心からの下げ（書体の単位）
# ring は明るい地のときだけ付ける墨の縁の幅（白い地に黄だけでは明暗の差が小さく、i が ı に見えたため）
# 小さい絵（高さ 32px 以下）では縁を太くする（細い縁は画素に溶けて、黄の点が白い地に消えた）
FINAL_TITTLE = dict(r=0.78, drop=4, ring=16)
FINAL_TITTLE_SMALL = dict(r=0.80, drop=4, ring=34)
# 組み: 角丸の地の高さ 100 に対して、字の x-height、地と字の間、x-height の中心の高さ
# 縦組み: 字の x-height と、地の下から字の上（cap の高さ）までの空き
FINAL_LAYOUT = dict(xh=40.0, gap=24.0, mid=50.0, stack_xh=26.0, stack_gap=20.0)


def squircle(x, y, s, r):
    """アイコンの本体と同じ角丸の四角（final-s2.mjs の squircle と同じ曲線）。"""
    a = 1.528 * r
    k = 0.178 * a
    X, Y = x + s, y + s
    p = pathops.Path()
    pen = p.getPen()
    pen.moveTo((x + a, y))
    pen.lineTo((X - a, y))
    pen.curveTo((X - k, y), (X, y + k), (X, y + a))
    pen.lineTo((X, Y - a))
    pen.curveTo((X, Y - k), (X - k, Y), (X - a, Y))
    pen.lineTo((x + a, Y))
    pen.curveTo((x + k, Y), (x, Y - k), (x, Y - a))
    pen.lineTo((x, y + a))
    pen.curveTo((x, y + k), (x + k, y), (x + a, y))
    pen.closePath()
    return p


def final_letters(F, kern=None, tittle=None):
    """L2 の字（字間の調整と i の点の直しを入れたもの）。字の単位、基準線 y=0。"""
    kern = FINAL_KERN if kern is None else kern
    tt = FINAL_TITTLE if tittle is None else tittle
    f = F['jbm']
    x = 0
    letters, dot, ring = pathops.Path(), None, None
    prev = None
    for ch in 'terrapin':
        if prev:
            x += kern.get((prev, ch), 0)
        g = from_d(f['glyphs'][ch]['d'])
        if ch == 'i':
            cs = sorted(contours(g), key=lambda c: c.bounds[1])
            rest = pathops.Path()
            for c in cs[1:]:
                rest = op(rest, c, UNION)
            x0, y0, x1, y1 = cs[0].bounds
            cx, cy = (x0 + x1) / 2, (y0 + y1) / 2 + tt['drop']
            r = (y1 - y0) * tt['r']
            hexa = poly([(cx - r * 0.5, cy - r * 0.866), (cx + r * 0.5, cy - r * 0.866), (cx + r, cy),
                         (cx + r * 0.5, cy + r * 0.866), (cx - r * 0.5, cy + r * 0.866), (cx - r, cy)])
            dot = xform(hexa, 1, x, 0)
            R = r + tt['ring'] / 0.866   # 辺までの距離が ring だけ外の六角形
            ring = xform(poly([(cx - R * 0.5, cy - R * 0.866), (cx + R * 0.5, cy - R * 0.866), (cx + R, cy),
                               (cx + R * 0.5, cy + R * 0.866), (cx - R * 0.5, cy + R * 0.866), (cx - R, cy)]), 1, x, 0)
            g = rest
        letters = op(letters, xform(g, 1, x, 0), UNION)
        x += f['glyphs'][ch]['adv']
        prev = ch
    return letters, dot, ring


def final_symbol(size, T, x, y):
    """角丸の地（1 辺 T、左上 (x, y)）と、その中の甲羅。(地, 胴, 黄) を返す。"""
    t = TILE[size]
    q = t['q']
    tile = squircle(x, y, T, T * 185.4 / 824)
    s = T * t['ratio'] / (q['ry'] + q['ryb'])
    cx, cy = x + T / 2, y + T / 2 + T * t['dy']
    # 甲羅の外形の上下の中心を地の中心（＋dy）に置く
    top = cy - (q['ry'] + q['ryb']) * s / 2
    bp, hp = shell(q)
    body = xform(bp, s, cx, top + q['ry'] * s)
    head = xform(hp, s, cx, top + q['ry'] * s)
    return tile, body, head


def bare_shell(size, H, x, y):
    """地の無い甲羅（高さ H、左上 (x, y)）。(胴, 黄, 幅) を返す。"""
    q = (BIG if size == 'big' else SMALL)
    s = H / (q['ry'] + q['ryb'])
    bp, hp = shell(q)
    cx = x + q['rx'] * s
    return xform(bp, s, cx, y + q['ry'] * s), xform(hp, s, cx, y + q['ry'] * s), 2 * q['rx'] * s


class FinalArt:
    """層（tile・body・head・text）を持ち、地の色ごとに塗り分けて SVG にする。frame で書き出す範囲を固定できる。"""

    def __init__(self, frame=None):
        self.layers = {k: pathops.Path() for k in ('tile', 'body', 'head', 'text', 'ring', 'dot')}
        self.frame = frame

    def add(self, layer, path):
        if path is not None:
            self.layers[layer] = op(self.layers[layer], path, UNION)

    def bbox(self):
        if self.frame:
            return self.frame
        bs = [p.bounds for p in self.layers.values() if p.bounds != (0, 0, 0, 0)]
        return (min(b[0] for b in bs), min(b[1] for b in bs), max(b[2] for b in bs), max(b[3] for b in bs))

    def svg(self, mode, label='Terrapin'):
        L = self.layers
        has_tile = L['tile'].bounds != (0, 0, 0, 0)
        if mode == 'light':
            parts = [('tile', INK), ('body', CREAM), ('head', YELLOW), ('text', INK), ('ring', INK), ('dot', YELLOW)]
            paths = L
        elif mode == 'dark':
            parts = [('body', CREAM), ('head', YELLOW), ('text', CREAM), ('dot', YELLOW)]
            paths = L
        elif mode in ('black', 'white'):
            col = '#000000' if mode == 'black' else '#FFFFFF'
            if has_tile:
                # 1 色: 地から甲羅を抜く（甲板は紙の色になり、継ぎ目と縁が地の色で残る）
                knocked = op(op(L['tile'], L['body'], DIFF), L['head'], DIFF)
                paths = {'mark': knocked, 'text': op(L['text'], L['dot'], UNION)}
            else:
                paths = {'mark': op(L['body'], L['head'], UNION), 'text': op(L['text'], L['dot'], UNION)}
            parts = [('mark', col), ('text', col)]
        x0, y0, x1, y1 = self.bbox()
        k = 100 / (y1 - y0)
        w = (x1 - x0) * k
        out = []
        for name, col in parts:
            p = paths.get(name)
            if p is None or p.bounds == (0, 0, 0, 0):
                continue
            out.append(f'<path fill="{col}" d="{svgd(xform(p, k, -x0 * k, -y0 * k))}"/>')
        return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w:.2f} 100" role="img" aria-label="{label}">'
                f'<title>{label}</title>{"".join(out)}</svg>\n'), w / 100


def build_final(F, layout=None, kern=None, tittle=None, outdir=None):
    """確定した L2 の素材を書き出し、寸法（余白の単位など）を返す。"""
    lay = FINAL_LAYOUT if layout is None else layout
    outdir = FINAL if outdir is None else outdir
    outdir.mkdir(exist_ok=True)
    letters, dot, ring = final_letters(F, kern, tittle)
    _, dot_s, ring_s = final_letters(F, kern, FINAL_TITTLE_SMALL)
    f = F['jbm']
    xh = f['xHeight']
    T = 100.0
    geo = {}

    def text_at(art, k, x, base, small=False):
        art.add('text', xform(letters, k, x, base))
        art.add('ring', xform(ring_s if small else ring, k, x, base))
        art.add('dot', xform(dot_s if small else dot, k, x, base))

    def lockup(size, family):
        """横組み。family: 'tile'（明るい地・黒）か 'bare'（暗い地・白）。
        2 つは同じ枠（幅と高さ）に組み、字の位置も同じにする（<picture> で入れ替えても字が動かない）。
        地の無い甲羅は角丸の地と同じ高さ T に置き、右の端を地の右の端にそろえる（字との間が同じになる）。"""
        k = lay['xh'] / xh
        base = lay['mid'] + lay['xh'] / 2
        tw = bounds(letters)[2] * k
        x = T + lay['gap']
        art = FinalArt(frame=(0, 0, x + tw, T))
        if family == 'tile':
            tl, b, h = final_symbol(size, T, 0, 0)
            art.add('tile', tl), art.add('body', b), art.add('head', h)
        else:
            q = BIG if size == 'big' else SMALL
            bw = 2 * q['rx'] * T / (q['ry'] + q['ryb'])
            b, h, _ = bare_shell(size, T, T - bw, 0)
            art.add('body', b), art.add('head', h)
        text_at(art, k, x, base, small=(size == 'small'))
        return art, (x + tw) / T

    def stacked(family):
        k = lay['stack_xh'] / xh
        tw = bounds(letters)[2] * k
        art = FinalArt()
        cx = tw / 2
        if family == 'tile':
            tl, b, h = final_symbol('big', T, cx - T / 2, 0)
            art.add('tile', tl), art.add('body', b), art.add('head', h)
        else:
            q = BIG
            bw = 2 * q['rx'] * T / (q['ry'] + q['ryb'])
            b, h, _ = bare_shell('big', T, cx - bw / 2, 0)
            art.add('body', b), art.add('head', h)
        top = min(bounds(letters)[1], bounds(dot)[1]) * k   # 字のいちばん上（i の点）。基準線からの負の値
        base = T + lay['stack_gap'] - top
        text_at(art, k, 0, base)
        # 枠: 上は記号の上端、下は p の下端。左右は字の幅（記号は中央）
        x0, y0, x1, y1 = art.bbox()
        art.frame = (min(0, x0), 0, max(tw, x1), y1)
        return art

    def wordmark():
        art = FinalArt()
        text_at(art, 1, 0, 0)
        return art

    def symbol(size, family):
        art = FinalArt()
        if family == 'tile':
            tl, b, h = final_symbol(size, T, 0, 0)
            art.add('tile', tl), art.add('body', b), art.add('head', h)
        else:
            b, h, _ = bare_shell(size, T, 0, 0)
            art.add('body', b), art.add('head', h)
        return art

    fam = {'light': 'tile', 'black': 'tile', 'dark': 'bare', 'white': 'bare'}
    for size, suffix in (('big', ''), ('small', '-small')):
        modes = ('light', 'dark', 'black', 'white') if size == 'big' else ('light', 'dark')
        for mode in modes:
            art, r = lockup(size, fam[mode])
            (outdir / f'horizontal{suffix}-{mode}.svg').write_text(art.svg(mode)[0])
            geo[f'horizontal{suffix}'] = r
            art = symbol(size, fam[mode])
            text, r = art.svg(mode)
            (outdir / f'symbol{suffix}-{mode}.svg').write_text(text)
            geo[f'symbol{suffix}-{fam[mode]}'] = r
    for mode in ('light', 'dark', 'black', 'white'):
        art = stacked(fam[mode])
        text, r = art.svg(mode)
        (outdir / f'stacked-{mode}.svg').write_text(text)
        geo[f'stacked-{fam[mode]}'] = r
        text, r = wordmark().svg(mode)
        (outdir / f'wordmark-{mode}.svg').write_text(text)
        geo['wordmark'] = r
    # 余白の単位: 横組みでは記号の高さ（＝全体の高さ）の 1/4
    geo['clear'] = 0.25
    geo['layout'] = lay
    geo['kern'] = {f'{a}{b}': v for (a, b), v in (FINAL_KERN if kern is None else kern).items()}
    geo['tittle'] = FINAL_TITTLE if tittle is None else tittle
    geo['tittle-small'] = FINAL_TITTLE_SMALL
    return geo


def build_trials():
    """明るい地の記号で試した案（trials-l2/）。見比べの画像（render-final.mjs）に使う。採らなかった理由は README.md。
    A 今まで（墨の甲板・白い継ぎ目） B 角丸の地＋生成りの甲羅（採用） C 縁取りの輪 D 甲板の明度差（肋を灰）
    E 甲羅の形の墨の地に生成りの甲板"""
    d = HERE / 'trials-l2'
    d.mkdir(exist_ok=True)
    GRAY = '#7A7C84'

    def write(name, layers):
        bs = [p.bounds for p, _ in layers]
        x0, y0 = min(b[0] for b in bs), min(b[1] for b in bs)
        x1, y1 = max(b[2] for b in bs), max(b[3] for b in bs)
        k = 100 / (y1 - y0)
        body = ''.join(f'<path fill="{c}" d="{svgd(xform(p, k, -x0 * k, -y0 * k))}"/>' for p, c in layers)
        (d / f'{name}.svg').write_text(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {(x1 - x0) * k:.2f} 100">{body}</svg>\n')

    for size, q in (('big', BIG), ('small', SMALL)):
        body, head = shell(q)
        H = q['ry'] + q['ryb']
        g = q['gap']
        write(f'A-{size}', [(body, INK), (head, YELLOW)])
        tl, b2, h2 = final_symbol(size, 100, 0, 0)
        write(f'B-{size}', [(tl, INK), (b2, CREAM), (h2, YELLOW)])
        ring = op(oval(q['rx'] + 2 * g, q['ry'] + 2 * g, q['ryb'] + 2 * g), oval(q['rx'] + g, q['ry'] + g, q['ryb'] + g), DIFF)
        write(f'C-{size}', [(ring, INK), (body, INK), (head, YELLOW)])
        # 背の列（前の甲板の下から尾まで）と肋に分ける
        a, bb, cuts = q['a'], q['b'], q['cuts']
        edges = [-q['ry'], *cuts, q['ryb']]
        mids = [(edges[i] + edges[i + 1]) / 2 for i in range(len(edges) - 1)]
        right = [(a, -q['ry'] - 2 * g)]
        for i, y in enumerate(mids):
            right.append((bb, y))
            if i < len(cuts):
                right.append((a, cuts[i]))
        right.append((a, q['ryb'] + 2 * g))
        spine = poly(right + [(-x, y) for x, y in reversed(right)])
        write(f'D-{size}', [(op(body, spine, INTER), INK), (op(body, spine, DIFF), GRAY), (head, YELLOW)])
        write(f'E-{size}', [(oval(q['rx'] + g, q['ry'] + g, q['ryb'] + g), INK), (body, CREAM), (head, YELLOW)])


def main():
    args = sys.argv[1:]
    if '--fonts' in args:
        F = extract(args[args.index('--fonts') + 1])
    else:
        F = json.loads(GLYPHS_JSON.read_text())
    ratios = build(F)
    geo = dict(aspect=ratios, fonts={k: dict(name=v['name'], version=v['version']) for k, v in F.items()})
    (HERE / 'geometry.json').write_text(json.dumps(geo, ensure_ascii=False, indent=1) + '\n')
    fgeo = build_final(F)
    (FINAL / 'geometry.json').write_text(json.dumps(fgeo, ensure_ascii=False, indent=1) + '\n')
    build_trials()
    print(json.dumps(geo, ensure_ascii=False))
    print(json.dumps(fgeo, ensure_ascii=False))


if __name__ == '__main__':
    main()
