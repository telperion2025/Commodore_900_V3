/*
 * gfx.c - band renderer for the C900 hi-res bitmap.
 *
 * The bitmap is 1024x800, 1 bit per pixel, 128 bytes per scanline,
 * MSB = leftmost pixel, 1 = lit.  A process gets at most 64 KB of
 * data, so there is no shadow copy of the 100 KB screen: each screen
 * is redrawn one 16-scanline band at a time into a 2 KB buffer, and
 * each finished band goes to /dev/mem in ONE lseek+write.
 *
 * Every primitive clips to the current band (rows bandy..bandy+15).
 */
#include <stdio.h>
#include "tw.h"

int open();
int read();
int write();
int close();
long lseek();

unsigned char band[BANDH * FB_PITCH];
int bandy;
static char dirty[NBANDS];
static int memfd = -1;

#ifdef HOST
unsigned char hostfb[FB_PITCH * (long)FB_H];
#endif

int fbopen()
{
#ifdef HOST
	memfd = 1;
#else
	memfd = open("/dev/mem", 2);
#endif
	return memfd;
}

void fbclose()
{
#ifndef HOST
	if (memfd >= 0)
		close(memfd);
#endif
	memfd = -1;
}

static void bandout()
{
#ifdef HOST
	long off;
	int i;

	off = (long)bandy * FB_PITCH;
	for (i = 0; i < BANDH * FB_PITCH; i++)
		hostfb[off + i] = band[i];
#else
	lseek(memfd, FB_BASE + (long)bandy * FB_PITCH, 0);
	write(memfd, band, BANDH * FB_PITCH);
#endif
}

void markdirty(y0, y1)
int y0, y1;
{
	int b;

	if (y0 < 0)
		y0 = 0;
	if (y1 > FB_H - 1)
		y1 = FB_H - 1;
	for (b = y0 / BANDH; b <= y1 / BANDH; b++)
		dirty[b] = 1;
}

void markall()
{
	markdirty(0, FB_H - 1);
}

extern void drawscene();

/* redraw and send every dirty band */
void present()
{
	int b, i;

	for (b = 0; b < NBANDS; b++) {
		if (!dirty[b])
			continue;
		dirty[b] = 0;
		bandy = b * BANDH;
		for (i = 0; i < BANDH * FB_PITCH; i++)
			band[i] = 0;
		drawscene();
		bandout();
	}
}

void redraw()
{
	markall();
	present();
}

/* ---------------------------------------------------------------- */

void pset(x, y)
int x, y;
{
	int r;

	r = y - bandy;
	if (r < 0 || r >= BANDH || x < 0 || x >= FB_W)
		return;
	band[r * FB_PITCH + (x >> 3)] |= 0x80 >> (x & 7);
}

static unsigned char lmask[8] = {
	0xFF, 0x7F, 0x3F, 0x1F, 0x0F, 0x07, 0x03, 0x01
};
static unsigned char rmask[8] = {
	0x80, 0xC0, 0xE0, 0xF0, 0xF8, 0xFC, 0xFE, 0xFF
};

/*
 * Span x0..x1 on band row r with byte pattern pat.
 * op 0 = set (or), 1 = clear, 2 = xor.
 */
static void rowspan(r, x0, x1, pat, op)
int r, x0, x1, pat, op;
{
	unsigned char *p;
	int b0, b1, b;
	unsigned m;

	if (x0 < 0)
		x0 = 0;
	if (x1 > FB_W - 1)
		x1 = FB_W - 1;
	if (x0 > x1)
		return;
	p = &band[r * FB_PITCH];
	b0 = x0 >> 3;
	b1 = x1 >> 3;
	for (b = b0; b <= b1; b++) {
		m = 0xFF;
		if (b == b0)
			m &= lmask[x0 & 7];
		if (b == b1)
			m &= rmask[x1 & 7];
		if (op == 0)
			p[b] |= m & pat;
		else if (op == 1)
			p[b] &= ~m;
		else
			p[b] ^= m & pat;
	}
}

void hspan(x0, x1, y, pat, op)
int x0, x1, y, pat, op;
{
	int r;

	r = y - bandy;
	if (r < 0 || r >= BANDH)
		return;
	if (x0 > x1) {
		r = x0; x0 = x1; x1 = r;
		r = y - bandy;
	}
	rowspan(r, x0, x1, pat, op);
}

void hline(x0, x1, y)
int x0, x1, y;
{
	hspan(x0, x1, y, 0xFF, 0);
}

void vline(x, y0, y1)
int x, y0, y1;
{
	int y, t;

	if (y0 > y1) {
		t = y0; y0 = y1; y1 = t;
	}
	if (y0 < bandy)
		y0 = bandy;
	if (y1 > bandy + BANDH - 1)
		y1 = bandy + BANDH - 1;
	for (y = y0; y <= y1; y++)
		pset(x, y);
}

/* Bresenham, skipped entirely when it misses the band */
void gline(x0, y0, x1, y1)
int x0, y0, x1, y1;
{
	int dx, dy, sx, sy, err, e2;

	if (y0 == y1) {
		hline(x0, x1, y0);
		return;
	}
	if (x0 == x1) {
		vline(x0, y0, y1);
		return;
	}
	if ((y0 < bandy && y1 < bandy) ||
	    (y0 >= bandy + BANDH && y1 >= bandy + BANDH))
		return;
	dx = x1 - x0; if (dx < 0) dx = -dx;
	dy = y1 - y0; if (dy < 0) dy = -dy;
	sx = x0 < x1 ? 1 : -1;
	sy = y0 < y1 ? 1 : -1;
	err = dx - dy;
	for (;;) {
		pset(x0, y0);
		if (x0 == x1 && y0 == y1)
			break;
		e2 = err + err;
		if (e2 > -dy) {
			err -= dy;
			x0 += sx;
		}
		if (e2 < dx) {
			err += dx;
			y0 += sy;
		}
	}
}

void grect(x0, y0, x1, y1)
int x0, y0, x1, y1;
{
	hline(x0, x1, y0);
	hline(x0, x1, y1);
	vline(x0, y0, y1);
	vline(x1, y0, y1);
}

/* 4-row dither patterns: 0 clear .. 4 solid, 5 water, 6 hatch */
static unsigned char pats[7][4] = {
	{ 0x00, 0x00, 0x00, 0x00 },
	{ 0x88, 0x00, 0x22, 0x00 },
	{ 0xAA, 0x55, 0xAA, 0x55 },
	{ 0x77, 0xFF, 0xDD, 0xFF },
	{ 0xFF, 0xFF, 0xFF, 0xFF },
	{ 0x00, 0x66, 0x99, 0x00 },
	{ 0x11, 0x22, 0x44, 0x88 }
};

/*
 * Filled rectangle.  pat 0..6 as above; op 0 set, 1 clear, 2 xor.
 */
void gfill(x0, y0, x1, y1, pat, op)
int x0, y0, x1, y1, pat, op;
{
	int y;

	if (y0 < bandy)
		y0 = bandy;
	if (y1 > bandy + BANDH - 1)
		y1 = bandy + BANDH - 1;
	for (y = y0; y <= y1; y++)
		rowspan(y - bandy, x0, x1, op == 1 ? 0xFF :
		    pats[pat][y & 3], op);
}

/*
 * Text with the 8x16 font, scale 1.  Fast path for byte-aligned x.
 */
void gtext(x, y, s, flags)
int x, y;
char *s;
int flags;
{
	int r, gr, c;
	unsigned char g, *p;
	int sh, bx;

	if (y + 16 <= bandy || y >= bandy + BANDH)
		return;
	for (; *s; s++, x += 8) {
		if (x < 0 || x > FB_W - 8)
			continue;
		c = *s & 0x7F;
		if (c < 32)
			c = 32;
		for (r = 0; r < BANDH; r++) {
			gr = bandy + r - y;
			if (gr < 0 || gr > 15)
				continue;
			g = font8x16[(c - 32) * 16 + gr];
			if (flags & T_BOLD)
				g |= g >> 1;
			if ((flags & T_UL) && gr == 14)
				g = 0xFF;
			p = &band[r * FB_PITCH];
			bx = x >> 3;
			sh = x & 7;
			if (sh == 0) {
				if (flags & T_INV)
					p[bx] = ~g;
				else
					p[bx] |= g;
			} else if (flags & T_INV) {
				/* on a filled background: cut the glyph out */
				p[bx] &= ~(g >> sh);
				if (bx + 1 < FB_PITCH)
					p[bx + 1] &= ~((g << (8 - sh)) & 0xFF);
			} else {
				p[bx] |= g >> sh;
				if (bx + 1 < FB_PITCH)
					p[bx + 1] |= (g << (8 - sh)) & 0xFF;
			}
		}
	}
}

/* centred on x */
void gtextc(x, y, s, flags)
int x, y;
char *s;
int flags;
{
	gtext(x - s_len(s) * 4, y, s, flags);
}

/* scaled text, each font pixel a sc x sc block (title lettering) */
void gbigtext(x, y, s, sc)
int x, y;
char *s;
int sc;
{
	int r, col, gr, c, px;
	unsigned char g;

	if (y + 16 * sc <= bandy || y >= bandy + BANDH)
		return;
	for (; *s; s++, x += 8 * sc) {
		c = *s & 0x7F;
		if (c < 32)
			c = 32;
		for (r = 0; r < BANDH; r++) {
			gr = (bandy + r - y);
			if (gr < 0 || gr >= 16 * sc)
				continue;
			g = font8x16[(c - 32) * 16 + gr / sc];
			for (col = 0; col < 8; col++)
				if (g & (0x80 >> col)) {
					px = x + col * sc;
					rowspan(r, px, px + sc - 1, 0xFF, 0);
				}
		}
	}
}

/* quarter-wave sine table, 0..90 degrees in 16 steps, scaled 1000 */
static int qsin[17] = {
	0, 98, 195, 290, 383, 471, 556, 634, 707,
	773, 831, 882, 924, 957, 981, 995, 1000
};

/* sine of a in 64ths of a turn, scaled 1000 */
int sine(a)
int a;
{
	a &= 63;
	if (a < 16)
		return qsin[a];
	if (a < 32)
		return qsin[32 - a];
	if (a < 48)
		return -qsin[a - 32];
	return -qsin[64 - a];
}

void gcircle(cx, cy, rad)
int cx, cy, rad;
{
	int x, y, err;

	if (cy + rad < bandy || cy - rad >= bandy + BANDH)
		return;
	x = rad;
	y = 0;
	err = 1 - rad;
	while (x >= y) {
		pset(cx + x, cy + y); pset(cx - x, cy + y);
		pset(cx + x, cy - y); pset(cx - x, cy - y);
		pset(cx + y, cy + x); pset(cx - y, cy + x);
		pset(cx + y, cy - x); pset(cx - y, cy - x);
		y++;
		if (err < 0)
			err += 2 * y + 1;
		else {
			x--;
			err += 2 * (y - x) + 1;
		}
	}
}

/*
 * Copy one band-high strip of the screen from srcy to dsty through
 * /dev/mem (used to scroll the terminal without redrawing it).
 */
void fbcopy(srcy, dsty)
int srcy, dsty;
{
#ifdef HOST
	long s, d;
	int i;

	s = (long)srcy * FB_PITCH;
	d = (long)dsty * FB_PITCH;
	for (i = 0; i < BANDH * FB_PITCH; i++)
		hostfb[d + i] = hostfb[s + i];
#else
	lseek(memfd, FB_BASE + (long)srcy * FB_PITCH, 0);
	read(memfd, band, BANDH * FB_PITCH);
	lseek(memfd, FB_BASE + (long)dsty * FB_PITCH, 0);
	write(memfd, band, BANDH * FB_PITCH);
#endif
}
