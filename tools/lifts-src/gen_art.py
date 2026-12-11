#!/usr/bin/env python3
"""Generate art.c for Lifts and Robots: every bitmap in the game.

All art is original and drawn here with simple primitives (PIL, 1-bit):
tiles and furniture for Meridian Deep, Juno the engineer, the four
maintenance robot types and an 8x8 font. Output is K&R C: arrays of
16-bit `unsigned` words, MSB = leftmost pixel, 1 = lit pixel.

usage: gen_art.py OUT.c [PREVIEW.png]
"""
import sys
from PIL import Image, ImageDraw

W = 1  # lit


def canvas(w, h):
    im = Image.new('1', (w, h), 0)
    return im, ImageDraw.Draw(im)


def words(im):
    """Pack a 1-bit image into 16-bit words, row-major."""
    w, h = im.size
    assert w % 16 == 0
    px = im.load()
    out = []
    for y in range(h):
        for x0 in range(0, w, 16):
            v = 0
            for b in range(16):
                if px[x0 + b, y]:
                    v |= 0x8000 >> b
            out.append(v)
    return out


# ------------------------------------------------------------- tiles
TILES = {}


def tile(idx):
    def deco(fn):
        im, d = canvas(32, 32)
        fn(d, im)
        TILES[idx] = im
        return fn
    return deco


@tile(0)
def t_empty(d, im):
    pass


@tile(1)
def t_floor(d, im):
    # steel deck plate with a truss underneath
    d.rectangle([0, 0, 31, 3], fill=W)
    d.line([0, 5, 31, 5], fill=W)
    d.line([0, 13, 31, 13], fill=W)
    for x in range(0, 32, 16):
        d.line([x, 5, x + 8, 13], fill=W)
        d.line([x + 8, 13, x + 16, 5], fill=W)
    for x in range(3, 32, 8):
        im.putpixel((x, 1), 0)


@tile(2)
def t_wall(d, im):
    d.rectangle([0, 0, 31, 31], outline=W)
    d.rectangle([2, 2, 29, 29], outline=W)
    for (x, y) in [(5, 5), (26, 5), (5, 26), (26, 26)]:
        d.ellipse([x - 1, y - 1, x + 1, y + 1], fill=W)
    d.line([8, 16, 23, 16], fill=W)


@tile(3)
def t_rail_l(d, im):
    # lift column background, left half: guide rail and cross ties
    d.line([1, 0, 1, 31], fill=W)
    d.line([4, 0, 4, 31], fill=W)
    for y in (7, 23):
        d.line([1, y, 4, y], fill=W)


@tile(13)
def t_rail_r(d, im):
    d.line([30, 0, 30, 31], fill=W)
    d.line([27, 0, 27, 31], fill=W)
    for y in (7, 23):
        d.line([27, y, 30, y], fill=W)


@tile(4)
def t_pipe_h(d, im):
    d.line([0, 10, 31, 10], fill=W)
    d.line([0, 16, 31, 16], fill=W)
    d.rectangle([12, 8, 15, 18], outline=W)


@tile(5)
def t_pipe_v(d, im):
    d.line([12, 0, 12, 31], fill=W)
    d.line([18, 0, 18, 31], fill=W)
    d.rectangle([10, 20, 20, 23], outline=W)


@tile(6)
def t_port(d, im):
    # porthole looking out at the sea bed
    d.ellipse([3, 3, 28, 28], outline=W)
    d.ellipse([6, 6, 25, 25], outline=W)
    d.arc([10, 14, 18, 20], 200, 340, fill=W)
    im.putpixel((19, 11), W)
    im.putpixel((21, 9), W)
    im.putpixel((14, 9), W)


@tile(7)
def t_vent(d, im):
    d.rectangle([4, 8, 27, 23], outline=W)
    for y in range(11, 22, 3):
        d.line([7, y, 24, y], fill=W)


@tile(8)
def t_water(d, im):
    # flooded channel: waves on top, hatching below
    for x in range(0, 32, 8):
        d.arc([x, 2, x + 8, 8], 180, 360, fill=W)
    for y in range(12, 32, 6):
        for x in range((y // 6) % 2 * 4, 32, 8):
            d.line([x, y, x + 3, y], fill=W)


@tile(9)
def t_bulk(d, im):
    # sealed bulkhead slab (number drawn on top at run time)
    d.rectangle([0, 0, 31, 31], fill=W)
    d.rectangle([3, 3, 28, 28], fill=0)
    for i in range(0, 26, 6):
        d.line([4 + i, 4, 4, 4 + i], fill=W)


@tile(10)
def t_cable(d, im):
    # sagging cable run between hooks
    d.arc([-4, -10, 36, 18], 20, 160, fill=W)
    d.rectangle([0, 0, 2, 3], fill=W)
    d.rectangle([29, 0, 31, 3], fill=W)


@tile(11)
def t_lamp(d, im):
    d.line([16, 0, 16, 6], fill=W)
    d.polygon([(9, 7), (23, 7), (20, 12), (12, 12)], outline=W)
    for x in (10, 16, 22):
        d.line([16, 14, x, 20], fill=W)


@tile(12)
def t_gauge(d, im):
    d.ellipse([6, 6, 25, 25], outline=W)
    d.line([16, 16, 22, 10], fill=W)
    d.line([16, 25, 16, 31], fill=W)
    for a in (8, 16, 24):
        im.putpixel((a, 9 if a != 16 else 8), W)


# furniture: drawn whole, then sliced into tiles from index 16
FURN = []   # (letter, wtiles, htiles, first tile index, name)
next_tile = [16]


def furniture(letter, wt, ht, name):
    def deco(fn):
        im, d = canvas(32 * wt, 32 * ht)
        fn(d, im, 32 * wt, 32 * ht)
        first = next_tile[0]
        for ty in range(ht):
            for tx in range(wt):
                TILES[next_tile[0]] = im.crop((tx * 32, ty * 32, tx * 32 + 32, ty * 32 + 32))
                next_tile[0] += 1
        FURN.append((letter, wt, ht, first, name))
        return fn
    return deco


@furniture('a', 1, 2, 'LOCKER')
def f_locker(d, im, w, h):
    d.rectangle([3, 2, 28, 63], outline=W)
    d.line([15, 2, 15, 63], fill=W)
    for x in (6, 18):
        for y in range(6, 18, 3):
            d.line([x, y, x + 6, y], fill=W)
    d.rectangle([11, 30, 12, 36], fill=W)
    d.rectangle([19, 30, 20, 36], fill=W)


@furniture('b', 2, 1, 'CABLE DRUM')
def f_drum(d, im, w, h):
    d.ellipse([8, 2, 37, 31], outline=W)
    d.ellipse([12, 6, 33, 27], outline=W)
    d.ellipse([20, 14, 25, 19], fill=W)
    d.line([34, 10, 62, 28], fill=W)
    d.line([34, 13, 62, 31], fill=W)
    d.line([4, 31, 41, 31], fill=W)


@furniture('c', 2, 2, 'CONSOLE')
def f_console(d, im, w, h):
    d.rectangle([2, 4, 61, 63], outline=W)
    d.rectangle([8, 9, 55, 30], outline=W)
    for i, y in enumerate(range(13, 28, 4)):
        d.line([12, y, 12 + 10 + (i * 9) % 30, y], fill=W)
    for x in range(8, 56, 8):
        d.rectangle([x, 38, x + 4, 41], outline=W)
    d.rectangle([8, 48, 24, 58], outline=W)
    d.ellipse([40, 47, 51, 58], outline=W)
    d.line([45, 52, 49, 49], fill=W)


@furniture('d', 1, 1, 'CRATE')
def f_crate(d, im, w, h):
    d.rectangle([2, 6, 29, 31], outline=W)
    d.line([2, 6, 29, 31], fill=W)
    d.line([29, 6, 2, 31], fill=W)
    d.rectangle([4, 8, 27, 29], outline=W)


@furniture('e', 2, 1, 'BUNK')
def f_bunk(d, im, w, h):
    d.rectangle([1, 4, 4, 31], fill=W)
    d.rectangle([59, 10, 62, 31], fill=W)
    d.rectangle([4, 16, 59, 22], outline=W)
    d.ellipse([7, 9, 20, 17], outline=W)
    d.line([22, 15, 58, 15], fill=W)


@furniture('f', 2, 2, 'PUMP')
def f_pump(d, im, w, h):
    d.ellipse([6, 18, 45, 57], outline=W)
    d.ellipse([16, 28, 35, 47], outline=W)
    d.rectangle([44, 30, 61, 40], outline=W)
    d.rectangle([20, 2, 30, 18], outline=W)
    d.rectangle([2, 58, 61, 63], fill=W)
    for a in range(0, 360, 60):
        import math
        x = 26 + 7 * math.cos(math.radians(a))
        y = 38 + 7 * math.sin(math.radians(a))
        d.line([26, 38, x, y], fill=W)


@furniture('g', 1, 2, 'FILE CABINET')
def f_cab(d, im, w, h):
    d.rectangle([3, 6, 28, 63], outline=W)
    for y in (6, 25, 44):
        d.rectangle([5, y + 2, 26, y + 17], outline=W)
        d.rectangle([12, y + 8, 19, y + 10], fill=W)


@furniture('h', 2, 2, 'TOOL RACK')
def f_rack(d, im, w, h):
    d.rectangle([2, 2, 61, 45], outline=W)
    for x in range(6, 60, 6):
        for y in range(6, 44, 6):
            im.putpixel((x, y), W)
    d.line([10, 10, 10, 34], fill=W)          # screwdriver
    d.rectangle([8, 34, 12, 41], fill=W)
    d.line([22, 10, 30, 30], fill=W)          # wrench
    d.ellipse([18, 6, 26, 14], outline=W)
    d.rectangle([38, 10, 54, 16], fill=W)     # hammer
    d.line([46, 16, 46, 40], fill=W)
    d.rectangle([4, 50, 59, 63], outline=W)   # bench
    d.line([4, 54, 59, 54], fill=W)


@furniture('i', 2, 1, 'CHART TABLE')
def f_chart(d, im, w, h):
    d.polygon([(4, 6), (60, 6), (56, 14), (8, 14)], outline=W)
    d.line([14, 9, 30, 9], fill=W)
    d.line([34, 11, 50, 8], fill=W)
    d.line([10, 14, 10, 31], fill=W)
    d.line([54, 14, 54, 31], fill=W)
    d.line([10, 24, 54, 24], fill=W)


@furniture('j', 1, 2, 'DIVE SUIT')
def f_suit(d, im, w, h):
    d.ellipse([6, 2, 25, 21], outline=W)
    d.ellipse([11, 8, 20, 16], outline=W)
    d.rectangle([7, 22, 24, 50], outline=W)
    d.line([7, 24, 2, 44], fill=W)
    d.line([24, 24, 29, 44], fill=W)
    d.line([12, 50, 11, 63], fill=W)
    d.line([19, 50, 20, 63], fill=W)
    d.line([0, 63, 31, 63], fill=W)


# ------------------------------------------------------------ player
def juno(frame):
    """Juno Vasquez, station engineer: helmet with lamp, overalls,
    tool belt. Right-facing, 32x48 canvas, feet on row 47."""
    im, d = canvas(32, 48)
    # pose parameters per frame
    # legs: (hip x, left foot dx, right foot dx, knee bend)
    poses = {
        0: dict(lf=-3, rf=3, arm=0, crouch=0),
        1: dict(lf=-6, rf=5, arm=4, crouch=0),
        2: dict(lf=-2, rf=1, arm=1, crouch=0),
        3: dict(lf=5, rf=-6, arm=-4, crouch=0),
        4: dict(lf=1, rf=-2, arm=-1, crouch=0),
        5: dict(lf=-7, rf=7, arm=8, crouch=4),
        6: dict(lf=-5, rf=6, arm=10, crouch=10),
        7: dict(lf=-8, rf=8, arm=12, crouch=0),
    }
    p = poses[frame]
    c = p['crouch']
    hx = 16
    top = 2 + c
    # helmet + lamp
    d.ellipse([hx - 6, top, hx + 6, top + 12], outline=W)
    d.chord([hx - 6, top, hx + 6, top + 12], 180, 360, fill=W)
    d.rectangle([hx + 5, top + 3, hx + 8, top + 6], fill=W)
    d.line([hx + 9, top + 4, hx + 13, top + 2], fill=W)
    d.line([hx + 9, top + 5, hx + 13, top + 7], fill=W)
    im.putpixel((hx + 3, top + 8), W)            # eye
    # torso (overalls bib)
    ty = top + 13
    d.rectangle([hx - 5, ty, hx + 5, ty + 15], outline=W)
    for yy in range(ty + 8, ty + 11):
        for xx in range(hx - 4, hx + 5, 2):
            im.putpixel((xx + (yy & 1), yy), W)
    d.rectangle([hx - 3, ty + 2, hx + 3, ty + 6], outline=W)
    d.line([hx - 5, ty + 11, hx + 5, ty + 11], fill=W)  # belt
    d.rectangle([hx + 3, ty + 12, hx + 5, ty + 14], fill=W)
    # arms
    if frame == 7:
        d.line([hx - 5, ty + 2, hx - 13, ty - 6], fill=W, width=2)
        d.line([hx + 5, ty + 2, hx + 13, ty - 6], fill=W, width=2)
    elif frame == 6:
        d.line([hx + 5, ty + 3, hx + 14, ty + 8], fill=W, width=2)
        d.line([hx - 5, ty + 3, hx + 2, ty + 9], fill=W, width=2)
    else:
        a = p['arm']
        d.line([hx + 5, ty + 2, hx + 5 + a // 2, ty + 12], fill=W, width=2)
        d.line([hx - 5, ty + 2, hx - 5 - a // 2, ty + 12], fill=W, width=2)
    # legs
    hip = ty + 16
    foot = 47
    knee = hip + (foot - hip) // 2
    for fx in (p['lf'], p['rf']):
        kx = hx + fx // 2
        d.line([hx + (1 if fx > 0 else -1) * 2, hip, kx, knee], fill=W, width=2)
        d.line([kx, knee, hx + fx, foot - 1], fill=W, width=2)
        d.line([hx + fx, foot, hx + fx + 4, foot], fill=W, width=2)
    return im


# ------------------------------------------------------------ robots
def robot(kind, frame):
    im, d = canvas(32, 32)
    if kind == 0:   # sweeper: low plough-fronted crawler
        d.rectangle([4, 14, 25, 25], outline=W)
        d.rectangle([7, 8, 18, 14], outline=W)
        im.putpixel((15, 11), W)
        d.polygon([(26, 12), (31, 26), (26, 26)], outline=W)
        for i, x in enumerate((8, 20)):
            d.ellipse([x - 4, 24, x + 4, 31], outline=W)
            a = (frame * 3 + i) % 4
            dx, dy = [(3, 0), (2, 2), (0, 3), (-2, 2)][a]
            d.line([x - dx, 27 - dy // 1 + 0, x + dx, 27 + dy], fill=W)
    elif kind == 1:  # sentry: periscope turret on a tripod
        d.line([16, 14, 6, 31], fill=W)
        d.line([16, 14, 26, 31], fill=W)
        d.line([16, 14, 16, 31], fill=W)
        d.rectangle([9, 2, 23, 13], outline=W)
        d.rectangle([23, 5, 30, 9], fill=W)
        if frame:
            d.ellipse([13, 5, 19, 10], fill=W)
        else:
            d.ellipse([13, 5, 19, 10], outline=W)
    elif kind == 2:  # hopper: dome on a coil spring
        top = 2 if frame else 9
        d.chord([6, top, 25, top + 18], 180, 360, fill=W)
        d.line([6, top + 9, 25, top + 9], fill=W)
        im.putpixel((12, top + 5), 0)
        im.putpixel((19, top + 5), 0)
        y = top + 10
        while y < 28:
            d.line([10, y, 21, y + 2], fill=W)
            y += 3 if frame else 2
        d.rectangle([8, 28, 23, 31], fill=W)
    else:            # drone: saucer with a rotor and a sensor tail
        r = [(4, 27), (8, 23), (12, 19)][frame % 3] if False else None
        if frame:
            d.line([4, 3, 27, 3], fill=W)
        else:
            d.line([10, 1, 21, 5], fill=W)
            d.line([10, 5, 21, 1], fill=W)
        d.line([16, 3, 16, 9], fill=W)
        d.ellipse([3, 9, 28, 21], outline=W)
        d.line([3, 15, 28, 15], fill=W)
        for x in range(7, 26, 5):
            im.putpixel((x, 18), W)
        d.line([16, 21, 16, 27], fill=W)
        d.ellipse([13, 26, 19, 31], outline=W)
    return im


# ------------------------------------------------------------ font
# 5x7 glyphs on an 8x8 cell, original design. Rows are strings, '#'=on.
FONT = {
 ' ': [],
 'A': [" ### ", "#   #", "#   #", "#####", "#   #", "#   #", "#   #"],
 'B': ["#### ", "#   #", "#### ", "#   #", "#   #", "#   #", "#### "],
 'C': [" ####", "#    ", "#    ", "#    ", "#    ", "#    ", " ####"],
 'D': ["#### ", "#   #", "#   #", "#   #", "#   #", "#   #", "#### "],
 'E': ["#####", "#    ", "#    ", "#### ", "#    ", "#    ", "#####"],
 'F': ["#####", "#    ", "#    ", "#### ", "#    ", "#    ", "#    "],
 'G': [" ####", "#    ", "#    ", "#  ##", "#   #", "#   #", " ### "],
 'H': ["#   #", "#   #", "#   #", "#####", "#   #", "#   #", "#   #"],
 'I': ["#####", "  #  ", "  #  ", "  #  ", "  #  ", "  #  ", "#####"],
 'J': ["  ###", "    #", "    #", "    #", "    #", "#   #", " ### "],
 'K': ["#   #", "#  # ", "# #  ", "##   ", "# #  ", "#  # ", "#   #"],
 'L': ["#    ", "#    ", "#    ", "#    ", "#    ", "#    ", "#####"],
 'M': ["#   #", "## ##", "# # #", "#   #", "#   #", "#   #", "#   #"],
 'N': ["#   #", "##  #", "# # #", "#  ##", "#   #", "#   #", "#   #"],
 'O': [" ### ", "#   #", "#   #", "#   #", "#   #", "#   #", " ### "],
 'P': ["#### ", "#   #", "#   #", "#### ", "#    ", "#    ", "#    "],
 'Q': [" ### ", "#   #", "#   #", "#   #", "# # #", "#  # ", " ## #"],
 'R': ["#### ", "#   #", "#   #", "#### ", "# #  ", "#  # ", "#   #"],
 'S': [" ####", "#    ", "#    ", " ### ", "    #", "    #", "#### "],
 'T': ["#####", "  #  ", "  #  ", "  #  ", "  #  ", "  #  ", "  #  "],
 'U': ["#   #", "#   #", "#   #", "#   #", "#   #", "#   #", " ### "],
 'V': ["#   #", "#   #", "#   #", "#   #", " # # ", " # # ", "  #  "],
 'W': ["#   #", "#   #", "#   #", "# # #", "# # #", "## ##", "#   #"],
 'X': ["#   #", " # # ", "  #  ", "  #  ", "  #  ", " # # ", "#   #"],
 'Y': ["#   #", " # # ", "  #  ", "  #  ", "  #  ", "  #  ", "  #  "],
 'Z': ["#####", "    #", "   # ", "  #  ", " #   ", "#    ", "#####"],
 '0': [" ### ", "#  ##", "# # #", "# # #", "# # #", "##  #", " ### "],
 '1': ["  #  ", " ##  ", "  #  ", "  #  ", "  #  ", "  #  ", " ### "],
 '2': [" ### ", "#   #", "    #", "   # ", "  #  ", " #   ", "#####"],
 '3': ["#### ", "    #", "    #", " ### ", "    #", "    #", "#### "],
 '4': ["   # ", "  ## ", " # # ", "#  # ", "#####", "   # ", "   # "],
 '5': ["#####", "#    ", "#### ", "    #", "    #", "#   #", " ### "],
 '6': [" ### ", "#    ", "#    ", "#### ", "#   #", "#   #", " ### "],
 '7': ["#####", "    #", "   # ", "  #  ", "  #  ", "  #  ", "  #  "],
 '8': [" ### ", "#   #", "#   #", " ### ", "#   #", "#   #", " ### "],
 '9': [" ### ", "#   #", "#   #", " ####", "    #", "    #", " ### "],
 '.': ["     ", "     ", "     ", "     ", "     ", " ##  ", " ##  "],
 ',': ["     ", "     ", "     ", "     ", " ##  ", "  #  ", " #   "],
 ':': ["     ", " ##  ", " ##  ", "     ", " ##  ", " ##  ", "     "],
 '-': ["     ", "     ", "     ", "#####", "     ", "     ", "     "],
 '!': ["  #  ", "  #  ", "  #  ", "  #  ", "  #  ", "     ", "  #  "],
 '?': [" ### ", "#   #", "    #", "  ## ", "  #  ", "     ", "  #  "],
 '/': ["    #", "    #", "   # ", "  #  ", " #   ", "#    ", "#    "],
 "'": ["  #  ", "  #  ", " #   ", "     ", "     ", "     ", "     "],
 '(': ["   # ", "  #  ", " #   ", " #   ", " #   ", "  #  ", "   # "],
 ')': [" #   ", "  #  ", "   # ", "   # ", "   # ", "  #  ", " #   "],
 '+': ["     ", "  #  ", "  #  ", "#####", "  #  ", "  #  ", "     "],
 '=': ["     ", "     ", "#####", "     ", "#####", "     ", "     "],
 '>': [" #   ", "  #  ", "   # ", "    #", "   # ", "  #  ", " #   "],
 '<': ["   # ", "  #  ", " #   ", "#    ", " #   ", "  #  ", "   # "],
 '#': [" # # ", "#####", " # # ", " # # ", "#####", " # # ", "     "],
 '*': ["     ", "# # #", " ### ", "#####", " ### ", "# # #", "     "],
 '[': [" ### ", " #   ", " #   ", " #   ", " #   ", " #   ", " ### "],
 ']': [" ### ", "   # ", "   # ", "   # ", "   # ", "   # ", " ### "],
 '%': ["##  #", "## # ", "   # ", "  #  ", " #   ", " # ##", "#  ##"],
 '^': ["  #  ", " ### ", "# # #", "  #  ", "  #  ", "  #  ", "  #  "],  # up arrow
 '_': ["  #  ", "  #  ", "  #  ", "  #  ", "# # #", " ### ", "  #  "],  # down arrow
}


def font_words():
    out = []
    for code in range(32, 96):
        g = FONT.get(chr(code), FONT['?'] if chr(code) not in FONT else [])
        rows = [0] * 8
        for y, r in enumerate(g):
            v = 0
            for x, ch in enumerate(r):
                if ch == '#':
                    v |= 0x40 >> x   # one blank column on the left
            rows[y] = v
        for i in range(0, 8, 2):
            out.append((rows[i] << 8) | rows[i + 1])
    return out


def emit(f, name, ws, per_line=8):
    f.write('unsigned %s[%d] = {\n' % (name, len(ws)))
    for i in range(0, len(ws), per_line):
        f.write('\t' + ', '.join('0x%04X' % w for w in ws[i:i + per_line]) + ',\n')
    f.write('};\n\n')


def main():
    out = sys.argv[1]
    nt = max(TILES) + 1
    tw = []
    for i in range(nt):
        tw += words(TILES.get(i, Image.new('1', (32, 32), 0)))
    pw = []
    for fr in range(8):
        pw += words(juno(fr))
    rw = []
    for k in range(4):
        for fr in range(2):
            rw += words(robot(k, fr))
    with open(out, 'w') as f:
        f.write('/* art.c - generated by gen_art.py; do not edit.\n'
                ' * Original art for Lifts and Robots: tiles, furniture,\n'
                ' * Juno, the maintenance robots and an 8x8 font. */\n')
        f.write('#include "lr.h"\n\n')
        f.write('int ntiles = %d;\n\n' % nt)
        emit(f, 'tiles', tw)
        emit(f, 'plspr', pw)
        emit(f, 'rbspr', rw)
        emit(f, 'font', font_words())
        # furniture table: letter, width, height, first tile
        f.write('char furnch[] = "%s";\n' % ''.join(x[0] for x in FURN))
        f.write('int furnw[] = {%s};\n' % ', '.join(str(x[1]) for x in FURN))
        f.write('int furnh[] = {%s};\n' % ', '.join(str(x[2]) for x in FURN))
        f.write('int furnt[] = {%s};\n' % ', '.join(str(x[3]) for x in FURN))
        f.write('char *furnname[] = {%s};\n' % ', '.join('"%s"' % x[4] for x in FURN))
    if len(sys.argv) > 2:
        sheet = Image.new('1', (32 * 16 + 40, 32 * 4 + 48 + 40 + 40), 0)
        for i in range(nt):
            if i in TILES:
                sheet.paste(TILES[i], ((i % 16) * 32, (i // 16) * 32))
        for fr in range(8):
            sheet.paste(juno(fr), (fr * 36, 32 * 4))
        for k in range(4):
            for fr in range(2):
                sheet.paste(robot(k, fr), (300 + (k * 2 + fr) * 34, 32 * 4))
        sheet.convert('L').resize((sheet.size[0] * 2, sheet.size[1] * 2)).save(sys.argv[2])
    print('tiles', nt, 'furniture', len(FURN), 'words', len(tw) + len(pw) + len(rw))


main()
