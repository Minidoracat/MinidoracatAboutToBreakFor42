"""讀寫 PZ 的 .pack（圖塊包）與 .tiles（圖塊屬性）"""
import io, os, struct
from PIL import Image
PZ = os.environ.get('PZ_PATH', 'D:/SteamLibrary/steamapps/common/ProjectZomboid').rstrip('/\\') + '/media/'

def _i(b, p): return struct.unpack_from('<i', b, p)[0], p + 4
def _s(b, p):
    n, p = _i(b, p); return b[p:p + n].decode('utf8'), p + n

def extract(pack, want):
    """want(name)->bool；回 {name: 128x256（或原尺寸）RGBA 全圖}，原版裁切的範圍記在 info['rect']＝(ox, oy, w, h)"""
    b = open(PZ + 'texturepacks/' + pack, 'rb').read(); p = 0; ver = 0
    if b[:4] == b'PZPK': ver, p = _i(b, 4)
    pages, p = _i(b, p); out = {}
    for _ in range(pages):
        _n, p = _s(b, p); cnt, p = _i(b, p); _m, p = _i(b, p); ent = []
        for _ in range(cnt):
            nm, p = _s(b, p); v = struct.unpack_from('<8i', b, p); p += 32
            if want(nm): ent.append((nm, v))
        if ver >= 1:
            ln, p = _i(b, p); png = b[p:p + ln]; p += ln
        else:
            e = b.index(b'\xef\xbe\xad\xde', p); png = b[p:e]; p = e + 4
        if ent:
            im = Image.open(io.BytesIO(png)).convert('RGBA')
            for nm, (x, y, w, h, ox, oy, fw, fh) in ent:
                full = Image.new('RGBA', (fw, fh)); full.paste(im.crop((x, y, x + w, y + h)), (ox, oy)); full.info['rect'] = (ox, oy, w, h); out[nm] = full
    return out

def tiledefs(fn='tile_definitions/newtiledefinitions.tiles'):
    b = open(PZ + fn, 'rb').read(); assert b[:4] == b'tdef'
    p = 4; _v, p = _i(b, p); nts, p = _i(b, p); out = {}
    def line(p):
        e = b.index(b'\n', p); return b[p:e].decode('utf8', 'replace').strip(), e + 1
    for _ in range(nts):
        nm, p = line(p); _img, p = line(p)
        _w, p = _i(b, p); _h, p = _i(b, p); _no, p = _i(b, p); n, p = _i(b, p)
        for t in range(n):
            k, p = _i(b, p); d = {}
            for _ in range(k):
                a, p = line(p); v, p = line(p); d[a] = v
            if d: out[f'{nm}_{t}'] = d
    return out

def _w(v): return struct.pack('<i', v)
def _ws(s): b = s.encode(); return _w(len(b)) + b

def page(items):
    """items：[(名字, 全圖, (ox, oy, w, h))]；裁好排成一頁（間隔 2 點，同原版），回 (圖, 各項)"""
    x = y = row = 0; at = []
    for name, im, (ox, oy, w, h) in sorted(items, key=lambda c: -c[2][3]):
        if x + w > 2048: x, y, row = 0, y + row + 2, 0
        at.append((im, (name, x, y, w, h, ox, oy, *im.size))); x += w + 2; row = max(row, h)
    sheet = Image.new('RGBA', (2048, y + row))
    for im, (_, x, y, w, h, ox, oy, *_) in at: sheet.paste(im.crop((ox, oy, ox + w, oy + h)), (x, y))
    return sheet, [e for _, e in at]

def write_pack(pages):
    """pages：[(頁名, 圖, [(名字, x, y, w, h, ox, oy, fw, fh), ...])]"""
    out = b'PZPK' + _w(1) + _w(len(pages))
    for name, sheet, entries in pages:
        png = io.BytesIO(); sheet.save(png, format='PNG', optimize=True)
        out += _ws(name) + _w(len(entries)) + _w(1) + b''.join(_ws(e[0]) + b''.join(map(_w, e[1:])) for e in entries) + _w(len(png.getvalue())) + png.getvalue()
    return out

def write_tiles(sheets):
    """sheets：[(名字, [每一格的屬性 dict])]，每列 8 格，編號從 1 起"""
    line = lambda s: s.encode() + b'\n'; out = b'tdef' + _w(1) + _w(len(sheets))
    for no, (name, tiles) in enumerate(sheets, 1):
        out += line(name) + line(name + '.png') + _w(8) + _w((len(tiles) + 7) // 8) + _w(no) + _w(len(tiles))
        for t in tiles: out += _w(len(t)) + b''.join(line(k) + line(v) for k, v in t.items())
    return out
