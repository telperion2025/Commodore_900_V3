#!/usr/bin/env python3
"""Generate world.c for Lifts and Robots: the 32 rooms of Meridian Deep,
the reactor core and the eight circuit boards, and check them.

The room layouts are generated from a fixed seed under constraints and
then verified: every floor in a room is reachable from its doors (walk,
jump gaps of up to two tiles, drop through gaps, ride platform lifts),
the doors reach each other, nothing sits on water or over a lift, and
vault furniture is reachable only once its bulkhead opens. The station
graph is checked too: with boards 1..r solved, exactly the rooms of
regions 0..r are reachable, so hidden tiles can be placed solvably.

usage: gen_world.py OUT.c [--map MAP.txt]
"""
import random
import sys

SEED = 900

# name, gap, level, left door?, right door?, vault board
ROOMS = [
    ("AIRLOCK ANTECHAMBER", 0, 0, 1, 1, 0),
    ("CREW GALLEY",         0, 1, 1, 1, 0),
    ("BUNK DECK",           0, 2, 1, 1, 0),
    ("DIVING LOCKER",       0, 3, 1, 0, 0),
    ("RADIO ROOM",          1, 0, 1, 1, 0),
    ("SURVEY OFFICE",       1, 1, 1, 1, 0),
    ("BALLAST CONTROL",     1, 2, 1, 1, 0),
    ("SEAWATER INTAKE",     1, 3, 0, 1, 0),
    ("KELP GARDEN",         1, 4, 1, 1, 0),
    ("TURBINE GALLERY",     2, 0, 1, 1, 0),
    ("CABLE STORE",         2, 1, 1, 1, 0),
    ("MACHINE SHOP",        2, 2, 1, 1, 0),
    ("DESALINATION PLANT",  2, 3, 1, 1, 0),
    ("SILT TRAP",           2, 4, 1, 0, 0),
    ("OBSERVATION DOME",    3, 0, 1, 1, 0),
    ("RECORDS VAULT",       3, 1, 1, 1, 0),
    ("INFIRMARY",           3, 2, 1, 1, 0),
    ("BATTERY ROOM",        3, 3, 1, 1, 0),
    ("MOORING WINCH",       4, 0, 1, 1, 0),
    ("PRESSURE LAB",        4, 1, 1, 1, 0),
    ("HYDROPHONE ROOM",     4, 2, 1, 1, 6),
    ("HEAT EXCHANGER",      4, 3, 1, 1, 0),
    ("SPILLWAY",            4, 4, 0, 1, 0),
    ("BEACON LOFT",         5, 0, 1, 1, 0),
    ("CHART ROOM",          5, 1, 1, 1, 7),
    ("REPAIR BAY",          5, 2, 1, 1, 0),
    ("COOLANT PUMPS",       5, 3, 1, 1, 0),
    ("DRAIN SUMP",          5, 4, 1, 1, 0),
    ("SIGNAL TOWER",        6, 0, 1, 1, 0),
    ("WEATHER DESK",        6, 1, 1, 1, 0),
    ("GENERATOR HALL",      6, 2, 1, 1, 8),
    ("OUTFALL GATE",        6, 3, 1, 0, 0),
]
CORE = ("REACTOR CORE", 3, 4)
# right-door bulkheads per gap (crossing into the next shaft)
GAP_BULK = {0: 0, 1: 1, 2: 2, 3: 3, 4: 4, 5: 5, 6: 0}

FURN = "abcdefghij"          # must match gen_art.py order
FW = dict(a=1, b=2, c=2, d=1, e=2, f=2, g=1, h=2, i=2, j=1)
FH = dict(a=2, b=1, c=2, d=1, e=1, f=2, g=2, h=2, i=1, j=2)

SOLID = set('=L') | set('12345678')


# ---------------------------------------------------------------- rooms
def lifts_of(fl):
    out = []
    for c in range(31):
        ss = [s for s in range(4) if fl[s][c] == 'L' and fl[s][c + 1] == 'L'
              and (c == 0 or fl[s][c - 1] != 'L')]
        if ss:
            out.append((c, ss[0], ss[-1]))
    return out


def reach(fl, starts, vault_open, vault):
    """BFS over standing cells (storey, col)."""
    lifts = lifts_of(fl)
    liftat = {}
    for (c, t, b) in lifts:
        for s in range(t, b + 1):
            for cc in (c, c + 1):
                liftat[(s, cc)] = [(s2, cc) for s2 in range(t, b + 1)]

    def solid(s, c):
        if c < 0 or c > 31:
            return False
        ch = fl[s][c]
        if ch in '12345678' and not vault_open:
            return False   # sealed: the bulkhead fills the storey here
        return ch in SOLID

    def passable_air(s, c):
        ch = fl[s][c]
        return not (ch in '12345678' and not vault_open)

    seen = set()
    todo = [x for x in starts if solid(*x)]
    seen.update(todo)
    while todo:
        s, c = todo.pop()
        nb = []
        for d in (-1, 1):
            if solid(s, c + d):
                nb.append((s, c + d))
            # jumps over gaps of 1-2 tiles
            for k in (2, 3):
                mids = [c + d * m for m in range(1, k)]
                if all(0 < m < 31 and fl[s][m] in ' ~' for m in mids) and solid(s, c + d * k):
                    nb.append((s, c + d * k))
            # walk off a ledge and drop
            g = c + d
            if 0 < g < 31 and fl[s][g] == ' ':
                s2 = s + 1
                while s2 < 4:
                    ch = fl[s2][g]
                    if ch == '~':
                        break
                    if ch in SOLID:
                        if solid(s2, g):
                            nb.append((s2, g))
                        break
                    s2 += 1
        for x in liftat.get((s, c), []):
            nb.append(x)
        for x in nb:
            if x not in seen:
                seen.add(x)
                todo.append(x)
    return seen


def gen_floors(rng, dl, dr, vault, region):
    for attempt in range(5000):
        fl = [['='] * 32 for _ in range(4)]
        nl = rng.choice([1, 2, 2, 2, 3])
        lifts = []
        for _ in range(nl):
            for _try in range(40):
                c = rng.randint(4, 26)
                t = rng.randint(0, 2)
                b = rng.randint(t + 1, 3)
                if all(abs(c - c2) >= 4 for (c2, _, _) in lifts):
                    lifts.append((c, t, b))
                    break
        for (c, t, b) in lifts:
            for s in range(t, b + 1):
                fl[s][c] = fl[s][c + 1] = 'L'
        busy = [set() for _ in range(4)]
        for (c, t, b) in lifts:
            for s in range(4):
                busy[s].update(range(c - 1, c + 3))
        for s in range(4):
            ng = rng.choice([0, 1, 1, 2, 2, 3]) if s < 3 else rng.choice([0, 1, 1, 2])
            for _ in range(ng):
                w = rng.choice([1, 2, 2, 3, 4]) if s < 3 else rng.choice([1, 2])
                for _try in range(30):
                    c = rng.randint(4, 27 - w)
                    if not any(x in busy[s] for x in range(c - 1, c + w + 1)):
                        for x in range(c, c + w):
                            fl[s][x] = ' ' if s < 3 else '~'
                        busy[s].update(range(c - 1, c + w + 1))
                        break
        vcol = vs = None
        if vault:
            vs = rng.choice([s for s in range(4) if s != dr])
            vcol = rng.randint(22, 25)
            ok = all(fl[vs][x] == '=' for x in range(vcol, 31))
            ok = ok and not any(c + 1 >= vcol and t <= vs <= b for (c, t, b) in lifts)
            if vs > 0:
                ok = ok and all(fl[vs - 1][x] != ' ' for x in range(vcol, 31))
            if not ok:
                continue
            fl[vs][vcol] = str(vault)
        rows = [''.join(r) for r in fl]
        starts = []
        if dl is not None:
            if any(rows[dl][x] not in '=' for x in range(0, 3)):
                continue
            starts.append((dl, 1))
        if dr is not None:
            if any(rows[dr][x] not in '=' for x in range(29, 32)):
                continue
            starts.append((dr, 30))
        ok = True
        for st in starts:
            got = reach(rows, [st], False, vault)
            if any(o not in got for o in starts):
                ok = False
        if not ok:
            continue
        sealed = reach(rows, starts, False, vault)
        opened = reach(rows, starts, True, vault)
        allsolid = {(s, c) for s in range(4) for c in range(32) if rows[s][c] in SOLID}
        if vault:
            behind = {(vs, c) for c in range(vcol + 1, 32)}
            if behind & sealed:
                continue
            if allsolid - opened:
                continue
            if (allsolid - behind - {(vs, vcol)}) - sealed:
                continue
        else:
            if allsolid - sealed:
                continue
        return rows, lifts, sealed, (vs, vcol)
    raise SystemExit('could not generate a room')


def place_furniture(rng, rows, reachable, vinfo, n):
    vs, vcol = vinfo
    occ = [set() for _ in range(4)]
    out = []
    want_vault = 2 if vcol is not None else 0
    tries = 0
    while len(out) < n + want_vault and tries < 4000:
        tries += 1
        letter = rng.choice(FURN)
        w = FW[letter]
        if want_vault and sum(1 for o in out if o[4]) < want_vault:
            s = vs
            c = rng.randint(vcol + 1, 30 - w)
            vflag = 1
        else:
            s = rng.randint(0, 3)
            c = rng.randint(3, 28 - w)
            vflag = 0
        cells = range(c, c + w)
        if any(rows[s][x] != '=' for x in cells):
            continue
        if any(x in occ[s] for x in range(c - 1, c + w + 1)):
            continue
        if not vflag and not all((s, x) in reachable for x in cells):
            continue
        if not vflag and vcol is not None and s == vs and c > vcol:
            continue
        occ[s].update(cells)
        out.append((letter, s, c, w, vflag))
    return out, occ


def runs(row, lo=1, hi=30):
    out, start = [], None
    for c in range(lo, hi + 1):
        if row[c] == '=':
            if start is None:
                start = c
        else:
            if start is not None:
                out.append((start, c - 1))
            start = None
    if start is not None:
        out.append((start, hi))
    return out


def place_robots(rng, rows, region, dl, dr, vinfo, furn):
    n = rng.choice([1, 2, 2, 3]) if region < 3 else rng.choice([2, 2, 3, 3])
    kinds = 'st' if region == 0 else ('sth' if region < 3 else 'sthd')
    out = []
    used = set()
    vs, vcol = vinfo
    for _ in range(n * 10):
        if len(out) >= n:
            break
        s = rng.randint(0, 3)
        if s in used:
            continue
        lo = 5 if s == dl else 2
        hi = 26 if s == dr else 29
        if vcol is not None and s == vs:
            hi = min(hi, vcol - 2)
        cand = [(a, b) for (a, b) in runs(rows[s], lo, hi) if b - a >= 6]
        if not cand:
            continue
        a, b = rng.choice(cand)
        k = rng.choice(kinds)
        out.append((k, s, a, b))
        used.add(s)
    return out


def place_deco(rng, rows, lifts):
    out = []
    lcols = set()
    for (c, t, b) in lifts:
        lcols.update((c, c + 1))
    for s in range(4):
        cols = list(range(2, 30))
        rng.shuffle(cols)
        k = 0
        taken = set()
        for c in cols:
            if k >= 3:
                break
            if c in lcols or any(x in taken for x in (c - 1, c, c + 1)):
                continue
            out.append((rng.choice('pvglcpvh'), s, c))
            taken.add(c)
            k += 1
    return out


def gen_core():
    rows = ["=" + " " * 30 + "=" for _ in range(3)] + ["=" * 32]
    return rows


# ---------------------------------------------------------------- boards
# Each board: 4x4, power enters on the left at row rin and leaves on the
# right at row rout. Cells: '.' free, '#' burnt, or a fixed tile.
# path: the designed route (cells in order); fixed: path cells that are
# pre-placed; extra: substitute a tee for some path tiles.
N, E, S, W = 1, 2, 4, 8
BASE = {'S': N | S, 'C': N | E, 'T': N | E | S, 'X': 15}


def rot(m, r):
    for _ in range(r):
        m = ((m << 1) | (m >> 3)) & 15
    return m


BOARDS = [
    # rin, rout, path, burnt, fixed indexes, tee indexes
    (1, 1, [(1, 0), (1, 1), (1, 2), (1, 3)], [(0, 1), (2, 2)], [0, 3], []),
    (0, 2, [(0, 0), (0, 1), (1, 1), (2, 1), (2, 2), (2, 3)], [(1, 2)], [0], []),
    (3, 0, [(3, 0), (3, 1), (2, 1), (1, 1), (1, 2), (0, 2), (0, 3)], [(2, 2), (3, 3)], [6], [3]),
    (2, 2, [(2, 0), (1, 0), (0, 0), (0, 1), (0, 2), (1, 2), (2, 2), (2, 3)], [(1, 1), (3, 1)], [0, 7], []),
    (1, 3, [(1, 0), (2, 0), (3, 0), (3, 1), (2, 1), (2, 2), (3, 2), (3, 3)], [(1, 2), (0, 1)], [2], [4]),
    (0, 0, [(0, 0), (1, 0), (2, 0), (2, 1), (1, 1), (1, 2), (0, 2), (0, 3)], [(3, 2), (0, 1)], [], [3]),
    (3, 1, [(3, 0), (2, 0), (1, 0), (1, 1), (2, 1), (3, 1), (3, 2), (2, 2), (1, 2), (1, 3)], [(0, 2)], [5], [8]),
    (2, 0, [(2, 0), (3, 0), (3, 1), (2, 1), (1, 1), (0, 1), (0, 2), (1, 2), (1, 3), (0, 3)], [(2, 3), (3, 3)], [0, 9], [4, 6]),
]


def dirto(a, b):
    (r1, c1), (r2, c2) = a, b
    if r2 == r1 - 1:
        return N
    if r2 == r1 + 1:
        return S
    if c2 == c1 + 1:
        return E
    return W


OPP = {N: S, S: N, E: W, W: E}


def board_tiles(b):
    rin, rout, path, burnt, fixed, tees = b
    assert path[0] == (rin, 0) and path[-1] == (rout, 3), b
    masks = []
    for i, cell in enumerate(path):
        m = 0
        m |= W if i == 0 else OPP[dirto(path[i - 1], cell)]
        m |= E if i == len(path) - 1 else dirto(cell, path[i + 1])
        masks.append(m)
    out = []
    for i, m in enumerate(masks):
        kind = None
        for k in ('S', 'C'):
            for r in range(4):
                if rot(BASE[k], r) == m:
                    kind, rr = k, r
        if i in tees:
            for r in range(4):
                if rot(BASE['T'], r) & m == m:
                    kind, rr = 'T', r
                    break
        out.append((path[i], kind, rr))
    cells = [['..'] * 4 for _ in range(4)]
    for (r, c) in burnt:
        assert (r, c) not in path
        cells[r][c] = '##'
    need = []
    for i, ((r, c), k, rr) in enumerate(out):
        if i in fixed:
            cells[r][c] = k + str(rr)
        else:
            need.append(k)
    return ''.join(''.join(x) for x in cells), ''.join(sorted(need))


def solvable(cellstr, rin, rout, need):
    """DFS: walk power from the input, laying needed tiles (any rotation)
    on free cells or passing through fixed tiles, until it exits right."""
    grid = [cellstr[i * 2:i * 2 + 2] for i in range(16)]
    DIRS = {N: (-1, 0), E: (0, 1), S: (1, 0), W: (0, -1)}

    def go(r, c, came, left, used):
        if not (0 <= r < 4 and 0 <= c < 4):
            return False
        i = r * 4 + c
        if i in used:
            return False
        g = grid[i]
        if g == '##':
            return False
        if g[0] in BASE:
            opts = [(None, rot(BASE[g[0]], int(g[1])))]
        else:
            opts = []
            for k in set(left):
                for rr in range(4):
                    opts.append((k, rot(BASE[k], rr)))
        for (k, m) in opts:
            if not m & came:
                continue
            nl = list(left)
            if k:
                nl.remove(k)
            if r == rout and c == 3 and m & E:
                return True
            for d, (dr, dc) in DIRS.items():
                if d != came and m & d and go(r + dr, c + dc, OPP[d], nl, used | {i}):
                    return True
        return False

    return go(rin, 0, W, list(need), frozenset())


# ---------------------------------------------------------------- station
def station_regions(rooms):
    """rooms: list of dicts with gap, lev, dl, dr, bl, br. Returns the
    minimal number of solved boards (in order) that reaches each room."""
    region = [None] * len(rooms)
    at = {(r['gap'], r['lev']): i for i, r in enumerate(rooms)}
    for solved in range(0, 10):
        ok = set(range(1, solved + 1)) if solved < 9 else set(range(1, 9))
        seen_sh = {(0, 0)}
        todo = [(0, 0)]
        reached = set()
        # shaft nodes (shaft, level); rooms connect shaft g/g+1 at their level
        while todo:
            sh, lv = todo.pop()
            for lv2 in range(5):
                if (sh, lv2) not in seen_sh:
                    seen_sh.add((sh, lv2))
                    todo.append((sh, lv2))
            for gap, side in ((sh - 1, 'dr'), (sh, 'dl')):
                i = at.get((gap, lv))
                if i is None:
                    continue
                r = rooms[i]
                if r[side] is None:
                    continue
                bk = r['br' if side == 'dr' else 'bl']
                if bk == 9 and solved < 8:
                    continue
                if bk and bk != 9 and bk not in ok:
                    continue
                reached.add(i)
                other = 'dl' if side == 'dr' else 'dr'
                if r[other] is not None:
                    ob = r['bl' if other == 'dl' else 'br']
                    if ob == 9 and solved < 8:
                        continue
                    if ob and ob != 9 and ob not in ok:
                        continue
                    sh2 = gap if other == 'dl' else gap + 1
                    if (sh2, lv) not in seen_sh:
                        seen_sh.add((sh2, lv))
                        todo.append((sh2, lv))
        for i in reached:
            if region[i] is None:
                region[i] = solved
    return region


def cstr(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'


def main():
    out = sys.argv[1]
    rng = random.Random(SEED)
    rooms = []
    for (name, gap, lev, hasl, hasr, vault) in ROOMS:
        rooms.append(dict(name=name, gap=gap, lev=lev, vault=vault,
                          dl=None, dr=None, bl=0, br=GAP_BULK[gap] if hasr else 0,
                          hasl=hasl, hasr=hasr))
    for r in rooms:
        r['dl'] = rng.randint(0, 3) if r['hasl'] else None
        r['dr'] = rng.randint(0, 3) if r['hasr'] else None
    core = dict(name=CORE[0], gap=CORE[1], lev=CORE[2], vault=0, dl=3, dr=3,
                bl=9, br=9, hasl=1, hasr=1)
    allr = rooms + [core]
    region = station_regions(allr)
    for i, r in enumerate(allr):
        if region[i] is None:
            raise SystemExit('room unreachable: ' + r['name'])
        r['region'] = region[i]
    # floors, furniture, robots, decoration
    for i, r in enumerate(rooms):
        rows, lifts, reachable, vinfo = gen_floors(rng, r['dl'], r['dr'], r['vault'], r['region'])
        furn, occ = place_furniture(rng, rows, reachable, vinfo, rng.randint(5, 7))
        bots = place_robots(rng, rows, r['region'], r['dl'], r['dr'], vinfo, furn)
        deco = place_deco(rng, rows, lifts)
        r.update(rows=rows, lifts=lifts, furn=furn, bots=bots, deco=deco, vinfo=vinfo)
    core.update(rows=gen_core(), lifts=[], furn=[('c', 3, 15, 2, 0)],
                bots=[('d', 2, 4, 27), ('d', 1, 6, 25)], deco=[('l', 0, 8), ('l', 0, 23), ('g', 3, 6), ('g', 3, 25)],
                vinfo=(None, None))
    # boards
    bstr = []
    for b in BOARDS:
        cells, need = board_tiles(b)
        if not solvable(cells, b[0], b[1], need):
            raise SystemExit('board not solvable: %r' % (b,))
        bstr.append((b[0], b[1], cells, need))
    nfurn = sum(len(r['furn']) for r in rooms)
    ntile = sum(len(x[3]) for x in bstr)
    # item feasibility: board k tiles (+1 decoy) need furniture of region < k
    for k in range(1, 9):
        avail = 0
        for r in rooms:
            for f in r['furn']:
                reg = max(r['region'], r['vault'] if f[4] else 0)
                if reg < k:
                    avail += 1
        need = sum(len(bstr[j][3]) + 1 for j in range(k))
        if avail < need + 4:
            raise SystemExit('not enough hiding places for board %d' % k)
    with open(out, 'w') as f:
        f.write('/* world.c - generated by gen_world.py (seed %d); do not edit.\n'
                ' * The rooms of Meridian Deep and its eight circuit boards. */\n' % SEED)
        f.write('#include "lr.h"\n\nstruct room rooms[NROOM] = {\n')
        for r in allr:
            obj = ''.join('%s%d%02d%d' % (l, s, c, max(r['region'], r['vault'] if v else 0))
                          for (l, s, c, w, v) in r['furn'])
            bots = ''.join('%s%d%02d%02d' % b for b in r['bots'])
            deco = ''.join('%s%d%02d' % d for d in r['deco'])
            f.write('\t{%s, %d, %d, %d, %d, %d, %d,\n' % (
                cstr(r['name']), r['gap'], r['lev'],
                -1 if r['dl'] is None else r['dl'], -1 if r['dr'] is None else r['dr'],
                r['bl'], r['br']))
            f.write('\t {%s},\n' % ',\n\t  '.join(cstr(x) for x in r['rows']))
            f.write('\t %s, %s, %s},\n' % (cstr(obj), cstr(bots), cstr(deco)))
        f.write('};\n\n')
        f.write('int bdin[NBOARD] = {%s};\n' % ', '.join(str(b[0]) for b in bstr))
        f.write('int bdout[NBOARD] = {%s};\n' % ', '.join(str(b[1]) for b in bstr))
        f.write('char *bdcell[NBOARD] = {\n%s};\n' % ''.join('\t%s,\n' % cstr(b[2]) for b in bstr))
        f.write('char *bdneed[NBOARD] = {\n%s};\n' % ''.join('\t%s,\n' % cstr(b[3]) for b in bstr))
        f.write('int rmreg[NROOM] = {%s};\n' % ', '.join(str(r['region']) for r in allr))
    print('rooms', len(allr), 'furniture', nfurn, 'tiles', ntile,
          'regions', [r['region'] for r in allr])
    if '--map' in sys.argv:
        with open(sys.argv[sys.argv.index('--map') + 1], 'w') as m:
            for r in allr:
                m.write('%s  gap %d lev %d  doors %s/%s  bulk %d/%d  region %d\n' % (
                    r['name'], r['gap'], r['lev'], r['dl'], r['dr'], r['bl'], r['br'], r['region']))
                grid = [[' '] * 32 for _ in range(20)]
                for s in range(4):
                    for c in range(32):
                        grid[4 + 5 * s][c] = r['rows'][s][c]
                for (l, s, c, w, v) in r['furn']:
                    for x in range(c, c + w):
                        grid[3 + 5 * s][x] = l.upper() if v else l
                for (k, s, a, b) in r['bots']:
                    grid[2 + 5 * s][a] = k
                    grid[2 + 5 * s][b] = k
                for row in grid:
                    m.write('  |' + ''.join(row) + '|\n')
                m.write('\n')


main()
