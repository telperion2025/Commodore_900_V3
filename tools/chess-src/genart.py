#!/usr/bin/env python3
"""Generate chessart.h: the chess game's piece bitmaps and text font.

Pieces are original drawings made here from simple shapes (circles,
polygons) at 4x and reduced to 72x72 1-bit masks:
  S = silhouette, L = outline + interior detail lines.
The game draws a white piece as S white with L black, and a black
piece as S black with L white.

The 8x16 text font is rasterised from DejaVu Sans Mono Bold (Bitstream
Vera derived, freely redistributable; see the licence note written
into the header).

usage: genart.py OUT.h [preview.png]
"""
import sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageChops

N = 72
K = 4
W = N * K

def S(v):
    return v * K

def canvas():
    return Image.new('L', (W, W), 0)

def poly(d, pts):
    d.polygon([(S(x), S(y)) for x, y in pts], fill=255)

def ell(d, x0, y0, x1, y1):
    d.ellipse([S(x0), S(y0), S(x1), S(y1)], fill=255)

def rect(d, x0, y0, x1, y1):
    d.rectangle([S(x0), S(y0), S(x1), S(y1)], fill=255)

def line(d, pts, w=2.2):
    d.line([(S(x), S(y)) for x, y in pts], fill=255, width=int(S(w)))

def base(d):
    d.rounded_rectangle([S(13), S(58), S(59), S(66)], radius=S(2), fill=255)
    rect(d, 18, 54, 54, 59)

def base_detail(d):
    line(d, [(18, 58.5), (54, 58.5)])

def pawn():
    a, b = canvas(), canvas()
    d, e = ImageDraw.Draw(a), ImageDraw.Draw(b)
    base(d)
    ell(d, 26, 10, 46, 30)
    poly(d, [(30, 30), (42, 30), (49, 55), (23, 55)])
    ell(d, 24, 28, 48, 35)
    base_detail(e)
    line(e, [(27, 35.5), (45, 35.5)])
    return a, b

def rook():
    a, b = canvas(), canvas()
    d, e = ImageDraw.Draw(a), ImageDraw.Draw(b)
    base(d)
    poly(d, [(25, 24), (47, 24), (50, 55), (22, 55)])
    rect(d, 19, 17, 53, 25)
    rect(d, 19, 8, 26, 17)
    rect(d, 32.5, 8, 39.5, 17)
    rect(d, 46, 8, 53, 17)
    base_detail(e)
    line(e, [(21, 25), (51, 25)])
    line(e, [(23, 49), (49, 49)])
    return a, b

def bishop():
    a, b = canvas(), canvas()
    d, e = ImageDraw.Draw(a), ImageDraw.Draw(b)
    base(d)
    ell(d, 32, 4, 40, 12)
    ell(d, 25, 11, 47, 42)
    poly(d, [(30, 40), (42, 40), (49, 55), (23, 55)])
    ell(d, 24, 37, 48, 45)
    base_detail(e)
    line(e, [(31, 19), (40, 29)], 2.4)
    line(e, [(27, 45.5), (45, 45.5)])
    return a, b

def knight():
    a, b = canvas(), canvas()
    d, e = ImageDraw.Draw(a), ImageDraw.Draw(b)
    base(d)
    poly(d, [(22, 55), (52, 55), (54, 42), (52, 28), (47, 18), (41, 11),
             (37, 5), (34, 11), (30, 9), (27, 14), (19, 21), (11, 31),
             (11, 37), (15, 40), (21, 38), (27, 33), (32, 32), (24, 45)])
    base_detail(e)
    ell(e, 26.5, 17.5, 31.5, 22.5)
    line(e, [(14, 34.5), (17, 34.5)], 2.0)
    line(e, [(43, 15), (48, 24), (50, 36), (50, 48)], 2.0)
    return a, b

def queen():
    a, b = canvas(), canvas()
    d, e = ImageDraw.Draw(a), ImageDraw.Draw(b)
    base(d)
    pts = [(15, 16), (25.5, 11), (36, 8), (46.5, 11), (57, 16)]
    poly(d, [(22, 42), (15, 16), (26, 30), (25.5, 11), (32, 28), (36, 8),
             (40, 28), (46.5, 11), (46, 30), (57, 16), (50, 42)])
    for x, y in pts:
        ell(d, x - 4, y - 4, x + 4, y + 4)
    poly(d, [(23, 42), (49, 42), (51, 55), (21, 55)])
    ell(d, 21, 38, 51, 46)
    base_detail(e)
    line(e, [(24, 46.5), (48, 46.5)])
    line(e, [(23, 40.5), (49, 40.5)])
    return a, b

def king():
    a, b = canvas(), canvas()
    d, e = ImageDraw.Draw(a), ImageDraw.Draw(b)
    base(d)
    rect(d, 33, 2, 39, 18)
    rect(d, 28, 6, 44, 12)
    ell(d, 19, 17, 53, 43)
    poly(d, [(23, 38), (49, 38), (51, 55), (21, 55)])
    ell(d, 21, 39, 51, 47)
    base_detail(e)
    line(e, [(24, 47.5), (48, 47.5)])
    line(e, [(22, 38.5), (50, 38.5)])
    return a, b

PIECES = [pawn, knight, bishop, rook, queen, king]

def finish(sil, det):
    # outline ring = silhouette minus its erosion
    er = sil.filter(ImageFilter.MinFilter(9)).filter(ImageFilter.MinFilter(7))
    ring = ImageChops.subtract(sil, er)
    lines = ImageChops.lighter(ring, ImageChops.multiply(det, sil))
    s = sil.resize((N, N), Image.BOX).point(lambda v: 255 if v >= 128 else 0)
    l = lines.resize((N, N), Image.BOX).point(lambda v: 255 if v >= 100 else 0)
    l = ImageChops.multiply(l, s)
    return s, l

def bits(img, w, h):
    out = []
    px = img.load()
    for y in range(h):
        for xb in range(w // 8):
            v = 0
            for k in range(8):
                if px[xb * 8 + k, y]:
                    v |= 0x80 >> k
            out.append(v)
    return out

def font():
    f = ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf', 13)
    glyphs = []
    for c in range(32, 127):
        im = Image.new('L', (8, 16), 0)
        d = ImageDraw.Draw(im)
        d.text((0, 1), chr(c), font=f, fill=255)
        im = im.point(lambda v: 255 if v >= 110 else 0)
        glyphs.append(bits(im, 8, 16))
    return glyphs

def carr(name, data, per=12):
    out = ['char %s[%d] = {' % (name, len(data))]
    for i in range(0, len(data), per):
        out.append('\t' + ', '.join('%d' % (v if v < 128 else v - 256) for v in data[i:i + per]) + ',')
    out[-1] = out[-1].rstrip(',')
    out.append('};')
    return '\n'.join(out)

def main():
    out = sys.argv[1]
    hdr = ['/* chessart.h - generated by genart.py; do not edit. */',
           '/* Piece art: original drawings for this project. */',
           '/* Font: rasterised from DejaVu Sans Mono Bold. DejaVu fonts are',
           '   derived from Bitstream Vera (Copyright (c) 2003 Bitstream, Inc.)',
           '   and are freely redistributable; changes are in the public domain. */',
           '#define PCW 72',
           '#define PCB 9']
    sil_all, lin_all, prev = [], [], []
    for fn in PIECES:
        sil, det = fn()
        s, l = finish(sil, det)
        sil_all += bits(s, N, N)
        lin_all += bits(l, N, N)
        prev.append((s, l))
    hdr.append(carr('pc_s', sil_all))
    hdr.append(carr('pc_l', lin_all))
    g = font()
    flat = [v for gl in g for v in gl]
    hdr.append(carr('font16', flat, 16))
    open(out, 'w').write('\n'.join(hdr) + '\n')
    if len(sys.argv) > 2:
        im = Image.new('L', (N * 6 * 2 + 14, N * 2 + 4), 128)
        for i, (s, l) in enumerate(prev):
            for c in range(2):
                tile = Image.new('L', (N, N), 255 if c == 0 else 128)
                tp = tile.load(); sp = s.load(); lp = l.load()
                for y in range(N):
                    for x in range(N):
                        if sp[x, y]:
                            if c == 0:
                                tp[x, y] = 0 if lp[x, y] else 255
                            else:
                                tp[x, y] = 255 if lp[x, y] else 0
                im.paste(tile, (i * (2 * N + 2) + c * N, 2))
        im = im.resize((im.width * 2, im.height * 2), Image.NEAREST)
        im.save(sys.argv[2])

main()
