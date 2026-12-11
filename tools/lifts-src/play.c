/*
 * play.c - inside a room: Juno, the platform lifts, the robots, and
 * searching the furniture.
 *
 * Coordinates are play-area pixels (0..1023, 0..639); the screen row is
 * PY0 + y. Juno's sprite is 32x48 with her feet on its bottom row; her
 * body box is x+8..x+23 and she stands while either foot probe
 * (x+10, x+21) is over a floor.
 */
#include "lr.h"

#define P_GROUND 0
#define P_JUMP	1
#define P_FALL	2
#define P_SEARCH 3
#define P_DEAD	4
#define P_LIFT	5

#define SDONE	41		/* search progress value meaning done */
#define WALK	4

extern int njam, nreset, gframe;
extern int liftpos[NROOM][MAXL];
extern char visited[];
void	to_shaft();
void	win();
int	rnd();

static int px, py, pdir, pwalk, pst, pjt, pvy, pdx, pfr, pt;
static int ox, oy;
static int ex, ey, edir;
static int sk;

static int rx[MAXB], ry[MAXB], rd[MAXB], rt[MAXB], rf[MAXB], rc[MAXB];
static int bx[MAXB], by[MAXB], bd[MAXB], bon[MAXB];
static int ly[MAXL], lto, lmov;
static int jamt;

static int jumpdy[9] = { -9, -8, -7, -6, -5, -4, -3, -2, 0 };
static int hopdy[16] = { -5, -4, -4, -3, -2, -1, -1, 0, 0, 1, 1, 2, 3, 4, 4, 5 };

static int
tile(x, y)
int x, y;
{
	if (y < 0 || x < 0 || x >= SCRW || y >= PLH)
		return T_EMPTY;
	return wmap[y >> 5][x >> 5];
}

static int
walltile(t)
int t;
{
	return t == T_WALL || t == T_BULK;
}

/* does the body at (x, y) overlap a wall? */
static int
blocked(x, y)
int x, y;
{
	int i, yy;

	for (i = 0; i < 3; i++) {
		yy = y + 6 + i * 18;
		if (walltile(tile(x + 8, yy)) || walltile(tile(x + 23, yy)))
			return 1;
	}
	return 0;
}

/* surface under a probe at feet height f: 0 none, 1 solid, 2 water */
static int
under(x, f)
int x, f;
{
	int k, t;

	for (k = 0; k < wnl; k++)
		if (ly[k] == f && x >= wlc[k] * 32 && x < wlc[k] * 32 + 64)
			return 1;
	if (f & 31)
		return 0;
	t = tile(x, f);
	if (t == T_FLOOR)
		return 1;
	if (t == T_WATER)
		return 2;
	return 0;
}

static int
support(x, f)
int x, f;
{
	int a, b;

	a = under(x + 10, f);
	b = under(x + 21, f);
	if (a == 1 || b == 1)
		return 1;
	if (a == 2 || b == 2)
		return 2;
	return 0;
}

/* which lift is Juno standing on, or -1 */
static int
onlift()
{
	int k, f;

	f = py + 48;
	for (k = 0; k < wnl; k++)
		if (ly[k] == f && px + 21 >= wlc[k] * 32 && px + 10 < wlc[k] * 32 + 64)
			return k;
	return -1;
}

static int
storey_of(feet)
int feet;
{
	int s;

	for (s = 0; s < NSTO; s++)
		if (feet <= FROW(s) * 32)
			return s;
	return NSTO - 1;
}

static void
dirty(x0, y0, x1, y1, w, h)
int x0, y0, x1, y1, w, h;
{
	int xa, ya, xb, yb;

	xa = x0 < x1 ? x0 : x1;
	ya = y0 < y1 ? y0 : y1;
	xb = (x0 > x1 ? x0 : x1) + w;
	yb = (y0 > y1 ? y0 : y1) + h;
	g_dirty(xa - 2, PY0 + ya, xb - xa + 4, yb - ya);
}

static void
reset_bots()
{
	int i;

	for (i = 0; i < wnb; i++) {
		rx[i] = wba[i] * 32;
		ry[i] = FROW(wbs[i]) * 32 - (wbt[i] == 3 ? 96 : 32);
		rd[i] = 1;
		rt[i] = i * 7;
		rf[i] = 0;
		rc[i] = 50;
		bon[i] = 0;
	}
	jamt = 0;
}

void
p_enter(fromleft)
int fromleft;
{
	int k, s;
	struct room *rm;

	rm = &rooms[curroom];
	for (k = 0; k < wnl; k++) {
		s = liftpos[curroom][k];
		if (s > wlbot[k])
			s = wlbot[k];
		if (s < wltop[k])
			s = wltop[k];
		liftpos[curroom][k] = s;
		ly[k] = FROW(s) * 32;
	}
	lmov = -1;
	s = fromleft ? rm->dl : rm->dr;
	ex = fromleft ? 2 : SCRW - 34;
	ey = FROW(s) * 32 - 48;
	edir = fromleft ? 1 : -1;
	px = ox = ex;
	py = oy = ey;
	pdir = edir;
	pwalk = 0;
	pst = P_GROUND;
	reset_bots();
}

static void
die(why)
char *why;
{
	pst = P_DEAD;
	pt = 36;
	pwalk = 0;
	gclock -= 600L;
	ndeath++;
	msg(why);
}

static void
reveal(k)
int k;
{
	int it;
	char t[40];
	char *s;

	it = fitem[curroom][k];
	fitem[curroom][k] = 0;
	if (it == IT_JAM) {
		njam++;
		msg("FOUND A JAMMER CHARGE");
	} else if (it == IT_RESET) {
		nreset++;
		msg("FOUND A LIFT RESET CODE");
	} else if (it) {
		ihave[it] = 1;
		nhave++;
		s = "FOUND A CIRCUIT TILE FOR BOARD ";
		for (k = 0; s[k]; k++)
			t[k] = s[k];
		t[k++] = '1' + (itkind[it] >> 4);
		t[k] = 0;
		msg(t);
	} else
		msg("NOTHING USEFUL HERE");
	g_dirty(0, SBY + 36, 600, 16);
}

static void
search()
{
	int k, f, s, c;

	if (pst != P_GROUND)
		return;
	f = py + 48;
	s = storey_of(f);
	if (f != FROW(s) * 32)
		return;
	c = px + 16;
	for (k = 0; k < wnf; k++) {
		if (wfy[k] != s)
			continue;
		if (c < wfx[k] * 32 || c >= (wfx[k] + furnw[wft[k]]) * 32)
			continue;
		if (curroom == CORE) {
			for (s = 0; s < NBOARD; s++)
				if (!boards[s]) {
					msg("THE CORE NEEDS ALL EIGHT BOARDS");
					return;
				}
			win();
			return;
		}
		if (fsrch[curroom][k] >= SDONE) {
			msg("ALREADY SEARCHED");
			return;
		}
		pst = P_SEARCH;
		pwalk = 0;
		sk = k;
		return;
	}
	msg("NOTHING TO SEARCH HERE");
}

void
p_key(c)
int c;
{
	int k, s;

	if (pst == P_DEAD)
		return;
	if (pst == P_SEARCH && c != 'e') {
		pst = P_GROUND;
		g_dirty(px - 4, PY0 + py - 16, 40, 16);
	}
	switch (c) {
	case 'a':
		pdir = -1;
		pwalk = 1;
		break;
	case 'd':
		pdir = 1;
		pwalk = 1;
		break;
	case 'x':
		pwalk = 0;
		break;
	case ' ':
		if (pst == P_GROUND) {
			pst = P_JUMP;
			pjt = 0;
			pdx = pwalk ? pdir * 5 : 0;
		}
		break;
	case 'w':
	case 's':
		k = onlift();
		if (pst != P_GROUND || k < 0) {
			if (c == 's')
				pwalk = 0;
			break;
		}
		s = liftpos[curroom][k] + (c == 'w' ? -1 : 1);
		if (s < wltop[k] || s > wlbot[k]) {
			msg(c == 'w' ? "THIS LIFT GOES NO HIGHER" : "THIS LIFT GOES NO LOWER");
			break;
		}
		liftpos[curroom][k] = s;
		lto = FROW(s) * 32;
		lmov = k;
		pst = P_LIFT;
		pwalk = 0;
		break;
	case 'e':
		search();
		break;
	case 'j':
		if (njam <= 0)
			msg("NO JAMMER CHARGES");
		else if (jamt == 0) {
			njam--;
			jamt = 400;
			msg("JAMMER ON: THE ROBOTS ARE FROZEN");
			g_dirty(SCRW / 2 - 52, PY0 + 4, 120, 8);
			g_dirty(0, SBY + 36, 600, 16);
		}
		break;
	case 'r':
		if (nreset <= 0) {
			msg("NO LIFT RESET CODES");
			break;
		}
		if (wnl == 0 || pst == P_LIFT) {
			msg("NO LIFTS TO RESET");
			break;
		}
		nreset--;
		for (k = 0; k < wnl; k++) {
			liftpos[curroom][k] = wlbot[k];
			ly[k] = FROW(wlbot[k]) * 32;
		}
		msg("LIFTS RESET TO THE BOTTOM");
		g_dirty(0, PY0, SCRW, PLH);
		g_dirty(0, SBY + 36, 600, 16);
		break;
	}
}

/* move horizontally by dx unless a wall is in the way */
static void
slide(dx)
int dx;
{
	if (!blocked(px + dx, py))
		px += dx;
	else
		pwalk = 0;
}

/* fall or drop from feet f by dy, landing on the first surface crossed */
static int
descend(dy)
int dy;
{
	int f, nf, top, s, k, best, sup;

	f = py + 48;
	nf = f + dy;
	best = -1;
	for (s = 0; s < NSTO; s++) {
		top = FROW(s) * 32;
		if (top > f && top <= nf && (best < 0 || top < best))
			if (support(px, top))
				best = top;
	}
	for (k = 0; k < wnl; k++)
		if (ly[k] > f && ly[k] <= nf && (best < 0 || ly[k] < best))
			if (px + 21 >= wlc[k] * 32 && px + 10 < wlc[k] * 32 + 64)
				best = ly[k];
	if (best >= 0) {
		py = best - 48;
		sup = support(px, best);
		if (sup == 2) {
			die("SPLASH! INTO THE FLOOD CHANNEL");
			return 1;
		}
		return 1;
	}
	py = nf - 48;
	if (py > PLH) {
		die("LOST IN THE FLOOD CHANNEL");
		return 1;
	}
	return 0;
}

static void
player()
{
	int f, sup;

	switch (pst) {
	case P_DEAD:
		if (--pt <= 0) {
			px = ex;
			py = ey;
			pdir = edir;
			pst = P_GROUND;
			reset_bots();
			g_dirty(0, PY0, SCRW, PLH);
		}
		return;
	case P_SEARCH:
		if (++fsrch[curroom][sk] >= SDONE) {
			pst = P_GROUND;
			reveal(sk);
			g_dirty(0, PY0, SCRW, PLH);
		}
		return;
	case P_LIFT:
		return;
	case P_JUMP:
		py += jumpdy[pjt];
		if (pdx)
			slide(pdx);
		if (++pjt >= 9) {
			pst = P_FALL;
			pvy = 1;
		}
		return;
	case P_FALL:
		if (pdx)
			slide(pdx);
		if (descend(pvy)) {
			if (pst == P_FALL)
				pst = P_GROUND;
			pdx = 0;
		} else if (pvy < 10)
			pvy++;
		return;
	}
	/* on the ground */
	if (pwalk) {
		slide(pdir * WALK);
		pfr = 1 + ((pfr) & 3);
	} else
		pfr = 0;
	f = py + 48;
	sup = support(px, f);
	if (sup == 0) {
		pst = P_FALL;
		pvy = 2;
		pdx = 0;
	} else if (sup == 2)
		die("SPLASH! INTO THE FLOOD CHANNEL");
	/* leaving through a doorway */
	if (px + 16 < 0)
		to_shaft(rooms[curroom].gap, rooms[curroom].lev);
	else if (px + 16 >= SCRW)
		to_shaft(rooms[curroom].gap + 1, rooms[curroom].lev);
}

static void
lifts()
{
	int k, old;

	if (lmov < 0)
		return;
	k = lmov;
	old = ly[k];
	ly[k] += (lto > ly[k]) ? 4 : -4;
	py += ly[k] - old;
	dirty(wlc[k] * 32, old, wlc[k] * 32, ly[k], 64, 12);
	if (ly[k] == lto) {
		lmov = -1;
		pst = P_GROUND;
	}
}

static int
touch(i)
int i;
{
	return rx[i] + 4 < px + 23 && rx[i] + 27 > px + 8 &&
	    ry[i] + 6 < py + 47 && ry[i] + 31 > py + 4;
}

static void
robots()
{
	int i, oxr, oyr, ofr, lo, hi, s, tx, ty, sp, obx;

	for (i = 0; i < wnb; i++) {
		oxr = rx[i];
		oyr = ry[i];
		ofr = rf[i];
		lo = wba[i] * 32;
		hi = wbb[i] * 32;
		s = wbs[i];
		if (jamt == 0 && pst != P_DEAD) {
			switch (wbt[i]) {
			case 0:		/* sweeper */
				rx[i] += rd[i] * 2;
				rf[i] = (gframe >> 2) & 1;
				break;
			case 1:		/* sentry */
				if (gframe & 1)
					rx[i] += rd[i];
				if (rc[i] > 0)
					rc[i]--;
				rf[i] = rc[i] > 40;
				if (rc[i] == 0 && !bon[i] && pst != P_DEAD &&
				    storey_of(py + 48) == s &&
				    (rd[i] > 0 ? px > rx[i] && px < rx[i] + 320 :
				    px < rx[i] && px > rx[i] - 320)) {
					bon[i] = 1;
					bd[i] = rd[i];
					bx[i] = rd[i] > 0 ? rx[i] + 32 : rx[i] - 10;
					by[i] = FROW(s) * 32 - 30;
					rc[i] = 60;
				}
				break;
			case 2:		/* hopper */
				rt[i] = (rt[i] + 1) % 24;
				if (rt[i] >= 8) {
					rx[i] += rd[i] * 3;
					ry[i] += hopdy[rt[i] - 8];
					rf[i] = 1;
				} else {
					ry[i] = FROW(s) * 32 - 32;
					rf[i] = 0;
				}
				break;
			default:	/* drone */
				sp = rmreg[curroom] >= 4 ? 2 : 1;
				tx = px;
				ty = py + 8;
				if (px < lo - 96 || px > hi + 96) {
					tx = (lo + hi) / 2;
					ty = FROW(s) * 32 - 96;
				}
				rx[i] += tx > rx[i] ? sp : (tx < rx[i] ? -sp : 0);
				ry[i] += ty > ry[i] ? sp : (ty < ry[i] ? -sp : 0);
				if (ry[i] < FROW(s) * 32 - 124)
					ry[i] = FROW(s) * 32 - 124;
				if (ry[i] > FROW(s) * 32 - 32)
					ry[i] = FROW(s) * 32 - 32;
				rf[i] = (gframe >> 1) & 1;
				break;
			}
			if (rx[i] < lo) {
				rx[i] = lo;
				rd[i] = 1;
			} else if (rx[i] > hi) {
				rx[i] = hi;
				rd[i] = -1;
			}
			if (wbt[i] == 3)
				rd[i] = px > rx[i] ? 1 : -1;
		}
		if (rx[i] != oxr || ry[i] != oyr || rf[i] != ofr)
			dirty(oxr, oyr, rx[i], ry[i], 32, 32);
		/* bolts */
		if (bon[i]) {
			obx = bx[i];
			if (jamt == 0)
				bx[i] += bd[i] * 6;
			dirty(obx, by[i], bx[i], by[i], 10, 3);
			if (walltile(tile(bx[i] + 5, by[i])) || bx[i] < 0 || bx[i] > SCRW - 10) {
				bon[i] = 0;
			} else if (pst != P_DEAD && bx[i] < px + 23 && bx[i] + 10 > px + 8 &&
			    by[i] >= py && by[i] < py + 47) {
				bon[i] = 0;
				dirty(bx[i], by[i], bx[i], by[i], 10, 3);
				die("ZAPPED BY A SENTRY BOLT");
			}
		}
		if (pst == P_DEAD || !touch(i))
			continue;
		if (wbt[i] == 0) {
			/* sweepers shove you along */
			pwalk = 0;
			if (pst == P_GROUND || pst == P_SEARCH) {
				pst = P_GROUND;
				slide(rd[i] * 6);
				if (blocked(px + rd[i] * 6, py))
					rd[i] = -rd[i];
			}
		} else if (jamt == 0)
			die(wbt[i] == 1 ? "SHOCKED BY A SENTRY" :
			    (wbt[i] == 2 ? "FLATTENED BY A HOPPER" : "STUNG BY A DRONE"));
	}
	if (jamt > 0 && --jamt == 0) {
		msg("THE JAMMER HAS RUN DOWN");
		g_dirty(SCRW / 2 - 52, PY0 + 4, 120, 8);
	}
}

void
p_step()
{
	ox = px;
	oy = py;
	lifts();
	player();
	if (gview != V_ROOM)
		return;
	robots();
	if (px != ox || py != oy || pst == P_SEARCH || pst == P_DEAD || pwalk)
		dirty(ox, oy - 14, px, py - 14, 32, 62);
}

/* everything that moves, drawn over the tile background */
void
p_draw()
{
	int k, x, y, w, h, fr;
	char d[2];

	if (curroom == CORE) {
		for (k = 0; k < 4; k++)
			g_box(400 + k * 12, PY0 + 40 + k * 12, 224 - k * 24, 520 - k * 24);
		g_rect(448, PY0 + 88, 128, 424, 4);
		g_text(512 - 32, PY0 + 280, "CORE", 2);
	}
	for (k = 0; k < wnl; k++) {
		x = wlc[k] * 32;
		y = PY0 + ly[k];
		g_rect(x, y, 64, 3, 1);
		g_rect(x, y + 3, 64, 5, 3);
		g_hline(x, y + 8, 64);
		g_vline(x + 4, y + 8, 4);
		g_vline(x + 59, y + 8, 4);
		g_vline(x + 31, y - 40, 40);
		g_vline(x + 32, y - 40, 40);
	}
	for (k = 0; k < wnf; k++) {
		w = furnw[wft[k]] * 32;
		h = furnh[wft[k]] * 32;
		x = wfx[k] * 32;
		y = PY0 + FROW(wfy[k]) * 32 - h;
		if (fsrch[curroom][k] >= SDONE) {
			g_rect(x + w - 9, y + 1, 8, 8, 0);
			g_box(x + w - 9, y + 1, 8, 8);
			g_rect(x + w - 7, y + 3, 4, 4, 1);
		} else if (fsrch[curroom][k] > 0)
			g_rect(x + 2, y - 4, (fsrch[curroom][k] * (w - 4)) / SDONE, 2, 1);
	}
	d[1] = 0;
	if (wvk && !boards[wvk - 1]) {
		d[0] = '0' + wvk;
		g_rect(wvc * 32 + 8, PY0 + (FROW(wvs) - 3) * 32, 16, 16, 0);
		g_text(wvc * 32 + 12, PY0 + (FROW(wvs) - 3) * 32 + 4, d, 1);
	}
	for (k = 0; k < wnb; k++) {
		g_spr(rx[k], PY0 + ry[k], 8 + wbt[k] * 2 + rf[k],
		    rd[k] < 0 ? 3 : 2);
		if (bon[k])
			g_rect(bx[k], PY0 + by[k], 10, 3, 1);
	}
	if (pst == P_DEAD && (pt & 4))
		return;
	if (pst == P_DEAD)
		fr = 7;
	else if (pst == P_JUMP || pst == P_FALL)
		fr = 5;
	else if (pst == P_SEARCH)
		fr = 6;
	else
		fr = pfr;
	g_spr(px, PY0 + py, fr, pdir < 0 ? 3 : 2);
	if (pst == P_SEARCH) {
		g_box(px, PY0 + py - 12, 32, 6);
		g_rect(px + 1, PY0 + py - 11, (fsrch[curroom][sk] * 30) / SDONE, 4, 1);
	}
	if (jamt > 0)
		g_text(SCRW / 2 - 52, PY0 + 4, "JAMMER ON", 1);
}

#ifdef HOST
void
p_trace()
{
	fprintf(stderr, "p %d,%d st%d walk%d dir%d", px, py, pst, pwalk, pdir);
}
#endif
