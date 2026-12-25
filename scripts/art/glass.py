"""玻璃的裂痕：以圖塊的半透明像素當玻璃範圍。1＝幾條放射裂線，2＝密集蛛網、缺兩小塊"""
import math, random
from PIL import Image, ImageDraw
import numpy as np
SS = 4                                   # 超取樣

def over(src, dst):
    a = src[..., 3:4] / 255.0
    return np.minimum(255.0, src + dst * (1 - a))

def star(rnd, cx, cy, reach, n):
    """一個撞擊點的放射裂線＋斷續同心環，回 [(折線, 粗細倍率)]"""
    out, rays = [], []
    a0 = rnd.random() * math.tau
    for i in range(n):
        a = a0 + math.tau * i / n + rnd.uniform(-.25, .25)
        L = reach * rnd.uniform(.65, 1.15); pts = [(cx, cy)]; r = 0
        while r < L:
            r += L * rnd.uniform(.18, .32); a += rnd.uniform(-.13, .13)
            pts.append((cx + math.cos(a) * r, cy + math.sin(a) * r))
        out.append((pts, 1.0)); rays.append(pts)
    for k in (1, 2):
        for i in range(n):
            if rnd.random() < .5:
                a, b = rays[i], rays[(i + 1) % n]
                if len(a) > k and len(b) > k: out.append(([a[k], b[k]], .7))
    return out

def web(rnd, cx, cy, reach, n, rings, keep):
    """蜘蛛網：放射線在每一圈取同一組節點，回 (線, 每一格的四邊形)"""
    a0 = rnd.random() * math.tau
    ang = [a0 + math.tau * (i + rnd.uniform(-.28, .28)) / n for i in range(n)]
    node = [[(cx + math.cos(a + rnd.uniform(-.05, .05)) * reach * f * rnd.uniform(.86, 1.14),
              cy + math.sin(a + rnd.uniform(-.05, .05)) * reach * f * rnd.uniform(.86, 1.14)) for f in rings] for a in ang]
    segs, cells = [], []
    for i in range(n):
        segs.append(([(cx, cy)] + node[i][:rnd.choice((len(rings), len(rings), len(rings) - 1))], .8))
        j = (i + 1) % n
        for k in range(len(rings)):
            if rnd.random() < keep[k]: segs.append(([node[i][k], node[j][k]], .55))
            if k: cells.append([node[i][k - 1], node[i][k], node[j][k], node[j][k - 1]])
    return segs, cells

def shard(rnd, cx, cy, r, n, a0=0.0, a1=math.tau):
    """缺口：不規則尖角多邊形"""
    full = a1 - a0 >= math.tau - .01; pts = []
    for i in range(n):
        a = a0 + (a1 - a0) * i / (n if full else n - 1)
        q = r * (rnd.uniform(.95, 1.35) if i % 2 else rnd.uniform(.5, .75))
        pts.append((cx + math.cos(a) * q, cy + math.sin(a) * q))
    return pts if full else [(cx, cy)] + pts

def draw(size, segs, px, col):
    im = Image.new('L', size); d = ImageDraw.Draw(im)
    for pts, k in segs:
        d.line([(x * SS, y * SS) for x, y in pts], fill=col, width=max(1, round(px * k * SS)), joint='curve')
    return im

def polys(size, items):
    im = Image.new('L', size); d = ImageDraw.Draw(im)
    for pts, v in items: d.polygon([(x * SS, y * SS) for x, y in pts], fill=v)
    return im

def make(src, north, stage, seed):
    """src：整張圖塊；沒有玻璃回 None"""
    a = src.getchannel('A')
    glass = np.array(a.point(lambda v: 255 if 40 <= v <= 200 else 0))
    ys, xs = np.nonzero(glass)
    if len(xs) < 300: return None
    k = .5 if north else -.5             # 牆面在畫面上的斜率
    v = ys - k * xs
    x0, x1, v0, v1 = xs.min(), xs.max() + 1, v.min(), v.max() + 1
    w, h = x1 - x0, v1 - v0; m = min(w, h)
    size = (math.ceil(w) * SS, math.ceil(h) * SS)
    def warp(im):                        # 展平座標 -> 圖塊座標
        up = im.transform((src.width * SS, src.height * SS), Image.AFFINE, (1, 0, -x0 * SS, -k, 1, -v0 * SS), Image.BILINEAR)
        return np.array(up.resize(src.size, Image.BOX), dtype=float)
    def layer(rgb, mask):
        return np.dstack([rgb[c] * mask / 255 for c in range(3)] + [mask])
    def lines(segs, core, dark):
        return over(layer((240, 250, 252), warp(draw(size, segs, core, 255))), layer((18, 26, 30), warp(draw(size, segs, core + 1.8, dark))))
    rnd = random.Random(seed)
    cx, cy = w * rnd.uniform(.38, .62), h * rnd.uniform(.52, .66)
    s1 = star(rnd, cx, cy, m * .42, 7)
    if stage == 1:
        out = lines(s1, 1.5, 170)        # 除回 alpha：邊緣會被引擎加亮一點，使用者選的輕裂就是這個樣子
        out[..., :3] *= 255 / np.maximum(out[..., 3:4], 1)
    else:
        rnd = random.Random(seed + 1); far = max(w, h)
        c2 = (w * rnd.uniform(.3, .7), h * rnd.uniform(.16, .28))
        left = rnd.random() < .5
        def corner(r):                   # 上面隨機一角掉一塊
            a = math.pi / 2 if left else 0
            return shard(rnd, w if left else 0, 0, r, 5, a, a + math.pi / 2)
        g1, facets = web(rnd, cx, cy, far * .62, 14, (.09, .20, .37, .60, .95), (.9, .65, .5, .35, .2))
        g2, f2 = web(rnd, *c2, far * .34, 9, (.16, .38, .70, 1.1), (.8, .5, .35, .2))
        facets += f2; holes = [shard(rnd, cx, cy, m * .11, 7), corner(m * .34)]
        out = layer((225, 238, 242), warp(polys(size, [(q, rnd.choice((26, 40, 58))) for q in facets if rnd.random() < .22])))
        out = over(lines(g1 + g2, 1.5, 130), out)
        gone = warp(polys(size, [(q, 255) for q in holes]))
        out = over(layer((6, 9, 11), gone * .65), out * (1 - gone[..., None] / 255))
        out = over(lines([(q + q[:1], 1.0) for q in holes], 1.6, 150), out)
    out[glass == 0] = 0
    return Image.fromarray(np.round(np.clip(out, 0, 255)).astype(np.uint8), 'RGBA')
