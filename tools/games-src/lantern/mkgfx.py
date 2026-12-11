#!/usr/bin/env python3
"""Generate gfx.c / gfx.h for Lantern Line (original art).

Sprites are drawn here as 16x16 ASCII pictures and doubled to 32x32.
  '#' = lit pixel (white on screen), ':' = half-lit (checker dither),
  '.' = transparent.
The mask (pixels the sprite covers) is the lit area grown by one pixel,
which gives every sprite a black outline over the rock.
Tiles are 32x32 and made procedurally. Output is in SCREEN bits
(1 = black), the C900 hi-res polarity, so the game copies bytes as is.

usage: mkgfx.py OUTDIR [--png PREVIEW.png]
"""
import random, sys, os

def sp(rows):
    rows = [r.ljust(16, '.') for r in rows]
    rows = (['.' * 16] * (16 - len(rows))) + rows   # bottom-align
    assert len(rows) == 16 and all(len(r) == 16 for r in rows), rows
    return rows

S = {}
S['walk_a'] = sp([
"......####......",
".....######.##..",
".....#########..",
"......#.###.....",
"......####......",
".....######.....",
"....########....",
"....#.####.#....",
"....#.####.#....",
"......####......",
"......#::#......",
"......#..#......",
".....##...#.....",
".....#....##....",
"....##.....#....",
"....###...###...",
])
S['walk_b'] = sp([
"......####......",
".....######.##..",
".....#########..",
"......#.###.....",
"......####......",
".....######.....",
"....#######.....",
"....#.####......",
".....#####......",
"......####......",
"......#::#......",
"......####......",
".......##.......",
".......##.......",
".......##.......",
"......####......",
])
S['hang'] = sp([
".......##.......",
"......#..#......",
".....#.##.#.....",
".....#####.#....",
".....#.#####....",
"......####......",
"......#.##......",
"......####......",
".....######.....",
".....######.....",
"......#::#......",
"......####......",
"......#..#......",
"......#..#......",
"......#..#......",
".....##..##.....",
])
S['swing'] = sp([
"......####......",
".....######.##..",
".....#########..",
"......#.###.....",
"......####...###",
".....#########:#",
"....#######..###",
"....#.####......",
"....#.####......",
"......####......",
"......#::#......",
"......#..#......",
".....##...#.....",
".....#....##....",
"....##.....#....",
"....###...###...",
])
S['dead'] = sp([
"................",
"................",
"..#..#..........",
"...##...........",
"..#..#..........",
"................",
"..........##....",
".##......####...",
"####.##########.",
"#####:::####.##.",
".##..##.###..#..",
])
S['crew_a'] = sp([
"..........#.....",
"......###.#.....",
".....#####.#....",
".....#.#.#.#....",
"......###..#....",
"......####.#....",
".....######.....",
"....#.####......",
"....#.####......",
"......#::#......",
"....######......",
"...#######......",
"...##...###.....",
])
S['crew_b'] = sp([
"......###.......",
".....#####......",
".....#.#.#......",
"......###.......",
"......####......",
".....######.....",
"....#.####.#....",
"....#.####.#....",
"......#::#......",
"....######......",
"...#######......",
"...##...###.....",
])
S['crewhang'] = sp([
".......##.......",
"......#..#......",
"......###.......",
".....#####......",
".....#.#.#......",
"......###.......",
"......####......",
".....######.....",
".....#.##.#.....",
"......#::#......",
"......####......",
"......#..#......",
"......#..#......",
".....##..##.....",
])
S['bat_a'] = sp([
".#............#.",
".##..........##.",
".###...##...###.",
".####.####.####.",
"..############..",
"...##.#..#.##...",
".......##.......",
"................",
"................",
"................",
"................",
])
S['bat_b'] = sp([
".......##.......",
"......####......",
"..####.##.####..",
".#############:.",
".###...##...###.",
".##..........##.",
".#............#.",
"................",
"................",
"................",
"................",
])
S['crik_a'] = sp([
"........#....#..",
".........#..#...",
"....#######.....",
"..#####::###....",
".#.#.#.#...##...",
"#..#..#..#..#...",
])
S['crik_b'] = sp([
".........#...#..",
"........#...#...",
"....#######.....",
"..#####::###....",
"..#.#..#..##....",
".#..#..#.#.#....",
"#...#...#...#...",
])
S['stal'] = sp([
"################",
".######::######.",
"..###::::::###..",
"..###::::::##...",
"...##::::::##...",
"...##:::::##....",
"....#:::::#.....",
"....##::::#.....",
".....#:::#......",
".....##::#......",
"......#:#.......",
"......##........",
"......##........",
".......#........",
".......#........",
"................",
])
S['steam_a'] = sp([
"..#.....#....#..",
".#.....#....#...",
".#......#....#..",
"..#......#....#.",
"...#....#....#..",
"..#....#....#...",
".#.....#.....#..",
".#......#.....#.",
"..#......#...#..",
"...#....#...#...",
"..#....#.....#..",
".#......#.....#.",
"..#......#...#..",
"...#....#...#...",
"..#....#....#...",
".#.....#.....#..",
])
S['steam_b'] = sp([
"...#....#....#..",
"..#......#....#.",
"..#.....#....#..",
".#.....#....#...",
".#......#....#..",
"..#......#....#.",
"...#....#....#..",
"..#....#....#...",
".#.....#.....#..",
".#......#.....#.",
"..#......#...#..",
"...#....#...#...",
"..#....#.....#..",
".#......#.....#.",
"..#......#...#..",
"...#....#...#...",
])
S['piton'] = sp([
".......#........",
"......###.......",
".......#........",
".......#........",
"................",
"................",
"................",
"................",
"................",
"................",
"................",
"................",
"................",
"................",
"................",
"................",
])
S['lantern'] = sp([
".......##.......",
"......#..#......",
".......##.......",
"......####......",
".....#....#.....",
"....#.####.#....",
"....#.####.#....",
"....#.#::#.#....",
"....#.####.#....",
".....######.....",
"......####......",
"................",
"................",
"................",
"................",
"................",
])
S['ore'] = sp([
"......###.......",
"....##:###......",
"...#::#::##.....",
"...##::###:#....",
"....#######.....",
])
S['crate'] = sp([
"..############..",
"..#..........#..",
"..#.###......#..",
"..#.#..#.....#..",
"..#.###...#..#..",
"..#.#....###.#..",
"..#.#.....#..#..",
"..#.......#..#..",
"..############..",
])
S['splash'] = sp([
"..#....#....#...",
"...#...#...#....",
"#...#..#..#...#.",
".#...........#..",
"..##.#####.##...",
])

SHORT = {'walk_a': 'WALKA', 'walk_b': 'WALKB', 'hang': 'HANG', 'swing': 'SWING', 'dead': 'DEAD', 'crew_a': 'CREWA', 'crew_b': 'CREWB', 'crewhang': 'CRHNG', 'bat_a': 'BATA', 'bat_b': 'BATB', 'crik_a': 'CRIKA', 'crik_b': 'CRIKB', 'stal': 'STAL', 'steam_a': 'STMA', 'steam_b': 'STMB', 'piton': 'PITON', 'lantern': 'LANTN', 'ore': 'ORE', 'crate': 'CRATE', 'splash': 'SPLSH'}
# sprite macros are S + R (as drawn) or L (mirrored) + a short name, so
# every name is unique in its first 7 characters

ORDER = ['walk_a', 'walk_b', 'hang', 'swing', 'dead', 'crew_a', 'crew_b',
         'crewhang', 'bat_a', 'bat_b', 'crik_a', 'crik_b', 'stal',
         'steam_a', 'steam_b', 'piton', 'lantern', 'ore', 'crate', 'splash']
MIRROR = ['walk_a', 'walk_b', 'swing', 'dead', 'crew_a', 'crew_b',
          'crik_a', 'crik_b']

def expand(rows):
    """16x16 ASCII -> 32x32 lit and mask bit grids"""
    lit = [[0] * 32 for _ in range(32)]
    for y, r in enumerate(rows):
        for x, c in enumerate(r):
            for dy in (0, 1):
                for dx in (0, 1):
                    X, Y = 2 * x + dx, 2 * y + dy
                    if c == '#':
                        lit[Y][X] = 1
                    elif c == ':':
                        lit[Y][X] = (X + Y) & 1
                    elif c != '.':
                        raise ValueError(c)
    cover = [[1 if rows[y // 2][x // 2] != '.' else 0 for x in range(32)]
             for y in range(32)]
    mask = [[0] * 32 for _ in range(32)]
    for y in range(32):
        for x in range(32):
            if any(cover[yy][xx] for yy in range(max(0, y - 1), min(32, y + 2))
                   for xx in range(max(0, x - 1), min(32, x + 2))):
                mask[y][x] = 1
    return lit, mask

def bits_to_bytes(row):
    out = []
    for b in range(4):
        v = 0
        for i in range(8):
            v = (v << 1) | row[b * 8 + i]
        out.append(v)
    return out

# ------------------------------------------------------------- tiles
R = random.Random(1984)

def tile_rock(seed):
    r = random.Random(seed)
    pts = [(r.randrange(32), r.randrange(32)) for _ in range(5)]
    def near(x, y):
        best = []
        for (px, py) in pts:
            for ox in (-32, 0, 32):
                for oy in (-32, 0, 32):
                    best.append((x - px - ox) ** 2 + (y - py - oy) ** 2)
        best.sort()
        return best[0], best[1]
    g = [[1] * 32 for _ in range(32)]           # black
    for y in range(32):
        for x in range(32):
            a, b = near(x, y)
            d = b ** 0.5 - a ** 0.5
            if d < 0.9 and (x + y) % 2 == 0:   # dotted cell border
                g[y][x] = 0
            elif 1.6 < d < 2.2 and (x * 3 + y) % 5 == 0:  # faint bevel
                g[y][x] = 0
            elif r.random() < 0.015:
                g[y][x] = 0
    return g

def tile_soft(seed):
    r = random.Random(seed)
    g = [[1] * 32 for _ in range(32)]
    for y in range(32):
        for x in range(32):
            if (x + 2 * y) % 4 == 0 and r.random() < 0.9:
                g[y][x] = 0
            if r.random() < 0.08:
                g[y][x] = 0
    # cracks
    for _ in range(3):
        x, y = r.randrange(32), 0
        while y < 32:
            for dx in (0, 1):
                if 0 <= x + dx < 32:
                    g[y][x + dx] = 1
            y += 1
            x += r.choice((-1, 0, 1))
    for y in (0, 31):
        for x in range(32):
            g[y][x] = 0 if x % 2 == 0 else 1
    return g

def tile_ledge():
    g = [[1] * 32 for _ in range(32)]
    for y in range(0, 14):
        for x in range(32):
            edge = y in (0, 13) or x in (0, 31)
            grain = (y in (4, 9)) and (x + 3 * y) % 7 < 4
            nail = (y in (2, 11)) and x in (3, 4, 27, 28)
            if edge or grain or nail:
                g[y][x] = 0
    for x in range(1, 31, 5):                  # hairline cracks
        for y in range(1, 13):
            if (x * 7 + y * 3) % 11 == 0:
                g[y][x] = 0
    # supporting struts
    for y in range(14, 26):
        for x in (6, 7, 24, 25):
            if y < 14 + (12 - abs(x - 16) // 2):
                g[y][x] = 0 if (y % 3) else 1
    return g

def tile_vent():
    g = [[1] * 32 for _ in range(32)]
    for y in range(32):
        for x in range(32):
            if y in (0, 1) or x in (0, 31):
                g[y][x] = 0
            elif y % 6 in (3, 4) and 3 < x < 28:
                g[y][x] = 0
    return g

def tile_empty():
    return [[1] * 32 for _ in range(32)]

TILES = [('empty', tile_empty()),
         ('rock0', tile_rock(1)), ('rock1', tile_rock(2)),
         ('rock2', tile_rock(3)), ('rock3', tile_rock(4)),
         ('soft0', tile_soft(5)), ('soft1', tile_soft(6)),
         ('ledge', tile_ledge()), ('vent', tile_vent())]

def main():
    out = sys.argv[1] if len(sys.argv) > 1 else '.'
    png = None
    if '--png' in sys.argv:
        png = sys.argv[sys.argv.index('--png') + 1]
    sprites = []
    for name in ORDER:
        sprites.append(('R' + SHORT[name], expand(S[name])))
    for name in MIRROR:
        lit, mask = expand(S[name])
        sprites.append(('L' + SHORT[name],
                        ([r[::-1] for r in lit], [r[::-1] for r in mask])))
    h = ['/* gfx.h - generated by mkgfx.py; do not edit */',
         '#define NTILE %d' % len(TILES),
         '#define NSPR %d' % len(sprites)]
    for i, (n, _) in enumerate(TILES):
        h.append('#define T_%s %d' % (n.upper(), i))
    for i, (n, _) in enumerate(sprites):
        h.append('#define S%s %d' % (n, i))
    h.append('extern char g_tile[];  /* NTILE x 128: 32 rows x 4 bytes */')
    h.append('extern char g_spr[];   /* NSPR x 256: 32 rows x (4 mask, 4 lit) */')
    open(os.path.join(out, 'gfx.h'), 'w').write('\n'.join(h) + '\n')
    c = ['/* gfx.c - generated by mkgfx.py from original art; do not edit */',
         '#include "gfx.h"', '', 'char g_tile[NTILE * 128] = {']
    for n, g in TILES:
        c.append('/* %s */' % n)
        for row in g:
            c.append('\t' + ','.join('0x%02x' % v for v in bits_to_bytes(row)) + ',')
    c.append('};')
    c.append('')
    c.append('char g_spr[NSPR * 256] = {')
    for n, (lit, mask) in sprites:
        c.append('/* %s */' % n)
        for y in range(32):
            c.append('\t' + ','.join('0x%02x' % v for v in
                     bits_to_bytes(mask[y]) + bits_to_bytes(lit[y])) + ',')
    c.append('};')
    open(os.path.join(out, 'gfx.c'), 'w').write('\n'.join(c) + '\n')
    if png:
        from PIL import Image
        W = 40 * max(len(TILES), 12)
        im = Image.new('L', (W, 120), 128)
        for i, (n, g) in enumerate(TILES):
            for y in range(32):
                for x in range(32):
                    im.putpixel((i * 40 + x, y), 0 if g[y][x] else 255)
        for i, (n, (lit, mask)) in enumerate(sprites):
            bx, by = (i % 30) * 34, 40 + (i // 30) * 40
            for y in range(32):
                for x in range(32):
                    if mask[y][x] and bx + x < W:
                        im.putpixel((bx + x, by + y), 255 if lit[y][x] else 0)
        im = im.resize((im.width * 2, im.height * 2), Image.NEAREST)
        im.save(png)

if __name__ == '__main__':
    main()
