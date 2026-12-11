/*
 * lantern.c - LANTERN LINE, a cave-rescue action game for Coherent
 * 0.7.3 on the Commodore 900 hi-res screen.
 *
 * A flash flood has trapped survey crews deep in a limestone mine.
 * Wren Halloway, rope rescuer, goes down after them with a piton gun,
 * a rock hammer and a coil of line, then hauls them back up to the
 * lantern she left at the entrance, before the water rises.
 *
 * Original game, original art and levels.
 *
 * Keys:  A / D (or J / L)  walk, swing on the rope
 *        W / S (or I / K)  climb, lower; W grabs a hanging rope
 *        SPACE             fire a piton up (up and ahead while walking);
 *                          on the rope, let go
 *        H (or F)          rock hammer
 *        P pause   Q quit
 *
 * Build on Coherent:  cc -O lantern.c levels.c gfx.c gk.c
 *                     mv l.out lantern
 * K&R C: int is 16 bits; identifiers are unique in 7 characters.
 */
#include <stdio.h>
#include "gk.h"
#include "gfx.h"
#include "levels.h"
#ifdef GKHOST
#include <stdlib.h>
int botkeys();
#endif

#define TS     32
#define RW     32
#define RH     24
#define PFY    32               /* first playfield scanline */
#define RPW    1024             /* room size in pixels */
#define RPH    768
#define FPS    12
#define NSTRIP 200              /* 4-row strips on the screen */
#define MAXSP  96
#define STALW  8          /* frames a stalactite shakes before it drops */
#define MAXEN  32
#define MAXRP  16
#define NSLOT  (4 + MAXEN)
#define HOLD   3                /* frames a key press keeps acting */

#define ST_WALK 0
#define ST_ROPE 1
#define ST_DEAD 2

#define E_BAT   1
#define E_CRIK  2
#define E_STAL  3
#define E_STEAM 4
#define E_CREW  5
#define E_ORE   6
#define E_CRATE 7

void exit();
int atoi();
int psprite();
void crumble();
void blitslow();
void rowtile();
void rowand();

/* ------------------------------------------------------------ state */

char cmap[MAXRM][RH][RW];       /* mutable copy of the cavern's rooms */
int cv_n;                       /* current cavern */
int cv_w, cv_h;                 /* room grid */
int cv_ok[MAXRM];               /* room exists */

struct spn {
	int s_t, s_rm, s_x, s_y, s_dead;
} spawn[MAXSP];
int nspawn;

struct ent {
	int e_t, e_x, e_y, e_vx, e_vy, e_k, e_sp, e_by;
} ents[MAXEN];

/* where a stalactite is drawn: it jitters while it shakes loose */
int
stalx(e)
struct ent *e;
{
	if (e->e_t == E_STAL && e->e_vy < 0)
		return e->e_x + ((e->e_vy & 1) ? 3 : -3);
	return e->e_x;
}
int nent;
int bench;                      /* -b N: timing run of N frames */

int rm_c, rm_r;                 /* current room column / row */
int vw_x, vw_y;                 /* its global pixel origin */

int p_x, p_y;                   /* player: centre x, feet y (global) */
int p_vx, p_vy;
int p_st, p_face, p_anim, p_ham, p_dt;
int p_sx, p_sy;                 /* respawn point */
int p_safe;                     /* frames on solid ground */
int p_inv;                      /* frames of grace after a respawn */

int r_ax, r_ay, r_len, r_ang, r_av;   /* the rope in hand */

int hr_x[MAXRP], hr_y[MAXRP], hr_l[MAXRP];  /* ropes left hanging */
int nhr;

int pt_on, pt_x, pt_y, pt_dx, pt_dy, pt_d;  /* piton in flight */

int crew_on;                    /* crew clipped on */
int crew_y;                     /* where the crew waited */
int lan_x, lan_y, lan_rm;       /* the lantern (exit) */

long wlev;                      /* water surface, global y */
int w_rt, w_ct;

long score, hiscore;
int lives, pitons;
long frame;

int k_l, k_r, k_u, k_d;         /* key hold timers */
int k_fire, k_ham, k_quit, k_pause;

char msg[48];
int msg_t;

char dirty[NSTRIP];
short bbufw[GK_PITCH * 16];     /* compose buffer: one 32-row band, */
char *bbuf = (char *)bbufw;     /* word aligned for fast copies */
short tilew[NTILE * 64];        /* the tiles again, word aligned */
unsigned char shr_t[8][256];    /* b >> sh, for blit */
unsigned char shl_t[8][256];    /* b << (8 - sh), low byte */

int sl_y0[NSLOT], sl_y1[NSLOT];
long sl_key[NSLOT];

int hd_dirty;
long hd_sc;
int hd_lv, hd_pt, hd_wg;

/* sin and cos, 64 = 1.0, in steps of 3.75 degrees from 0 to 90 */
int sin64[25] = {
	0, 4, 8, 13, 17, 21, 25, 29, 32, 36, 40, 43, 45,
	48, 51, 53, 55, 57, 59, 60, 62, 63, 63, 64, 64
};

/* ------------------------------------------------------------ helpers */

int
isin(a)
int a;
{
	int i, n;

	n = a < 0 ? -a : a;
	i = (n + 8) >> 4;
	if (i > 24)
		i = 24;
	return a < 0 ? -sin64[i] : sin64[i];
}

int
icos(a)
int a;
{
	int i, n;

	n = a < 0 ? -a : a;
	i = 24 - ((n + 8) >> 4);
	if (i < 0)
		i = 0;
	return sin64[i];
}

void
scopy(d, s)
char *d, *s;
{
	while ((*d++ = *s++) != 0)
		;
}

void
say(s)
char *s;
{
	scopy(msg, s);
	msg_t = 3 * FPS;
	hd_dirty = 1;
}

void
numstr(buf, v, w)
char *buf;
long v;
int w;
{
	int i;

	buf[w] = 0;
	for (i = w - 1; i >= 0; i--) {
		buf[i] = '0' + (int)(v % 10L);
		v /= 10L;
	}
}

/* ------------------------------------------------------------ world */

int
roomat(x, y)
int x, y;
{
	int c, r;

	if (x < 0 || y < 0)
		return -1;
	c = x / RPW;
	r = y / RPH;
	if (c >= cv_w || r >= cv_h)
		return -1;
	if (!cv_ok[r * cv_w + c])
		return -1;
	return r * cv_w + c;
}

int
tileat(x, y)
int x, y;
{
	int ri;

	ri = roomat(x, y);
	if (ri < 0)
		return '#';
	return cmap[ri][(y % RPH) / TS][(x % RPW) / TS];
}

void
settile(x, y, c)
int x, y, c;
{
	int ri;

	ri = roomat(x, y);
	if (ri >= 0)
		cmap[ri][(y % RPH) / TS][(x % RPW) / TS] = c;
}

int
solid(x, y)
int x, y;
{
	int c;

	c = tileat(x, y);
	if (c == '#' || c == '%' || c == '^')
		return 1;
	if (c == '=')
		return (y % TS) < 14;
	return 0;
}

/* the player's body: 19 wide, 30 tall, standing on (x, y) */
int
bodyhit(x, y)
int x, y;
{
	return solid(x - 9, y - 1) || solid(x + 9, y - 1) ||
	    solid(x - 9, y - 15) || solid(x + 9, y - 15) ||
	    solid(x - 9, y - 29) || solid(x + 9, y - 29) || solid(x, y - 29);
}

int
onfloor(x, y)
int x, y;
{
	return solid(x - 8, y) || solid(x + 8, y) || solid(x, y);
}

/* ------------------------------------------------------------ dirty */

void
mark(y0, y1)
int y0, y1;
{
	int s;

	if (y0 < PFY)
		y0 = PFY;
	if (y1 > GK_H)
		y1 = GK_H;
	for (s = y0 >> 2; s <= (y1 - 1) >> 2 && s < NSTRIP; s++)
		dirty[s] = 1;
}

void
markall()
{
	int s;

	for (s = PFY >> 2; s < NSTRIP; s++)
		dirty[s] = 1;
}

/* screen y of a global y */
int
scry(gy)
int gy;
{
	return gy - vw_y + PFY;
}

/* record what a slot draws this frame; redraw old and new if changed */
void
track(n, y0, y1, key)
int n, y0, y1;
long key;
{
	if (y0 == sl_y0[n] && y1 == sl_y1[n] && key == sl_key[n])
		return;
	if (sl_y1[n] > sl_y0[n])
		mark(sl_y0[n], sl_y1[n]);
	if (y1 > y0)
		mark(y0, y1);
	sl_y0[n] = y0;
	sl_y1[n] = y1;
	sl_key[n] = key;
}

void
untrack()
{
	int i;

	for (i = 0; i < NSLOT; i++) {
		sl_y0[i] = sl_y1[i] = 0;
		sl_key[i] = -1L;
	}
}

/* ------------------------------------------------------------ drawing */

/* draw sprite si with its top-left at screen (sx, sy) into the band
 * buffer that holds scanlines y0 .. y0+n-1 */
void
blit(buf, y0, n, sx, sy, si)
char *buf;
int y0, n, sx, sy, si;
{
	int r0, r1, col, sh;
	register unsigned char *sp, *tr, *tl;
	register char *row;
	int r;

	r0 = y0 - sy;
	if (r0 < 0)
		r0 = 0;
	r1 = y0 + n - sy;
	if (r1 > 32)
		r1 = 32;
	if (r0 >= r1 || sx <= -32 || sx >= GK_W)
		return;
	col = sx >> 3;
	if (sx < 0)
		col = -((-sx + 7) >> 3);
	sh = sx - col * 8;
	if (col < 0 || col + 4 >= GK_PITCH) {
		blitslow(buf, y0, r0, r1, col, sh, sy, si);
		return;
	}
	sp = (unsigned char *)g_spr + si * 256 + r0 * 8;
	row = buf + (sy + r0 - y0) * GK_PITCH + col;
	r = r1 - r0;
	if (sh == 0) {
		for (; r > 0; r--) {
			row[0] = (row[0] | sp[0]) & ~sp[4];
			row[1] = (row[1] | sp[1]) & ~sp[5];
			row[2] = (row[2] | sp[2]) & ~sp[6];
			row[3] = (row[3] | sp[3]) & ~sp[7];
			sp += 8;
			row += GK_PITCH;
		}
		return;
	}
	tr = shr_t[sh];
	tl = shl_t[sh];
	for (; r > 0; r--) {
		row[0] = (row[0] | tr[sp[0]]) & ~tr[sp[4]];
		row[1] = (row[1] | tl[sp[0]] | tr[sp[1]]) &
		    ~(tl[sp[4]] | tr[sp[5]]);
		row[2] = (row[2] | tl[sp[1]] | tr[sp[2]]) &
		    ~(tl[sp[5]] | tr[sp[6]]);
		row[3] = (row[3] | tl[sp[2]] | tr[sp[3]]) &
		    ~(tl[sp[6]] | tr[sp[7]]);
		row[4] = (row[4] | tl[sp[3]]) & ~tl[sp[7]];
		sp += 8;
		row += GK_PITCH;
	}
}

/* blit near the screen edges, byte by byte with clipping */
void
blitslow(buf, y0, r0, r1, col, sh, sy, si)
char *buf;
int y0, r0, r1, col, sh, sy, si;
{
	int r, k, c, m, l;
	char *sp, *row;

	for (r = r0; r < r1; r++) {
		sp = g_spr + si * 256 + r * 8;
		row = buf + (sy + r - y0) * GK_PITCH;
		for (k = 0; k < 4; k++) {
			m = (sp[k] & 0xFF) << (8 - sh);
			l = (sp[k + 4] & 0xFF) << (8 - sh);
			c = col + k;
			if (c >= 0 && c < GK_PITCH) {
				row[c] |= m >> 8;
				row[c] &= ~(l >> 8);
			}
			c++;
			if (c >= 0 && c < GK_PITCH) {
				row[c] |= m & 0xFF;
				row[c] &= ~(l & 0xFF);
			}
		}
	}
}

/* one scanline of 32 tiles: tile pointers p[], row ty of each */
void
rowtile(d, p, ty)
register GKL *d;
register GKL **p;
int ty;
{
	d[0] = p[0][ty]; d[1] = p[1][ty]; d[2] = p[2][ty]; d[3] = p[3][ty];
	d[4] = p[4][ty]; d[5] = p[5][ty]; d[6] = p[6][ty]; d[7] = p[7][ty];
	d[8] = p[8][ty]; d[9] = p[9][ty]; d[10] = p[10][ty]; d[11] = p[11][ty];
	d[12] = p[12][ty]; d[13] = p[13][ty]; d[14] = p[14][ty]; d[15] = p[15][ty];
	d[16] = p[16][ty]; d[17] = p[17][ty]; d[18] = p[18][ty]; d[19] = p[19][ty];
	d[20] = p[20][ty]; d[21] = p[21][ty]; d[22] = p[22][ty]; d[23] = p[23][ty];
	d[24] = p[24][ty]; d[25] = p[25][ty]; d[26] = p[26][ty]; d[27] = p[27][ty];
	d[28] = p[28][ty]; d[29] = p[29][ty]; d[30] = p[30][ty]; d[31] = p[31][ty];
}

/* AND a scanline with a repeating 32-bit pattern (the flood) */
void
rowand(d, m)
register GKL *d;
register GKL m;
{
	register int k;

	for (k = 32; k > 0; k--)
		*d++ &= m;
}

/* a rope from global (ax, ay) to (bx, by): two lit pixels a row */
void
ropeln(buf, y0, n, ax, ay, bx, by)
char *buf;
int y0, n, ax, ay, bx, by;
{
	int r, gy, x, ys, ye;
	long dx, dy;

	ys = scry(ay);
	ye = scry(by);
	dx = bx - ax;
	dy = by - ay;
	for (r = 0; r < n; r++) {
		gy = y0 + r;
		if (gy < ys || gy > ye || gy < PFY)
			continue;
		if (dy == 0)
			x = ax;
		else
			x = ax + (int)(dx * (long)(gy - ys) / dy);
		x -= vw_x;
		if ((gy >> 1) & 1)
			x++;
		gk_pix(buf, n, x, r, 0);
		gk_pix(buf, n, x + 1, r, 0);
	}
}

int
tilebm(c, tx, ty)
int c, tx, ty;
{
	switch (c) {
	case '#':
		return T_ROCK0 + ((tx * 7 + ty * 13 + (tx >> 2)) & 3);
	case '%':
		return T_SOFT0 + ((tx + ty) & 1);
	case '=':
		return T_LEDGE;
	case '^':
		return T_VENT;
	}
	return T_EMPTY;
}

int
steamon(e)
struct ent *e;
{
	return ((int)((frame + e->e_k) % 40L)) < 14;
}

/* compose scanlines y0 .. y0+n-1 of the playfield into bbuf */
void
compose(y0, n)
int y0, n;
{
	int r, py, tr, ty, c, ri, i, k;
	struct ent *e;
	GKL *tp[RW];
	GKL *row;
	long gy, d;

	ri = rm_r * cv_w + rm_c;
	tr = -1;
	for (r = 0; r < n; r++) {
		py = y0 + r - PFY;
		row = (GKL *)(bbuf + r * GK_PITCH);
		if ((py >> 5) != tr) {
			tr = py >> 5;
			for (c = 0; c < RW; c++)
				tp[c] = (GKL *)tilew +
				    tilebm(cmap[ri][tr][c], c, tr) * 32;
		}
		ty = py & 31;
		rowtile(row, tp, ty);
		/* flood water */
		gy = (long)py + vw_y;
		if (gy >= wlev) {
			d = gy - wlev;
			if (d < 2) {
				/* the surface: a two-row wave */
				rowand(row, ((frame >> 2) + d) & 1 ?
				    0xC33CC33CL : 0x3CC33CC3L);
			} else if ((d & 7) == 4) {
				rowand(row, (d >> 3) & 1 ?
				    0xFF81FF81L : 0x81FF81FFL);
			}
		}
	}

	/* ropes */
	for (i = 0; i < nhr; i++)
		ropeln(bbuf, y0, n, hr_x[i], hr_y[i], hr_x[i], hr_y[i] + hr_l[i]);
	if (p_st == ST_ROPE)
		ropeln(bbuf, y0, n, r_ax, r_ay, p_x, p_y - 30);
	if (pt_on)
		ropeln(bbuf, y0, n, p_x, p_y - 30, pt_x, pt_y);

	/* things */
	if (lan_rm == ri)
		blit(bbuf, y0, n, lan_x - 16 - vw_x, scry(lan_y - 32), SRLANTN);
	for (i = 0; i < nent; i++) {
		e = &ents[i];
		switch (e->e_t) {
		case E_BAT:
			blit(bbuf, y0, n, e->e_x - vw_x, scry(e->e_y),
			    ((frame >> 2) & 1) ? SRBATA : SRBATB);
			break;
		case E_CRIK:
			blit(bbuf, y0, n, e->e_x - vw_x, scry(e->e_y),
			    e->e_vx > 0 ? (e->e_vy ? SRCRIKB : SRCRIKA) :
			    (e->e_vy ? SLCRIKB : SLCRIKA));
			break;
		case E_STAL:
			blit(bbuf, y0, n, stalx(e) - vw_x, scry(e->e_y), SRSTAL);
			break;
		case E_STEAM:
			if (steamon(e))
				for (k = 1; k <= 3; k++)
					blit(bbuf, y0, n, e->e_x - vw_x,
					    scry(e->e_y - 32 * k),
					    (((frame >> 1) + k) & 1) ? SRSTMA : SRSTMB);
			break;
		case E_CREW:
			blit(bbuf, y0, n, e->e_x - vw_x, scry(e->e_y),
			    ((frame >> 3) & 1) ? SRCREWA : SRCREWB);
			break;
		case E_ORE:
			blit(bbuf, y0, n, e->e_x - vw_x, scry(e->e_y), SRORE);
			break;
		case E_CRATE:
			blit(bbuf, y0, n, e->e_x - vw_x, scry(e->e_y), SRCRATE);
			break;
		}
	}
	if (pt_on)
		blit(bbuf, y0, n, pt_x - 16 - vw_x, scry(pt_y - 2), SRPITON);

	/* the crew on the line, then Wren */
	if (crew_on && p_st != ST_DEAD) {
		if (p_st == ST_ROPE)
			blit(bbuf, y0, n, p_x - 16 - vw_x, scry(p_y - 4), SRCRHNG);
		else
			blit(bbuf, y0, n, p_x - 16 - 26 * p_face - vw_x,
			    scry(p_y - 32), p_face > 0 ?
			    ((p_anim & 1) ? SRCREWB : SRCREWA) :
			    ((p_anim & 1) ? SLCREWB : SLCREWA));
	}
	if (p_inv == 0 || (frame & 2))
		blit(bbuf, y0, n, p_x - 16 - vw_x, scry(p_y - 32), psprite());
}

int
psprite()
{
	if (p_st == ST_DEAD)
		return p_face > 0 ? SRDEAD : SLDEAD;
	if (p_st == ST_ROPE)
		return SRHANG;
	if (p_ham > 0)
		return p_face > 0 ? SRSWING : SLSWING;
	if (p_anim & 1)
		return p_face > 0 ? SRWALKB : SLWALKB;
	return p_face > 0 ? SRWALKA : SLWALKA;
}

/* write every dirty strip, merging neighbours into bands of 32 rows */
void
flush()
{
	int s, t;

	s = PFY >> 2;
	while (s < NSTRIP) {
		if (!dirty[s]) {
			s++;
			continue;
		}
		t = s;
		while (t < NSTRIP && dirty[t] && t - s < 8) {
			dirty[t] = 0;
			t++;
		}
		compose(s * 4, (t - s) * 4);
		gk_band(s * 4, (t - s) * 4, bbuf);
		s = t;
	}
}

/* ------------------------------------------------------------ HUD */

void
hud()
{
	char num[12];
	int i, g, x;

	for (i = 0; i < GK_PITCH * 32; i++)
		bbuf[i] = 0xFF;
	if (msg_t > 0) {
		gk_text(bbuf, 32, (GK_W - gk_tlen(msg, 2)) / 2, 9, msg, 2, 0);
	} else {
		gk_text(bbuf, 32, 16, 9, "SCORE", 2, 0);
		numstr(num, score, 6);
		gk_text(bbuf, 32, 88, 9, num, 2, 0);
		gk_text(bbuf, 32, 192, 9, "LIVES", 2, 0);
		numstr(num, (long)lives, 1);
		gk_text(bbuf, 32, 264, 9, num, 2, 0);
		gk_text(bbuf, 32, 304, 9, "PITONS", 2, 0);
		numstr(num, (long)pitons, 2);
		gk_text(bbuf, 32, 388, 9, num, 2, 0);
		gk_text(bbuf, 32, 440, 9, "CAVERN", 2, 0);
		numstr(num, (long)(cv_n + 1), 1);
		gk_text(bbuf, 32, 524, 9, num, 2, 0);
		if (crew_on)
			gk_text(bbuf, 32, 560, 9, "CREW", 2, 0);
		gk_text(bbuf, 32, 640, 9, "FLOOD", 2, 0);
		/* gauge: how far below Wren the water is (full = safe) */
		gk_hbar(bbuf, 32, 712, 1007, 8, 0);
		gk_hbar(bbuf, 32, 712, 1007, 23, 0);
		for (i = 8; i <= 23; i++) {
			gk_pix(bbuf, 32, 712, i, 0);
			gk_pix(bbuf, 32, 1007, i, 0);
		}
		g = hd_wg;
		for (i = 11; i <= 20; i++)
			if (g > 0)
				gk_hbar(bbuf, 32, 715, 715 + g, i, 0);
		if (g < 60 && (frame & 2))
			for (x = 715; x < 1005; x += 8)
				gk_pix(bbuf, 32, x, 15, 0);
	}
	gk_hbar(bbuf, 32, 0, GK_W - 1, 30, 0);
	gk_band(0, 32, bbuf);
}

void
hudchk()
{
	long d;
	int g;

	d = wlev - (long)p_y;
	if (d < 0)
		d = 0;
	g = (int)(d / 4L);
	if (g > 289)
		g = 289;
	if (score != hd_sc || lives != hd_lv || pitons != hd_pt ||
	    g / 4 != hd_wg / 4 || (g < 60 && (frame & 1) == 0))
		hd_dirty = 1;
	hd_wg = g;
	if (msg_t > 0) {
		msg_t--;
		if (msg_t == 0)
			hd_dirty = 1;
	}
	if (hd_dirty) {
		hd_sc = score;
		hd_lv = lives;
		hd_pt = pitons;
		hud();
		hd_dirty = 0;
	}
}

/* ------------------------------------------------------------ text screens */

struct tline {
	int t_y, t_sc;
	char *t_s;
};

void
tscreen(tl, nl, deco)
struct tline *tl;
int nl, deco;
{
	int b, i, y0;

	for (b = 0; b < 25; b++) {
		y0 = b * 32;
		for (i = 0; i < GK_PITCH * 32; i++)
			bbuf[i] = 0xFF;
		for (i = 0; i < nl; i++) {
			if (tl[i].t_y + 8 * tl[i].t_sc <= y0 || tl[i].t_y >= y0 + 32)
				continue;
			gk_text(bbuf, 32,
			    (GK_W - gk_tlen(tl[i].t_s, tl[i].t_sc)) / 2,
			    tl[i].t_y - y0, tl[i].t_s, tl[i].t_sc, 0);
		}
		if (deco) {
			/* a line from the top with Wren on it */
			if (y0 < 470) {
				for (i = 0; i < 32; i++)
					if (y0 + i < 470)
						gk_pix(bbuf, 32, 880 + ((y0 + i) >> 1 & 1),
						    i, 0);
			}
			blit(bbuf, y0, 32, 864, 462, SRHANG);
			blit(bbuf, y0, 32, 864, 494, SRCRHNG);
			blit(bbuf, y0, 32, 112, 520, SRLANTN);
			gk_hbar(bbuf, 32, 0, GK_W - 1, 760 - y0, 0);
		}
		gk_band(y0, 32, bbuf);
	}
}

/* wait for a key; returns it */
int
waitkey(secs)
int secs;
{
	char kb[8];
	long n;

	for (n = 0; secs == 0 || n < (long)secs * FPS; n++) {
		if (gk_poll(kb, 8) > 0)
			return kb[0] & 0x7F;
		gk_pace(FPS);
	}
	return 0;
}

/* ------------------------------------------------------------ caverns */

void
loadcave(n)
int n;
{
	struct cave *cv;
	int ri, rn, r, c, ch, t;
	char *s;

	cv = &g_cave[n];
	cv_n = n;
	cv_w = cv->cv_w;
	cv_h = cv->cv_h;
	nspawn = 0;
	lan_rm = -1;
	crew_y = 0;
	for (ri = 0; ri < cv_w * cv_h; ri++) {
		rn = cv->cv_room[ri];
		cv_ok[ri] = rn >= 0;
		for (r = 0; r < RH; r++) {
			s = rn >= 0 ? g_room[rn * RH + r] : "";
			for (c = 0; c < RW; c++) {
				ch = *s ? *s++ : '#';
				t = 0;
				switch (ch) {
				case 'B': t = E_BAT; break;
				case 'C': t = E_CRIK; break;
				case 'V': t = E_STAL; break;
				case 'R': t = E_CREW; break;
				case '$': t = E_ORE; break;
				case 'P': t = E_CRATE; break;
				case '^': t = E_STEAM; break;
				case 'S':
					lan_rm = ri;
					lan_x = (ri % cv_w) * RPW + c * TS + 16;
					lan_y = (ri / cv_w) * RPH + r * TS + TS;
					ch = ' ';
					break;
				}
				if (t && nspawn < MAXSP) {
					spawn[nspawn].s_t = t;
					spawn[nspawn].s_rm = ri;
					spawn[nspawn].s_x = (ri % cv_w) * RPW + c * TS;
					spawn[nspawn].s_y = (ri / cv_w) * RPH + r * TS;
					spawn[nspawn].s_dead = 0;
					if (t == E_CREW)
						crew_y = spawn[nspawn].s_y + TS;
					nspawn++;
				}
				if (t && t != E_STEAM)
					ch = ' ';
				cmap[ri][r][c] = ch;
			}
		}
	}
	wlev = (long)cv_h * RPH + cv->cv_wst;
	w_rt = cv->cv_wrt;
	w_ct = 0;
	pitons = cv->cv_pit;
	crew_on = 0;
	nhr = 0;
	pt_on = 0;
	p_x = lan_x + 40;
	p_y = lan_y;
	p_sx = p_x;
	p_sy = p_y;
	p_st = ST_WALK;
	p_vx = p_vy = 0;
	p_face = 1;
	p_ham = 0;
	p_inv = 0;
}

void
enterroom()
{
	int ri, i;
	struct spn *s;
	struct ent *e;

	rm_c = p_x / RPW;
	rm_r = (p_y - 16) / RPH;
	vw_x = rm_c * RPW;
	vw_y = rm_r * RPH;
	ri = rm_r * cv_w + rm_c;
	nent = 0;
	for (i = 0; i < nspawn && nent < MAXEN; i++) {
		s = &spawn[i];
		if (s->s_rm != ri || s->s_dead)
			continue;
		e = &ents[nent++];
		e->e_t = s->s_t;
		e->e_x = s->s_x;
		e->e_y = s->s_y;
		e->e_by = s->s_y;
		e->e_vx = (e->e_t == E_BAT) ? ((i & 1) ? 6 : -6) :
		    (e->e_t == E_CRIK) ? ((i & 1) ? -4 : 4) : 0;
		e->e_vy = 0;
		e->e_k = i * 11;
		e->e_sp = i;
	}
	untrack();
	markall();
	if (p_st == ST_WALK && onfloor(p_x, p_y)) {
		p_sx = p_x;
		p_sy = p_y;
	}
}

/* ------------------------------------------------------------ ropes */

int
ropedrop(ax, ay, want)
int ax, ay, want;
{
	int l;

	for (l = 8; l < want; l += 4)
		if (solid(ax, ay + l))
			return l;
	return want;
}

void
hangrope()
{
	int i;

	if (nhr >= MAXRP) {
		for (i = 1; i < MAXRP; i++) {
			hr_x[i - 1] = hr_x[i];
			hr_y[i - 1] = hr_y[i];
			hr_l[i - 1] = hr_l[i];
		}
		nhr--;
	}
	hr_x[nhr] = r_ax;
	hr_y[nhr] = r_ay;
	hr_l[nhr] = ropedrop(r_ax, r_ay, r_len + 40);
	mark(scry(r_ay), scry(r_ay + hr_l[nhr]) + 2);
	nhr++;
}

void
takerope(i)
int i;
{
	int j;

	mark(scry(hr_y[i]), scry(hr_y[i] + hr_l[i]) + 2);
	r_ax = hr_x[i];
	r_ay = hr_y[i];
	r_len = p_y - 30 - r_ay;
	if (r_len < 20)
		r_len = 20;
	r_ang = 0;
	r_av = 0;
	for (j = i + 1; j < nhr; j++) {
		hr_x[j - 1] = hr_x[j];
		hr_y[j - 1] = hr_y[j];
		hr_l[j - 1] = hr_l[j];
	}
	nhr--;
	p_st = ST_ROPE;
	p_x = r_ax;
	p_vx = p_vy = 0;
}

int
nearrope()
{
	int i, hy;

	hy = p_y - 30;
	for (i = 0; i < nhr; i++)
		if (hr_x[i] - p_x < 16 && p_x - hr_x[i] < 16 &&
		    hy > hr_y[i] + 8 && hy < hr_y[i] + hr_l[i] + 24)
			return i;
	return -1;
}

void
firepiton()
{
	if (pt_on || pitons <= 0) {
		if (pitons <= 0)
			say("OUT OF PITONS");
		return;
	}
	pitons--;
	pt_on = 1;
	/* straight up shots go up the middle of her tile column, so the
	 * line hangs where a shaft is widest */
	pt_x = (p_x / TS) * TS + TS / 2;
	pt_y = p_y - 30;
	pt_d = 0;
	pt_dy = -24;
	pt_dx = 0;
	/* walking right now (key seen in the last two frames): up and ahead */
	if (k_l >= HOLD - 1 && k_r == 0)
		pt_dx = -17, pt_dy = -17;
	else if (k_r >= HOLD - 1 && k_l == 0)
		pt_dx = 17, pt_dy = -17;
}

/* angle (1/16 steps of 3.75 degrees) of the line anchor -> hands */
int
angof(dx, dy)
int dx, dy;
{
	int a, best, bd, d;
	long ex, ey;

	best = 0;
	bd = 32767;
	for (a = -320; a <= 320; a += 16) {
		/* cross product of the angle's direction and the line */
		ex = (long)isin(a) * dy - (long)icos(a) * dx;
		d = (int)((ex < 0 ? -ex : ex) / 8L);
		if (d < bd) {
			bd = d;
			best = a;
		}
	}
	return best;
}

void
movepiton()
{
	int s, nx, ny, c;

	for (s = 0; s < 6; s++) {
		nx = pt_x + pt_dx / 6;
		ny = pt_y + pt_dy / 6;
		pt_d += 4;
		if (solid(nx, ny)) {
			pt_on = 0;
			c = tileat(nx, ny);
			if (c == '#' || c == '^') {
				/* bites: Wren swings from it */
				if (p_st == ST_ROPE)
					hangrope();
				r_ax = pt_x;
				r_ay = pt_y;
				r_len = p_y - 30 - r_ay;
				if (r_len < 20)
					r_len = 20;
				r_ang = angof(p_x - r_ax, p_y - 30 - r_ay);
				r_av = 0;
				p_st = ST_ROPE;
				p_vx = p_vy = 0;
				/* hands go where the rope says */
				p_x = r_ax + (int)((long)r_len * isin(r_ang) / 64L);
				p_y = r_ay + (int)((long)r_len * icos(r_ang) / 64L) + 30;
				if (bodyhit(p_x, p_y)) {
					r_ang = 0;
					p_x = r_ax;
					p_y = r_ay + r_len + 30;
					if (bodyhit(p_x, p_y)) {
						r_len = 20;
						p_y = r_ay + r_len + 30;
					}
				}
			} else
				say("THE PITON WON'T BITE");
			return;
		}
		pt_x = nx;
		pt_y = ny;
		if (pt_d > 360) {
			pt_on = 0;
			say("TOO FAR - NO PURCHASE");
			return;
		}
	}
}

/* ------------------------------------------------------------ player */

void
die(why)
char *why;
{
	if (p_st == ST_DEAD || p_inv > 0)
		return;
#ifdef GKHOST
	fprintf(stderr, "DIED: %s at %d,%d\n", why, p_x, p_y);
#endif
#ifdef GKHOST
	if (getenv("GKGOD"))
		return;
#endif
	if (p_st == ST_ROPE)
		hangrope();
	p_st = ST_DEAD;
	p_dt = 2 * FPS;
	pt_on = 0;
	say(why);
}

void
walkx(dx)
int dx;
{
	int s, st;

	st = dx > 0 ? 4 : -4;
	for (s = dx; s != 0; s -= st) {
		if ((st > 0 && s < st) || (st < 0 && s > st))
			st = s;
		if (bodyhit(p_x + st, p_y))
			return;
		p_x += st;
	}
}

void
fall()
{
	int s;

	if (p_vy < 0) {
		for (s = p_vy; s < 0; s++) {
			if (bodyhit(p_x, p_y - 1)) {
				p_vy = 0;
				break;
			}
			p_y--;
		}
		p_vy += 3;
		return;
	}
	if (onfloor(p_x, p_y)) {
		p_vy = 0;
		p_vx = 0;
		return;
	}
	p_vy += 3;
	if (p_vy > 16)
		p_vy = 16;
	for (s = p_vy; s > 0; s--) {
		if (onfloor(p_x, p_y)) {
			p_vy = 0;
			p_vx = 0;
			return;
		}
		p_y++;
	}
}

void
hammer()
{
	int hx, hy, i, x0, x1;
	struct ent *e;

	p_ham = 3;
	hx = p_x + p_face * 14;
	hy = p_y - 16;
	if (tileat(hx, hy) != '%')
		hx = p_x + p_face * 30;
	if (k_d > 0)
		hy = -1;                /* S held: dig down, not sideways */
	if (hy >= 0 && tileat(hx, hy) == '%') {
		settile(hx, hy, ' ');
		mark(scry(hy - TS), scry(hy + TS));
		score += 10;
	} else if (tileat(p_x + p_face * 8, p_y + 8) == '%') {
		settile(p_x + p_face * 8, p_y + 8, ' ');
		mark(scry(p_y - 8), scry(p_y + 40));
		score += 10;
	} else if (tileat(p_x, p_y + 8) == '%') {
		settile(p_x, p_y + 8, ' ');
		mark(scry(p_y - 8), scry(p_y + 40));
		score += 10;
	}
	x0 = p_face > 0 ? p_x : p_x - 44;
	x1 = p_face > 0 ? p_x + 44 : p_x;
	for (i = 0; i < nent; i++) {
		e = &ents[i];
		if (e->e_t != E_BAT && e->e_t != E_CRIK)
			continue;
		if (e->e_x + 28 < x0 || e->e_x + 4 > x1)
			continue;
		if (e->e_y + 28 < p_y - 34 || e->e_y + 8 > p_y)
			continue;
		spawn[e->e_sp].s_dead = 1;
		score += e->e_t == E_BAT ? 50 : 75;
		e->e_t = 0;
	}
}

void
stepoff(dir)
int dir;
{
	int nx;

	int d, k;

	/* on the rope with a floor beside, at or a little below her
	 * feet: step (or drop) onto it */
	for (d = 34; d <= 50; d += 16) {
		nx = p_x + dir * d;
		if (bodyhit(nx, p_y))
			continue;
		for (k = 0; k <= 96; k += 4)
			if (onfloor(nx, p_y + k))
				break;
		if (k > 96 || bodyhit(nx, p_y + k))
			continue;
		hangrope();
		p_x = nx;
		p_st = ST_WALK;
		p_vx = p_vy = 0;
		p_face = dir;
		return;
	}
}

void
roperun()
{
	int na, nl, nx, ny, push;

	push = 0;
	if (k_l > 0 && k_r == 0)
		push = -1;
	if (k_r > 0 && k_l == 0)
		push = 1;
	if (push && r_ang > -40 && r_ang < 40 && r_av > -96 && r_av < 96) {
		stepoff(push);
		if (p_st != ST_ROPE)
			return;
	}
	/* pendulum; r_av is in 1/16ths of an angle step per frame */
	r_av -= (int)((long)isin(r_ang) * 208L / (long)r_len);
	r_av += push * 48;
	r_av -= r_av / 24;
	if (r_av > 640)
		r_av = 640;
	if (r_av < -640)
		r_av = -640;
	na = r_ang + r_av / 16;
	if (na > 320)
		na = 320, r_av = 0;
	if (na < -320)
		na = -320, r_av = 0;
	nl = r_len;
	if (k_u > 0)
		nl -= 6;
	if (k_d > 0)
		nl += 6;
	if (nl < 20)
		nl = 20;
	if (nl > 380)
		nl = 380;
	nx = r_ax + (int)((long)nl * isin(na) / 64L);
	ny = r_ay + (int)((long)nl * icos(na) / 64L) + 30;
	if (!bodyhit(nx, ny)) {
		r_ang = na;
		r_len = nl;
		p_x = nx;
		p_y = ny;
		return;
	}
	/* blocked: try length change alone, then swing alone */
	nx = r_ax + (int)((long)nl * isin(r_ang) / 64L);
	ny = r_ay + (int)((long)nl * icos(r_ang) / 64L) + 30;
	if (nl != r_len && !bodyhit(nx, ny)) {
		r_len = nl;
		p_x = nx;
		p_y = ny;
		r_av = -r_av / 2;
		return;
	}
	if (nl > r_len) {
		/* lowered onto the floor: let the line hang, settle */
		hangrope();
		p_st = ST_WALK;
		p_vx = p_vy = 0;
		return;
	}
	nx = r_ax + (int)((long)r_len * isin(na) / 64L);
	ny = r_ay + (int)((long)r_len * icos(na) / 64L) + 30;
	if (!bodyhit(nx, ny)) {
		r_ang = na;
		p_x = nx;
		p_y = ny;
		return;
	}
	r_av = -r_av / 2;
	/* wedged against the rock: let the line hang straighter */
	na = r_ang > 0 ? r_ang - 8 : r_ang + 8;
	if (r_ang > -8 && r_ang < 8)
		na = 0;
	nx = r_ax + (int)((long)r_len * isin(na) / 64L);
	ny = r_ay + (int)((long)r_len * icos(na) / 64L) + 30;
	if (!bodyhit(nx, ny)) {
		r_ang = na;
		p_x = nx;
		p_y = ny;
	}
}

void
letgo()
{
	hangrope();
	p_st = ST_WALK;
	p_vx = (int)((long)r_len * r_av * icos(r_ang) / 64L / 3904L);
	p_vy = -(int)((long)r_len * r_av * isin(r_ang) / 64L / 3904L);
	if (p_vx > 14)
		p_vx = 14;
	if (p_vx < -14)
		p_vx = -14;
	if (p_vy < -12)
		p_vy = -12;
}

void
player()
{
	int i, dir;

	if (p_ham > 0)
		p_ham--;
	if (p_inv > 0)
		p_inv--;
	if (p_st == ST_DEAD)
		return;
	if (k_fire) {
		if (p_st == ST_ROPE)
			letgo();
		else
			firepiton();
	}
	if (p_st == ST_ROPE) {
		roperun();
		return;
	}
	if (k_u > 0) {
		i = nearrope();
		if (i >= 0) {
			takerope(i);
			return;
		}
	}
	if (k_ham && p_ham == 0)
		hammer();
	dir = 0;
	if (k_l > 0 && k_r == 0)
		dir = -1;
	if (k_r > 0 && k_l == 0)
		dir = 1;
	if (dir)
		p_face = dir;
	if (onfloor(p_x, p_y) && p_vy >= 0) {
		if (dir) {
			walkx(dir * 8);
			p_anim++;
		}
		p_safe++;
		if (p_safe > 6 && tileat(p_x, p_y) != '=' &&
		    wlev - (long)p_y > 160L) {
			p_sx = p_x;
			p_sy = p_y;
		}
	} else {
		p_safe = 0;
		if (p_vx)
			walkx(p_vx);
		else if (dir)
			walkx(dir * 3);
	}
	fall();
	/* crumbling ledges give way under her */
	if (onfloor(p_x, p_y) && tileat(p_x, p_y) == '=')
		crumble(p_x, p_y);
}

int cr_x = -1, cr_y, cr_t;

void
crumble(x, y)
int x, y;
{
	if (cr_x >= 0 && cr_x / TS == x / TS && cr_y / TS == y / TS)
		return;
	cr_x = x;
	cr_y = y;
	cr_t = 6;
}

void
crumtick()
{
	if (cr_x < 0)
		return;
	/* a ledge only gives way under someone who stops on it */
	if (p_st != ST_WALK || !onfloor(p_x, p_y) || p_x / TS != cr_x / TS ||
	    p_y / TS != cr_y / TS) {
		cr_x = -1;
		return;
	}
	if (--cr_t > 0)
		return;
	if (tileat(cr_x, cr_y) == '=') {
#ifdef GKHOST
		fprintf(stderr, "crumble at %d,%d frame %ld (p %d,%d)\n", cr_x, cr_y, frame, p_x, p_y);
#endif
		settile(cr_x, cr_y, ' ');
		mark(scry(cr_y - (cr_y % TS)), scry(cr_y - (cr_y % TS) + TS));
	}
	cr_x = -1;
}

/* ------------------------------------------------------------ things */

int
touch(e, x0, y0, x1, y1)
struct ent *e;
int x0, y0, x1, y1;
{
	return e->e_x + x1 > p_x - 8 && e->e_x + x0 < p_x + 8 &&
	    e->e_y + y1 > p_y - 28 && e->e_y + y0 < p_y - 2;
}

void
things()
{
	int i, nx;
	struct ent *e;

	for (i = 0; i < nent; i++) {
		e = &ents[i];
		switch (e->e_t) {
		case E_BAT:
			e->e_k++;
			nx = e->e_x + e->e_vx;
			if (solid(nx + (e->e_vx > 0 ? 30 : 2), e->e_y + 18) ||
			    nx < vw_x || nx > vw_x + RPW - 32)
				e->e_vx = -e->e_vx;
			else
				e->e_x = nx;
			e->e_y = e->e_by + ((e->e_k & 8) ? (e->e_k & 7) :
			    7 - (e->e_k & 7)) * 2 - 6;
			if (p_st != ST_DEAD && touch(e, 4, 12, 28, 26))
				die("BITTEN BY A CAVE BAT");
			break;
		case E_CRIK:
			e->e_k++;
			if (e->e_vy != 0 || !solid(e->e_x + 16, e->e_y + 32)) {
				e->e_vy += 3;
				if (e->e_vy > 12)
					e->e_vy = 12;
				if (e->e_vy > 0 && solid(e->e_x + 16, e->e_y + 32 + e->e_vy)) {
					e->e_y = ((e->e_y + 32 + e->e_vy) / TS) * TS - 32;
					e->e_vy = 0;
				} else if (e->e_vy < 0 && solid(e->e_x + 16, e->e_y + 18 + e->e_vy))
					e->e_vy = 0;
				else
					e->e_y += e->e_vy;
			} else if ((e->e_k % 24) == 0)
				e->e_vy = -12;
			nx = e->e_x + e->e_vx;
			if (solid(nx + (e->e_vx > 0 ? 30 : 2), e->e_y + 24) ||
			    (e->e_vy == 0 && !solid(nx + (e->e_vx > 0 ? 30 : 2), e->e_y + 34)) ||
			    nx < vw_x || nx > vw_x + RPW - 32)
				e->e_vx = -e->e_vx;
			else
				e->e_x = nx;
			if (p_st != ST_DEAD && touch(e, 4, 18, 28, 32))
				die("A BLIND CRICKET GOT YOU");
			break;
		case E_STAL:
			if (e->e_vy == 0) {
				/* she is near: it shakes loose, then drops */
				if (p_x > e->e_x - 40 && p_x < e->e_x + 72 &&
				    p_y > e->e_y && p_y < e->e_y + 320)
					e->e_vy = -STALW;
			} else if (e->e_vy < 0) {
				if (++e->e_vy == 0)
					e->e_vy = 2;
			} else {
				e->e_vy += 3;
				if (e->e_vy > 18)
					e->e_vy = 18;
				e->e_y += e->e_vy;
				if (solid(e->e_x + 16, e->e_y + 30) ||
				    e->e_y > vw_y + RPH) {
					spawn[e->e_sp].s_dead = 1;
					e->e_t = 0;
					break;
				}
			}
			if (p_st != ST_DEAD && touch(e, 8, 0, 24, 28))
				die("HIT BY A FALLING STALACTITE");
			break;
		case E_STEAM:
			if (p_st != ST_DEAD && steamon(e) &&
			    e->e_x + 26 > p_x - 8 && e->e_x + 6 < p_x + 8 &&
			    p_y > e->e_y - 96 && p_y - 30 < e->e_y)
				die("SCALDED BY THE STEAM VENT");
			break;
		case E_CREW:
			if (p_st != ST_DEAD && touch(e, -8, 0, 40, 32)) {
				crew_on = 1;
				spawn[e->e_sp].s_dead = 1;
				e->e_t = 0;
				score += 500;
				say("CREW CLIPPED ON - HAUL THEM UP");
			}
			break;
		case E_ORE:
			if (p_st != ST_DEAD && touch(e, 4, 16, 28, 32)) {
				spawn[e->e_sp].s_dead = 1;
				e->e_t = 0;
				score += 250;
			}
			break;
		case E_CRATE:
			if (p_st != ST_DEAD && touch(e, 4, 14, 28, 32)) {
				spawn[e->e_sp].s_dead = 1;
				e->e_t = 0;
				pitons += 3;
				say("THREE MORE PITONS");
			}
			break;
		}
	}
}

/* ------------------------------------------------------------ frame */

void
keys()
{
	char kb[16];
	int n, i, c;

	if (k_l > 0) k_l--;
	if (k_r > 0) k_r--;
	if (k_u > 0) k_u--;
	if (k_d > 0) k_d--;
	k_fire = k_ham = 0;
	if (bench) {
		/* benchmark: walk back and forth, then quit */
		gk_poll(kb, 0);
		if ((frame / 48) & 1)
			k_l = HOLD;
		else
			k_r = HOLD;
		if (frame >= bench)
			k_quit = 1;
		return;
	}
#ifdef GKHOST
	if (getenv("GKBOT")) {
		n = botkeys(kb);
		gk_poll(kb + n, 0);
	} else
#endif
	n = gk_poll(kb, 16);
	for (i = 0; i < n; i++) {
		c = kb[i] & 0x7F;
		if (c >= 'A' && c <= 'Z')
			c += 32;
		switch (c) {
		case 'a': case 'j': k_l = HOLD; k_r = 0; break;
		case 'd': case 'l': k_r = HOLD; k_l = 0; break;
		case 'w': case 'i': k_u = HOLD; k_d = 0; break;
		case 's': case 'k': k_d = HOLD; k_u = 0; break;
		case ' ': k_fire = 1; break;
		case 'h': case 'f': k_ham = 1; break;
		case 'p': k_pause = 1; break;
		case 'q': case 27: k_quit = 1; break;
		}
	}
}

void
trackall()
{
	int i, sy, y0, y1;
	struct ent *e;

	sy = scry(p_y - 32);
	track(0, sy, sy + 32, (long)p_x * 64 + psprite() +
	    ((p_inv && (frame & 2)) ? 32L : 0L));
	if (crew_on)
		track(1, sy - 4, sy + 60, (long)p_x * 64 + p_st * 4 +
		    (p_anim & 1) + (p_face > 0 ? 2 : 0));
	else
		track(1, 0, 0, 0L);
	if (pt_on)
		track(2, scry(pt_y - 2), scry(p_y - 30) + 2,
		    (long)pt_x * 4096 + pt_y);
	else
		track(2, 0, 0, 0L);
	if (p_st == ST_ROPE) {
		y0 = scry(r_ay);
		y1 = scry(p_y - 30) + 2;
		track(3, y0, y1, (long)p_x * 4096 + p_y);
	} else
		track(3, 0, 0, 0L);
	for (i = 0; i < nent; i++) {
		e = &ents[i];
		sy = scry(e->e_y);
		switch (e->e_t) {
		case 0:
			track(4 + i, 0, 0, 0L);
			break;
		case E_BAT:
			track(4 + i, sy, sy + 32, (long)e->e_x * 4 + ((frame >> 2) & 1));
			break;
		case E_CRIK:
			track(4 + i, sy, sy + 32, (long)e->e_x * 8 +
			    (e->e_vy ? 1 : 0) + (e->e_vx > 0 ? 2 : 0));
			break;
		case E_STEAM:
			track(4 + i, sy - 96, sy, steamon(e) ? 1L +
			    (((frame >> 1) & 1) ? 2L : 0L) : 0L);
			break;
		case E_CREW:
			track(4 + i, sy, sy + 32, (frame >> 3) & 1);
			break;
		default:
			track(4 + i, sy, sy + 32, (long)stalx(e));
		}
	}
	/* the water surface ripples and rises */
	if (wlev >= (long)vw_y - 8 && wlev < (long)vw_y + RPH + 8 &&
	    ((frame & 3) == 0 || w_ct == 0))
		mark(scry((int)wlev) - 1, scry((int)wlev) + 3);
}

/* returns 1 cavern done, 0 out of lives, 2 crew lost, -1 quit */
int
playcave()
{
	int i, nc, nr;
	long d;

	k_l = k_r = k_u = k_d = 0;
	k_quit = k_pause = 0;
	msg_t = 0;
	cr_x = -1;
	enterroom();
	hd_dirty = 1;
	say(g_cave[cv_n].cv_name);
	for (;;) {
		frame++;
		keys();
		if (k_quit)
			return -1;
		if (k_pause) {
			k_pause = 0;
			say("PAUSED - PRESS A KEY");
			hudchk();
			waitkey(0);
			msg_t = 1;
		}
		player();
		if (pt_on)
			movepiton();
		things();
		crumtick();
		for (i = 0; i < nent; i++)
			if (ents[i].e_t == 0 && sl_y1[4 + i] == 0) {
				ents[i].e_t = ents[nent - 1].e_t;
				ents[i].e_x = ents[nent - 1].e_x;
				ents[i].e_y = ents[nent - 1].e_y;
				ents[i].e_vx = ents[nent - 1].e_vx;
				ents[i].e_vy = ents[nent - 1].e_vy;
				ents[i].e_k = ents[nent - 1].e_k;
				ents[i].e_sp = ents[nent - 1].e_sp;
				ents[i].e_by = ents[nent - 1].e_by;
				sl_y0[4 + i] = sl_y0[4 + nent - 1];
				sl_y1[4 + i] = sl_y1[4 + nent - 1];
				sl_key[4 + i] = sl_key[4 + nent - 1];
				sl_y0[4 + nent - 1] = sl_y1[4 + nent - 1] = 0;
				nent--;
				i--;
			}
		/* the flood */
		if (++w_ct >= w_rt) {
			w_ct = 0;
			wlev--;
		}
		if (p_st != ST_DEAD && wlev < (long)p_y - 16)
			die("SWEPT AWAY BY THE FLOOD");
		if (!crew_on && wlev < (long)crew_y - 8) {
			say("THE FLOOD REACHED THE CREW");
			hudchk();
			waitkey(3);
			return 2;
		}
		/* home with the crew? */
		if (crew_on && p_st == ST_WALK && roomat(p_x, p_y - 16) == lan_rm &&
		    p_x - lan_x < 64 && lan_x - p_x < 64 &&
		    p_y - lan_y < 8 && lan_y - p_y < 8) {
			flush();
			return 1;
		}
		if (p_st == ST_DEAD) {
			if (--p_dt <= 0) {
				lives--;
				if (lives < 0)
					return 0;
				p_x = p_sx;
				p_y = p_sy;
				p_st = ST_WALK;
				p_vx = p_vy = 0;
				p_inv = 3 * FPS;
				d = wlev - (long)p_y;
				if (d < 192L)
					wlev = (long)p_y + 192L;
				for (i = 0; i < nspawn; i++)
					if (spawn[i].s_t == E_STAL)
						spawn[i].s_dead = 0;
				enterroom();
				hd_dirty = 1;
			}
		}
		/* changed rooms? */
		nc = p_x / RPW;
		nr = (p_y - 16) / RPH;
		if (p_st != ST_DEAD && (nc != rm_c || nr != rm_r) &&
		    roomat(p_x, p_y - 16) >= 0)
			enterroom();
		trackall();
		flush();
		hudchk();
#ifdef GKHOST
		if (frame % 5 == 0)
			fprintf(stderr, "f%ld x%d y%d st%d L%d a%d pit%d crew%d rm%d,%d wl%ld sc%ld lv%d\n",
			    frame, p_x, p_y, p_st, r_len, r_ang, pitons, crew_on,
			    rm_c, rm_r, wlev, score, lives);
#endif
		if (!bench)
			gk_pace(FPS);
	}
}

void
title()
{
	static struct tline tl[] = {
		{ 120, 9, "LANTERN" },
		{ 210, 9, "LINE" },
		{ 330, 2, "THE FLOOD HAS TRAPPED THE SURVEY CREWS." },
		{ 356, 2, "GO DOWN ON YOUR LINE, CLIP THEM ON," },
		{ 382, 2, "AND HAUL THEM BACK UP TO YOUR LANTERN." },
		{ 450, 2, "A D  WALK AND SWING     W S  CLIMB AND LOWER" },
		{ 476, 2, "SPACE  FIRE A PITON / LET GO     H  HAMMER, S+H DIG" },
		{ 502, 2, "P  PAUSE     Q  QUIT" },
		{ 580, 3, "PRESS SPACE TO GO DOWN" },
		{ 650, 2, "" },
	};
	static char hs[32];

	scopy(hs, "HIGH SCORE ");
	numstr(hs + 11, hiscore, 6);
	tl[9].t_s = hs;
	tscreen(tl, 10, 1);
}

int
main(argc, argv)
int argc;
char *argv[];
{
	static struct tline cl[3];
	static char l1[32], l2[48], l3[48];
	int c, r, start;
	long bonus;

	if (argc > 2 && argv[1][0] == '-' && argv[1][1] == 'b')
		bench = atoi(argv[2]);
	start = argc > 1 && !bench ? atoi(argv[1]) - 1 : 0;
	if (start < 0 || start >= g_ncave)
		start = 0;
	if (gk_open() < 0) {
		printf("lantern: cannot open /dev/mem (run as root)\n");
		exit(1);
	}
	if (gk_kopen() < 0) {
		printf("lantern: cannot set up the keyboard\n");
		exit(1);
	}
	/* word-aligned copy of the tiles for compose() */
	{
		char *tp;

		tp = (char *)tilew;
		for (c = 0; c < NTILE * 128; c++)
			tp[c] = g_tile[c];
		for (c = 0; c < 8; c++)
			for (r = 0; r < 256; r++) {
				shr_t[c][r] = r >> c;
				shl_t[c][r] = (r << (8 - c)) & 0xFF;
			}
	}
	hiscore = 0;
	if (bench) {
		/* lantern -b N: N frames of cavern 1, no pacing, for timing */
		lives = 3;
		loadcave(0);
		gk_fill(PFY, GK_H - PFY, 0xFF);
		playcave();
		gk_close();
		printf("lantern: bench %ld frames\n", frame);
		exit(0);
	}
	for (;;) {
		title();
		do {
			c = waitkey(0);
		} while (c != ' ' && c != 'q' && c != 27);
		if (c != ' ')
			break;
		score = 0;
		lives = 3;
		r = 1;
		for (cv_n = start; cv_n < g_ncave && r != 0 && r != -1; ) {
			loadcave(cv_n);
			scopy(l1, "CAVERN ");
			numstr(l1 + 7, (long)(cv_n + 1), 1);
			cl[0].t_y = 300; cl[0].t_sc = 6; cl[0].t_s = l1;
			cl[1].t_y = 400; cl[1].t_sc = 3; cl[1].t_s = g_cave[cv_n].cv_name;
			cl[2].t_y = 480; cl[2].t_sc = 2; cl[2].t_s = "PRESS A KEY";
			tscreen(cl, 3, 0);
			waitkey(4);
			gk_fill(PFY, GK_H - PFY, 0xFF);
			r = playcave();
			if (r == 1) {
				bonus = 1000L + 100L * pitons +
				    (wlev - (long)lan_y) / 8L * 10L;
				if (bonus < 1000L)
					bonus = 1000L;
				score += bonus;
				scopy(l2, "CREW SAFE - BONUS ");
				numstr(l2 + 18, bonus, 5);
				cl[0].t_y = 300; cl[0].t_sc = 4; cl[0].t_s = "THEY ARE HOME";
				cl[1].t_y = 400; cl[1].t_sc = 3; cl[1].t_s = l2;
				cl[2].t_y = 480; cl[2].t_sc = 2; cl[2].t_s = "PRESS A KEY";
				tscreen(cl, 3, 0);
				waitkey(5);
				cv_n++;
			} else if (r == 2) {
				lives--;
				if (lives < 0)
					r = 0;
			}
		}
		if (score > hiscore)
			hiscore = score;
		if (r == -1)
			break;
		scopy(l3, "SCORE ");
		numstr(l3 + 6, score, 6);
		cl[0].t_y = 300; cl[0].t_sc = 5;
		cl[0].t_s = r == 0 ? "GAME OVER" : "ALL CREWS RESCUED";
		cl[1].t_y = 400; cl[1].t_sc = 3; cl[1].t_s = l3;
		cl[2].t_y = 480; cl[2].t_sc = 2; cl[2].t_s = "PRESS A KEY";
		tscreen(cl, 3, 0);
		waitkey(6);
	}
	gk_fill(0, GK_H, 0);
	gk_close();
	printf("lantern: score %ld, frames %ld, last fps %d\n",
	    hiscore > score ? hiscore : score, frame, gk_fps());
	exit(0);
}
