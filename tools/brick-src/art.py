"""Room pictures and sprites for Brick Hammerstrom.

Everything is drawn here from simple shapes (polygons, ellipses, lines)
in grey levels, then reduced to 1 bit with a 4x4 ordered dither, the
way late-80s mono adventures looked. All art is original to this
project.

Scene pictures are 1024x576 (the hi-res screen minus the status bar
and the text panel). Each room also has a walk mask on an 8x8 cell
grid (128x72 cells): 1 = Brick's boots may stand there.
"""
import math
import random
import struct

from PIL import Image, ImageDraw, ImageFont

W, H = 1024, 576
BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]

# grey levels (0 = black, 255 = white)
BLACK, DARK, DIM, MID, LIGHT, PALE, WHITE = 0, 40, 80, 128, 176, 214, 255


def font(size, bold=True):
    names = ['DejaVuSans-Bold.ttf' if bold else 'DejaVuSans.ttf']
    for n in names:
        for d in ('/usr/share/fonts/truetype/dejavu/',
                  '/usr/share/fonts/dejavu/', ''):
            try:
                return ImageFont.truetype(d + n, size)
            except OSError:
                pass
    return ImageFont.load_default()


def dither(img):
    """L image -> list of rows of bytes (MSB leftmost, 1 = lit)"""
    w, h = img.size
    px = img.load()
    rows = []
    for y in range(h):
        b = bytearray(w // 8)
        brow = BAYER[y & 3]
        for x in range(w):
            v = px[x, y]
            if v * 17 > (brow[x & 3] + 1) * 255 - 128:
                b[x >> 3] |= 0x80 >> (x & 7)
        rows.append(bytes(b))
    return rows


def rle_row(row):
    out = bytearray()
    i = 0
    n = len(row)
    lit = bytearray()

    def flush():
        nonlocal lit
        while lit:
            chunk = lit[:127]
            out.append(0x80 | len(chunk))
            out.extend(chunk)
            lit = lit[127:]

    while i < n:
        j = i
        while j < n and row[j] == row[i] and j - i < 127:
            j += 1
        if j - i >= 3:
            flush()
            out.append(j - i)
            out.append(row[i])
            i = j
        else:
            lit.append(row[i])
            i += 1
    flush()
    return out


def preview(rows):
    img = Image.new('1', (len(rows[0]) * 8, len(rows)))
    img.frombytes(b''.join(rows))
    return img


# ---------------------------------------------------------------------
# drawing helpers

class Pic:
    def __init__(self):
        self.img = Image.new('L', (W, H), 0)
        self.d = ImageDraw.Draw(self.img)
        self.walk = Image.new('L', (128, 72), 0)
        self.wd = ImageDraw.Draw(self.walk)

    def rect(self, x0, y0, x1, y1, fill=None, outline=None, width=2):
        self.d.rectangle([x0, y0, x1, y1], fill=fill, outline=outline, width=width)

    def poly(self, pts, fill=None, outline=None, width=2):
        self.d.polygon(pts, fill=fill)
        if outline is not None:
            self.d.line(pts + [pts[0]], fill=outline, width=width)

    def ell(self, x0, y0, x1, y1, fill=None, outline=None, width=2):
        self.d.ellipse([x0, y0, x1, y1], fill=fill, outline=outline, width=width)

    def line(self, pts, fill=WHITE, width=2):
        self.d.line(pts, fill=fill, width=width)

    def text(self, x, y, s, size=18, fill=WHITE, bold=True, anchor='la'):
        self.d.text((x, y), s, font=font(size, bold), fill=fill, anchor=anchor)

    # walk mask, in scene pixels
    def floor(self, pts):
        self.wd.polygon([(x / 8, y / 8) for x, y in pts], fill=255)

    def block(self, x0, y0, x1, y1):
        self.wd.rectangle([x0 / 8, y0 / 8, x1 / 8 - 1, y1 / 8 - 1], fill=0)

    def stars(self, box, n, seed=1):
        r = random.Random(seed)
        x0, y0, x1, y1 = box
        for _ in range(n):
            x = r.randint(x0, x1)
            y = r.randint(y0, y1)
            if r.random() < 0.12:
                self.line([(x - 3, y), (x + 3, y)])
                self.line([(x, y - 3), (x, y + 3)])
            else:
                self.rect(x, y, x + 1, y + 1, fill=WHITE)

    def deck(self, y0, tone=DIM, lines=WHITE, vanish=512):
        """a floor in perspective from y0 to the bottom"""
        self.rect(0, y0, W, H, fill=tone)
        for i in range(-12, 13):
            x = vanish + i * 110
            self.line([(vanish + (x - vanish) * 0.35, y0), (x, H)], fill=DARK, width=2)
        y = y0
        step = 14
        while y < H:
            self.line([(0, y), (W, y)], fill=DARK, width=2)
            y += step
            step = int(step * 1.35)
        self.line([(0, y0), (W, y0)], fill=lines, width=3)

    def wall(self, y1, tone=MID, panel=128):
        self.rect(0, 0, W, y1, fill=tone)
        for x in range(0, W, panel):
            self.line([(x, 0), (x, y1)], fill=DARK, width=2)
            self.line([(x + 3, 0), (x + 3, y1)], fill=LIGHT, width=1)
        for x in range(0, W, panel):
            for y in range(24, y1, 64):
                self.rect(x + 10, y, x + 12, y + 2, fill=WHITE)
                self.rect(x + panel - 14, y, x + panel - 12, y + 2, fill=WHITE)

    def file(self):
        rows = dither(self.img)
        mask = bytearray()
        wpx = self.walk.load()
        for cy in range(72):
            for cx in range(0, 128, 8):
                b = 0
                for k in range(8):
                    if wpx[cx + k, cy] > 127:
                        b |= 0x80 >> k
                mask.append(b)
        data = bytearray(mask)
        for r in rows:
            data += rle_row(r)
        return bytes(data), preview(rows)


# ---------------------------------------------------------------------
# people and robots (original designs)

def prim_screen(p, x, y):
    """PRIM: the ship's computer, a prim face with pince-nez glasses"""
    p.rect(x, y, x + 150, y + 110, fill=BLACK, outline=WHITE, width=4)
    p.rect(x + 10, y + 10, x + 140, y + 100, fill=DARK)
    p.ell(x + 30, y + 34, x + 62, y + 58, outline=WHITE, width=3)
    p.ell(x + 88, y + 34, x + 120, y + 58, outline=WHITE, width=3)
    p.line([(x + 62, y + 46), (x + 88, y + 46)], width=3)
    p.ell(x + 42, y + 42, x + 50, y + 50, fill=WHITE)
    p.ell(x + 100, y + 42, x + 108, y + 50, fill=WHITE)
    p.line([(x + 50, y + 80), (x + 100, y + 80)], width=3)    # pursed
    p.line([(x + 28, y + 26), (x + 60, y + 22)], width=3)
    p.line([(x + 90, y + 22), (x + 122, y + 26)], width=3)
    p.text(x + 75, y + 114, 'P.R.I.M.', 14, anchor='ma')


def unit7(p, x, y):
    """the clamp droid: a boxy robot on treads with a siren"""
    p.rect(x + 8, y + 104, x + 92, y + 128, fill=DARK, outline=WHITE)
    for i in range(6):
        p.ell(x + 12 + i * 14, y + 108, x + 24 + i * 14, y + 124, outline=LIGHT, width=2)
    p.rect(x + 14, y + 30, x + 86, y + 104, fill=LIGHT, outline=BLACK, width=3)
    p.rect(x + 24, y + 42, x + 76, y + 64, fill=BLACK)
    p.rect(x + 30, y + 48, x + 44, y + 58, fill=WHITE)
    p.rect(x + 56, y + 48, x + 70, y + 58, fill=WHITE)
    p.text(x + 50, y + 72, 'UNIT 7', 13, fill=BLACK, anchor='ma')
    p.rect(x + 40, y + 12, x + 60, y + 30, fill=WHITE, outline=BLACK)
    for a in (-40, -20, 20, 40):
        p.line([(x + 50, y + 18), (x + 50 + a, y + 4)], fill=WHITE, width=2)
    # clamp arm
    p.line([(x + 86, y + 70), (x + 118, y + 82)], fill=BLACK, width=8)
    p.line([(x + 86, y + 70), (x + 118, y + 82)], fill=LIGHT, width=4)
    p.ell(x + 112, y + 74, x + 132, y + 94, fill=WHITE, outline=BLACK)


def margo(p, x, y):
    """the impound clerk: three eyes, a towering beehive, six arms"""
    p.ell(x + 10, y - 70, x + 90, y + 20, fill=PALE, outline=BLACK, width=3)
    for i in range(5):
        p.d.arc([x + 16 + i * 4, y - 60 + i * 12, x + 84 - i * 4, y + 10], 200, 340, fill=DIM, width=2)
    p.ell(x + 18, y + 4, x + 82, y + 80, fill=LIGHT, outline=BLACK, width=3)
    for ex in (30, 46, 62):
        p.ell(x + ex, y + 28, x + ex + 12, y + 40, fill=WHITE, outline=BLACK)
        p.ell(x + ex + 4, y + 32, x + ex + 8, y + 37, fill=BLACK)
        p.line([(x + ex, y + 26), (x + ex + 12, y + 30)], fill=BLACK, width=3)
    p.line([(x + 40, y + 62), (x + 60, y + 60)], fill=BLACK, width=3)
    p.poly([(x + 10, y + 86), (x + 90, y + 86), (x + 100, y + 160), (x, y + 160)],
           fill=MID, outline=BLACK)
    for i, (ax, ay) in enumerate([(-30, 110), (-34, 130), (-26, 150), (130, 110), (134, 130), (126, 150)]):
        p.line([(x + 50 + (1 if ax > 0 else -1) * 40, y + 100 + i % 3 * 18), (x + ax, y + ay)],
               fill=BLACK, width=6)
        p.line([(x + 50 + (1 if ax > 0 else -1) * 40, y + 100 + i % 3 * 18), (x + ax, y + ay)],
               fill=LIGHT, width=3)


def tailor(p, x, y):
    """the robo-tailor: a dome on a column with many arms and tools"""
    p.rect(x + 40, y + 60, x + 80, y + 220, fill=MID, outline=BLACK, width=3)
    p.ell(x + 10, y, x + 110, y + 80, fill=LIGHT, outline=BLACK, width=3)
    p.ell(x + 36, y + 26, x + 56, y + 46, fill=BLACK)
    p.ell(x + 64, y + 26, x + 84, y + 46, fill=BLACK)
    p.ell(x + 42, y + 30, x + 50, y + 38, fill=WHITE)
    p.ell(x + 70, y + 30, x + 78, y + 38, fill=WHITE)
    p.line([(x + 30, y + 10), (x + 60, y - 20), (x + 90, y + 10)], fill=WHITE, width=2)
    p.ell(x + 54, y - 28, x + 66, y - 16, fill=WHITE)
    arms = [(-70, 70, 'scissors'), (-60, 130, 'tape'), (180, 60, 'needle'), (170, 140, 'iron')]
    for ax, ay, tool in arms:
        sx = x + (40 if ax < 0 else 80)
        p.line([(sx, y + 100), (x + ax + (0 if ax < 0 else -60), y + ay)], fill=BLACK, width=7)
        p.line([(sx, y + 100), (x + ax + (0 if ax < 0 else -60), y + ay)], fill=PALE, width=3)
        tx, ty = x + ax + (0 if ax < 0 else -60), y + ay
        if tool == 'scissors':
            p.line([(tx, ty), (tx - 24, ty - 14)], fill=WHITE, width=3)
            p.line([(tx, ty), (tx - 24, ty + 6)], fill=WHITE, width=3)
        elif tool == 'tape':
            p.line([(tx, ty), (tx - 10, ty + 60)], fill=WHITE, width=3)
            for k in range(6):
                p.line([(tx - k * 2, ty + k * 10), (tx - k * 2 + 5, ty + k * 10)], fill=BLACK, width=1)
        elif tool == 'needle':
            p.line([(tx, ty), (tx + 30, ty - 10)], fill=WHITE, width=2)
        else:
            p.poly([(tx, ty - 8), (tx + 30, ty - 8), (tx + 40, ty + 8), (tx, ty + 8)], fill=WHITE, outline=BLACK)
    p.ell(x + 20, y + 210, x + 100, y + 236, fill=DARK, outline=WHITE)


def doorbot(p, x, y):
    """VR-3000: a slender doorman robot with a bow tie and a monocle"""
    p.ell(x + 10, y + 250, x + 70, y + 266, fill=DARK, outline=WHITE)
    p.poly([(x + 22, y + 90), (x + 58, y + 90), (x + 64, y + 252), (x + 16, y + 252)],
           fill=BLACK, outline=WHITE)
    p.poly([(x + 32, y + 92), (x + 48, y + 92), (x + 40, y + 150)], fill=WHITE)
    p.poly([(x + 28, y + 92), (x + 40, y + 100), (x + 52, y + 92), (x + 52, y + 108),
            (x + 40, y + 100), (x + 28, y + 108)], fill=WHITE, outline=BLACK)
    for by_ in (160, 190, 220):
        p.ell(x + 37, y + by_, x + 43, y + by_ + 6, fill=WHITE)
    p.rect(x + 34, y + 70, x + 46, y + 92, fill=LIGHT, outline=BLACK)
    p.ell(x + 14, y + 10, x + 66, y + 74, fill=PALE, outline=BLACK, width=3)
    p.rect(x + 16, y - 26, x + 64, y + 14, fill=BLACK, outline=WHITE)
    p.rect(x + 8, y + 10, x + 72, y + 16, fill=BLACK, outline=WHITE)
    p.ell(x + 24, y + 32, x + 36, y + 42, fill=BLACK)
    p.ell(x + 44, y + 28, x + 60, y + 44, outline=BLACK, width=3)
    p.ell(x + 49, y + 33, x + 55, y + 39, fill=BLACK)
    p.line([(x + 60, y + 40), (x + 64, y + 80)], fill=BLACK, width=1)
    p.line([(x + 28, y + 58), (x + 52, y + 56)], fill=BLACK, width=3)
    # one arm raised, palm out: "Halt."
    p.line([(x + 58, y + 100), (x + 96, y + 70)], fill=WHITE, width=6)
    p.ell(x + 90, y + 56, x + 106, y + 72, fill=WHITE, outline=BLACK)
    p.line([(x + 22, y + 100), (x + 8, y + 170)], fill=WHITE, width=6)


def ambassador(p, x, y):
    """Ambassador Solenne Vey: tall, a crested headdress, a long gown"""
    p.poly([(x + 30, y + 92), (x + 60, y + 92), (x + 96, y + 290), (x - 6, y + 290)],
           fill=PALE, outline=BLACK, width=3)
    for i in range(1, 6):
        p.line([(x + 45, y + 120), (x + 45 + (i - 3) * 18, y + 288)], fill=LIGHT, width=2)
    p.poly([(x + 28, y + 90), (x + 62, y + 90), (x + 56, y + 130), (x + 34, y + 130)],
           fill=WHITE, outline=BLACK)
    p.line([(x + 30, y + 96), (x + 6, y + 170)], fill=BLACK, width=7)
    p.line([(x + 30, y + 96), (x + 6, y + 170)], fill=PALE, width=3)
    p.line([(x + 60, y + 96), (x + 80, y + 150), (x + 66, y + 160)], fill=BLACK, width=7)
    p.line([(x + 60, y + 96), (x + 80, y + 150), (x + 66, y + 160)], fill=PALE, width=3)
    p.rect(x + 39, y + 70, x + 51, y + 92, fill=PALE, outline=BLACK)
    p.ell(x + 26, y + 26, x + 64, y + 78, fill=WHITE, outline=BLACK, width=3)
    # crest
    p.poly([(x + 22, y + 40), (x + 45, y - 30), (x + 68, y + 40), (x + 45, y + 20)],
           fill=BLACK, outline=WHITE)
    for a in (-18, 0, 18):
        p.line([(x + 45, y + 10), (x + 45 + a, y - 40)], fill=WHITE, width=2)
        p.ell(x + 41 + a, y - 46, x + 49 + a, y - 38, fill=WHITE)
    p.ell(x + 34, y + 46, x + 42, y + 52, fill=BLACK)
    p.ell(x + 49, y + 46, x + 57, y + 52, fill=BLACK)
    p.line([(x + 39, y + 64), (x + 52, y + 64)], fill=BLACK, width=2)


def baron(p, x, y):
    """Baron Grell: a cape, a tall hat, a magnificent (fake) moustache"""
    p.poly([(x + 10, y + 70), (x + 80, y + 70), (x + 100, y + 250), (x - 10, y + 250)],
           fill=BLACK, outline=WHITE, width=3)
    p.poly([(x + 30, y + 70), (x + 60, y + 70), (x + 54, y + 200), (x + 36, y + 200)],
           fill=MID, outline=WHITE)
    p.rect(x + 30, y + 200, x + 42, y + 254, fill=DARK, outline=WHITE)
    p.rect(x + 48, y + 200, x + 60, y + 254, fill=DARK, outline=WHITE)
    p.ell(x + 22, y + 10, x + 68, y + 70, fill=LIGHT, outline=BLACK, width=3)
    p.rect(x + 20, y - 50, x + 70, y + 16, fill=BLACK, outline=WHITE)
    p.rect(x + 8, y + 10, x + 82, y + 18, fill=BLACK, outline=WHITE)
    p.ell(x + 32, y + 30, x + 40, y + 38, fill=BLACK)
    p.ell(x + 50, y + 30, x + 58, y + 38, fill=BLACK)
    p.line([(x + 30, y + 26), (x + 42, y + 30)], fill=BLACK, width=3)
    p.line([(x + 48, y + 30), (x + 60, y + 26)], fill=BLACK, width=3)
    # the moustache, curled, slightly crooked
    p.d.arc([x + 10, y + 40, x + 46, y + 62], 300, 100, fill=BLACK, width=5)
    p.d.arc([x + 44, y + 38, x + 80, y + 60], 80, 240, fill=BLACK, width=5)
    p.poly([(x + 28, y + 48), (x + 64, y + 46), (x + 60, y + 54), (x + 30, y + 56)], fill=BLACK)


def ink(p, x, y):
    """Ink, the octopus bartender, with a waistcoat"""
    p.ell(x, y, x + 100, y + 90, fill=LIGHT, outline=BLACK, width=3)
    p.ell(x + 22, y + 30, x + 44, y + 52, fill=WHITE, outline=BLACK)
    p.ell(x + 56, y + 30, x + 78, y + 52, fill=WHITE, outline=BLACK)
    p.ell(x + 30, y + 38, x + 38, y + 48, fill=BLACK)
    p.ell(x + 62, y + 38, x + 70, y + 48, fill=BLACK)
    p.d.arc([x + 34, y + 56, x + 66, y + 76], 20, 160, fill=BLACK, width=3)
    p.poly([(x + 14, y + 80), (x + 86, y + 80), (x + 80, y + 126), (x + 20, y + 126)],
           fill=BLACK, outline=WHITE)
    p.line([(x + 50, y + 82), (x + 50, y + 126)], fill=WHITE, width=2)
    for i, (dx, dy) in enumerate([(-60, 40), (-50, 90), (150, 30), (160, 80)]):
        sx = x + (20 if dx < 0 else 80)
        mx = x + dx * 0.6 + (0 if dx < 0 else 20)
        p.line([(sx, y + 90), (mx, y + 70 + dy * 0.5), (x + dx, y + dy)], fill=BLACK, width=10)
        p.line([(sx, y + 90), (mx, y + 70 + dy * 0.5), (x + dx, y + dy)], fill=LIGHT, width=6)
    # a shaker in one tentacle
    p.rect(x + 150, y + 10, x + 166, y + 40, fill=WHITE, outline=BLACK)


def guest(p, x, y, kind):
    """background party guests, in silhouette"""
    if kind == 0:
        p.ell(x + 10, y, x + 40, y + 34, fill=DARK)
        p.poly([(x + 5, y + 34), (x + 45, y + 34), (x + 56, y + 150), (x - 6, y + 150)], fill=DARK)
        p.line([(x + 25, y - 2), (x + 18, y - 26)], fill=DARK, width=3)
        p.line([(x + 25, y - 2), (x + 34, y - 26)], fill=DARK, width=3)
        p.ell(x + 14, y - 32, x + 22, y - 24, fill=DARK)
        p.ell(x + 30, y - 32, x + 38, y - 24, fill=DARK)
    elif kind == 1:
        p.ell(x, y + 10, x + 60, y + 60, fill=DARK)
        p.ell(x + 10, y + 50, x + 50, y + 150, fill=DARK)
    else:
        p.rect(x + 10, y, x + 44, y + 30, fill=DARK)
        p.poly([(x, y + 30), (x + 54, y + 30), (x + 48, y + 150), (x + 6, y + 150)], fill=DARK)
        p.line([(x + 27, y), (x + 27, y - 20)], fill=DARK, width=3)


def ship_hull(p, x, y, scale=1.0):
    """the Fabulous seen from outside: long nose, swept fins, a vanity
    decal of its captain's profile on the side"""
    def S(px, py):
        return (x + px * scale, y + py * scale)
    p.poly([S(0, 80), S(60, 30), S(300, 20), S(380, 60), S(300, 110), S(40, 120)],
           fill=LIGHT, outline=BLACK, width=3)
    p.poly([S(60, 30), S(20, -40), S(120, 25)], fill=MID, outline=BLACK)
    p.poly([S(40, 118), S(0, 170), S(130, 112)], fill=MID, outline=BLACK)
    p.poly([S(300, 20), S(340, 40), S(300, 52)], fill=BLACK)
    for i in range(5):
        p.ell(*S(120 + i * 30, 50), *S(136 + i * 30, 66), fill=BLACK, outline=WHITE)
    p.text(*S(110, 76), 'U.E.S. FABULOUS', int(16 * scale), fill=BLACK)
    # the captain's profile decal
    p.poly([S(x0 + 50, y0) for x0, y0 in [(250, 70), (262, 58), (278, 60), (282, 72), (292, 80),
                                          (280, 86), (282, 98), (262, 100)]], fill=BLACK)


# ---------------------------------------------------------------------
# rooms

def room_bridge():
    p = Pic()
    p.wall(380, tone=MID)
    # viewport: the moon impound lot under its dome
    p.rect(300, 30, 724, 220, fill=BLACK, outline=WHITE, width=6)
    p.stars((306, 36, 718, 150), 60, seed=3)
    p.ell(600, 50, 690, 140, fill=LIGHT, outline=WHITE)
    p.d.arc([560, 80, 730, 112], 180, 360, fill=WHITE, width=3)
    p.d.arc([560, 80, 730, 112], 0, 180, fill=WHITE, width=3)
    p.poly([(306, 214), (306, 170), (420, 150), (560, 160), (718, 140), (718, 214)], fill=DIM)
    p.d.arc([300, 90, 724, 380], 200, 340, fill=PALE, width=2)
    p.line([(512, 30), (512, 220)], fill=WHITE, width=6)
    # PRIM's screen and the console
    prim_screen(p, 437, 236)
    p.poly([(330, 380), (380, 330), (644, 330), (694, 380)], fill=DARK, outline=WHITE)
    for i in range(10):
        p.rect(360 + i * 30, 344, 376 + i * 30, 356, fill=WHITE if i % 3 else BLACK, outline=WHITE)
    p.ell(668, 348, 690, 370, fill=BLACK, outline=WHITE, width=3)   # the red button
    p.ell(674, 354, 684, 364, fill=WHITE)
    # vanity: mirror ringed with bulbs, a shelf
    p.rect(40, 70, 220, 280, fill=DARK, outline=WHITE, width=4)
    p.rect(60, 90, 200, 260, fill=PALE)
    p.line([(80, 110), (130, 160)], fill=WHITE, width=6)
    p.line([(150, 110), (180, 140)], fill=WHITE, width=4)
    for i in range(6):
        p.ell(44, 84 + i * 32, 56, 96 + i * 32, fill=WHITE)
        p.ell(204, 84 + i * 32, 216, 96 + i * 32, fill=WHITE)
    p.rect(30, 286, 230, 300, fill=LIGHT, outline=BLACK)
    p.text(130, 40, 'LOOKING GOOD, CAPTAIN', 15, anchor='ma')
    # self-portrait in a gilt frame
    p.rect(760, 60, 840, 170, fill=BLACK, outline=PALE, width=6)
    p.ell(780, 90, 820, 140, fill=LIGHT)
    p.poly([(776, 98), (800, 72), (826, 96), (812, 88)], fill=WHITE)
    p.poly([(790, 128), (812, 128), (806, 142)], fill=WHITE)
    # the hatch
    p.rect(870, 120, 1000, 380, fill=DIM, outline=WHITE, width=5)
    p.rect(890, 140, 980, 360, fill=DARK, outline=LIGHT, width=2)
    p.ell(915, 230, 955, 270, outline=WHITE, width=4)
    p.text(935, 96, 'HATCH', 16, anchor='ma')
    p.deck(380)
    # the captain's chair
    p.poly([(452, 420), (472, 330), (552, 330), (572, 420)], fill=LIGHT, outline=BLACK, width=3)
    p.rect(440, 420, 584, 456, fill=PALE, outline=BLACK, width=3)
    p.rect(500, 456, 524, 500, fill=DARK, outline=WHITE)
    p.ell(470, 494, 554, 512, fill=DARK, outline=WHITE)
    p.text(512, 360, 'B.H.', 18, fill=BLACK, anchor='ma')
    p.floor([(0, 392), (W, 392), (W, H), (0, H)])
    p.block(436, 400, 592, 520)
    return p


def room_lot():
    p = Pic()
    p.rect(0, 0, W, 330, fill=BLACK)
    p.stars((0, 0, W, 320), 110, seed=7)
    # a ringed planet hanging over the dome
    p.ell(620, 40, 760, 180, fill=MID, outline=WHITE, width=2)
    for i in range(4):
        p.line([(620, 90 + i * 22), (760, 80 + i * 22)], fill=DIM, width=4)
    p.d.arc([560, 90, 820, 140], 170, 370, fill=WHITE, width=3)
    # the dome
    p.d.arc([-200, -180, 1224, 700], 190, 350, fill=LIGHT, width=3)
    for a in range(200, 350, 15):
        r = math.radians(a)
        p.line([(512 + 712 * math.cos(r), 260 + 440 * math.sin(r)),
                (512 + 690 * math.cos(r), 260 + 420 * math.sin(r))], fill=LIGHT, width=2)
    # ground
    p.rect(0, 330, W, H, fill=DIM)
    r = random.Random(4)
    for _ in range(40):
        x, y = r.randint(0, W), r.randint(340, H)
        w = r.randint(10, 40)
        p.ell(x, y, x + w, y + w // 3, outline=DARK, width=2)
    p.line([(0, 330), (W, 330)], fill=WHITE, width=2)
    # the landing lane
    p.poly([(560, 330), (650, 330), (720, H), (500, H)], fill=MID)
    for y in range(340, H, 40):
        f = (y - 330) / (H - 330)
        cx = 605 + 5 * f
        p.rect(cx - 4 - f * 4, y, cx + 4 + f * 4, y + 16 + 10 * f, fill=WHITE)
    p.text(605, 296, 'LANDING LANE - KEEP CLEAR', 14, anchor='ma')
    p.line([(560, 312), (650, 312)], fill=WHITE, width=1)
    # the Fabulous, clamped
    for sx in (90, 300):
        p.line([(sx, 300), (sx - 20, 420)], fill=LIGHT, width=8)
        p.rect(sx - 40, 416, sx + 4, 428, fill=LIGHT, outline=BLACK)
    ship_hull(p, 10, 160, 1.0)
    p.poly([(120, 270), (180, 270), (210, 400), (90, 400)], fill=MID, outline=WHITE)
    for y in range(290, 400, 18):
        p.line([(110 - (y - 290) * 0.2, y), (190 + (y - 290) * 0.2, y)], fill=DARK, width=2)
    # the clamp: big, hatched, padlocked
    p.ell(240, 380, 330, 450, fill=LIGHT, outline=BLACK, width=4)
    for i in range(-4, 5):
        p.line([(285 + i * 10 - 12, 384), (285 + i * 10 + 12, 446)], fill=BLACK, width=4)
    p.ell(262, 396, 308, 434, fill=BLACK, outline=WHITE, width=3)
    p.rect(272, 440, 298, 466, fill=WHITE, outline=BLACK, width=3)
    p.d.arc([276, 428, 294, 448], 180, 360, fill=WHITE, width=4)
    # signs
    p.rect(390, 200, 520, 280, fill=WHITE, outline=BLACK, width=3)
    p.text(455, 208, 'LOT 9', 22, fill=BLACK, anchor='ma')
    p.text(455, 236, 'NO PARKING', 12, fill=BLACK, anchor='ma')
    p.text(455, 252, 'ANYWHERE. EVER.', 12, fill=BLACK, anchor='ma')
    p.line([(455, 280), (455, 380)], fill=LIGHT, width=6)
    # the office
    p.rect(780, 170, 1024, 440, fill=LIGHT, outline=BLACK, width=3)
    p.poly([(770, 170), (900, 120), (1024, 140), (1024, 170)], fill=MID, outline=BLACK)
    p.rect(800, 220, 880, 300, fill=BLACK, outline=WHITE, width=3)
    p.line([(840, 220), (840, 300)], fill=WHITE, width=2)
    p.rect(910, 260, 1000, 440, fill=DIM, outline=BLACK, width=3)
    p.ell(980, 340, 990, 350, fill=WHITE)
    p.rect(796, 180, 1010, 208, fill=BLACK)
    p.text(903, 184, 'IMPOUND OFFICE', 17, anchor='ma')
    unit7(p, 400, 300)
    p.floor([(0, 420), (W, 440), (W, H), (0, H)])
    p.block(400, 390, 540, 432)
    return p


def room_office():
    p = Pic()
    p.wall(380, tone=LIGHT, panel=170)
    p.rect(0, 0, W, 30, fill=DIM)
    # poster
    p.rect(330, 50, 470, 200, fill=WHITE, outline=BLACK, width=3)
    p.ell(370, 70, 430, 130, outline=BLACK, width=4)
    p.ell(385, 88, 393, 96, fill=BLACK)
    p.ell(407, 88, 415, 96, fill=BLACK)
    p.d.arc([382, 92, 418, 120], 20, 160, fill=BLACK, width=3)
    p.text(400, 140, "SMILE!", 18, fill=BLACK, anchor='ma')
    p.text(400, 166, "YOU'RE IMPOUNDED", 12, fill=BLACK, anchor='ma')
    # now serving
    p.rect(560, 40, 720, 100, fill=BLACK, outline=WHITE, width=3)
    p.text(640, 48, 'NOW SERVING', 13, anchor='ma')
    p.text(640, 66, '0000012', 24, anchor='ma')
    # Margo behind the counter
    margo(p, 560, 170)
    p.rect(470, 330, 790, 420, fill=MID, outline=BLACK, width=3)
    p.rect(460, 316, 800, 336, fill=PALE, outline=BLACK, width=3)
    for x in range(490, 790, 40):
        p.line([(x, 340), (x, 416)], fill=DIM, width=2)
    # bell and stamp on the counter
    p.ell(490, 296, 530, 320, fill=WHITE, outline=BLACK, width=3)
    p.rect(506, 288, 514, 298, fill=BLACK)
    p.rect(730, 290, 752, 316, fill=BLACK, outline=WHITE)
    p.ell(724, 276, 758, 294, fill=DARK, outline=WHITE)
    p.text(741, 260, 'APPROVED', 10, fill=BLACK, anchor='ma')
    # in-tray
    p.rect(620, 300, 690, 316, fill=WHITE, outline=BLACK, width=2)
    p.text(655, 282, 'FORMS', 11, fill=BLACK, anchor='ma')
    # coffee machine
    p.rect(860, 150, 980, 380, fill=DARK, outline=WHITE, width=3)
    p.rect(880, 170, 960, 220, fill=BLACK, outline=WHITE)
    p.text(920, 182, 'JAVA', 14, anchor='ma')
    p.text(920, 200, 'est. 2291', 10, anchor='ma')
    p.rect(890, 260, 950, 320, fill=BLACK, outline=LIGHT)
    p.line([(900, 240), (960, 250)], fill=WHITE, width=2)
    p.text(920, 336, 'OUT OF ORDER', 11, anchor='ma')
    p.line([(870, 160), (950, 380)], fill=LIGHT, width=1)
    # lost and found
    p.poly([(60, 300), (190, 300), (176, 420), (74, 420)], fill=DIM, outline=WHITE, width=3)
    p.rect(50, 290, 200, 306, fill=MID, outline=WHITE)
    p.rect(70, 250, 180, 284, fill=WHITE, outline=BLACK)
    p.text(125, 254, 'LOST &', 12, fill=BLACK, anchor='ma')
    p.text(125, 268, 'FOUND', 12, fill=BLACK, anchor='ma')
    p.line([(100, 300), (120, 270), (140, 300)], fill=WHITE, width=3)   # a sock
    p.ell(150, 284, 172, 300, outline=WHITE, width=3)
    p.deck(420, tone=MID)
    p.floor([(0, 430), (W, 430), (W, H), (0, H)])
    return p


def room_concourse():
    p = Pic()
    p.rect(0, 0, W, 400, fill=MID)
    # the great window onto the Velvet Nebula
    p.rect(150, 20, 1010, 250, fill=BLACK, outline=WHITE, width=6)
    neb = Image.new('L', (860, 230), 0)
    nd = ImageDraw.Draw(neb)
    r = random.Random(11)
    for _ in range(90):
        x, y = r.randint(0, 860), r.randint(0, 230)
        rad = r.randint(20, 90)
        v = r.randint(20, 90)
        nd.ellipse([x - rad, y - rad // 2, x + rad, y + rad // 2], fill=v)
    p.img.paste(neb, (150, 20), Image.new('L', neb.size, 140))
    p.rect(150, 20, 1010, 250, outline=WHITE, width=6)
    p.stars((160, 30, 1000, 240), 80, seed=12)
    for x in (365, 580, 795):
        p.line([(x, 20), (x, 250)], fill=WHITE, width=5)
    p.text(580, 262, 'WELCOME TO PLEASURE STATION HALCYON', 15, fill=WHITE, anchor='ma')
    # the docking hatch (the Fabulous is through there)
    p.ell(10, 150, 140, 280, fill=DIM, outline=WHITE, width=6)
    p.ell(30, 170, 120, 260, fill=DARK, outline=LIGHT, width=3)
    p.text(75, 290, 'BERTH 44', 13, anchor='ma')
    p.rect(10, 280, 140, 400, fill=DIM)
    # the tailor's doorway
    p.rect(240, 280, 380, 400, fill=BLACK, outline=WHITE, width=4)
    p.rect(230, 300, 390, 326, fill=WHITE, outline=BLACK)
    p.text(310, 304, 'STITCHES & BOLTS', 14, fill=BLACK, anchor='ma')
    p.line([(270, 340), (350, 340)], fill=DIM, width=1)
    # kiosk robot
    p.rect(800, 300, 900, 420, fill=LIGHT, outline=BLACK, width=3)
    p.rect(816, 316, 884, 360, fill=BLACK, outline=WHITE)
    p.text(850, 326, 'INFO', 16, anchor='ma')
    p.ell(826, 250, 874, 298, fill=PALE, outline=BLACK, width=3)
    p.d.arc([836, 266, 864, 288], 20, 160, fill=BLACK, width=3)
    p.ell(836, 262, 844, 270, fill=BLACK)
    p.ell(856, 262, 864, 270, fill=BLACK)
    p.rect(820, 372, 880, 400, fill=WHITE, outline=BLACK)
    for i in range(4):
        p.line([(826, 378 + i * 6), (874, 378 + i * 6)], fill=DIM, width=1)
    p.deck(400, tone=DIM)
    # the fountain: a winged robot cherub
    p.ell(430, 440, 650, 510, fill=LIGHT, outline=BLACK, width=4)
    p.ell(446, 450, 634, 500, fill=DARK, outline=WHITE, width=2)
    p.rect(526, 360, 554, 470, fill=PALE, outline=BLACK, width=3)
    p.ell(516, 320, 564, 368, fill=WHITE, outline=BLACK, width=3)
    p.poly([(516, 344), (470, 300), (486, 350)], fill=WHITE, outline=BLACK)
    p.poly([(564, 344), (610, 300), (594, 350)], fill=WHITE, outline=BLACK)
    p.ell(528, 334, 536, 342, fill=BLACK)
    p.ell(544, 334, 552, 342, fill=BLACK)
    for a in (-1, 1):
        p.d.arc([540 + a * 10 - 50, 354, 540 + a * 10 + 50, 470], 200 if a < 0 else 270, 270 if a < 0 else 340, fill=WHITE, width=2)
    p.floor([(0, 412), (W, 412), (W, H), (0, H)])
    p.block(420, 400, 660, 520)
    p.block(790, 400, 910, 430)
    return p


def room_tailor():
    p = Pic()
    p.wall(410, tone=DIM, panel=100)
    # bolts of cloth on shelves
    for sx in (30, 840):
        p.rect(sx, 40, sx + 160, 330, fill=DARK, outline=WHITE, width=3)
        for row in range(3):
            y = 60 + row * 90
            p.line([(sx, y + 64), (sx + 160, y + 64)], fill=WHITE, width=3)
            for i in range(4):
                tone = [WHITE, LIGHT, MID, PALE][(i + row) % 4]
                p.ell(sx + 8 + i * 38, y + 8, sx + 42 + i * 38, y + 62, fill=tone, outline=BLACK)
    # mannequins in tuxedos
    for mx in (240, 330):
        p.ell(mx + 14, 150, mx + 46, 182, fill=LIGHT, outline=BLACK)
        p.poly([(mx, 186), (mx + 60, 186), (mx + 52, 330), (mx + 8, 330)], fill=BLACK, outline=WHITE)
        p.poly([(mx + 22, 186), (mx + 38, 186), (mx + 30, 240)], fill=WHITE)
        p.poly([(mx + 22, 190), (mx + 30, 196), (mx + 38, 190), (mx + 38, 200), (mx + 30, 196),
                (mx + 22, 200)], fill=BLACK)
        p.line([(mx + 30, 330), (mx + 30, 400)], fill=LIGHT, width=4)
        p.ell(mx + 6, 396, mx + 54, 408, fill=LIGHT, outline=BLACK)
    # sign
    p.rect(420, 30, 700, 90, fill=WHITE, outline=BLACK, width=3)
    p.text(560, 38, 'STITCHES & BOLTS', 22, fill=BLACK, anchor='ma')
    p.text(560, 66, 'BESPOKE TAILORING SINCE NEXT TUESDAY', 11, fill=BLACK, anchor='ma')
    # three-way mirror
    p.poly([(700, 120), (760, 110), (760, 400), (700, 390)], fill=PALE, outline=BLACK, width=3)
    p.poly([(760, 110), (820, 120), (820, 390), (760, 400)], fill=WHITE, outline=BLACK, width=3)
    p.line([(712, 160), (740, 200)], fill=WHITE, width=4)
    tailor(p, 470, 170)
    p.deck(410, tone=MID)
    # spools on the floor
    p.ell(150, 470, 190, 490, fill=WHITE, outline=BLACK)
    p.line([(170, 480), (240, 530), (300, 510)], fill=WHITE, width=2)
    p.floor([(0, 424), (W, 424), (W, H), (0, H)])
    p.block(480, 400, 600, 420)
    return p


def room_promenade():
    p = Pic()
    p.wall(390, tone=LIGHT, panel=200)
    p.rect(0, 0, W, 40, fill=DIM)
    for x in range(40, W, 160):
        p.ell(x, 8, x + 30, 30, fill=WHITE, outline=BLACK)
    # the grand doors
    p.rect(800, 80, 1010, 390, fill=BLACK, outline=WHITE, width=6)
    p.line([(905, 80), (905, 390)], fill=WHITE, width=4)
    for x in (840, 960):
        p.ell(x, 220, x + 14, 234, fill=WHITE)
    p.d.arc([800, 30, 1010, 160], 180, 360, fill=WHITE, width=6)
    p.rect(760, 10, 1020, 70, fill=BLACK, outline=WHITE, width=3)
    p.text(890, 16, 'THE VELVET NEBULA', 22, anchor='ma')
    p.text(890, 46, 'GALA TONIGHT - FORMAL DRESS', 12, anchor='ma')
    # posters
    p.rect(60, 90, 220, 300, fill=WHITE, outline=BLACK, width=3)
    p.ell(100, 110, 180, 190, fill=MID, outline=BLACK)
    p.text(140, 200, 'AMBASSADOR', 14, fill=BLACK, anchor='ma')
    p.text(140, 220, 'SOLENNE VEY', 14, fill=BLACK, anchor='ma')
    p.text(140, 250, 'PEACE  -  POISE', 11, fill=BLACK, anchor='ma')
    p.text(140, 268, 'PUNCH', 11, fill=BLACK, anchor='ma')
    p.rect(300, 100, 440, 290, fill=BLACK, outline=WHITE, width=3)
    p.text(370, 120, 'HALCYON', 16, anchor='ma')
    p.text(370, 142, 'CASINO', 16, anchor='ma')
    p.text(370, 180, 'LOSE BIG,', 13, anchor='ma')
    p.text(370, 198, 'SMILE BIGGER', 13, anchor='ma')
    # potted alien plants
    for x in (480, 660):
        p.poly([(x, 330), (x + 50, 330), (x + 42, 390), (x + 8, 390)], fill=MID, outline=BLACK)
        for a in range(-60, 61, 30):
            r = math.radians(a - 90)
            p.line([(x + 25, 330), (x + 25 + 70 * math.cos(r), 330 + 80 * math.sin(r))], fill=DARK, width=8)
            p.ell(x + 25 + 70 * math.cos(r) - 8, 330 + 80 * math.sin(r) - 8,
                  x + 25 + 70 * math.cos(r) + 8, 330 + 80 * math.sin(r) + 8, fill=WHITE, outline=BLACK)
    p.deck(390, tone=DIM)
    # carpet runner to the doors
    p.poly([(860, 390), (950, 390), (1024, 500), (1024, H), (700, H)], fill=BLACK)
    p.line([(860, 390), (700, H)], fill=WHITE, width=3)
    # the velvet rope
    for x in (760, 1000):
        p.rect(x, 380, x + 12, 470, fill=WHITE, outline=BLACK)
        p.ell(x - 6, 370, x + 18, 386, fill=WHITE, outline=BLACK)
    p.d.arc([766, 360, 1006, 460], 20, 160, fill=WHITE, width=6)
    doorbot(p, 650, 250)
    p.floor([(0, 404), (780, 404), (780, H), (0, H)])
    p.block(640, 480, 740, 530)
    return p


def room_ballroom():
    p = Pic()
    p.rect(0, 0, W, 400, fill=DARK)
    for x in range(0, W, 96):
        p.rect(x + 20, 30, x + 76, 320, fill=DIM)
        p.d.arc([x + 20, 10, x + 76, 60], 180, 360, fill=LIGHT, width=3)
    # chandelier
    p.line([(512, 0), (512, 40)], fill=WHITE, width=3)
    p.ell(420, 36, 604, 80, outline=WHITE, width=4)
    for i in range(9):
        x = 430 + i * 20
        p.line([(x, 60), (x, 100 + (i % 3) * 10)], fill=WHITE, width=2)
        p.ell(x - 5, 100 + (i % 3) * 10, x + 5, 114 + (i % 3) * 10, fill=WHITE)
    # guests in silhouette
    for i, gx in enumerate((40, 150, 260, 690, 800, 900)):
        guest(p, gx, 230 + (i % 2) * 10, i % 3)
    # the dais
    p.poly([(330, 400), (360, 370), (664, 370), (694, 400)], fill=PALE, outline=BLACK, width=3)
    p.rect(330, 400, 694, 420, fill=LIGHT, outline=BLACK)
    ambassador(p, 470, 120)
    baron(p, 590, 130)
    p.deck(410, tone=MID)
    # the punch table
    p.rect(90, 380, 300, 400, fill=WHITE, outline=BLACK, width=3)
    p.poly([(90, 400), (300, 400), (290, 470), (100, 470)], fill=PALE, outline=BLACK, width=3)
    for x in range(110, 290, 30):
        p.d.arc([x, 390, x + 30, 420], 0, 180, fill=BLACK, width=2)
    p.ell(140, 320, 250, 390, fill=LIGHT, outline=BLACK, width=3)
    p.rect(140, 318, 250, 350, fill=DARK)
    p.ell(140, 300, 250, 336, fill=MID, outline=BLACK, width=3)
    p.line([(230, 290), (210, 330)], fill=WHITE, width=4)
    p.text(195, 280, 'PUNCH', 14, anchor='ma')
    # the bar and Ink
    p.rect(760, 380, 1024, 470, fill=BLACK, outline=WHITE, width=3)
    p.rect(750, 366, 1024, 384, fill=LIGHT, outline=BLACK)
    for i in range(5):
        p.rect(790 + i * 44, 300, 806 + i * 44, 360, fill=WHITE if i % 2 else PALE, outline=BLACK)
    ink(p, 830, 240)
    p.floor([(0, 424), (W, 424), (W, H), (0, H)])
    p.block(80, 400, 310, 480)
    p.block(740, 400, 1024, 480)
    return p


ROOMS = dict(bridge=room_bridge, lot=room_lot, office=room_office,
             concourse=room_concourse, tailor=room_tailor,
             promenade=room_promenade, ballroom=room_ballroom)


def room_file(key):
    return ROOMS[key]().file()


# ---------------------------------------------------------------------
# sprites

K = 4


def brick_frame(view, phase):
    """Brick Hammerstrom, 40x96. view: down/up/side; phase 0/1"""
    w, h = 40 * K, 96 * K
    img = Image.new('L', (w, h), 0)
    sil = Image.new('L', (w, h), 0)
    d = ImageDraw.Draw(img)
    s = ImageDraw.Draw(sil)

    def S(pts):
        return [(x * K, y * K) for x, y in pts]

    def P(pts, fill, out=BLACK, wd=1.2):
        d.polygon(S(pts), fill=fill)
        s.polygon(S(pts), fill=255)
        d.line(S(pts + [pts[0]]), fill=out, width=int(wd * K))

    def E(x0, y0, x1, y1, fill, out=BLACK, wd=1.2):
        d.ellipse([x0 * K, y0 * K, x1 * K, y1 * K], fill=fill, outline=out, width=int(wd * K))
        s.ellipse([x0 * K, y0 * K, x1 * K, y1 * K], fill=255)

    def L(pts, fill=BLACK, wd=1.2):
        d.line(S(pts), fill=fill, width=int(wd * K))

    st = 3 if phase else 0
    if view in ('down', 'up'):
        # legs and boots
        P([(12, 66), (19, 66), (19 - st * 0.3, 88), (12 - st * 0.3, 88)], DIM)
        P([(21, 66), (28, 66), (28 + st * 0.3, 88 - st), (21 + st * 0.3, 88 - st)], DIM)
        P([(10 - st * 0.3, 87), (20 - st * 0.3, 87), (20 - st * 0.3, 95), (8 - st * 0.3, 95)], BLACK, WHITE, 0.6)
        P([(20 + st * 0.3, 87 - st), (30 + st * 0.3, 87 - st), (32 + st * 0.3, 95 - st), (20 + st * 0.3, 95 - st)], BLACK, WHITE, 0.6)
        # tunic: broad (padded) shoulders, a corseted waist
        P([(5, 42), (35, 42), (32, 58), (29, 66), (11, 66), (8, 58)], PALE)
        # arms
        a = 2 if phase else -2
        P([(5, 42), (9, 44), (8, 64 + a), (3, 64 + a)], PALE)
        P([(31, 44), (35, 42), (37, 64 - a), (32, 64 - a)], PALE)
        E(2, 63 + a, 9, 70 + a, WHITE)
        E(31, 63 - a, 38, 70 - a, WHITE)
        # belt
        P([(10, 62), (30, 62), (30, 66), (10, 66)], BLACK, BLACK)
        if view == 'down':
            d.rectangle([18 * K, 62 * K, 22 * K, 66 * K], fill=WHITE)
            # open collar, chest hair hint, the medallion
            P([(16, 42), (24, 42), (20, 52)], LIGHT)
            L([(18, 45), (19, 47)], BLACK, 0.6)
            L([(22, 45), (21, 47)], BLACK, 0.6)
            E(18, 50, 22, 54, WHITE, BLACK, 0.8)
            # star emblem on the chest
            cx, cy = 28, 48
            pts = []
            for i in range(10):
                r = 3.2 if i % 2 == 0 else 1.4
                t = math.radians(-90 + i * 36)
                pts.append((cx + r * math.cos(t), cy + r * math.sin(t)))
            d.polygon(S(pts), fill=BLACK)
        else:
            L([(20, 44), (20, 60)], DIM, 0.8)
        # neck and head: a lantern jaw
        P([(17, 36), (23, 36), (23, 43), (17, 43)], WHITE)
        if view == 'down':
            P([(11, 14), (29, 14), (30, 28), (27, 36), (13, 36), (10, 28)], WHITE)
            L([(14, 21), (18, 20)], BLACK, 1.0)
            L([(22, 20), (26, 21)], BLACK, 1.0)
            E(15, 23, 17.5, 25.5, BLACK, BLACK, 0.4)
            E(22.5, 23, 25, 25.5, BLACK, BLACK, 0.4)
            L([(20, 25), (19, 29), (21, 29)], BLACK, 0.6)
            L([(14, 31), (17, 33), (23, 33), (26, 31)], BLACK, 0.9)   # grin
            L([(17, 32), (23, 32)], WHITE, 0.6)
            L([(20, 35), (20, 36)], BLACK, 0.6)                       # chin dimple
            # the toupee: a towering wave
            P([(9, 18), (8, 9), (13, 3), (22, 0), (31, 3), (33, 10), (31, 18), (27, 12), (18, 13), (12, 14)], BLACK, BLACK)
            L([(14, 6), (22, 3), (29, 6)], WHITE, 0.8)
            L([(12, 10), (17, 7)], WHITE, 0.6)
        else:
            P([(11, 14), (29, 14), (30, 28), (27, 36), (13, 36), (10, 28)], WHITE)
            P([(9, 24), (8, 9), (13, 3), (22, 0), (31, 3), (33, 10), (31, 26), (26, 30), (14, 30)], BLACK, BLACK)
            L([(14, 8), (20, 16), (26, 8)], WHITE, 0.6)
    else:   # side view facing right
        sw = 5 if phase else -5
        P([(14, 64), (21, 64), (21 + sw, 88), (15 + sw, 88)], DIM)
        P([(16, 64), (23, 64), (21 - sw, 88), (15 - sw, 88)], DIM)
        P([(13 + sw, 87), (24 + sw, 87), (26 + sw, 95), (13 + sw, 95)], BLACK, WHITE, 0.6)
        P([(13 - sw, 87), (24 - sw, 87), (26 - sw, 95), (13 - sw, 95)], BLACK, WHITE, 0.6)
        # chest thrust out
        P([(12, 42), (24, 42), (29, 50), (26, 60), (24, 66), (13, 66), (11, 56)], PALE)
        P([(12, 61), (25, 61), (24, 66), (13, 66)], BLACK, BLACK)
        cx, cy = 23, 48
        pts = []
        for i in range(10):
            r = 3.0 if i % 2 == 0 else 1.3
            t = math.radians(-90 + i * 36)
            pts.append((cx + r * math.cos(t), cy + r * math.sin(t)))
        d.polygon(S(pts), fill=BLACK)
        aw = -4 if phase else 4
        P([(15, 44), (20, 44), (20 + aw, 62), (15 + aw, 62)], PALE)
        E(14 + aw, 60, 21 + aw, 67, WHITE)
        P([(15, 36), (21, 36), (21, 43), (15, 43)], WHITE)
        # profile: a heroic jaw jutting right
        P([(12, 14), (25, 13), (27, 20), (30, 24), (27, 26), (28, 30), (32, 33), (27, 37), (16, 37), (12, 30)], WHITE)
        E(21, 19, 23.5, 21.5, BLACK, BLACK, 0.4)
        L([(20, 17), (25, 17)], BLACK, 1.0)
        L([(24, 31), (28, 31)], BLACK, 0.8)
        P([(10, 26), (9, 10), (14, 3), (24, 0), (33, 4), (35, 10), (28, 12), (22, 13), (14, 16), (13, 26)], BLACK, BLACK)
        L([(16, 6), (24, 3), (31, 6)], WHITE, 0.8)
        E(13, 21, 17, 27, WHITE, BLACK, 0.8)    # ear
    img = img.resize((40, 96), Image.LANCZOS)
    sil = sil.resize((40, 96), Image.LANCZOS)
    return img, sil


def obj_sprite(kind):
    w, h = {'spray': (16, 32), 'medals': (24, 20), 'form': (16, 16),
            'coffee': (16, 20)}[kind]
    img = Image.new('L', (w * K, h * K), 0)
    sil = Image.new('L', (w * K, h * K), 0)
    d = ImageDraw.Draw(img)
    s = ImageDraw.Draw(sil)

    def R(x0, y0, x1, y1, fill, out=BLACK):
        d.rectangle([x0 * K, y0 * K, x1 * K, y1 * K], fill=fill, outline=out, width=K)
        s.rectangle([x0 * K, y0 * K, x1 * K, y1 * K], fill=255)

    def E(x0, y0, x1, y1, fill, out=BLACK):
        d.ellipse([x0 * K, y0 * K, x1 * K, y1 * K], fill=fill, outline=out, width=K)
        s.ellipse([x0 * K, y0 * K, x1 * K, y1 * K], fill=255)

    if kind == 'spray':
        R(4, 8, 12, 31, WHITE)
        R(6, 3, 10, 8, BLACK, WHITE)
        R(8, 0, 11, 3, WHITE)
        d.rectangle([4 * K, 14 * K, 12 * K, 22 * K], fill=BLACK)
        d.line([(5 * K, 18 * K), (11 * K, 18 * K)], fill=WHITE, width=K)
    elif kind == 'medals':
        R(0, 4, 23, 19, BLACK, WHITE)
        R(1, 0, 22, 4, DIM, WHITE)
        for i in range(4):
            E(2 + i * 5, 9, 6 + i * 5, 13, WHITE)
    elif kind == 'form':
        R(1, 1, 14, 15, WHITE)
        for i in range(4):
            d.line([(3 * K, (4 + i * 3) * K), (12 * K, (4 + i * 3) * K)], fill=BLACK, width=K // 2)
    elif kind == 'coffee':
        R(3, 6, 12, 19, WHITE)
        E(11, 9, 15, 15, None)
        d.line([(6 * K, 4 * K), (5 * K, 0)], fill=WHITE, width=K)
        s.line([(6 * K, 4 * K), (5 * K, 0)], fill=255, width=K)
        d.line([(9 * K, 4 * K), (10 * K, 0)], fill=WHITE, width=K)
        s.line([(9 * K, 4 * K), (10 * K, 0)], fill=255, width=K)
    return img.resize((w, h), Image.LANCZOS), sil.resize((w, h), Image.LANCZOS)


def pack_sprite(img, sil, flip=False):
    if flip:
        img = img.transpose(Image.FLIP_LEFT_RIGHT)
        sil = sil.transpose(Image.FLIP_LEFT_RIGHT)
    w, h = img.size
    rows = dither(img)
    m = sil.load()
    out = bytearray([w // 8, h])
    for r in rows:
        out += r
    for y in range(h):
        b = bytearray(w // 8)
        for x in range(w):
            if m[x, y] > 96:
                b[x >> 3] |= 0x80 >> (x & 7)
        out += b
    return out


def sprites():
    """returns (brick.spr bytes, name -> index)"""
    blobs = []
    names = {}
    # Brick: 0..1 down, 2..3 up, 4..5 left, 6..7 right
    for view, flip in (('down', False), ('up', False), ('side', True), ('side', False)):
        for ph in (0, 1):
            blobs.append(pack_sprite(*brick_frame(view, ph), flip=flip))
    for kind in ('spray', 'medals', 'form', 'coffee'):
        names[kind] = len(blobs)
        blobs.append(pack_sprite(*obj_sprite(kind)))
    out = bytearray(struct.pack('>HH', len(blobs), sum(len(b) for b in blobs)))
    off = 0
    for b in blobs:
        out += struct.pack('>H', off)
        off += len(b)
    for b in blobs:
        out += b
    return bytes(out), names


def sprite_sheet(path):
    """preview of all sprites, for eyeballing"""
    data, _ = sprites()
    n = struct.unpack('>H', data[:2])[0]
    offs = [struct.unpack('>H', data[4 + 2 * i:6 + 2 * i])[0] for i in range(n)]
    base = 4 + 2 * n
    sheet = Image.new('L', (60 * n, 110), 90)
    for i, o in enumerate(offs):
        p = base + o
        w, h = data[p], data[p + 1]
        img = Image.new('1', (w * 8, h))
        img.frombytes(bytes(data[p + 2:p + 2 + w * h]))
        msk = Image.new('1', (w * 8, h))
        msk.frombytes(bytes(data[p + 2 + w * h:p + 2 + 2 * w * h]))
        sheet.paste(img.convert('L'), (i * 60 + 5, 5), msk)
    sheet.resize((sheet.width * 3, sheet.height * 3), Image.NEAREST).save(path)
