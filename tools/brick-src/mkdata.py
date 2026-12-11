#!/usr/bin/env python3
"""Compile the Brick Hammerstrom game into the engine's data files.

  mkdata.py OUTDIR [--preview]

Reads script.py (rooms, objects, words, rules, text) and art.py (room
pictures and sprites, drawn here from simple shapes and dithered to
1 bit), and writes into OUTDIR:

  brick.dat  brick.msg  brick.spr  rNN.pic
  (--preview also writes rNN.png previews)

All multi-byte numbers are big-endian; the engine assembles them byte
by byte so the format does not depend on the host's byte order.
"""
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import art     # noqa: E402

# ---------------------------------------------------------------------
# the DSL used by script.py

BUILTIN = [  # id order is fixed by brick.c (W_LOOK = 1 ...)
    ('look', 'l'),
    ('take', 'get grab pick steal'),
    ('drop', 'put leave'),
    ('inventory', 'i inv invent'),
    ('score',),
    ('save',),
    ('restore', 'load'),
    ('restart',),
    ('quit', 'q'),
    ('help', 'hint hints'),
    ('walk', 'go move stroll swagger run'),
    ('left', 'west w'),
    ('right', 'east e'),
    ('up', 'north n back'),
    ('down', 'south s forward'),
    ('examine', 'x inspect read check search study'),
    ('wear', 'don'),
    ('remove', 'doff unwear'),
]
NOISE = ('the a an at to on with in into from my some of for about '
         'please around inside up-to across over under this that '
         'is are am i\'m im it\'s its quickly carefully').split()

V_ENTER, V_TURN, V_EXITL, V_EXITR, V_EXITU, V_EXITD = 250, 251, 252, 253, 254, 255
N_ANY, N_NONE = 0, 254


class Game:
    def __init__(self):
        self.words = {}        # word -> id
        self.canon = {}        # id -> first word
        self.next_id = 1
        self.msgs = []
        self.msgidx = {}
        self.rooms = []        # dicts
        self.roomidx = {}
        self.objs = []
        self.objidx = {}
        self.rules = []        # (room, verb, noun, noun2, conds, acts)
        self.flagidx = {}
        self.ctridx = {}
        self.scoreidx = {}
        self.points = 0
        self.title = ''
        self.start = None
        for grp in BUILTIN:
            ws = [grp[0]] + (grp[1].split() if len(grp) > 1 else [])
            self.vocab(*ws)
        for w in NOISE:
            self.words[w[:12]] = 255

    # -- vocabulary
    def vocab(self, *ws):
        """one synonym group; returns its id"""
        ws = [w for grp in ws for w in grp.split()]
        ids = {self.words[w[:12]] for w in ws if w[:12] in self.words}
        ids.discard(255)
        if len(ids) > 1:
            raise SystemExit(f'synonym clash: {ws}')
        if ids:
            i = ids.pop()
        else:
            i = self.next_id
            self.next_id += 1
            if i >= 250:
                raise SystemExit('too many word ids')
            self.canon[i] = ws[0]
        for w in ws:
            k = w[:12]
            if k in self.words and self.words[k] != i:
                raise SystemExit(f'word {w} already means {self.canon[self.words[k]]}')
            self.words[k] = i
        return i

    def wid(self, w):
        if w == '*':
            return N_ANY
        if w == '-':
            return N_NONE
        k = w[:12]
        if k not in self.words:
            return self.vocab(w)
        return self.words[k]

    def msg(self, text):
        text = ' '.join(text.split()).replace('| ', '|')
        if text not in self.msgidx:
            self.msgidx[text] = len(self.msgs)
            self.msgs.append(text)
        return self.msgidx[text]

    def flag(self, name):
        if name not in self.flagidx:
            self.flagidx[name] = len(self.flagidx)
            if len(self.flagidx) > 128:
                raise SystemExit('too many flags')
        return self.flagidx[name]

    def ctr(self, name):
        if name not in self.ctridx:
            self.ctridx[name] = len(self.ctridx)
            if len(self.ctridx) > 16:
                raise SystemExit('too many counters')
        return self.ctridx[name]

    # -- world
    def room(self, key, pic, name, desc):
        self.roomidx[key] = len(self.rooms) + 1   # rooms are 1-based
        self.rooms.append(dict(key=key, pic=pic, name=self.msg(name),
                               desc=self.msg(desc)))

    def obj(self, key, nouns, name, desc, room=None, x=0, y=0, sprite=None,
            portable=False, wearable=False, worn=False):
        nid = self.vocab(*nouns.split())
        self.objidx[key] = len(self.objs)
        self.objs.append(dict(key=key, noun=nid, name=self.msg(name),
                              desc=self.msg(desc), room=room, x=x, y=y,
                              sprite=sprite, flags=(1 if portable else 0) |
                              (2 if wearable else 0) | (4 if worn else 0)))

    def rule(self, room, pattern, conds=(), acts=()):
        """pattern: 'verb [noun [noun2]]'; verb may be ENTER/TURN/
        EXITL/EXITR/EXITU/EXITD; * = any noun, - = no noun (default
        for a missing noun is '-' so 'look' only matches bare LOOK)"""
        ws = pattern.split()
        special = dict(ENTER=V_ENTER, TURN=V_TURN, EXITL=V_EXITL,
                       EXITR=V_EXITR, EXITU=V_EXITU, EXITD=V_EXITD)
        if ws[0] in special:
            v, n, n2 = special[ws[0]], N_ANY, N_ANY
        else:
            v = self.wid(ws[0])
            n = self.wid(ws[1]) if len(ws) > 1 else N_NONE
            n2 = self.wid(ws[2]) if len(ws) > 2 else (N_ANY if len(ws) > 1 else N_NONE)
        self.rules.append((room, v, n, n2, list(conds), list(acts)))


G = Game()

# condition / action constructors used by script.py.  Each returns a
# closure resolved at compile time (so objects can be declared in any
# order).


def _o(k):
    return lambda: G.objidx[k]


def _c(op, a=lambda: 0, b=lambda: 0):
    return ('c', op, a, b)


def _a(op, a=lambda: 0, b=lambda: 0):
    return ('a', op, a, b)


def k(v):
    return lambda: v


has = lambda o: _c(1, _o(o))
hasnt = lambda o: _c(2, _o(o))
here = lambda o: _c(3, _o(o))
nothere = lambda o: _c(4, _o(o))
flag = lambda f: _c(5, lambda: G.flag(f))
noflag = lambda f: _c(6, lambda: G.flag(f))
nearx = lambda a, b: _c(7, k(a), k(b))
chance = lambda p: _c(8, k(p))
present = lambda o: _c(9, _o(o))
ctr_is = lambda c, v: _c(10, lambda: G.ctr(c), k(v))
ctr_gt = lambda c, v: _c(11, lambda: G.ctr(c), k(v))
neary = lambda a, b: _c(12, k(a), k(b))
worn = lambda o: _c(13, _o(o))
notworn = lambda o: _c(14, _o(o))
absent = lambda o: _c(15, _o(o))


def say(text):
    m = G.msg(text)
    return _a(1, k(m >> 8), k(m & 255))


get = lambda o: _a(2, _o(o))
drop = lambda o: _a(3, _o(o))
destroy = lambda o: _a(4, _o(o))
place = lambda o, r: _a(5, _o(o), lambda: G.roomidx[r])
setf = lambda f: _a(6, lambda: G.flag(f))
clrf = lambda f: _a(7, lambda: G.flag(f))
redraw = lambda: _a(13)
setc = lambda c, v: _a(14, lambda: G.ctr(c), k(v))
decc = lambda c: _a(15, lambda: G.ctr(c))
incc = lambda c: _a(20, lambda: G.ctr(c))
walkto = lambda x, y: _a(16, k(x), k(y // 4))
face = lambda d: _a(17, k({'down': 0, 'up': 1, 'left': 2, 'right': 3}[d]))
puton = lambda o: _a(18, _o(o))
takeoff = lambda o: _a(19, _o(o))


def goto(r, x, y):
    """y = feet row in scene coordinates"""
    return [_a(8, lambda: G.roomidx[r]), _a(9, k(x), k(y // 4))]


def pos(x, y):
    return _a(9, k(x), k(y // 4))


def points(name, n):
    if name not in G.scoreidx:
        G.scoreidx[name] = len(G.scoreidx)
        G.points += n
    i = G.scoreidx[name]
    return _a(10, k(i), k(n))


def die(text):
    m = G.msg(text)
    return _a(11, k(m >> 8), k(m & 255))


def win(text):
    m = G.msg(text)
    return _a(12, k(m >> 8), k(m & 255))


# ---------------------------------------------------------------------
# compile

def flatten(xs):
    out = []
    for x in xs:
        if isinstance(x, list):
            out.extend(flatten(x))
        else:
            out.append(x)
    return out


def compile_all(outdir, preview):
    import script   # noqa: F401  (populates G)

    out = bytearray(b'BRK1')
    wl = sorted(G.words.items())
    out += struct.pack('>H', len(wl))
    for w, i in wl:
        out += bytes([len(w)]) + w.encode() + bytes([i])

    sprites, spr_index = art.sprites()
    out += struct.pack('>H', len(G.objs))
    for o in G.objs:
        loc = 0
        if o['room'] == 'carried':
            loc = 254
        elif o['room']:
            loc = G.roomidx[o['room']]
        s = 255 if o['sprite'] is None else spr_index[o['sprite']]
        out += bytes([loc, o['x']]) + struct.pack('>H', o['y'])
        out += bytes([s, o['flags'], o['noun']])
        out += struct.pack('>HH', o['name'], o['desc'])

    # room 0 is a dummy so room numbers are 1-based
    out += struct.pack('>H', len(G.rooms) + 1)
    out += bytes([0]) + struct.pack('>HH', 0, 0)
    for r in G.rooms:
        out += bytes([r['pic']]) + struct.pack('>HH', r['name'], r['desc'])

    # LOOK X and EXAMINE X mean the same unless the script says
    # otherwise (EXAMINE BIN searches it; LOOK BIN only looks)
    lk, ex = G.words['look'], G.words['examine']
    have = {(r[0], r[2], r[3]) for r in G.rules if r[1] == ex}
    extra = [(r[0], ex) + r[2:] for r in G.rules
             if r[1] == lk and r[2] != N_NONE and (r[0], r[2], r[3]) not in have]
    G.rules.extend(extra)
    rb = bytearray()
    order = [r for r in G.rules if r[0] != '*'] + [r for r in G.rules if r[0] == '*']
    for room, v, n, n2, conds, acts in order:
        conds = flatten(conds)
        acts = flatten(acts)
        for c in conds:
            assert c[0] == 'c', (room, v, c)
        for a in acts:
            assert a[0] == 'a', (room, v, a)
        rno = 255 if room == '*' else G.roomidx[room]
        rb += bytes([rno, v, n, n2, len(conds), len(acts)])
        for _, op, a, b in conds + acts:
            av, bv = a(), b()
            assert 0 <= av < 256 and 0 <= bv < 256, (room, v, op, av, bv)
            rb += bytes([op, av, bv])
    if len(rb) > 9000:
        raise SystemExit(f'rules too big: {len(rb)}')
    out += struct.pack('>H', len(rb)) + rb

    # messages: offsets into brick.msg, one extra end offset
    title = G.msg(G.title)
    blob = bytearray()
    offs = []
    for m in G.msgs:
        offs.append(len(blob))
        blob += m.encode('ascii')
    offs.append(len(blob))
    if len(offs) > 700:
        raise SystemExit('too many messages')
    out += struct.pack('>H', len(offs))
    for o in offs:
        out += struct.pack('>I', o)
    sr, sx, sy = G.start
    out += struct.pack('>HH', G.points, title)
    out += bytes([G.roomidx[sr], sx]) + struct.pack('>H', sy)

    os.makedirs(outdir, exist_ok=True)
    open(os.path.join(outdir, 'brick.dat'), 'wb').write(out)
    open(os.path.join(outdir, 'brick.msg'), 'wb').write(blob)
    open(os.path.join(outdir, 'brick.spr'), 'wb').write(sprites)

    total = len(out) + len(blob) + len(sprites)
    for r in G.rooms:
        data, img = art.room_file(r['key'])
        open(os.path.join(outdir, 'r%02d.pic' % r['pic']), 'wb').write(data)
        total += len(data)
        print(f"  r{r['pic']:02d}.pic {r['key']:10s} {len(data):6d} bytes")
        if preview:
            img.save(os.path.join(outdir, 'r%02d.png' % r['pic']))
    print(f'brick.dat {len(out)} bytes ({len(rb)} rule bytes, '
          f'{len(G.rules)} rules), brick.msg {len(blob)} bytes '
          f'({len(G.msgs)} messages), brick.spr {len(sprites)} bytes; '
          f'{len(G.words)} words, {len(G.objs)} objects, '
          f'{len(G.rooms)} rooms, {len(G.flagidx)} flags, '
          f'max score {G.points}; total {total} bytes')
    for m in G.msgs:
        if len(m) > 1390:
            raise SystemExit(f'message too long: {m[:60]}')
        if any(ord(c) > 126 for c in m):
            raise SystemExit(f'non-ASCII in message: {m[:60]}')


if __name__ == '__main__':
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    # run through the module, so script.py's "from mkdata import G"
    # shares this game object
    import mkdata
    mkdata.compile_all(sys.argv[1], '--preview' in sys.argv)
