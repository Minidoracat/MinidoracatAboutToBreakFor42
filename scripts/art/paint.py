"""牆、門的破損畫法：全部在「展平的牆面」上畫（寬 w 高 h 像素、4 倍超取樣），gen.py 再斜切貼回圖塊。
回傳引擎空間的圖（RGB 已乘過透明度，見 gen.py 檔頭）。材質：wood log metal brick stone plaster bar mesh"""
import math, random
from PIL import Image, ImageDraw, ImageFilter
import numpy as np
SS = 4

# 三款洞的位置（展平牆面的比例）：主洞 (x, y, 大小)，兩個小洞 (x, y, 大小)
HOLE = [((.50, .47, 1.0), ((.28, .20, 1.0), (.72, .75, 1.0))),
        ((.36, .36, .95), ((.74, .68, 1.6), (.30, .84, .9))),
        ((.66, .60, .90), ((.32, .28, 1.8), (.22, .74, .8)))]

class Pad:
    clip = False                                  # 之後畫的要不要避開洞（裂縫不能懸在洞上）
    def __init__(s, w, h, seed, base, thru=0, var=0):
        """thru：0＝洞塗黑（疊圖只能加、不能把牆挖掉）；+1／-1＝洞真的挖空（北牆／西牆），cut 記下哪裡空了，牆那邊用深度圖挖"""
        s.w, s.h, s.r, s.base, s.thru, s.var = w, h, random.Random(seed), base, thru, var
        s.im = Image.new('RGBA', (math.ceil(w) * SS, math.ceil(h) * SS)); s.cut = np.zeros(s.im.size[::-1])
    def mask(s, *polys):
        m = Image.new('L', s.im.size); d = ImageDraw.Draw(m)
        for q in polys: d.polygon([(x * SS, y * SS) for x, y in q], fill=255)
        return m
    def void(s, m, col, t=3, lip=(120, 90, 58)):
        """破穿的洞，m＝形狀。挖空時邊上留一圈深色輪廓（後面的東西顏色和牆相近時，洞才看得出來）和看得到的牆厚 t：
        鏡頭從東南上方看，洞裡露出來的是下緣的頂面和靠裡那一側"""
        if not s.thru: return s.put(m, col)
        a = np.asarray(m.filter(ImageFilter.MinFilter(2 * SS + 1)), float) / 255; k = round(t * SS); up = np.zeros_like(a); up[:-k] = a[k:]; back = np.zeros_like(a)
        if s.thru > 0: back[:, k:] = up[:, :-k]
        else: back[:, :-k] = up[:, k:]
        see = np.minimum(a, back); M = lambda b: Image.fromarray(np.round(b.clip(0, 1) * 255).astype(np.uint8))
        s.put(m, col); s.put(M(a), tuple(c * .42 for c in lip)); s.put(M(a - up), lip)
        q = np.array(s.im); q[..., 3] = np.round(q[..., 3] * (1 - see)); s.im = Image.fromarray(q, 'RGBA'); s.cut = np.maximum(s.cut, see)
    def poly(s, pts, col, a=1.0, blur=0):
        m = Image.new('L', s.im.size)
        ImageDraw.Draw(m).polygon([(x * SS, y * SS) for x, y in pts], fill=round(255 * a))
        s.put(m, col, blur)
    def line(s, pts, px, col, a=1.0, blur=0):
        m = Image.new('L', s.im.size)
        ImageDraw.Draw(m).line([(x * SS, y * SS) for x, y in pts], fill=round(255 * a), width=max(1, round(px * SS)), joint='curve')
        s.put(m, col, blur)
    def put(s, m, col, blur=0):
        if blur: m = m.filter(ImageFilter.GaussianBlur(blur * SS))
        if s.clip and s.thru: m = Image.fromarray(np.round(np.asarray(m, float) * (1 - s.cut)).astype(np.uint8))
        s.im.alpha_composite(Image.merge('RGBA', [Image.new('L', m.size, int(c)) for c in col] + [m]))
        if s.thru: s.cut *= 1 - np.asarray(m, float) / 255              # 之後畫在洞上面的東西（歪掛的木板、橫木）把洞擋回去
    def tone(s, k, add=0): return tuple(max(0, min(255, c * k + add)) for c in s.base)
    def crack(s, x, y, ang, L, px=1.5, wob=.35, a=.95, light=None, step=5):
        """一條會亂走的裂線；light 給亮邊顏色"""
        pts = [(x, y)]; r = 0
        while r < L:
            d = s.r.uniform(.6, 1.4) * step; r += d; ang2 = ang + s.r.uniform(-wob, wob)
            x += math.cos(ang2) * d; y += math.sin(ang2) * d; pts.append((x, y))
        if light: s.line([(p + .9, q + .5) for p, q in pts], px * .8, light, .75)
        n = max(1, len(pts) // 2)
        s.line(pts[:n + 1], px, (12, 9, 8), a); s.line(pts[n:], px * .65, (12, 9, 8), a)
        return pts
    def jag(s, pts, amp, step=4):
        """把多邊形每條邊切碎成不規則鋸齒"""
        out = []
        for i, (x0, y0) in enumerate(pts):
            x1, y1 = pts[(i + 1) % len(pts)]; L = math.hypot(x1 - x0, y1 - y0); n = max(1, round(L / step))
            nx, ny = -(y1 - y0) / (L or 1), (x1 - x0) / (L or 1)
            for k in range(n):
                t = (k + (s.r.uniform(-.3, .3) if k else 0)) / n; d = s.r.uniform(-amp, amp)
                out.append((x0 + (x1 - x0) * t + nx * d, y0 + (y1 - y0) * t + ny * d))
        return out
    def blob(s, cx, cy, rx, ry, n=11, rough=.25):
        a0 = s.r.random() * 6.28
        return [(cx + math.cos(a0 + 6.283 * i / n) * rx * s.r.uniform(1 - rough, 1 + rough),
                 cy + math.sin(a0 + 6.283 * i / n) * ry * s.r.uniform(1 - rough, 1 + rough)) for i in range(n)]

RAW = (188, 143, 88)            # 斷面露出的新木頭
def spikes(p, x0, x1, y, down, lo, hi):
    """木板斷口：順著木紋、寬窄長短都不一的尖刺，回折線"""
    s = 1 if down else -1; out = [(x0, y)]; x = x0
    while x < x1 - 1.2:
        q = min(p.r.uniform(1.6, 4.2), x1 - x); L = p.r.uniform(lo, hi) * (1 if p.r.random() < .75 else 1.7)
        out += [(x + q * p.r.uniform(.25, .75), y + s * L), (x + q, y + s * p.r.uniform(0, lo * .8))]; x += q
    return out + ([] if out[-1][0] >= x1 - .1 else [(x1, y)])

def gap(p, boards, raw=RAW, big=True, t=3):
    """缺掉的一段木板（相鄰幾片 (左, 右, 上, 下) 一起破成一個洞）：洞、背面的橫木、上下斷口的尖刺與亮斷面"""
    f = lambda q, d: [(x, y + d * p.r.uniform(1.2, 3.6)) for x, y in q]; holes = []
    for x0, x1, y0, y1 in boards:
        hi = min(13, (y1 - y0) * .3); top, bot = spikes(p, x0, x1, y0, True, 3, hi), spikes(p, x0, x1, y1, False, 3, hi)
        p.poly(f(top, -1) + f(bot, 1)[::-1], raw); holes.append(top + bot[::-1])            # 亮斷面比洞大一圈
    p.void(p.mask(*holes), (15, 10, 8), t, tuple(c * .62 for c in raw))
    (x0, _, y0, y1), x1 = boards[0], boards[-1][1]
    if big and not p.thru:                                                                 # 洞挖空就不畫：橫木會把好不容易看得到的地方擋掉
        m = (y0 + y1) / 2 + p.r.uniform(-3, 3)
        p.poly([(x0, m - 3.5), (x1, m - 3.5), (x1, m + 3.5), (x0, m + 3.5)], p.tone(.36)); p.line([(x0, m - 3.5), (x1, m - 3.5)], 1, p.tone(.62))
    p.line([(x0, y0), (x0, y1)], 1.1, (8, 6, 5), .9); p.line([(x1, boards[-1][2]), (x1, boards[-1][3])], .9, raw, .55)
    for x0, x1, y0, y1 in boards:
        for _ in range(3):                                                                 # 斷口往外延伸的裂絲
            x = p.r.uniform(x0 + 1, x1 - 1); y, s = (y0, -1) if p.r.random() < .5 else (y1, 1); p.line([(x, y), (x + p.r.uniform(-1, 1), y + s * p.r.uniform(6, 16))], .9, (14, 9, 7), .85)

def wood(p, stage, planks, log=False):
    h = p.h; raw = RAW if not log else (200, 162, 112); n = len(planks)
    def split(i, y, L):
        a, b = planks[i]; x = a + (b - a) * p.r.uniform(.25, .75); p.crack(x, y, math.pi / 2, L, 1.9, .09, light=raw, step=7)
    def scar(i, y, L):                         # 還沒穿的傷：木板表面被掀掉一長條，露出新木頭，中間裂開
        a, b = planks[i]; q = b - a; top, bot = spikes(p, a + 1, b - .6, y, True, 1, L * .3), spikes(p, a + 1, b - .6, y + L, False, 1, L * .3)
        p.poly([(x, z - 1.2) for x, z in top] + [(x, z + 1.4) for x, z in bot[::-1]], (30, 19, 12), .85); p.poly(top + bot[::-1], raw)
        for _ in range(max(3, round(q / 2.5))):
            x = p.r.uniform(a + 1.5, b - 1.5); z = y + L * p.r.uniform(.1, .4); p.line([(x, z), (x, z + L * p.r.uniform(.3, .6))], .7, tuple(c * .62 for c in raw), .9)
        p.crack(a + q * .55, y - 3, math.pi / 2, L + 8, 2.0, .10, step=6)
    ids = list(range(n)); p.r.shuffle(ids)
    if stage == 1:
        for i, y, q in ((0, .30, .15), (1, .60, .13)): scar(ids[i % n], h * y, h * q)
        for k, y in enumerate((.08, .26, .46, .64, .74)): split(ids[(k + 2) % n], h * y, h * p.r.uniform(.14, .22))
        return
    (mx, my, mq), side = HOLE[p.var]
    c = min(range(max(1, n - 2)), key=lambda i: abs(planks[i][1] - p.w * (mx + p.r.uniform(-.08, .08)))); e = min(n - 1, c + 1)     # 缺兩片
    y0 = h * (my + p.r.uniform(-.15, -.09)) + (1 - mq) * h * .14; d, big = 5 if log else 3, mq
    if p.thru:                                                                              # 挖空的洞開大一點：左右再多破一片、高一點
        big = 1.25 * mq; y0 -= h * .03
        while planks[e][1] - planks[c][0] < p.w * .52 * mq and e - c < n - 2:
            if c == 0 or e < n - 2 and (p.var == 0 or planks[c][0] + planks[e][1] < 2 * mx * p.w): e += 1
            else: c -= 1
    for i in range(n): split(i, h * p.r.uniform(.04, .5), h * p.r.uniform(.15, .3))
    gap(p, [(*planks[i], y0 + p.r.uniform(-8, 8), y0 + h * p.r.uniform(.24, .32) * big) for i in range(c, e + 1)], raw, not log, d)
    near = lambda x: min(range(n), key=lambda i: abs(sum(planks[i]) / 2 - p.w * x))
    for i, (x, y, q) in reversed(list(enumerate(side))):
        a, b = ((y - .045, .045), (y + .03, .06))[i]; b *= q
        gap(p, [(*planks[((c - 1) % n, (e + 1) % n)[i] if p.var == 0 else near(x)], h * (a - b), h * (a + b))], raw, False, d)
    scar(planks.index(planks[(e + 1) % n]), h * .40, h * .13)
    if p.var == 2: return                                                                   # 這一款不掛木板：洞比較空
    a, b = planks[c][0], planks[e][1]; m = y0 + h * (.24 if p.thru else .13) * mq           # 一塊斷掉歪掛著的木板
    t = [(a - 5, m - 8), (b + 4, m + 6)] + [(b + 4 + d, m + 8 + i * 2) for i, d in enumerate((-2, 1, -3, 0))] + [(a - 4, m + 1), (a - 6, m - 3)]
    flip = (lambda q: [(a + b - x, y) for x, y in q]) if p.var == 1 else lambda q: q          # 往另一邊歪
    if not p.thru: p.poly([(x + 1.2, y + 2.4) for x, y in flip(t)], (5, 4, 3), .8, .6)       # 洞是空的，影子沒地方落
    p.poly(flip(t), p.tone(1.0)); p.line(flip(t[:2]), 1, p.tone(1.4), .8); p.line(flip(t[2:6]), 1.3, raw)
    p.line(flip([(a - 4, m - 4), (b + 2, m + 9)]), .7, p.tone(.55), .9)

def dent(p, x, y, r, a=1.0):
    p.poly(p.blob(x, y, r, r * 1.15, 14, .08), (0, 0, 0), .40 * a, r * .20)
    p.poly(p.blob(x + r * .28, y + r * .45, r * .72, r * .55, 12, .1), (220, 224, 226), .60 * a, r * .20)
    p.poly(p.blob(x - r * .12, y - r * .30, r * .66, r * .50, 12, .1), (0, 0, 0), .62 * a, r * .17)
    q = p.r.uniform(.5, 1.0); p.line([(x + math.cos(q + t * .18) * r, y + math.sin(q + t * .18) * r * 1.1) for t in range(8)], 1.0, (236, 238, 238), .7 * a, .25)

def tear(p, x, y, L, W, ang, flaps=3):
    """撕開的口子：細長不規則的黑縫、幾片往外翻的鐵皮、鏽痕"""
    ca, sa = math.cos(ang), math.sin(ang); T = lambda u, v: (x + u * ca - v * sa, y + u * sa + v * ca)
    us = [-L / 2, -L * .31, -L * .12, L * .10, L * .27, L / 2]; prof = [0, .55, 1, .85, .5, 0]
    up = [(u + p.r.uniform(-1.5, 1.5), -W * q * p.r.uniform(.6, 1.25)) for u, q in zip(us, prof)]
    dn = [(u + p.r.uniform(-1.5, 1.5), W * q * p.r.uniform(.6, 1.25)) for u, q in zip(us, prof)]
    ring = [T(*q) for q in up] + [T(*q) for q in dn[::-1]]
    p.poly([(x + (a - x) * 1.45, y + (b - y) * 1.45) for a, b in ring], (92, 50, 28), .60, 1.8)
    p.void(p.mask(ring), (9, 9, 10), 1.5, (96, 94, 92)); p.line(ring + ring[:1], .9, (188, 190, 188), .8)
    p.crack(*ring[0], ang + math.pi, L * .28, 1.4, .3); p.crack(*T(*up[-1]), ang, L * .28, 1.4, .3)
    side = [(up, k, -1) for k in range(1, 4)] + [(dn, k, 1) for k in range(1, 4)]; p.r.shuffle(side)
    for e, k, s in side[:flaps]:                          # 翻開的鐵皮：貼著破口一條邊往外折
        (a, b), (c, d) = e[k], e[k + 1]; o = W * p.r.uniform(.7, 1.2); sh = p.r.uniform(-2.5, 2.5)
        q = [T(a, b), T(c, d), T(c + sh - 1.5, d + s * o * p.r.uniform(.5, 1)), T(a + sh + 1, b + s * o)]
        p.poly([(u + 1.2, v + 2) for u, v in q], (0, 0, 0), .6, .7); p.poly(q, p.tone(1.05 if s > 0 else .72)); p.line(q[1:] + q[:1], .8, (205, 207, 206), .9); p.line(q[:2], 1, (25, 24, 24), .8)

def metal(p, stage):
    w, h = p.w, p.h
    if stage == 1:
        for x, y, r in ((.33, .30, .19), (.66, .52, .23), (.36, .74, .17)): dent(p, w * (x + p.r.uniform(-.05, .05)), h * (y + p.r.uniform(-.03, .03)), w * r)
    else:
        (mx, my, mq), side = HOLE[p.var]
        for x, y, r in ((.28, .18, .22), (.74, .34, .20), (.30, .78, .25), (.75, .86, .17)): dent(p, w * x, h * y, w * r)
        for x, y in ((.30, .60), (.80, .55), (.5, .92)): p.poly(p.blob(w * x, h * y, w * .10, h * .05, 10, .3), (112, 60, 30), .38, 1.5)
        a = p.r.choice((1.25, 1.85)); tear(p, w * mx, h * my, h * .36 * mq, w * (.21 if p.thru else .15) * mq, (a, 1.05, 2.1)[p.var], 4)
        for i, (x, y, q) in reversed(list(enumerate(side))): tear(p, *((w * (x + .04), h * y, h * .13 * q, w * .06 * q, 2.5, 2) if i == 0 else (w * (x - .06), h * (y + .01), h * .15 * q, w * .07 * q, .45, 2)))
    for _ in range(4 * stage):
        x, y = w * p.r.uniform(.1, .8), h * p.r.uniform(.1, .9); L = p.r.uniform(6, 16); a = p.r.uniform(.2, 1.2)
        p.line([(x, y), (x + math.cos(a) * L, y + math.sin(a) * L)], .9, (236, 238, 238), .7)

def brick(p, stage, ch=8.0, bl=21.0, fx=2.4, fy=2.4):   # fx、fy＝原版磚牆圖灰縫的起點
    w, h = p.w, p.h
    def cell(x, y):                                       # 落在哪塊磚
        r = math.floor((y - fy) / ch); off = bl / 2 if r % 2 else 0
        return r, math.floor((x - fx + off) / bl)
    def rect(c, g=0.0):
        r, k = c; x0 = fx + k * bl - (bl / 2 if r % 2 else 0)
        return x0 + g, fy + r * ch + g, x0 + bl - g, fy + (r + 1) * ch - g
    def edge(c, g, amp=.6):
        x0, y0, x1, y1 = rect(c, g); return p.jag([(x0, y0), (x1, y0), (x1, y1), (x0, y1)], amp, 4)
    def box(c, g, col, a=1.0, amp=.6): p.poly(edge(c, g, amp), col, a)
    def hole(cx, cy, rx, ry):
        cs = {cell(cx + rx * u / 6, cy + ry * v / 6) for u in range(-6, 7) for v in range(-6, 7) if (u / 6) ** 2 + (v / 6) ** 2 <= 1 + p.r.uniform(-.25, .1)}
        for c in cs: box(c, -.8, (228, 170, 148) if p.r.random() < .8 else p.tone(1.2))       # 亮的斷面
        for c in cs: box(c, .5, (34, 21, 18))
        deep = [c for c in cs if {(c[0] - 1, c[1]), (c[0] + 1, c[1]), (c[0], c[1] - 1), (c[0], c[1] + 1)} <= cs or p.r.random() < (.85 if p.thru else .5)]
        p.void(p.mask(*(edge(c, -.4) for c in deep)), (11, 8, 8), 5, (134, 82, 68))
        for c in cs:                                      # 上緣的陰影、下緣沒掉乾淨的磚
            if (c[0] + 1, c[1]) not in cs and p.r.random() < (.4 if p.thru else .8):
                x0, y0, x1, y1 = rect(c); x = p.r.uniform(x0, x1 - 6); p.poly(p.jag([(x, y1 - ch * .55), (x + 7, y1 - ch * .3), (x + 8, y1), (x - 1, y1)], .5, 3), p.tone(.62))
        return cs
    def stairs(x, y, n, side):                            # 沿灰縫走的階梯裂縫
        pts = [(x, y)]
        for _ in range(n):
            y += ch; pts.append((x, y)); x += side * bl / 2; pts.append((x, y))
        pts = [(a + p.r.uniform(-.6, .6), b + p.r.uniform(-.6, .6)) for a, b in pts]
        p.line([(a + 1, b + 1) for a, b in pts], 1.2, (240, 200, 184), .7); p.line(pts, 2.2, (16, 10, 9), .95)
    row = lambda t: fy + round(h * t / ch) * ch
    if stage == 1:
        for x, y, m, d in ((.22, .22, 4, 1), (.85, .52, 5, -1), (.45, .78, 3, 1)): stairs(w * x, row(y), m, d)
        for x, y in ((.45, .40), (.62, .66), (.28, .60)):
            c = cell(w * x, h * y); box(c, -.3, (228, 170, 148)); box(c, 1.1, (44, 26, 22), 1, .9)
        return
    (mx, my, mq), side = HOLE[p.var]; fl = p.var == 1
    hole(w * (mx + p.r.uniform(-.06, .06)), h * (my + p.r.uniform(-.03, .03)), w * .36 * mq, h * .15 * mq)
    for i, (x, y, q) in enumerate(side): hole(w * x, h * y, w * (.17 + .01 * i) * q, h * .05 * q)
    p.clip = True
    for x, y, m, d in ((.30, .22, 3, 1), (.75, .58, 5, -1), (.60, .12, 4, 1), (.15, .66, 4, 1)): stairs(w * (1 - x if fl else x), row(y), m, -d if fl else d)
    p.clip = False
    for _ in range(11):                       # 牆腳的碎磚
        x, y, r = w * p.r.uniform(.12, .9), h - p.r.uniform(2, 11), p.r.uniform(2, 4.2); q = p.blob(x, y, r * 1.3, r, 6, .25)
        p.poly([(a + .8, b + 1.2) for a, b in q], (8, 6, 6), .8); p.poly(q, p.tone(p.r.uniform(.7, 1.25)))

def stone(p, stage):
    w, h = p.w, p.h; lit = p.tone(1.6); H, W = p.im.size[1], p.im.size[0]
    gx, gy = 12.5, 10.0; site = [((i + .5 * (j % 2) + p.r.uniform(-.28, .28)) * gx, (j + p.r.uniform(-.28, .28)) * gy) for j in range(int(h / gy) + 2) for i in range(int(w / gx) + 2)]
    yy, xx = np.mgrid[0:H, 0:W] / SS; lab = np.zeros((H, W), int); d1 = np.full((H, W), 1e9)
    for n, (sx, sy) in enumerate(site):
        d = (xx - sx) ** 2 + ((yy - sy) * 1.25) ** 2; m = d < d1; lab[m] = n; d1[m] = d[m]
    M = lambda b: Image.fromarray((b * 255).astype(np.uint8))
    def hole(cx, cy, rx, ry, some=1.0):                   # 掉了幾顆石頭
        cs = [n for n, (a, b) in enumerate(site) if ((a - cx) / rx) ** 2 + ((b - cy) / ry) ** 2 <= 1 and p.r.random() < some]
        if not cs: cs = [min(range(len(site)), key=lambda n: (site[n][0] - cx) ** 2 + (site[n][1] - cy) ** 2)]
        m = M(np.isin(lab, cs)); big = m.filter(ImageFilter.MaxFilter(2 * SS + 1)); p.put(big, lit)
        if stage == 1: p.put(m, (20, 19, 20))
        else: p.void(m, (20, 19, 20), 5, p.tone(.85))
        rim = [n for n in cs if ((site[n][0] - cx) / rx) ** 2 + ((site[n][1] - cy) / ry) ** 2 > .45]
        for n in rim:                                     # 邊上那圈只掉一半：看得到裡層的石頭
            if p.r.random() < .55: p.put(M(lab == n).filter(ImageFilter.MinFilter(2 * SS + 1)), p.tone(.38))
    def zig(x, y, a, L): p.crack(x, y, a, L, 2.2, .75, light=lit, step=6)
    if stage == 1:
        zig(w * .25, h * .14, 1.3, h * .30); zig(w * .75, h * .40, 1.9, h * .32); zig(w * .40, h * .70, 1.0, h * .18)
        hole(w * .60, h * .34, 1, 1); hole(w * .30, h * .62, 1, 1)
        return
    for x, y, a, L in ((.3, .20, 1.1, .24), (.66, .08, 1.7, .30), (.40, .60, 1.9, .28), (.74, .55, 1.2, .22)): zig(w * x, h * y, a, h * L)
    (mx, my, mq), side = HOLE[p.var]; hole(w * (mx + p.r.uniform(-.06, .06)), h * (my - .01 + p.r.uniform(-.03, .03)), w * .37 * mq, h * .13 * mq)
    for i, (x, y, q) in enumerate(side): hole(*((w * (x - .02), h * (y - .03), w * .18 * q, h * .05 * q) if i == 0 else (w * (x + .02), h * (y + .02), w * .20 * q, h * .06 * q)))
    for _ in range(11):
        x, y, r = w * p.r.uniform(.12, .9), h - p.r.uniform(2, 11), p.r.uniform(2, 4.5); q = p.blob(x, y, r * 1.3, r, 7, .2)
        p.poly([(a + .8, b + 1.2) for a, b in q], (8, 8, 8), .8); p.poly(q, p.tone(p.r.uniform(.7, 1.25)))

def plaster(p, stage):
    w, h = p.w, p.h
    def fall(x, y, rx, ry):                                # 抹灰掉一片，露出裡面一條條的底材
        q = p.jag(p.blob(x, y, rx, ry, 13, .38), 1.6, 4)
        p.poly([(a + 1, b + 1.4) for a, b in q], (250, 249, 244)); p.poly(q, (52, 36, 25))
        m = Image.new('L', p.im.size); ImageDraw.Draw(m).polygon([(a * SS, b * SS) for a, b in q], fill=255)
        l = Image.new('L', p.im.size); d = ImageDraw.Draw(l); k = 0
        for yy in np.arange(y - ry * 1.4, y + ry * 1.4, 5.2): d.rectangle([0, yy * SS, l.width, (yy + 3.4) * SS], fill=255 if k % 5 else 205); k += 1
        z = np.minimum(np.array(m), np.array(l)); p.put(Image.fromarray(z), (140, 101, 66))
        p.line(q[:len(q) // 2 + 1], 1.4, (20, 15, 12), .8)
    def hair(x, y, a, L, px=1.5): p.crack(x, y, a, L, px, .55, .9, light=(252, 250, 246), step=6)
    if stage == 1:
        hair(w * .3, h * .08, 1.35, h * .34); hair(w * .72, h * .36, 1.8, h * .34); hair(w * .45, h * .66, 1.2, h * .22); hair(w * .42, h * .24, .4, h * .10)
        fall(w * .62, h * .40, w * .13, h * .035); fall(w * .34, h * .70, w * .10, h * .03)
        return
    (mx, my, mq), side = HOLE[p.var]; fall(w * (mx + p.r.uniform(-.05, .05)), h * (my - .02 + p.r.uniform(-.03, .03)), w * .34 * mq, h * .14 * mq)
    for i, (x, y, q) in enumerate(side): fall(*((w * (x - .02), h * (y - .03), w * .18 * q, h * .055 * q) if i == 0 else (w * x, h * (y + .02), w * .22 * q, h * .07 * q)))
    q = (2.1 if p.thru else 1) * mq
    p.void(p.mask(p.jag(p.blob(w * (mx + .02), h * my, w * .13 * q, h * .05 * q, 9, .2), 1, 4)), (10, 8, 7), 4, (118, 86, 58))
    p.clip = True
    for x, y, a, L in ((.32, .22, 1.2, .16), (.66, .06, 1.6, .28), (.30, .56, 1.7, .32), (.74, .58, 1.3, .14), (.5, .82, 1.6, .16)): hair(w * x, h * y, a, h * L, 1.9)

def wire(p, stage, thick, mesh):
    """欄杆／鐵絲網：疊圖只能加、不能把原本的鐵條挖掉，所以畫的是被擠彎、鬆脫捲起來的鐵條和鏽"""
    w, h = p.w, p.h; dark, mid, lit = (20, 17, 16), p.tone(1.25, 6) if not mesh else (118, 108, 104), (196, 176, 160)
    def bar(pts, t):
        p.line([(a + .9, c + .9) for a, c in pts], t + 1.0, dark, .95); p.line(pts, t, mid); p.line([(a - .4, c - .2) for a, c in pts], t * .4, lit, .95)
    if not mesh:
        for k, f in enumerate((.36, .64) if stage == 1 else (.22, .40, .60, .80)):
            x = w * f; b = (p.r.uniform(6, 9) if stage == 1 else p.r.uniform(9, 15)) * (1 if k % 2 else -1); y0, y1 = h * .20, h * .78
            n = 9 if stage == 1 or k % 2 else 6                # 快破時有幾根斷在中間
            bar([(x + b * math.sin(math.pi * t / 8) ** 1.3, y0 + (y1 - y0) * t / 8) for t in range(n)], thick)
        if stage == 2: bar([(w * .05, h * .30), (w * .40, h * .36), (w * .62, h * .33), (w * .97, h * .42)], thick)
        return
    cx, cy, z = w * .5, h * .52, 1.0
    if p.var: (x, y, z), _ = HOLE[p.var]; cx, cy = w * (.5 + (x - .5) * .8), h * (.05 + y)      # 和 bent 的破口同一處
    for k in range(5 if stage == 1 else 13):                   # 破口邊緣一圈往外捲的鐵絲
        a = 6.283 * k / (5 if stage == 1 else 13) + p.r.uniform(-.2, .2); r = (.16 if stage == 1 else .30 * z) * w; s = p.r.choice((-1, 1))
        x, y = cx + math.cos(a) * r, cy + math.sin(a) * r * 1.9; L = p.r.uniform(6, 11) if stage == 1 else p.r.uniform(8, 16)
        bar([(x + math.cos(a + s * t * .38) * L * t / 5, y + math.sin(a + s * t * .38) * L * t / 5) for t in range(6)], thick)
    if stage == 2:
        q = [(cx + math.cos(t * .4488) * w * .30 * z * p.r.uniform(.9, 1.1), cy + math.sin(t * .4488) * w * .57 * z * p.r.uniform(.9, 1.1)) for t in range(14)]; bar(q + q[:1], thick)
        for x in (.12, .86): bar([(w * x + p.r.uniform(-3, 3) * t % 5, h * (.1 + .8 * t / 7)) for t in range(8)], thick * .8)

LOW = 19.5                      # 牆被切低時剩下的高度（wallcutaways.png 量的：每一直行留最下面 1284/66 點）
def foot(p, stage, mat, planks):
    """牆腳的破損：人在屋裡時靠鏡頭的南牆、東牆只剩這一條，破損要全部落在裡面才看得到"""
    w, h = p.w, p.h; top = h - LOW; dark = (13, 9, 8); n = len(planks)
    if mat in ('wood', 'log'):
        ids = [i for i in range(n) if stage == 2 and i % 3 != 1 or stage == 1 and i == n // 2]
        for i in ids:                                      # 木板下端斷掉：黑的缺口，上面是參差的亮斷面
            a, b = planks[i]; y = h - p.r.uniform(9, 13) * (1 if stage == 2 else .75); q = spikes(p, a + .4, b - .4, y, True, 1.5, 5)
            p.poly([(x, z - 3.5) for x, z in q] + [(b - .4, h + 3), (a + .4, h + 3)], RAW); p.poly(q + [(b - .4, h + 3), (a + .4, h + 3)], dark)
        for i in range(n):
            if i not in ids: a, b = planks[i]; p.crack(a + (b - a) * .5, top + 1, math.pi / 2, LOW, 1.8, .12, light=RAW, step=5)
    elif mat in ('brick', 'stone'):
        lit = (228, 170, 148) if mat == 'brick' else p.tone(1.6)
        for x, r in ((.24, .16), (.70, .22)) if stage == 2 else ((.60, .12),):              # 底下幾塊被撞掉
            q = p.jag([(w * (x - r), h + 3), (w * (x - r * .8), h - 9), (w * (x - r * .2), h - 14), (w * (x + r * .7), h - 11), (w * (x + r), h + 3)], 1.2, 4)
            p.poly([(a + (a - w * x) * .16, b - 2.2) for a, b in q], lit); p.poly(q, dark)
        for _ in range(12 if stage == 2 else 5):
            x, r = w * p.r.uniform(.08, .92), p.r.uniform(1.8, 3.4); y = h - p.r.uniform(1, 5); q = p.blob(x, y, r * 1.3, r, 6, .25)
            p.poly([(a + .8, b + 1.2) for a, b in q], (8, 6, 6), .8); p.poly(q, p.tone(p.r.uniform(.8, 1.35)))
    elif mat == 'metal':
        for x, r in ((.30, .20), (.74, .16)) if stage == 2 else ((.5, .14),):               # 鐵皮下緣被掀起來
            q = [(w * (x - r), h + 3), (w * (x - r * .5), h - 9), (w * (x + r * .1), h - 14), (w * (x + r * .7), h - 7), (w * (x + r), h + 3)]; p.poly(q, dark); p.line(q, 1.5, (214, 216, 214), .9)
    elif mat == 'plaster':
        for x, r in ((.28, .20), (.72, .22)) if stage == 2 else ((.5, .16),):
            q = p.jag(p.blob(w * x, h - 5, w * r, 10, 11, .2), 1.2, 4); p.poly([(a + 1, b - 1.6) for a, b in q], (250, 249, 244)); p.poly(q, dark if stage == 2 else (92, 66, 44))

def flat(p):
    """畫好的一片 -> 引擎空間的 RGBA float（SS 倍大）"""
    a = np.array(p.im, dtype=float); a[..., :3] *= a[..., 3:4] / 255
    return a

def strips(w, planks): return planks or [(w * i / 5, w * (i + 1) / 5) for i in range(5)]

def make(mat, stage, w, h, seed, base, planks=None, thru=0, var=0):
    """thru 不是 0 時多回一層（第 5 個色版）：哪裡是空的，255＝洞。var＝第幾款洞"""
    p = Pad(w, h, seed * 7 + stage, base, thru, var)
    if mat in ('wood', 'log'): wood(p, stage, strips(w, planks), mat == 'log')
    elif mat == 'metal': metal(p, stage)
    elif mat == 'brick': brick(p, stage)
    elif mat == 'stone': stone(p, stage)
    elif mat == 'plaster': plaster(p, stage)
    else: wire(p, stage, 2.2 if mat == 'bar' else 1.0, mat == 'mesh')
    return np.dstack([flat(p), p.cut * 255]) if thru else flat(p)

def make_foot(mat, stage, w, h, seed, base, planks=None):
    p = Pad(w, h, seed * 7 + stage + 4, base); foot(p, stage, mat, strips(w, planks)); return flat(p)

# ---------------------------------------------------------------- 柵門、車庫門、橫桿大門
def bent(a, g, stage, seed, mesh, var=0):
    """欄杆門、鐵絲網門：整張貼圖都是我們的，所以能真的把鐵條撐彎、挖出破口（疊圖只能加不能減）。
    a＝RGBA float（一般透明度），g＝門板在圖上的位置（gen.geo 的格式）；回改好的整張"""
    k, x0, x1, v0, v1 = g; w, h = x1 - x0, v1 - v0; r = random.Random(seed * 7 + stage); H, W = a.shape[:2]
    yy, xx = np.mgrid[0:H, 0:W].astype(float); u, v = xx - x0 + .5, yy - k * xx - v0 + .5
    inside = (u > 1.5) & (u < w - 1.5) & (v > 0) & (v < h)
    du, dv, hole, rim = np.zeros_like(u), np.zeros_like(u), np.zeros(u.shape, bool), np.zeros(u.shape, bool)
    bump = lambda cx, cy, rx, ry: np.exp(-((u - cx) / rx) ** 2 - ((v - cy) / ry) ** 2)
    q = min(w, 100)
    if stage == 1:
        s = r.choice((-1, 1))
        for i, cy in enumerate((.36, .70)): du += s * (-1) ** i * q * .115 * bump(w * (.36 + .28 * i), h * cy, q * .22, h * .13)
        dv += q * .06 * bump(w * .5, h * .5, w * .30, h * .5)
    else:
        cx, cy, A, Ry, R = w * (.5 if mesh else r.choice((.44, .56))), h * .52, (w * .29 if mesh else q * .22), (min(h * .44, w * .54) if mesh else h * .36), min(w * .48, q * .56)
        if var: cx, cy = w * (.5 + (HOLE[var][0][0] - .5) * .8), h * (.05 + HOLE[var][0][1])
        A *= HOLE[var][0][2]; Ry *= HOLE[var][0][2]
        a1, a2 = r.uniform(0, 6), r.uniform(0, 6); d = u - cx; o = np.abs(d)                                               # 鐵絲網破口近圓；鐵條撐開是兩頭尖
        lens = A * np.clip(1 - ((v - cy) / Ry) ** 2, 0, 1) ** (.5 if mesh else .85) * (1 + mesh * (.13 * np.sin(v * .31 + a1 + (d > 0) * 2) + .09 * np.sin(v * .83 + a2 + (d > 0))))
        hole = o < lens; rim = (o - lens < 2.6) & (lens > 2) & ~hole if mesh else rim
        near = o < R; src = np.where(near, (o - lens) * R / np.maximum(R - lens, 1), o); du += np.sign(d) * (o - src)   # 破口邊的東西往外擠
        dv += q * .10 * np.sign(cy - v + .01) * -1 * bump(cx, cy, q * .5, h * .2) * (np.abs(v - cy) / (h * .2)).clip(0, 1)
        du += q * .10 * bump(w * .22, h * .16, q * .18, h * .10) - q * .10 * bump(w * .78, h * .86, q * .18, h * .10)
        if not mesh:                                                                                                       # 兩處鐵條斷開錯位
            for ux, vy, s in ((.20, .40, -1), (.80, .60, 1)):
                e = v - h * vy - (u - w * ux) * .5 * s; on = np.abs(u - w * ux) < q * .17; cut = on & (np.abs(e) < 2.6)
                hole |= cut; rim |= on & (np.abs(e) < 5) & ~cut; du += np.where(on & (e > 0), s * q * .07 * np.exp(-np.maximum(e, 0) / (h * .10)), 0)
    fade = np.clip(np.minimum(u, w - u) / 6, 0, 1); du *= fade; dv *= fade
    p = np.dstack([a[..., :3] * a[..., 3:4] / 255, a[..., 3]]); sx, sy = xx - du, yy - dv - k * du
    ix, iy = np.floor(sx).astype(int), np.floor(sy).astype(int); fx, fy = (sx - ix)[..., None], (sy - iy)[..., None]
    at = lambda y, x: p[y.clip(0, H - 1), x.clip(0, W - 1)]
    t = (at(iy, ix) * (1 - fx) + at(iy, ix + 1) * fx) * (1 - fy) + (at(iy + 1, ix) * (1 - fx) + at(iy + 1, ix + 1) * fx) * fy
    t[rim & (t[..., 3] > 60)] = t[rim & (t[..., 3] > 60)] * .35 + np.array((196, 178, 160, 255)) * .65                    # 斷口露出亮鐵
    t[hole] = 0; t = np.where(inside[..., None], t, p)
    if mesh:                                                                                                               # 破口邊一圈往外捲的鐵絲
        op = a[..., 3] > 200; base = tuple(np.median(a[op & inside][:, :3], axis=0))
        m = make('mesh', stage, w, h, seed, base, var=var); Hh, Ww = m.shape[:2]
        m = m.reshape(Hh // SS, SS, Ww // SS, SS, 4).mean((1, 3))                                                          # 顏色已乘過透明度，交給 PIL 縮會再除回去，鐵絲邊緣就變白
        ui, vi = np.round(u - .5).astype(int), np.round(v - .5).astype(int); ok = inside & (ui < m.shape[1]) & (vi < m.shape[0])
        c = np.zeros_like(p); c[ok] = m[vi[ok], ui[ok]]; t = c + t * (1 - c[..., 3:4] / 255)
    al = t[..., 3:4]; return np.dstack([np.where(al > 0, t[..., :3] * 255 / np.maximum(al, 1), 0), al[..., 0]]).clip(0, 255)

def roll(p, stage):
    """車庫門：三格連成一整片畫（寬 192），中間那格破得最重。破任何一格整扇就沒了，所以整扇一起破"""
    w, h, soft = p.w, p.h, .62 if sum(p.base) > 480 else 1.0          # 白色門板上的凹痕要淡一點，不然像燒焦
    def slat(y, a, b, sag):                              # 一條橫的門板被撞彎：暗縫＋下緣亮邊
        q = [(a + (b - a) * t / 14, y + sag * math.sin(math.pi * t / 14) ** 1.6) for t in range(15)]
        p.line(q, 2.4, (14, 13, 13), .85); p.line([(x, z + 2.0) for x, z in q], 1.0, (232, 234, 234), .75)
    def skirt(a, b, up):                                 # 下緣被掀起來一塊
        q = [(a, h + 2), (a + (b - a) * .18, h - up * .55), (a + (b - a) * .5, h - up), (a + (b - a) * .8, h - up * .6), (b, h + 2)]
        p.poly(q, (9, 9, 10)); p.line(q[:-1] + [(b, h)], 1.4, (214, 216, 214), .85)
    if stage == 1:
        for x, y, r in ((.17, .34, 13), (.31, .70, 11), (.47, .42, 18), (.60, .72, 13), (.78, .30, 12), (.88, .62, 14)): dent(p, w * x + p.r.uniform(-4, 4), h * y + p.r.uniform(-5, 5), r, soft)
        slat(h * .55, w * .36, w * .66, 6); slat(h * .24, w * .60, w * .88, 4); slat(h * .80, w * .08, w * .34, 4); skirt(w * .52, w * .72, 7)
    else:
        for x, y, r in ((.10, .24, 15), (.14, .72, 17), (.27, .44, 15), (.40, .16, 14), (.70, .20, 16), (.78, .60, 18), (.92, .36, 14), (.90, .84, 14), (.58, .84, 13)): dent(p, w * x, h * y, r, soft)
        for x, y in ((.44, .62), (.57, .40), (.20, .55), (.82, .74)): p.poly(p.blob(w * x, h * y, 13, 10, 10, .3), (112, 60, 30), .42, 1.8)
        for y, a, b, s in ((.32, .30, .74, 11), (.22, .02, .36, 6), (.70, .62, .98, 9), (.82, .06, .44, 7)): slat(h * y, w * a, w * b, s)
        tear(p, w * .50, h * .52, h * .52, 15, p.r.choice((1.2, 1.9)), 5); tear(p, w * .19, h * .50, 46, 8, .25, 3); tear(p, w * .82, h * .42, 50, 9, 2.75, 3); tear(p, w * .66, h * .74, 34, 6, .5, 2)
        skirt(w * .30, w * .62, 20); skirt(w * .74, w * .93, 11)
    for _ in range(7 * stage):
        x, y = w * p.r.uniform(.03, .95), h * p.r.uniform(.05, .92); L = p.r.uniform(6, 16); a = p.r.uniform(.2, 1.2)
        p.line([(x, y), (x + math.cos(a) * L, y + math.sin(a) * L)], .9, (236, 238, 238), .7)

def lip(p, stage):
    """車庫門捲上去以後，上緣只剩一條邊：撞凹、裂口"""
    w, h = p.w, float(p.h)
    for x in (.12, .33, .52, .71, .90)[::1 if stage == 2 else 2]: p.poly(p.blob(w * x, h * .6, h * .6, h * .4, 10, .15), (0, 0, 0), .6, 1.5)
    if stage == 2:
        for x in (.22, .47, .62, .83): x = w * x; p.poly(p.jag([(x - 9, h * .35), (x + 7, h * .25), (x + 10, h * .75), (x - 5, h * .9)], 1.6, 4), (9, 9, 10)); p.line([(x - 9, h * .35), (x + 7, h * .25)], 1, (214, 216, 214), .9)

def rail(p, stage, rows, log):
    """橫桿大門（原木、鐵管）：疊圖不能把桿子挖掉，所以畫裂口、斷面和彎掉的桿子。rows＝(中心高度, 左, 右)"""
    dark = (18, 13, 10)
    def burst(x, y, big):                                # 原木斷口：亮木絲、暗縫、碎刺
        q = 7.5; n = 6 if big else 3; e = (7 if big else 3.5)
        up = [(x - e + p.r.uniform(-2, 2), y - q)] + [(x - e * .4 + p.r.uniform(-e, e) * .5, y - q + 2 * q * i / n) for i in range(1, n)] + [(x - e + p.r.uniform(-2, 2), y + q)]
        p.poly([(a - p.r.uniform(3, 8), b) for a, b in up] + [(a + e * 1.6 + p.r.uniform(3, 8), b) for a, b in up[::-1]], RAW, .95)
        p.poly(up + [(a + (e * 1.6 if big else 2.2), b) for a, b in up[::-1]], dark)
        for _ in range(4 if big else 2): p.crack(x, y + p.r.uniform(-q, q) * .7, p.r.choice((0, math.pi)), p.r.uniform(12, 24), 1.3, .12, light=RAW)
    for i, (y, a, b) in enumerate(rows):
        if log: burst(a + (b - a) * (.40 if i % 2 else .60) + p.r.uniform(-4, 4), y, stage == 2); continue
        if stage == 1 and i % 2: continue
        s = 6 if stage == 1 else 13; pts = [(a + (b - a) * t / 10, y + s * math.sin(math.pi * t / 10) ** 1.5 * (1 if i % 2 == 0 else -.5)) for t in range(11 if stage == 1 or i % 2 else 7)]
        p.line([(x + .9, z + 1.2) for x, z in pts], 3.8, dark, .9); p.line(pts, 3.0, p.tone(1.15, 10)); p.line([(x, z - .8) for x, z in pts], 1.0, p.tone(2.0, 60), .9)
        if stage == 2 and i % 2 == 0: p.poly(p.blob(*pts[-1], 2.2, 2.2, 7, .2), (214, 190, 168))

def hang(p, stage, y, x):
    """斷掉垂下來的一截原木"""
    q = [(x, y), (x + 5, y + 13), (x + 7, y + 30)]
    p.line([(a + 1.4, b + 1.2) for a, b in q], 10.5, (18, 13, 10), .9); p.line(q, 9, p.tone(.92)); p.line([(a - 2.4, b) for a, b in q], 2.2, p.tone(1.18, 6), .8)
    p.poly([(x + 2, y + 27), (x + 12, y + 26), (x + 11, y + 33), (x + 8, y + 31), (x + 6, y + 37), (x + 4, y + 32)], RAW)

def sheet(fn, stage, w, h, seed, base, *args):
    """在一片展平的面上畫 fn；回引擎空間的 RGBA float（SS 倍大）"""
    p = Pad(w, h, seed * 7 + stage, base); fn(p, stage, *args); return flat(p)
