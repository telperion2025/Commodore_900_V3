/*
 * gfx.c - band compositor for the C900 hi-res screen.
 *
 * The 1024x800 bitmap is 100 KB, more than a Coherent process may hold
 * in its 64 KB data segment, so nothing shadows the whole screen.
 * Instead a dirty rectangle is repainted in horizontal bands: the scene
 * is drawn from scratch into a small buffer that covers only the band
 * (clipped primitives below), then the buffer is written to /dev/mem.
 * Full-width bands go out in one write; narrow ones a row at a time.
 */
#include "lr.h"

char gband[BANDH * PITCH];
int gbx0, gbx1, gby0, gby1, gbw;
char g_nbuf[12];

static int revtab[256];
static int lmask[9] = { 0xFF, 0x7F, 0x3F, 0x1F, 0x0F, 0x07, 0x03, 0x01, 0x00 };

#define NDIRTY 12
static int dx0[NDIRTY], dx1[NDIRTY], dy0[NDIRTY], dy1[NDIRTY];
static int ndirty;

void scene();
static void sp_init();

void
g_init()
{
	int i, j, v, r;

	for (i = 0; i < 256; i++) {
		v = i;
		r = 0;
		for (j = 0; j < 8; j++) {
			r = (r << 1) | (v & 1);
			v >>= 1;
		}
		revtab[i] = r;
	}
	ndirty = 0;
	sp_init();
}

/* set/clear/xor bits xa..xb-1 (absolute pixels, already clipped) in
 * row p; mode 3 ors in the pattern byte pat */
static void
rowop(p, xa, xb, mode, pat)
char *p;
int xa, xb, mode, pat;
{
	int ba, bb, m, i;

	if (xa >= xb)
		return;
	ba = xa >> 3;
	bb = (xb - 1) >> 3;
	for (i = ba; i <= bb; i++) {
		m = 0xFF;
		if (i == ba)
			m &= lmask[xa & 7];
		if (i == bb)
			m &= ~lmask[((xb - 1) & 7) + 1] & 0xFF;
		if (mode == 1)
			p[i] |= m;
		else if (mode == 0)
			p[i] &= ~m;
		else if (mode == 2)
			p[i] ^= m;
		else
			p[i] |= m & pat;
	}
}

/* filled rectangle; mode 0 clear, 1 set, 2 xor, 3 checker, 4 sparse dots */
void
g_rect(x, y, w, h, mode)
int x, y, w, h, mode;
{
	int ya, yb, xa, xb, yy, pat;
	char *p;

	ya = y < gby0 ? gby0 : y;
	yb = y + h > gby1 ? gby1 : y + h;
	xa = x < gbx0 * 8 ? gbx0 * 8 : x;
	xb = x + w > gbx1 * 8 ? gbx1 * 8 : x + w;
	if (ya >= yb || xa >= xb)
		return;
	for (yy = ya; yy < yb; yy++) {
		p = gband + (yy - gby0) * PITCH;
		pat = 0;
		if (mode == 3)
			pat = (yy & 1) ? 0x55 : 0xAA;
		else if (mode == 4)
			pat = ((yy & 3) == 0) ? 0x88 : (((yy & 3) == 2) ? 0x22 : 0);
		if (mode >= 3 && !pat)
			continue;
		rowop(p, xa, xb, mode >= 3 ? 3 : mode, pat);
	}
}

void
g_hline(x, y, w)
int x, y, w;
{
	g_rect(x, y, w, 1, 1);
}

void
g_vline(x, y, h)
int x, y, h;
{
	g_rect(x, y, 1, h, 1);
}

void
g_box(x, y, w, h)
int x, y, w, h;
{
	g_rect(x, y, w, 1, 1);
	g_rect(x, y + h - 1, w, 1, 1);
	g_rect(x, y, 1, h, 1);
	g_rect(x + w - 1, y, 1, h, 1);
}

#define SPRW	6	/* bytes a row: a zero, the four sprite bytes, a zero */
#define SPRB	(8 * 48 * SPRW + 8 * 32 * SPRW)
static char sdat[2][SPRB], smsk[2][SPRB];
static char shr8[8][256], shl8[8][256];	/* b >> s, (b << (8 - s)) & 0xFF */

static int
spoff(img)
int img;
{
	return img < 8 ? img * (48 * SPRW) : 8 * 48 * SPRW + (img - 8) * (32 * SPRW);
}

static void
sp_init()
{
	int img, h, r, j, o, b[4], m[4];
	unsigned *src;
	long v, hv;

	for (j = 0; j < 8; j++)
		for (r = 0; r < 256; r++) {
			shr8[j][r] = r >> j;
			shl8[j][r] = (r << (8 - j)) & 0xFF;
		}
	for (img = 0; img < 16; img++) {
		h = img < 8 ? 48 : 32;
		src = img < 8 ? plspr + img * 96 : rbspr + (img - 8) * 64;
		o = spoff(img);
		for (r = 0; r < h; r++, o += SPRW) {
			b[0] = (src[r * 2] >> 8) & 0xFF;
			b[1] = src[r * 2] & 0xFF;
			b[2] = (src[r * 2 + 1] >> 8) & 0xFF;
			b[3] = src[r * 2 + 1] & 0xFF;
			v = ((long)b[0] << 24) | ((long)b[1] << 16) |
			    ((long)b[2] << 8) | (long)b[3];
			hv = v | (v << 1) | ((v >> 1) & 0x7FFFFFFFL);
			for (j = 0; j < 4; j++)
				m[j] = (int)(hv >> (24 - 8 * j)) & 0xFF;
			for (j = 0; j < SPRW; j++) {
				sdat[0][o + j] = smsk[0][o + j] = 0;
				sdat[1][o + j] = smsk[1][o + j] = 0;
			}
			for (j = 0; j < 4; j++) {
				sdat[0][o + 1 + j] = b[j];
				smsk[0][o + 1 + j] = m[j];
				sdat[1][o + 1 + j] = revtab[b[3 - j]];
				smsk[1][o + 1 + j] = revtab[m[3 - j]];
			}
		}
	}
}

/*
 * Sprites: 32 pixels wide, Juno's eight frames (48 rows) are images
 * 0-7 and the robots' (32 rows) 8-15. Rows are kept as bytes, facing
 * both ways, each with a one-pixel halo mask; output byte j of a row
 * is made from source bytes j-1 and j (the padding makes both exist).
 * flags: 1 face left (mirror), 2 clear the halo first.
 */
void
g_spr(x, y, img, flags)
int x, y, img, flags;
{
	register char *pp, *dd, *mm;
	register int j, c, k, pc, pk, km;
	register char *sr, *sl;
	int h, ya, yb, r, bx, sh, ja, n;
	char *d, *m, *p;

	h = img < 8 ? 48 : 32;
	ya = y < gby0 ? gby0 : y;
	yb = y + h > gby1 ? gby1 : y + h;
	if (ya >= yb)
		return;
	bx = ((x + 256) >> 3) - 32;
	sh = (x + 256) & 7;
	ja = gbx0 - bx;
	if (ja < 0)
		ja = 0;
	n = gbx1 - bx;
	if (n > 5)
		n = 5;
	n -= ja;
	if (n <= 0)
		return;
	sr = shr8[sh];
	sl = shl8[sh];
	d = sdat[flags & 1] + spoff(img) + (ya - y) * SPRW + ja;
	m = (flags & 2) ? smsk[flags & 1] + spoff(img) + (ya - y) * SPRW + ja : d;
	p = gband + (ya - gby0) * PITCH + bx + ja;
	for (r = yb - ya; r > 0; r--, d += SPRW, m += SPRW, p += PITCH) {
		dd = d;
		mm = m;
		pp = p;
		pc = *dd++ & 0xFF;
		pk = *mm++ & 0xFF;
		for (j = n; j > 0; j--) {
			c = *dd++ & 0xFF;
			k = *mm++ & 0xFF;
			km = sr[k] | sl[pk];
			if (km)
				*pp = (*pp & ~km) | sr[c] | sl[pc];
			pp++;
			pc = c;
			pk = k;
		}
	}
}

/* 8x8 font, scale 1..3; lower case prints as upper case */
void
g_text(x, y, s, scale)
int x, y;
char *s;
int scale;
{
	int c, r, i, bits, k, yy, ya, yb;
	unsigned w;

	if (y + 8 * scale <= gby0 || y >= gby1)
		return;
	for (; *s; s++, x += 8 * scale) {
		c = *s & 0x7F;
		if (c >= 'a' && c <= 'z')
			c -= 32;
		if (c < 32 || c > 95)
			c = '?';
		if (c == ' ')
			continue;
		for (r = 0; r < 8; r++) {
			w = font[(c - 32) * 4 + (r >> 1)];
			bits = (r & 1) ? (w & 0xFF) : ((w >> 8) & 0xFF);
			if (!bits)
				continue;
			ya = y + r * scale;
			yb = ya + scale;
			for (yy = ya; yy < yb; yy++) {
				if (yy < gby0 || yy >= gby1)
					continue;
				for (i = 0; i < 8; i++) {
					if (bits & (0x80 >> i)) {
						k = x + i * scale;
						g_rect(k, yy, scale, 1, 1);
					}
				}
			}
		}
	}
}

int
g_tlen(s, scale)
char *s;
int scale;
{
	int n;

	for (n = 0; s[n]; n++)
		;
	return n * 8 * scale;
}

/* decimal into g_nbuf, zero padded to width w (0 = none) */
void
g_num(v, w)
int v, w;
{
	char t[8];
	int n, i;

	n = 0;
	if (v < 0)
		v = 0;
	do {
		t[n++] = '0' + v % 10;
		v /= 10;
	} while (v && n < 7);
	while (n < w && n < 7)
		t[n++] = '0';
	for (i = 0; i < n; i++)
		g_nbuf[i] = t[n - 1 - i];
	g_nbuf[n] = 0;
}

/* room background straight from the tile map (the hot path) */
void
g_tiles()
{
	register char *p;
	register int bx, e;
	register unsigned w0, w1;
	int y, ya, yb, py, t;
	char *row;
	unsigned *tp, *tp0;

	ya = gby0 < PY0 ? PY0 : gby0;
	yb = gby1 > PY0 + PLH ? PY0 + PLH : gby1;
	for (y = ya; y < yb; y++) {
		py = (y - PY0) & 31;
		p = gband + (y - gby0) * PITCH + gbx0;
		row = wmap[(y - PY0) >> 5];
		tp0 = tiles + (py << 1);
		for (bx = gbx0; bx < gbx1; ) {
			t = row[bx >> 2];
			e = (bx | 3) + 1;
			if (e > gbx1)
				e = gbx1;
			if (!t) {
				for (; bx < e; bx++)
					*p++ = 0;
				continue;
			}
			tp = tp0 + (t << 6);
			w0 = tp[0];
			w1 = tp[1];
			if ((bx & 3) == 0 && e - bx == 4) {
				*p++ = w0 >> 8;
				*p++ = w0;
				*p++ = w1 >> 8;
				*p++ = w1;
				bx += 4;
				continue;
			}
			for (; bx < e; bx++) {
				if ((bx & 3) == 0)
					*p++ = w0 >> 8;
				else if ((bx & 3) == 1)
					*p++ = w0;
				else if ((bx & 3) == 2)
					*p++ = w1 >> 8;
				else
					*p++ = w1;
			}
		}
	}
}

/*
 * Repaint byte columns bx0..bx1-1 of rows y0..y1-1. The band buffer
 * always holds whole scanlines: for a narrow rectangle the rows are
 * first read back from the screen, only the dirty columns are redrawn,
 * and the rows go out again in one write. Two system calls a band
 * instead of two a row.
 */
void
g_paint(bx0, bx1, y0, y1)
int bx0, bx1, y0, y1;
{
	register char *p, *q;
	register int w;
	int y, n, r;
	long off;

	if (bx0 < 0)
		bx0 = 0;
	if (bx1 > PITCH)
		bx1 = PITCH;
	if (y0 < 0)
		y0 = 0;
	if (y1 > SCRH)
		y1 = SCRH;
	if (bx0 >= bx1 || y0 >= y1)
		return;
	gbx0 = bx0;
	gbx1 = bx1;
	gbw = bx1 - bx0;
	for (y = y0; y < y1; y += BANDH) {
		gby0 = y;
		gby1 = y + BANDH > y1 ? y1 : y + BANDH;
		n = (gby1 - gby0) * PITCH;
		off = (long)gby0 * PITCH;
		if (gbw < PITCH && !pl_row(0))
			pl_get(off, gband, n);
		for (r = 0; r < gby1 - gby0; r++) {
			/* a room's tiles cover the play area whole */
			if (gview == V_ROOM && gby0 + r >= PY0 && gby0 + r < PY0 + PLH)
				continue;
			p = gband + r * PITCH + bx0;
			for (w = gbw; w > 0; w--)
				*p++ = 0;
		}
		scene();
		if (!pl_row(0)) {
			pl_put(off, gband, n);
			continue;
		}
		/* straight into the mapped screen, dirty columns only */
		for (r = gby0; r < gby1; r++) {
			p = gband + (r - gby0) * PITCH + bx0;
			q = pl_row(r) + bx0;
			for (w = gbw; w > 0; w--)
				*q++ = *p++;
		}
	}
}

/* note a pixel rectangle as needing a repaint (merged when they touch) */
void
g_dirty(x, y, w, h)
int x, y, w, h;
{
	int a0, a1, b0, b1, i;

	if (w <= 0 || h <= 0)
		return;
	a0 = x < 0 ? 0 : x >> 3;
	a1 = (x + w + 7) >> 3;
	b0 = y;
	b1 = y + h;
	for (i = 0; i < ndirty; i++) {
		if (a0 <= dx1[i] && a1 >= dx0[i] && b0 <= dy1[i] + 4 && b1 + 4 >= dy0[i]) {
			if (a0 < dx0[i]) dx0[i] = a0;
			if (a1 > dx1[i]) dx1[i] = a1;
			if (b0 < dy0[i]) dy0[i] = b0;
			if (b1 > dy1[i]) dy1[i] = b1;
			return;
		}
	}
	if (ndirty == NDIRTY) {
		i = NDIRTY - 1;
		if (a0 < dx0[i]) dx0[i] = a0;
		if (a1 > dx1[i]) dx1[i] = a1;
		if (b0 < dy0[i]) dy0[i] = b0;
		if (b1 > dy1[i]) dy1[i] = b1;
		return;
	}
	dx0[ndirty] = a0;
	dx1[ndirty] = a1;
	dy0[ndirty] = b0;
	dy1[ndirty] = b1;
	ndirty++;
}

void
g_flush()
{
	int i, a0, a1;

	for (i = 0; i < ndirty; i++) {
		a0 = dx0[i];
		a1 = dx1[i];
		if (a1 - a0 > 100) {
			a0 = 0;
			a1 = PITCH;
		}
		g_paint(a0, a1, dy0[i], dy1[i]);
	}
	ndirty = 0;
}
