/*
 * render.c - 1-bit raycaster for the C900 hi-res screen.
 *
 * One ray per 4-pixel nibble.  Each ray becomes a short list of
 * vertical runs (ceiling bands, wall cells, floor bands), each run one
 * dithered shade.  Two rays share a byte, so a byte column is filled
 * by merging the two run lists and writing one whole byte per row:
 * the inner loop is a store and a pointer step, nothing per pixel.
 */
#include "ray.h"
#include "trig.h"

unsigned char fb[VH][VWB];
unsigned char map[MAPH][MAPW];
unsigned char doorpos[MAPH][MAPW];
int zbuf[NRAY];
int px, py, pang;
int nspr;
int sprx[MAXSPR], spry[MAXSPR], sprimg[MAXSPR];

/* textures: 8 columns (u) by 8 cells (v), shade 0 (black) .. 16
   (white), one char per cell: 0-9 then a-g.  Row strings run top to
   bottom; each string is one v cell across the 8 u columns. */
extern char *textab[NTEX][8];
/* sprites: 16 columns by 16 cells, '.' = transparent */
extern char *sprtab[][16];

/* Bayer 4x4 thresholds: a pixel is lit when shade > threshold */
static int bayer[4][4] = {
	{ 0,  8,  2, 10},
	{12,  4, 14,  6},
	{ 3, 11,  1,  9},
	{15,  7, 13,  5}
};

static unsigned char patl[17][4];	/* shade, row&3 -> high nibble */
static unsigned char patr[17][4];	/* shade, row&3 -> low nibble */
static int camtab[NRAY];		/* camera x per ray, 1.14 */
static unsigned char texs[NTEX][8][8];	/* [tex][u][v] shade */
static int lighttab[64];		/* perp>>7 -> light 0..16 */

/* ceiling and floor bands: (end row, shade) */
static int ceilend[] = { 30, 60, 90, VMID };
static int ceilsh[]  = {  1,  2,  3,  4 };
#define NCEIL 4
static int flend[] = { VMID + 12, VMID + 30, VMID + 52, VMID + 80, VH };
static int flsh[]  = {  2,  3,  5,  7,  9 };
#define NFL 5

static int hexv(c)
int c;
{
	if (c >= '0' && c <= '9')
		return c - '0';
	if (c >= 'a' && c <= 'g')
		return c - 'a' + 10;
	return -1;
}

rinit()
{
	int s, y, x, n, r, t, u, v;

	for (s = 0; s <= 16; s++)
		for (y = 0; y < 4; y++) {
			n = 0;
			for (x = 0; x < 4; x++)
				if (s > bayer[y][x])
					n |= 8 >> x;
			patl[s][y] = n << 4;
			patr[s][y] = n;
		}
	for (r = 0; r < NRAY; r++)
		camtab[r] = (int)(((long)(2 * r + 1 - NRAY) * 16384L) / NRAY);
	for (t = 0; t < NTEX; t++)
		for (v = 0; v < 8; v++)
			for (u = 0; u < 8; u++) {
				s = textab[t][v] ? hexv(textab[t][v][u]) : 8;
				texs[t][u][v] = s < 0 ? 0 : s;
			}
	for (n = 0; n < 64; n++) {
		s = 16 - n / 2;		/* half a level per half cell */
		if (s < 3)
			s = 3;
		lighttab[n] = s;
	}
}

/* run list for one ray */
static int nrun;
static int rend[MAXRUN], rsh[MAXRUN];

static addrun(e, s)
int e, s;
{
	if (e <= 0)
		return;
	if (e > VH)
		e = VH;
	if (nrun > 0) {
		if (rend[nrun - 1] >= e)
			return;
		if (rsh[nrun - 1] == s) {
			rend[nrun - 1] = e;
			return;
		}
	}
	rend[nrun] = e;
	rsh[nrun] = s;
	nrun++;
}

/*
 * Cast ray r; fill zbuf[r] and the run list.
 */
static castray(r, dirx, diry, plx, ply)
int r, dirx, diry, plx, ply;
{
	int rdx, rdy, mx, my, stx, sty, side, cell, tex, u, h, top, i, k;
	int light, s, perp, fx, fy, hit;
	long ddx, ddy, sdx, sdy, pl, w;

	rdx = dirx + (int)(((long)plx * camtab[r]) >> 14);
	rdy = diry + (int)(((long)ply * camtab[r]) >> 14);
	mx = px >> 8;
	my = py >> 8;
	fx = px & 255;
	fy = py & 255;
	/* cells per unit ray length, 8.8: 256*16384/|rd| */
	if (rdx == 0)
		ddx = 0x3FFFFFFL;
	else
		ddx = 4194304L / (rdx < 0 ? -rdx : rdx);
	if (rdy == 0)
		ddy = 0x3FFFFFFL;
	else
		ddy = 4194304L / (rdy < 0 ? -rdy : rdy);
	if (rdx < 0) {
		stx = -1;
		sdx = (fx * ddx) >> 8;
	} else {
		stx = 1;
		sdx = ((256 - fx) * ddx) >> 8;
	}
	if (rdy < 0) {
		sty = -1;
		sdy = (fy * ddy) >> 8;
	} else {
		sty = 1;
		sdy = ((256 - fy) * ddy) >> 8;
	}
	hit = 0;
	side = 0;
	cell = 0;
	pl = 0;
	u = 0;
	for (i = 0; i < 64 && !hit; i++) {
		if (sdx < sdy) {
			sdx += ddx;
			mx += stx;
			side = 0;
		} else {
			sdy += ddy;
			my += sty;
			side = 1;
		}
		if (mx < 0 || my < 0 || mx >= MAPW || my >= MAPH)
			break;
		cell = map[my][mx];
		if (cell == C_EMPTY)
			continue;
		if (cell == C_DOOR) {
			/* door plane sits half a cell in */
			if (side == 0) {
				pl = sdx - ddx + (ddx >> 1);
				w = py + ((pl * rdy) >> 14);
			} else {
				pl = sdy - ddy + (ddy >> 1);
				w = px + ((pl * rdx) >> 14);
			}
			if ((int)(w >> 8) != (side == 0 ? my : mx))
				continue;	/* leaves the cell first */
			u = (int)w & 255;
			if (u < doorpos[my][mx])
				continue;	/* through the open part */
			u -= doorpos[my][mx];
			hit = 1;
			break;
		}
		pl = side == 0 ? sdx - ddx : sdy - ddy;
		if (side == 0)
			w = py + ((pl * rdy) >> 14);
		else
			w = px + ((pl * rdx) >> 14);
		u = (int)w & 255;
		if ((side == 0 && rdx > 0) || (side == 1 && rdy < 0))
			u = 255 - u;
		hit = 1;
	}
	if (!hit) {
		pl = 0x7FFF;
		cell = 0;
	}
	if (pl < 24)
		pl = 24;
	if (pl > 0x7FFF)
		pl = 0x7FFF;
	perp = (int)pl;
	zbuf[r] = perp;

	/* wall height in rows: (VW/2)/0.66 per cell at distance 1 */
	h = (int)(74240L / perp);
	if (h > 4 * VH)
		h = 4 * VH;
	top = VMID - (h >> 1);
	light = lighttab[(perp >> 7) & 63];
	if (perp >= 64 * 128)
		light = 3;
	if (side)
		light = (light * 3) >> 2;
	tex = cell == C_DOOR ? NTEX - 1 : (cell - 1) & (NTEX - 1);
	u >>= 5;

	nrun = 0;
	for (i = 0; i < NCEIL; i++) {
		if (ceilend[i] >= top) {
			addrun(top, ceilsh[i]);
			break;
		}
		addrun(ceilend[i], ceilsh[i]);
	}
	if (hit) {
		if (h > 12)
			addrun(top + 1, 0);	/* dark edge on the wall top */
		for (k = 0; k < 8; k++) {
			s = (texs[tex][u][k] * light) >> 4;
			addrun(top + (int)(((long)h * (k + 1)) >> 3), s);
		}
	}
	for (i = 0; i < NFL; i++)
		addrun(flend[i], flsh[i]);
}

/*
 * Merge two run lists into one byte column of fb.
 */
static int lend[MAXRUN], lsh[MAXRUN];

static fillcol(b)
int b;
{
	register unsigned char *p;
	register int r;
	int e, i, j;
	unsigned char *a, *c;
	unsigned char c0, c1, c2, c3;

	p = &fb[0][b];
	r = 0;
	i = 0;
	j = 0;
	while (r < VH) {
		e = lend[i] < rend[j] ? lend[i] : rend[j];
		a = patl[lsh[i]];
		c = patr[rsh[j]];
		c0 = a[0] | c[0];
		c1 = a[1] | c[1];
		c2 = a[2] | c[2];
		c3 = a[3] | c[3];
		/* rows r..e-1; align to a multiple of 4 then unroll */
		while (r < e && (r & 3)) {
			switch (r & 3) {
			case 1: *p = c1; break;
			case 2: *p = c2; break;
			case 3: *p = c3; break;
			}
			p += VWB;
			r++;
		}
		while (r + 4 <= e) {
			*p = c0; p += VWB;
			*p = c1; p += VWB;
			*p = c2; p += VWB;
			*p = c3; p += VWB;
			r += 4;
		}
		while (r < e) {
			switch (r & 3) {
			case 0: *p = c0; break;
			case 1: *p = c1; break;
			case 2: *p = c2; break;
			}
			p += VWB;
			r++;
		}
		if (lend[i] == e)
			i++;
		if (rend[j] == e)
			j++;
	}
}

/*
 * Draw sprites, far to near, masked by zbuf.
 */
static drawsprites(dirx, diry)
int dirx, diry;
{
	int i, j, k, t, n, sx, sy, depth, lat, h, top, c0, c1, c, tu, v;
	int ra, rb, s, light, w;
	int ord[MAXSPR], dep[MAXSPR];
	unsigned char m, nm, *pt, *p;
	char *col;

	n = 0;
	for (i = 0; i < nspr; i++) {
		sx = sprx[i] - px;
		sy = spry[i] - py;
		depth = (int)(((long)dirx * sx + (long)diry * sy) >> 14);
		if (depth < 40)
			continue;
		/* insertion sort, far first */
		for (j = n; j > 0 && dep[j - 1] < depth; j--) {
			dep[j] = dep[j - 1];
			ord[j] = ord[j - 1];
		}
		dep[j] = depth;
		ord[j] = i;
		n++;
	}
	for (k = 0; k < n; k++) {
		i = ord[k];
		depth = dep[k];
		sx = sprx[i] - px;
		sy = spry[i] - py;
		lat = (int)(((long)dirx * sy - (long)diry * sx) >> 14);
		/* ray coordinate of the centre: NRAY/2 * (1 + lat/(0.66 depth)) */
		c = NRAY / 2 + (int)(((long)lat * (NRAY / 2) * 100L) /
			(66L * depth));
		h = (int)(74240L / depth);
		if (h > 4 * VH)
			h = 4 * VH;
		w = h >> 2;		/* rays across: square sprite */
		if (w < 1)
			w = 1;
		c0 = c - (w >> 1);
		c1 = c0 + w;
		top = VMID - (h >> 1);
		light = lighttab[(depth >> 7) & 63];
		for (c = c0 < 0 ? 0 : c0; c < c1 && c < NRAY; c++) {
			if (zbuf[c] <= depth)
				continue;
			tu = (int)(((long)(c - c0) * 16) / w);
			m = (c & 1) ? 0x0F : 0xF0;
			nm = ~m;
			for (v = 0; v < 16; v++) {
				col = sprtab[sprimg[i]][v];
				s = hexv(col[tu]);
				if (s < 0)
					continue;
				s = (s * light) >> 4;
				ra = top + (int)(((long)h * v) >> 4);
				rb = top + (int)(((long)h * (v + 1)) >> 4);
				if (ra < 0)
					ra = 0;
				if (rb > VH)
					rb = VH;
				pt = (c & 1) ? patr[s] : patl[s];
				p = &fb[ra][c >> 1];
				for (t = ra; t < rb; t++) {
					*p = (*p & nm) | pt[t & 3];
					p += VWB;
				}
			}
		}
	}
}

/*
 * Render one frame into fb.
 */
render()
{
	int b, i, dirx, diry, plx, ply;

	dirx = COS(pang);
	diry = SIN(pang);
	plx = (int)(((long)-diry * 66) / 100);
	ply = (int)(((long)dirx * 66) / 100);
	for (b = 0; b < VWB; b++) {
		castray(2 * b, dirx, diry, plx, ply);
		for (i = 0; i < nrun; i++) {
			lend[i] = rend[i];
			lsh[i] = rsh[i];
		}
		castray(2 * b + 1, dirx, diry, plx, ply);
		fillcol(b);
	}
	drawsprites(dirx, diry);
}
