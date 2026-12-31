"""產生本 MOD 的全部破損貼圖、圖塊檔與 Lua 對照表：python scripts/art/gen.py（需要 PZ 本體、Pillow、numpy；約 7 分鐘）

只讀原版圖塊當輪廓與底色，破損全部自己畫（paint.py、glass.py）。

引擎畫世界圖塊的混色是 out = src.rgb + dst * (1 - src.a)（IndieGL.java:42-44、FBORenderChunk.java:184），MOD 的 PNG 又不會被
預乘透明度（TextureID.java:474），所以疊圖一律輸出「引擎空間」的顏色：RGB 已經是要加上去的量。

42/media/textures/AboutToBreak/
  <圖塊>_1、_2           牆與沒有 3D 模型的門：裂開、破洞（洞塗黑：著火或借不到圖塊時用）
  <圖塊>_h1 _h2 _h3      三款真的挖空的洞
  <圖塊>_f1、_f2         只畫牆腳那一條（人在屋裡時，靠鏡頭的牆只剩這一條）
  std_<wall|leaf>_<材質>_<N|W>_…   標準牆形、門扇的通用圖：上漆、壁紙的牆與其他 MOD 的牆用
  door_<門貼圖名>_1、_2  3D 門的整張貼圖；door_fences_1、_2 是所有 3D 柵門共用的圖集
  glass_<窗圖塊>_1、_2   窗
  icon                   小圖示
42/media/lua/client/MinidoracatAboutToBreak/Index.lua   對照表
42/media/AboutToBreak.tiles                 空圖塊：執行時借來當「有洞的牆」「破掉的門」
42/media/texturepacks/AboutToBreak.pack     深度圖表的每一格放一張空白圖（引擎靠它算表有幾列，TileDepthTextures.getTilesetRows）
common/media/depthmaps/DEPTH_abouttobreak_hole_XX.png   每格一面牆的深度圖，洞的地方是 0；著色器遇到 0 就不畫（tileWithDepth.frag）
common/media/tileGeometry.txt               把 nt、wt 兩組標成半透明。沒有這個檔，引擎也不會去讀 depthmaps
common/media/spriteModels.txt               替門用的空圖塊登記一個假模型，執行時換成「原版那扇門＋破損貼圖」
depthmaps、tileGeometry.txt、spriteModels.txt 引擎只從 common/media/ 讀"""
import os, re, sys, zlib
sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__)).replace('\\', '/')
sys.path.insert(0, HERE)
from PIL import Image, ImageDraw, ImageFilter
import numpy as np
import glass, paint, pzpack
MOD = HERE + '/../../MOD/MinidoracatAboutToBreakFor42/Contents/mods/MinidoracatAboutToBreakFor42/'
MEDIA, COMMON = MOD + '42/media/', MOD + 'common/media/'
OUT = MEDIA + 'textures/AboutToBreak/'
HOLE_SLOTS, FLAT_SLOTS, SHEET = 256, 128, 128        # 每組有洞的牆幾格、平面門幾格（引擎上限 512）；一張深度圖表幾格（1024×4096，舊顯示卡也收）
SHADE = .82                                          # 原版朝西的牆畫得比較暗

seed = lambda name: zlib.crc32(name.encode())
def save(t, name): Image.fromarray(np.round(np.clip(t, 0, 255)).astype(np.uint8), 'RGBA').save(OUT + name + '.png', optimize=True)
def put(dst, src): return np.dstack([np.minimum(255, src[..., :3] + dst[..., :3] * (1 - src[..., 3:4] / 255)), np.maximum(dst[..., 3], 0)])

# ---------------------------------------------------------------- 圖塊的幾何：斜的牆面 <-> 展平
def geo(mask):
    """(斜率, 左, 右, 上, 下)。斜率挑展平後最矮的那個：W=-0.5、N=+0.5"""
    ys, xs = np.nonzero(mask)
    k = min((.5, -.5), key=lambda k: np.ptp(np.percentile(ys - k * xs, (1, 99)))); v = ys - k * xs
    return k, int(xs.min()), int(xs.max() + 1), float(np.percentile(v, .3)), float(np.percentile(v, 99.7)) + 1

def flatten(im, g):
    k, x0, x1, v0, v1 = g
    return np.array(im.transform((x1 - x0, int(v1 - v0)), Image.AFFINE, (1, 0, x0, k, 1, v0 + k * x0), Image.BILINEAR), dtype=float)

def warp(flat, size, g):
    """展平座標（SS 倍）-> 圖塊座標"""
    k, x0, x1, v0, v1 = g; S = paint.SS; out = []
    for c in range(flat.shape[2]):
        up = Image.fromarray(flat[..., c].astype(np.float32)).transform((size[0] * S, size[1] * S), Image.AFFINE, (1, 0, -x0 * S, -k, 1, -v0 * S), Image.BILINEAR)
        out.append(np.array(up.resize(size, Image.BOX)))
    return np.dstack(out)

def planks(im, g):
    """從圖塊找木板縫（展平後每一直行的暗線）；找不到回 None，平均分 5 片"""
    f = flatten(im, g); h, w = f.shape[:2]; a = f[..., 3] > 40; l = f[..., :3].mean(2)
    c = np.array([np.median(l[a[:, i], i]) if a[:, i].sum() > h * .3 else 255 for i in range(w)]); cut = [0]
    for i in range(3, w - 5):
        if c[i] == c[max(0, i - 4):i + 5].min() and c[i] < np.median(c) - 3 and i - cut[-1] >= 8: cut.append(i)
    cut.append(w - 1)
    return list(zip(cut, cut[1:])) if len(cut) >= 4 else None

# ---------------------------------------------------------------- 牆、籬笆、門板
def overlay(im, mat, stage, sd, g=None, base=None, thru=False, var=0, foot=False, shade=None):
    """破損疊圖（引擎空間 RGBA float），已用圖塊輪廓裁過。thru：洞是透明的，多回第 5 層＝哪裡是洞"""
    arr = np.array(im, dtype=float); mask = arr[..., 3]; solid = mask > 40; g = g or geo(solid)
    base = base or tuple(np.median(arr[solid][:, :3], axis=0)); w, h = g[2] - g[1], g[4] - g[3]
    pl = planks(im, g) if mat in ('wood', 'log') else None
    t = paint.make_foot(mat, stage, w, h, sd, base, pl) if foot else paint.make(mat, stage, w, h, sd, base, pl, (1 if g[0] > 0 else -1) if thru else 0, var)
    t = warp(t, im.size, g); t[..., :3] *= shade or (SHADE if g[1] < 40 and g[0] < 0 else 1)
    return t if mat in ('bar', 'mesh') else t * (np.minimum(mask, 255) / 255)[..., None]

def fence(im, mat, sd, var):
    """欄杆、鐵絲網快破：鐵條真的撐開，再拆成「疊上去的」和「挖掉的」。回傳同 overlay(thru=True)"""
    a = np.array(im, dtype=float); n = paint.bent(a, geo(a[..., 3] > 40), 2, sd, mat == 'mesh', var)
    # 深度圖取樣會混到隔壁一點，只挖鐵絲本身會留下淡淡的殘線；旁邊一圈本來就是空的，一起挖
    near = np.array(Image.fromarray((a[..., 3] > 0).astype(np.uint8) * 255).filter(ImageFilter.MaxFilter(3))) > 0
    cut = (a[..., 3] > 0) & (n[..., 3] < 100) | near & (n[..., 3] == 0); t = np.dstack([n[..., :3] * n[..., 3:4] / 255, n[..., 3], cut * 255.])
    t[~((np.abs(n - a).max(2) > 12) & (n[..., 3] > 0)) | cut, :4] = 0
    return t

ASSIGN = dict(re.findall(r'(\w+)\s*=\s*(\w+)\s*,', open(pzpack.PZ + 'tileDepthTextureAssignments.txt', encoding='utf8').read())); SHEETS = {}
def depth(name, face):
    """引擎畫這張圖塊用的深度圖：自己的、指定的、標準牆（TileDepthTextureAssignmentManager.initSprites、IsoSprite.setupWallDepth）"""
    for n in (name, ASSIGN.get(name), 'preset_depthmaps_01_' + '45'[face == 'N']):
        if not n: continue
        ts, i = n.rsplit('_', 1); i = int(i); f = pzpack.PZ + 'depthmaps/DEPTH_' + ts + '.png'
        if ts not in SHEETS: SHEETS[ts] = Image.open(f).convert('RGBA') if os.path.exists(f) else None
        if SHEETS[ts]:
            a = np.array(SHEETS[ts].crop((i % 8 * 128, i // 8 * 256, i % 8 * 128 + 128, i // 8 * 256 + 256)))
            if a[..., 3].any(): return a

HOLES, FEET, CUTS = [], [], []                       # [(圖名, 有洞的深度圖)]、有牆腳圖的圖名、[(圖名, 挖成透明的牆面圖, 原版裁切的範圍)]
def wall(key, im, mat, sd, face, tile, **kw):
    """一種牆的整套：裂開、塗黑的洞、三款挖空的洞、牆腳。tile＝拿誰的深度圖當底，也是可建造的牆的圖塊名：另做三張挖成透明的牆面圖 _p（Viewpoint 用）"""
    for st in (1, 2): save(overlay(im, mat, st, sd, **kw), f'{key}_{st}')
    for v in range(3):
        t = fence(im, mat, sd, v) if mat in ('bar', 'mesh') else overlay(im, mat, 2, sd, thru=True, var=v, **kw)
        d = depth(tile, face); cut = t[..., 4] > 127; d[cut] = 0; lost = ((t[..., 3] > 60) & (d[..., 3] == 0) & ~cut).sum()
        if lost > 40: print('  破損圖有', int(lost), '點落在深度圖外、不會畫出來：', key)
        save(t[..., :4], f'{key}_h{v + 1}'); HOLES.append((f'{key}_h{v + 1}', d))
        if tile: a = np.array(im); a[cut] = 0; CUTS.append((f'{tile}_p{v + 1}', Image.fromarray(a, 'RGBA'), im.info['rect']))
    g = kw.get('g') or geo(np.array(im)[..., 3] > 40)
    if mat not in ('bar', 'mesh') and g[4] - g[3] > 150:       # 矮籬笆不會被切低
        FEET.append(key)
        for st in (1, 2): save(overlay(im, mat, st, sd, foot=True, **kw), f'{key}_f{st}')

# 可建造的圖塊（42.23 media/scripts/generated/entities）
BUILD = {f'{ts}_{i}': m for ts, ids, m in (
    ('walls_exterior_wooden_01', (44, 45, 40, 41, 24, 25), 'wood'), ('carpentry_02', (80, 81), 'log'), ('walls_logs', (96, 97), 'stone'),
    ('walls_exterior_house_01', (20, 21, 4, 5, 36, 37), 'brick'), ('constructedobjects_01', (64, 65, 48, 49, 68, 69, 80, 81, 82, 83), 'metal'),
    ('constructedobjects_01', (77, 78, 61, 62), 'bar'), ('fencing_01', (57, 58, 25, 26), 'mesh'), ('carpentry_02', (40, 41, 44, 45, 48, 49), 'wood'),
    ('crafted_04', (115, 116, 123, 124), 'log'), ('carpentry_02', (100, 101), 'wood')) for i in ids}
# 沒有 3D 模型的門：原木門、橫桿大門（只塗黑，不挖空）
DOORS2D = {f'{ts}_{i}': m for ts, ids, m in (('walls_logs', (40, 41, 42, 43), 'log'), ('walls_logs', range(80, 96), 'lograil'), ('fixtures_doors_fences_01', range(112, 128), 'piperail')) for i in ids}
SLIDING = {f'fixtures_doors_01_{i}' for i in (*range(108, 112), *range(116, 120))}       # 玻璃拉門：畫法同窗
# 通用圖拿乾淨的室內牆、門扇當輪廓
STD = {'wall': ('walls_interior_house_01_0', 'walls_interior_house_01_1'), 'leaf': ('fixtures_doors_01_4', 'fixtures_doors_01_5')}
MATS = {'wood': (120, 78, 40), 'metal': (128, 128, 126), 'brick': (130, 82, 74), 'stone': (112, 108, 108), 'plaster': (205, 200, 190)}
METAL_DOORS = {f'fixtures_doors_02_{i}' for i in (42, 44, 45, 47, 58, 60, 61, 63)}       # 玻璃門、廚房的推門：屬性只寫 Door、Glass

def rails(im, mat, stage, sd):
    """橫桿大門：展平後找出橫桿在哪幾列、從哪到哪（避開門柱），再畫斷口"""
    a = np.array(im, dtype=float); g = geo(a[..., 3] > 40); log = mat == 'lograil'
    f = flatten(im, g); h, w = f.shape[:2]; s = f[..., 3] > 60; c = s[:, 8:-8].mean(1) > .72; rows, col, y = [], [], 0
    while y < h:
        e = y
        while e < h and c[e]: e += 1
        if e - y >= (12 if log else 2):
            m = (y + min(e, y + 16)) / 2; q = 11 if log else 5; thin = s[int(m)] & ~s[max(0, int(m) - q)] & ~s[min(h - 1, int(m) + q)]; xs = np.nonzero(thin)[0]
            if len(xs) > 20: rows.append((m, int(xs.min()), int(xs.max()))); col.append(f[int(m)][thin][:, :3])
        y = e + 1
    if not rows: rows, col = [(h * .3, 4, w - 4)], [a[a[..., 3] > 40][:, :3]]
    base = tuple(np.median(np.concatenate(col), axis=0)); t = warp(paint.sheet(paint.rail, stage, w, h, sd, base, rows, log), im.size, g)
    if log:
        t *= (np.minimum(a[..., 3], 255) / 255)[..., None]
        if stage == 2: m, l, r = rows[0]; u = warp(paint.sheet(paint.hang, stage, w, h, sd, base, m, l + (r - l) * .60 + 7), im.size, g); t = u + t * (1 - u[..., 3:4] / 255)
    return t

# 車庫門：（圖塊集, 左邊那格的編號）。+0～2 關著的西側三格、+3～5 北側、+8～13 打開的
GARAGE = [('walls_garage_01', 0), ('walls_garage_01', 16), ('walls_garage_01', 48), ('walls_garage_02', 0), ('walls_garage_02', 32), ('walls_garage_02', 48), ('industry_trucks_01', 32)]
def garage(P, ts, i, face, stage):
    """整扇（三格）畫成一片再切開。關著的圖有、打開後變透明或換了樣子的地方就是門板；打開時畫在捲上去後露出來的那條邊。產生 (圖塊名, 圖)"""
    c, o = ([np.array(P[f'{ts}_{i + n + face * 3 + j}'], dtype=float) for j in range(3)] for n in (0, 8))
    k = (-.5, .5)[face]; xs = np.nonzero((c[1][..., 3] > 40).any(0))[0]; x0, n0 = int(xs.min()), int(np.ptp(xs)) + 1; base = tuple(np.median(c[1][c[1][..., 3] > 40][:, :3], axis=0)); sd = seed(f'{ts}{i}')
    clean = lambda m: np.array(Image.fromarray(m.astype(np.uint8) * 255).filter(ImageFilter.MinFilter(3)).filter(ImageFilter.MaxFilter(3))) > 0
    moved = [np.abs(o[j][..., :3] - c[j][..., :3]).sum(2) > 24 for j in range(3)]
    door = [c[j][..., 3] * ((o[j][..., 3] < 40) | clean(moved[j])) for j in range(3)]
    edge = [o[j][..., 3] * clean(moved[j] & (c[j][..., 3] > 40)) for j in range(3)]
    for masks, fn, n in ((door, paint.roll, 0), (edge, paint.lip, 8)):
        y, x = np.nonzero(masks[1] > 40); v0, v1 = np.percentile(y - k * x, (2, 99.5)); v0, v1 = float(v0), float(v1) + 1
        t = paint.sheet(fn, stage, 128 + n0, v1 - v0, sd, base); S = paint.SS      # 每格寬 64，邊緣多畫的一兩點也要蓋到，不然接縫有亮線
        for j in range(3):
            r = warp(t[:, 64 * j * S:(64 * j + n0) * S], (128, 256), (k, x0, x0 + n0, v0, v1)); r[..., :3] *= SHADE if face == 0 else 1
            yield f'{ts}_{i + n + face * 3 + j}', r * (np.minimum(masks[j], 255) / 255)[..., None]

# ---------------------------------------------------------------- 3D 門：spriteModels.txt 裡每種門用哪張貼圖
def spritemodels(t):
    out, ts, cur, ctx, pend = {}, None, None, [], None
    for l in (x.strip() for x in t.splitlines()):
        if l == '{': ctx.append(pend)
        elif l == '}':
            if ctx.pop() == 'tile' and cur: x, y = map(int, cur['xy'].split()); out[f'{ts}_{x + y * 8}'] = cur; cur = None
        elif '=' in l:
            k, v = (s.strip().rstrip(',') for s in l.split('=', 1))
            if ctx[-1] == 'tileset' and k == 'name': ts = v
            elif ctx[-1] == 'tile': cur = cur or {}; cur[k] = v
        elif l: pend = l
    return out
def modeltex():
    t = open(pzpack.PZ + 'scripts/generated/models_isoobject.txt', encoding='utf8', errors='ignore').read()
    return {m[1]: re.search(r'texture\s*=\s*([^,\s]+)', m[2])[1] for m in re.finditer(r'model\s+(\S+)\s*\{([^{}]*)', t) if 'texture' in m[2]}
def pairtex(ts, i, rt):
    """並排門（pair_door）每個圖塊用哪張貼圖：照 SpriteModel.java:265-405"""
    c, r = i % 8, i // 8 * 8; _, side, edge, st = rt.split()
    if edge == 'w': c = {('left', 'closed'): 4, ('left', 'open'): 2}.get((side, st), 7)
    else: c = {('left', 'closed'): c + 1, ('left', 'open'): c - 1, ('right', 'closed'): 5, ('right', 'open'): 7}[side, st]
    return f'{ts}_{c + r}'
def doors(T):
    """{有 3D 模型的門圖塊: 貼圖名}：單扇（standard_door 與個別模型）、並排門、柵門（圖集）。沒有 doorN／doorW 的打開圖塊也算"""
    SM = spritemodels(open(pzpack.PZ + 'spriteModels.txt', encoding='utf8').read()); MT = modeltex(); out = {}
    for n in [n for n, v in T.items() if ('doorN' in v or 'doorW' in v) and n in SM]:
        ts, i = n.rsplit('_', 1); i = int(i)
        for j in ((i,) if 'DoubleDoor' in T[n] else (i, i + 2)):   # 單扇門打開的圖塊固定在 +2；雙扇門開、關都有 door 旗標
            v = SM.get(f'{ts}_{j}')
            if not v: continue
            rt = v.get('runtime', '')
            if rt.startswith('pair_door'): tex = pairtex(ts, j, rt)
            elif rt: tex = f'{ts}_{i % 8 // 4 * 4 + 2 + i // 8 * 8}'
            else: tex = SM[n].get('texture') or MT[SM[n]['modelScript'].split('.')[-1]]
            out[f'{ts}_{j}'] = 'fences' if tex.endswith('MODELS_fixtures_doors_fences_01') else tex
    return out
def matof(v):
    s = ' '.join(v.get(k, '') for k in ('MaterialType', 'Material', 'Material2', 'Material3'))
    return next((m for m, words in (('metal', ('Metal',)), ('wood', ('Wood', 'Log')), ('brick', ('Brick',)), ('stone', ('Stone', 'Concrete'))) if any(w in s for w in words)), 'wood')

# 柵門圖集裡每一片門板的位置（從 38 個 glb 的 UV 量出來的平行四邊形：斜率、左、右、上、下）
PANELS = {'wood': ((-.5, 216, 272, 150, 245), (.5, 297, 353, -135, -41), (-.5, 422, 480, 255, 322), (.5, 499, 557, -235, -168), (-.5, 5, 58, 196, 356), (.5, 85, 138, 123, 284),
                   (-.5, 6, 129, 701, 862), (.5, 136, 261, 567, 728), (-.5, 8, 125, 479, 639), (.5, 153, 269, 340, 500), (-.5, 278, 395, 614, 774), (.5, 423, 539, 205, 365), (-.5, 285, 399, 835, 995), (.5, 407, 520, 431, 592)),
          'bar': ((-.5, 4, 68, 39, 122), (.5, 78, 141, -35, 50), (-.5, 207, 268, 399, 493), (.5, 285, 346, 127, 218), (-.5, 626, 688, 548, 719), (.5, 704, 765, -146, 23), (-.5, 629, 682, 370, 530), (.5, 709, 762, -327, -166),
                  (-.5, 547, 669, 976, 1139), (-.5, 679, 803, 1046, 1214), (-.5, 860, 988, 686, 850), (-.5, 867, 981, 527, 684)),
          'mesh': ((-.5, 206, 265, 279, 377), (.5, 281, 339, 6, 104), (-.5, 549, 671, 752, 902), (-.5, 676, 798, 811, 960), (-.5, 810, 866, 864, 1017), (.5, 883, 940, -11, 143), (.5, 948, 1001, -40, 113))}
def atlas(stage):
    im = Image.open(pzpack.PZ + 'textures/IsoObject/MODELS_fixtures_doors_fences_01.png').convert('RGBA'); a = np.array(im, dtype=float)
    for m, ps in PANELS.items():
        for k, x0, x1, v0, v1 in ps:
            y0 = int(min(v0 + k * x0, v0 + k * x1)) - 4; box = (x0 - 4, max(0, y0), x1 + 4, int(max(v1 + k * x0, v1 + k * x1)) + 4)
            g = (k, x0 - box[0], x1 - box[0], v0 + k * box[0] - box[1], v1 + k * box[0] - box[1]); c = a[box[1]:box[3], box[0]:box[2]]; sd = seed(f'{m}{x0}{y0}')
            if m == 'wood':
                mid = (g[1] + g[2]) // 2                     # 兩格寬的門板左右各畫一處，不然一個洞顯得太小
                for q, h in enumerate(((k, g[1], mid) + g[3:], (k, mid, g[2]) + g[3:]) if x1 - x0 > 100 else (g,)): c[:] = put(c, overlay(im.crop(box), m, stage, sd + q, g=h, shade=SHADE if k < 0 else 1))
            else: c[:] = paint.bent(c, g, stage, sd, m == 'mesh')
    return a

def door_texture(tex, im, mat):
    sd, a = seed(tex), np.array(im, dtype=float); save(put(a, overlay(im, mat, 1, sd)), f'door_{tex}_1')
    t = overlay(im, mat, 2, sd, thru=True); r = put(a, t); r[t[..., 4] > 127, 3] = 0; save(r, f'door_{tex}_2')       # 透明的地方 3D 門就不畫（door.frag）

def windows(T):
    """{窗圖塊: 朝北}，含打開的樣子"""
    out = {}
    for k, v in T.items():
        n = 'windowN' in v
        if not (n or 'windowW' in v): continue
        base, i = k.rsplit('_', 1); out[k] = n
        if v.get('OpenTileOffset'): out[f"{base}_{int(i) + int(v['OpenTileOffset'])}"] = n
    return out

def icon():
    """警告小圖示：深色底的琥珀色三角形，中間一道裂縫"""
    S, n = 8, 48; im = Image.new('RGBA', (n * S, n * S)); d = ImageDraw.Draw(im); p = lambda *q: [(x * S, y * S) for x, y in q]
    d.line(p((24, 7), (43, 40), (5, 40), (24, 7), (43, 40)), fill=(20, 16, 12, 255), width=9 * S, joint='curve'); d.polygon(p((24, 7), (43, 40), (5, 40)), fill=(20, 16, 12, 255))
    d.line(p((24, 9), (41, 39), (7, 39), (24, 9), (41, 39)), fill=(245, 166, 35, 255), width=4 * S, joint='curve'); d.polygon(p((24, 9), (41, 39), (7, 39)), fill=(245, 166, 35, 255))
    d.polygon(p((25, 10), (21, 21), (26, 25), (21, 40), (29, 40), (31, 24), (26, 20), (28, 14)), fill=(20, 16, 12, 255)); im.resize((n, n), Image.LANCZOS).save(OUT + 'icon.png', optimize=True)

# ---------------------------------------------------------------- 圖塊檔
WALLS = []                                           # [(可建造的牆, 朝向)]，固定配三格
def translucent():
    """原版標成半透明的圖塊（tileGeometry.txt 的 Translucent）：引擎留到最後才畫、不占深度，借的格子要一樣"""
    out, ts, xy = set(), None, 0
    for m in re.finditer(r'name = (\w+)|xy = (\d+)x(\d+)|(Translucent) = true', open(pzpack.PZ + 'tileGeometry.txt', encoding='utf8').read()):
        if m[1]: ts = m[1]
        elif m[2]: xy = int(m[2]) + int(m[3]) * 8
        else: out.add(f'{ts}_{xy}')
    return out
def write_tiles(T, D):
    os.makedirs(MEDIA + 'texturepacks', exist_ok=True); os.makedirs(COMMON + 'depthmaps', exist_ok=True)
    for f in os.listdir(COMMON + 'depthmaps'): os.remove(COMMON + 'depthmaps/' + f)
    for o in range(0, len(HOLES), SHEET):
        part = HOLES[o:o + SHEET]; s = np.zeros(((len(part) + 7) // 8 * 256, 1024, 4), np.uint8)
        for i, (_, d) in enumerate(part): s[i // 8 * 256:i // 8 * 256 + 256, i % 8 * 128:i % 8 * 128 + 128] = d
        Image.fromarray(s, 'RGBA').save(COMMON + f'depthmaps/DEPTH_abouttobreak_hole_{o // SHEET + 1:02d}.png', optimize=True)
    blank = [(f'abouttobreak_hole_{i // SHEET + 1:02d}_{i % SHEET}', 0, 0, 4, 4, 0, 0, 128, 256) for i in range(len(HOLES))]
    # 挖空的牆面圖要放圖塊包：單獨的 PNG 沒有滑鼠點選的範圍（點不到牆），縮放、邊緣和受光也和原版的牆不同。自己一頁，沒人用到就不會載入
    open(MEDIA + 'texturepacks/AboutToBreak.pack', 'wb').write(pzpack.write_pack([('abouttobreak_hole', Image.new('RGBA', (8, 8)), blank), ('abouttobreak_cut', *pzpack.page(CUTS))]))
    # cutN／cutW（切牆看的）、半透明標記、3D 模型都是圖塊的欄位，只有載入圖塊時能設（IsoWorld.java:746-1040），所以各備一組
    # 可建造的牆逐格固定配（連燒毀後變哪張焦圖一起）；其餘的牆執行時才從 n／w／nt／wt 借
    cut = lambda v: {c: '' for c, flag in (('cutN', 'DoorWallN'), ('cutW', 'DoorWallW')) if flag in v}
    clear = translucent(); tiles = lambda t: [d for d, _ in t]
    own = [({'cut' + face: '', **{k: v for k, v in T[n].items() if k in ('BurntTile', 'fireRequirement')}}, n in clear) for n, face in WALLS for _ in range(3)]
    slots = [(cut(T.get(n, {})), n in clear) for n in D for _ in range(3)]
    sheets = [(f'abouttobreak_{f}_01', [{'cut' + f[0].upper(): ''}] * HOLE_SLOTS) for f in ('n', 'w', 'nt', 'wt')] + [('abouttobreak_flat_01', [{}] * FLAT_SLOTS), ('abouttobreak_wall_01', tiles(own))]
    doorsheets = [(f'abouttobreak_door_{o // 512 + 1:02d}', slots[o:o + 512]) for o in range(0, len(slots), 512)]
    open(MEDIA + 'AboutToBreak.tiles', 'wb').write(pzpack.write_tiles(sheets + [(n, tiles(t)) for n, t in doorsheets]))
    block = lambda name, tiles: f'    tileset\n    {{\n        name = {name},\n\n' + '\n'.join(tiles) + '    }\n'
    glassy = lambda ids: [f'        tile\n        {{\n            xy = {i % 8}x{i // 8},\n            properties\n            {{\n                Translucent = true,\n            }}\n        }}\n' for i in ids]
    open(COMMON + 'tileGeometry.txt', 'w', newline='\n').write('tileGeometry\n{\n    VERSION = 2,\n\n' + '\n'.join([block(f'abouttobreak_{f}_01', glassy(range(HOLE_SLOTS))) for f in ('nt', 'wt')] + [block(n, glassy([i for i, (_, c) in enumerate(t) if c])) for n, t in [('abouttobreak_wall_01', own)] + doorsheets]) + '}\n')
    fake = lambda i: f'        tile\n        {{\n            xy = {i % 8} {i // 8},\n            modelScript = Base.RadioBlack_Ground,\n            translate = 0.0000 0.0000 0.0000,\n            rotate = 0.0000 0.0000 0.0000,\n            scale = 1.0000,\n        }}\n'
    open(COMMON + 'spriteModels.txt', 'w', newline='\n').write('spriteModel\n{\n    VERSION = 1,\n\n' + '\n'.join(block(n, [fake(i) for i in range(len(t))]) for n, t in doorsheets) + '}\n')

def main():
    T = pzpack.tiledefs(); D = dict(sorted(doors(T).items())); W = windows(T); bad = []
    std = {n for p in STD.values() for n in p}; prefix = tuple(ts + '_' for ts, _ in GARAGE)
    P = pzpack.extract('Tiles2x.pack', lambda n: n in BUILD or n in DOORS2D or n in SLIDING or n in std or n in W or n in D.values() or n.startswith(prefix))
    os.makedirs(OUT, exist_ok=True)
    for f in os.listdir(OUT): os.remove(OUT + f)
    ok = lambda n: n in P and P[n].size == (128, 256) or bad.append(n)
    walls = []
    for n, m in BUILD.items():
        if not ok(n): continue
        face = 'WN'[geo(np.array(P[n])[..., 3] > 40)[0] > 0]; wall(n, P[n], m, seed(n), face, n); WALLS.append((n, face))
    for n, m in DOORS2D.items():
        if not ok(n): continue
        for st in (1, 2): save(rails(P[n], m, st, seed(n)) if m.endswith('rail') else overlay(P[n], m, st, seed(n)), f'{n}_{st}')
        walls.append(n)
    for ts, i in GARAGE:
        for face in (0, 1):
            for st in (1, 2):
                for n, t in garage(P, ts, i, face, st):
                    save(t, f'{n}_{st}')
                    if st == 1: walls.append(n)
    glassy = []
    for n in sorted({**W, **{n: int(n.rsplit('_', 1)[1]) % 2 == 1 for n in SLIDING}}):
        if not ok(n): continue
        ims = [glass.make(P[n], int(n.rsplit('_', 1)[1]) % 2 == 1 if n in SLIDING else W[n], st, seed(n)) for st in (1, 2)]
        if not ims[0]: bad.append(n); continue
        for st, im in enumerate(ims, 1): im.save(OUT + ('' if n in SLIDING else 'glass_') + f'{n}_{st}.png', optimize=True)
        (walls if n in SLIDING else glassy).append(n)
    for face, n in zip('WN', STD['wall']):
        g = geo(np.array(P[n])[..., 3] > 40)
        for m, base in MATS.items(): wall(f'std_wall_{m}_{face}', P[n], m, seed('wall' + m), face, None, g=g, base=base)
    for face, n in zip('WN', STD['leaf']):
        for m in ('wood', 'metal'):
            for st in (1, 2): save(overlay(P[n], m, st, seed('leaf' + m), base=MATS[m]), f'std_leaf_{m}_{face}_{st}')
    for st in (1, 2): Image.fromarray(np.round(atlas(st)).astype(np.uint8), 'RGBA').save(OUT + f'door_fences_{st}.png', optimize=True)
    for tex in sorted(set(D.values()) - {'fences'}):
        im = P.get(tex) or Image.open(pzpack.PZ + 'textures/' + tex + '.png').convert('RGBA')
        assert im.size == (128, 256), (tex, im.size)
        door_texture(tex, im, 'metal' if tex in METAL_DOORS else matof(T.get(next(k for k, v in D.items() if v == tex), {})))
    icon(); write_tiles(T, D)
    rows = lambda items: ''.join(f'        ["{k}"] = {v},\n' for k, v in items)
    with open(MEDIA + 'lua/client/MinidoracatAboutToBreak/Index.lua', 'w', newline='\n') as f:
        f.write('-- scripts/art/gen.py 產生，不要手改\n-- walls：有專用破損圖的圖塊（數字＝固定配給三款洞的三格空圖塊從哪格開始）；doors：3D 門圖塊 -> 破損貼圖與固定配給它的空圖塊（裂開用 slot，破洞用 slot + 1，玩家自己蓋的門破洞用 slot + 2）\n'
                '-- glass：有裂痕圖的窗；holes：挖空的破損圖 -> 深度圖表的哪一格；feet：有牆腳圖的\nrequire "MinidoracatAboutToBreak/Core"\n\nMinidoracatAboutToBreak.Index = {\n'
                f'    holeSlots = {HOLE_SLOTS},\n    flatSlots = {FLAT_SLOTS},\n'
                '    walls = {\n' + rows(sorted([(n, 3 * i) for i, (n, _) in enumerate(WALLS)] + [(n, 'true') for n in walls])) + '    },\n    doors = {\n' + rows((n, f'{{ tex = "{x}", slot = {3 * i} }}') for i, (n, x) in enumerate(D.items()))
                + '    },\n    glass = {\n' + rows((n, 'true') for n in sorted(glassy)) + '    },\n    holes = {\n' + rows((n, f'"{i // SHEET + 1:02d}_{i % SHEET}"') for i, (n, _) in enumerate(HOLES))
                + '    },\n    feet = {\n' + rows((n, 'true') for n in FEET) + '    },\n}\n')
    print('牆與平面門', len(WALLS) + len(walls), '3D 門圖塊', len(D), '門貼圖', len(set(D.values())), '窗', len(glassy), '洞', len(HOLES), '牆腳', len(FEET), '檔案', len(os.listdir(OUT)), '沒有圖', bad)

if __name__ == '__main__': main()
