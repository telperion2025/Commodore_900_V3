/*
 * game.c - Lifts and Robots: views, the station, the clock, the status
 * bar and the main loop. Room play (Juno, robots, lifts, searching) is
 * in play.c, the circuit-board terminal in puzzle.c.
 */
#include "lr.h"
#ifdef HOST
#include <stdlib.h>
#endif

int gview, curroom, curshaft, curlev;
int boards[NBOARD], nhave, njam, nreset;
int ndeath;
long gclock;			/* game seconds left in the shift */
char fsrch[NROOM][MAXF], fitem[NROOM][MAXF];
int itkind[NITEM], ihave[NITEM], nitems;
char visited[NROOM];
int liftpos[NROOM][MAXL];
int gframe;

static long lastsec;
static char msgbuf[64];
static int msgtime;
static int lastmin = -1;
static int cabin_y, cabin_to;	/* shaft view cabin position (pixels) */
static int endwin;
static unsigned rseed;
static int dbg, lastkey;

/* play.c */
void	p_enter();
void	p_step();
void	p_draw();
void	p_key();

int
rnd(n)
int n;
{
	rseed = rseed * 25173 + 13849;
	return ((rseed >> 4) & 0x7FF) % n;
}

void
msg(s)
char *s;
{
	int i;

	for (i = 0; s[i] && i < 63; i++)
		msgbuf[i] = s[i];
	msgbuf[i] = 0;
	msgtime = 90;
	g_dirty(0, SBY + 56, 600, 24);
}

/* ------------------------------------------------------------ setup */

static int
roomat(gap, lev)
int gap, lev;
{
	int i;

	if (gap < 0 || gap > 6)
		return -1;
	for (i = 0; i < NROOM; i++)
		if (rooms[i].gap == gap && rooms[i].lev == lev)
			return i;
	return -1;
}

static void
additem(kind)
int kind;
{
	itkind[nitems] = kind;
	ihave[nitems] = 0;
	nitems++;
}

/* hide one item in a random unused spot of region below lim */
static void
hide(item, lim)
int item, lim;
{
	int ri, k, n, tries, reg;
	char *p;

	for (tries = 0; tries < 3000; tries++) {
		ri = rnd(NROOM - 1);
		n = w_room(ri);
		if (n == 0)
			continue;
		k = rnd(n);
		if (fitem[ri][k])
			continue;
		p = rooms[ri].obj + k * 5;
		reg = p[4] - '0';
		if (reg >= lim)
			continue;
		fitem[ri][k] = item;
		return;
	}
}

static void
newgame()
{
	int i, j, k, t;
	char *p;

	rseed = (unsigned)pl_time() ^ 0x5A17;
	for (i = 0; i < NROOM; i++) {
		visited[i] = 0;
		for (j = 0; j < MAXF; j++) {
			fsrch[i][j] = 0;
			fitem[i][j] = 0;
		}
		for (j = 0; j < MAXL; j++)
			liftpos[i][j] = 3;
	}
	for (i = 0; i < NBOARD; i++)
		boards[i] = 0;
	nitems = 1;		/* item 0 means "nothing" */
	for (k = 0; k < NBOARD; k++) {
		for (p = bdneed[k]; *p; p++) {
			t = (*p == 'S') ? 1 : ((*p == 'C') ? 2 : 3);
			additem((k << 4) | t);
		}
		additem((k << 4) | 8 | (1 + rnd(2)));
	}
	/* most constrained first: board 1's tiles can only be in region 0 */
	for (i = 1; i < nitems; i++)
		hide(i, (itkind[i] >> 4) + 1);
	for (i = 0; i < 6; i++)
		hide(IT_JAM, 9);
	for (i = 0; i < 5; i++)
		hide(IT_RESET, 9);
	nhave = njam = nreset = 0;
	gclock = 8L * 3600L;
	ndeath = 0;
	lastsec = pl_time();
	curshaft = 0;
	curlev = 0;
	curroom = -1;
	pz_init();
}

/* ------------------------------------------------------------ views */

void
setview(v)
int v;
{
	gview = v;
	g_dirty(0, 0, SCRW, SCRH);
}

static void
draw_top()
{
	char *s;

	g_text(16, 8, "LIFTS AND ROBOTS", 2);
	if (gview == V_ROOM)
		s = rooms[curroom].name;
	else if (gview == V_SHAFT)
		s = "LIFT SHAFT";
	else if (gview == V_TERM)
		s = "CIRCUIT TERMINAL";
	else
		s = "MERIDIAN DEEP";
	g_text(SCRW - 16 - g_tlen(s, 2), 8, s, 2);
	g_hline(0, 28, SCRW);
	g_hline(0, 30, SCRW);
	if (dbg) {
		g_num(gframe, 5);
		g_text(320, 4, g_nbuf, 1);
		g_num(lastkey, 3);
		g_text(320, 14, g_nbuf, 1);
		g_num(pl_fps, 3);
		g_text(352, 14, g_nbuf, 1);
	}
}

/* station map: 8 shafts, rooms between them, five levels */
static void
draw_map()
{
	int i, x, y, s;
	struct room *rm;

	for (s = 0; s < NSHAFT; s++) {
		x = 612 + s * 56;
		g_vline(x, SBY + 10, 110);
		if (gview == V_SHAFT && s == curshaft)
			g_rect(x - 3, SBY + 12 + curlev * 22, 7, 12, 1);
	}
	for (i = 0; i < NROOM; i++) {
		rm = &rooms[i];
		x = 612 + rm->gap * 56 + 8;
		y = SBY + 12 + rm->lev * 22;
		if (gview == V_ROOM && i == curroom)
			g_rect(x, y, 40, 14, 1);
		else if (visited[i])
			g_box(x, y, 40, 14);
		else
			g_rect(x, y, 40, 14, 4);
		if (i == CORE)
			g_rect(x + 16, y + 4, 8, 6, 2);
		if (rm->dl >= 0)
			g_hline(x - 8, y + 7, 8);
		if (rm->dr >= 0)
			g_hline(x + 40, y + 7, 8);
	}
}

void
sc_draw()
{
	int h, m, i, n, x;

	g_hline(0, SBY, SCRW);
	g_hline(0, SBY + 2, SCRW);
	h = (int)(gclock / 3600L);
	m = (int)((gclock / 60L) % 60L);
	g_text(16, SBY + 12, "SHIFT LEFT", 2);
	g_num(h, 2);
	g_text(200, SBY + 12, g_nbuf, 2);
	g_text(232, SBY + 12, ":", 2);
	g_num(m, 2);
	g_text(248, SBY + 12, g_nbuf, 2);
	n = 0;
	for (i = 0; i < NBOARD; i++)
		n += boards[i];
	x = 16;
	g_text(x, SBY + 40, "BOARDS", 1);
	g_num(n, 0);
	g_text(x + 56, SBY + 40, g_nbuf, 1);
	g_text(x + 64, SBY + 40, "/8", 1);
	g_text(x + 112, SBY + 40, "TILES", 1);
	g_num(nhave, 0);
	g_text(x + 160, SBY + 40, g_nbuf, 1);
	g_text(x + 208, SBY + 40, "JAMMERS", 1);
	g_num(njam, 0);
	g_text(x + 272, SBY + 40, g_nbuf, 1);
	g_text(x + 312, SBY + 40, "RESETS", 1);
	g_num(nreset, 0);
	g_text(x + 368, SBY + 40, g_nbuf, 1);
	if (msgtime > 0)
		g_text(16, SBY + 60, msgbuf, 2);
	if (gview == V_ROOM)
		g_text(16, SBY + 100, "A/D WALK  X STOP  SPACE JUMP  W/S LIFT  E SEARCH  J JAM  R RESET", 1);
	else if (gview == V_SHAFT)
		g_text(16, SBY + 100, "W/S RIDE  A/D LEAVE  T TERMINAL  Q QUIT", 1);
	else if (gview == V_TERM)
		g_text(16, SBY + 100, "1-8 BOARD  WASD MOVE  Z/X PICK  E PLACE  R TURN  T EXIT", 1);
	draw_map();
}

static void
draw_shaft()
{
	int lv, y, l, r, k, ri, side;
	struct room *rm;

	/* shaft walls and cables */
	g_rect(440, PY0, 8, PLH, 3);
	g_rect(576, PY0, 8, PLH, 3);
	g_vline(528, PY0, cabin_y + 8);
	g_vline(536, PY0, cabin_y + 8);
	for (lv = 0; lv < NLEVEL; lv++) {
		y = PY0 + lv * 128;
		g_hline(448, y + 124, 128);
		g_num(lv + 1, 0);
		g_text(452, y + 4, "LEVEL", 1);
		g_text(500, y + 4, g_nbuf, 1);
		for (side = 0; side < 2; side++) {
			ri = side ? roomat(curshaft, lv) : roomat(curshaft - 1, lv);
			l = side ? 584 : 120;
			rm = ri >= 0 ? &rooms[ri] : 0;
			if (!rm || (side ? rm->dl : rm->dr) < 0) {
				g_rect(side ? 584 : 296, y + 16, 144, 108, 4);
				continue;
			}
			/* corridor stub with a doorway at the far end */
			g_hline(l, y + 120, 320);
			g_hline(l, y + 16, 320);
			r = side ? l + 296 : l;
			k = side ? rm->bl : rm->br;
			if (w_sealed(k)) {
				g_rect(r, y + 24, 24, 96, 3);
				g_box(r, y + 24, 24, 96);
				g_text(side ? l + 120 : l + 40, y + 60, "BULKHEAD", 1);
				if (k == 9)
					g_text(side ? l + 132 : l + 52, y + 76, "CORE", 1);
				else {
					g_num(k, 0);
					g_text(side ? l + 148 : l + 68, y + 76, g_nbuf, 1);
				}
			} else {
				g_box(r, y + 24, 24, 96);
				g_box(r + 4, y + 28, 16, 92);
			}
			g_text(side ? l + 8 : l + 320 - 8 - g_tlen(rm->name, 1),
			    y + 100, rm->name, 1);
		}
	}
	/* the cabin, with its terminal and Juno */
	y = PY0 + cabin_y;
	g_rect(452, y + 8, 120, 116, 0);
	g_box(452, y + 8, 120, 116);
	g_box(454, y + 10, 116, 112);
	g_box(536, y + 36, 26, 20);
	g_rect(540, y + 40, 18, 2, 1);
	g_rect(540, y + 46, 12, 2, 1);
	g_vline(549, y + 56, 20);
	g_spr(488, y + 72, 0, 2);
}

static char *rbname[4] = { "SWEEPER", "SENTRY", "HOPPER", "DRONE" };

static void
draw_title()
{
	int y, i;

	g_text(512 - g_tlen("LIFTS AND ROBOTS", 5) / 2, 90, "LIFTS AND ROBOTS", 5);
	y = 200;
	g_text(160, y, "MERIDIAN DEEP TIDAL STATION, NIGHT SHIFT.", 2);
	g_text(160, y + 40, "THE MAINTENANCE ROBOTS HAVE SEALED THE STATION", 1);
	g_text(160, y + 56, "AND ARE DRAINING THE REACTOR CORE. YOU ARE JUNO", 1);
	g_text(160, y + 72, "VASQUEZ, THE ENGINEER ON WATCH. SEARCH THE ROOMS", 1);
	g_text(160, y + 88, "FOR CIRCUIT TILES, LAY THEM ON THE EIGHT BOARDS AT", 1);
	g_text(160, y + 104, "ANY LIFT TERMINAL, AND RESTORE THE MASTER CIRCUIT", 1);
	g_text(160, y + 120, "BEFORE THE SHIFT ENDS.", 1);
	g_text(160, y + 160, "A/D WALK (X STOPS)   SPACE JUMP   W/S RIDE LIFTS", 1);
	g_text(160, y + 176, "E SEARCH FURNITURE   J JAMMER   R LIFT RESET", 1);
	g_text(160, y + 192, "T TERMINAL (IN A LIFT CABIN)   Q QUIT", 1);
	g_spr(160, y + 240, 1, 0);
	g_text(176 - 16, y + 296, "JUNO", 1);
	for (i = 0; i < 4; i++) {
		g_spr(260 + i * 100, y + 256, 8 + i * 2, 0);
		g_text(276 + i * 100 - g_tlen(rbname[i], 1) / 2, y + 296,
		    rbname[i], 1);
	}
	g_text(512 - g_tlen("PRESS SPACE TO BEGIN THE SHIFT", 2) / 2, 580,
	    "PRESS SPACE TO BEGIN THE SHIFT", 2);
}

static int
nsolved()
{
	int i, n;

	for (i = n = 0; i < NBOARD; i++)
		n += boards[i] != 0;
	return n;
}

static int
nvisit()
{
	int i, n;

	for (i = n = 0; i < NROOM; i++)
		n += visited[i] != 0;
	return n;
}

static void
endline(y, what, n, of)
int y, n, of;
char *what;
{
	char b[16];
	int i, k;

	g_num(n, 1);
	for (i = 0; g_nbuf[i]; i++)
		b[i] = g_nbuf[i];
	if (of > 0) {
		b[i++] = '/';
		g_num(of, 1);
		for (k = 0; g_nbuf[k]; k++)
			b[i++] = g_nbuf[k];
	}
	b[i] = 0;
	g_text(512 - 160, y, what, 1);
	g_text(512 + 160 - g_tlen(b, 1), y, b, 1);
}

static void
draw_end()
{
	char *a, *b;

	if (endwin) {
		a = "MASTER CIRCUIT RESTORED";
		b = "THE CORE IS SAFE. MERIDIAN DEEP HUMS AGAIN.";
	} else {
		a = "THE SHIFT IS OVER";
		b = "THE CORE RAN DRY BEFORE THE CIRCUIT WAS WHOLE.";
	}
	g_text(512 - g_tlen(a, 4) / 2, 220, a, 4);
	g_text(512 - g_tlen(b, 2) / 2, 320, b, 2);
	endline(400, "BOARDS SOLVED", nsolved(), NBOARD);
	endline(424, "ROOMS EXPLORED", nvisit(), NROOM);
	endline(448, "TIMES KNOCKED OUT", ndeath, -1);
	if (endwin) {
		g_hline(512 - 160, 470, 320);
		g_text(512 - 160, 480, "SHIFT TIME TO SPARE", 1);
		g_num((int)(gclock / 3600L), 1);
		g_text(512 + 160 - 32, 480, g_nbuf, 1);
		g_text(512 + 160 - 24, 480, ":", 1);
		g_num((int)((gclock / 60L) % 60L), 2);
		g_text(512 + 160 - 16, 480, g_nbuf, 1);
	}
	g_text(512 - g_tlen("PRESS SPACE", 2) / 2, 560, "PRESS SPACE", 2);
}

/* the whole screen, clipped to the band being painted */
void
scene()
{
	if (gview < 0)
		return;
	if (gby0 < PY0)
		draw_top();
	if (gby1 > PY0 && gby0 < PY0 + PLH) {
		switch (gview) {
		case V_ROOM:
			g_tiles();
			p_draw();
			break;
		case V_SHAFT:
			draw_shaft();
			break;
		case V_TERM:
			pz_draw();
			break;
		case V_TITLE:
			draw_title();
			break;
		default:
			draw_end();
			break;
		}
	}
	if (gby1 > SBY && gview != V_TITLE && gview != V_END)
		sc_draw();
}

/* ------------------------------------------------------------ station */

void
to_shaft(sh, lv)
int sh, lv;
{
	curshaft = sh;
	curlev = lv;
	cabin_y = cabin_to = lv * 128;
	curroom = -1;
	setview(V_SHAFT);
}

void
to_room(ri, fromleft)
int ri, fromleft;
{
	curroom = ri;
	visited[ri] = 1;
	w_build(ri);
	setview(V_ROOM);
	p_enter(fromleft);
}

static void
shaft_key(c)
int c;
{
	int ri, side;
	struct room *rm;

	if (cabin_y != cabin_to)
		return;
	if (c == 'w' && curlev > 0) {
		curlev--;
		cabin_to = curlev * 128;
	} else if (c == 's' && curlev < NLEVEL - 1) {
		curlev++;
		cabin_to = curlev * 128;
	} else if (c == 'a' || c == 'd') {
		side = c == 'd';
		ri = roomat(side ? curshaft : curshaft - 1, curlev);
		rm = ri >= 0 ? &rooms[ri] : 0;
		if (!rm || (side ? rm->dl : rm->dr) < 0) {
			msg("NO DOOR ON THAT SIDE");
			return;
		}
		if (w_sealed(side ? rm->bl : rm->br)) {
			msg("THAT BULKHEAD IS SEALED");
			return;
		}
		to_room(ri, side);
	} else if (c == 't') {
		setview(V_TERM);
	}
}

static void
shaft_step()
{
	int old;

	if (cabin_y == cabin_to)
		return;
	old = cabin_y;
	if (cabin_y < cabin_to)
		cabin_y += 8;
	else
		cabin_y -= 8;
	g_dirty(440, PY0 + (old < cabin_y ? old : cabin_y), 152, 136);
	if (cabin_y == cabin_to)
		g_dirty(600, SBY, 424, 128);
}

/* the clock: 12 game seconds per real second (8 hours = 40 minutes) */
static void
tick()
{
	long t;
	int m;

	t = pl_time();
	if (t != lastsec) {
		if (gview != V_TITLE && gview != V_END)
			gclock -= 12L * (t - lastsec);
		lastsec = t;
	}
	if (gclock <= 0 && gview != V_END && gview != V_TITLE) {
		gclock = 0;
		endwin = 0;
		setview(V_END);
	}
	m = (int)(gclock / 60L);
	if (m != lastmin) {
		lastmin = m;
		g_dirty(0, SBY + 8, 300, 24);
	}
	if (msgtime > 0 && --msgtime == 0)
		g_dirty(0, SBY + 56, 600, 24);
}

void
win()
{
	endwin = 1;
	setview(V_END);
}

#ifdef HOST
void p_trace();
static void
trace()
{
	static int on = -1;

	if (on < 0)
		on = getenv("LRTRACE") != 0;
	if (on) {
		fprintf(stderr, "f%d v%d room%d sh%d lv%d ", gframe, gview, curroom, curshaft, curlev);
		if (gview == V_ROOM)
			p_trace();
		fprintf(stderr, "\n");
	}
}
#endif

int
main(argc, argv)
int argc;
char **argv;
{
	int c, quitask;

	if (argc > 1 && argv[1][0] == '-' && argv[1][1] == 'd')
		dbg = 1;
	if (pl_init(argc, argv) < 0)
		return 1;
	g_init();
	newgame();
	setview(V_TITLE);
#ifdef HOST
	if (getenv("LRSELFTEST")) {
		void pz_selftest();

		newgame();
		pz_selftest();
		return 0;
	}
	if (getenv("LRWARP")) {
		newgame();
		c = atoi(getenv("LRWARP"));
		if (getenv("LRBOARDS"))
			for (quitask = 0; quitask < atoi(getenv("LRBOARDS")); quitask++)
				boards[quitask] = 1;
		if (getenv("LRGIVE"))
			for (quitask = 1; quitask < nitems; quitask++) {
				ihave[quitask] = 1;
				nhave++;
			}
		if (c < 0)
			to_shaft(-c - 1, 0);
		else
			to_room(c, getenv("LRRIGHT") ? 0 : 1);
	}
#endif
	quitask = 0;
	for (;;) {
		c = pl_key();
		if (c >= 'A' && c <= 'Z')
			c += 32;
		if (c > 0)
			lastkey = c;
		if (dbg && (gframe & 15) == 0)
			g_dirty(320, 0, 64, 24);
		if (quitask && c > 0) {
			if (c == 'y')
				break;
			quitask = 0;
			msg("CARRY ON");
			continue;
		}
		if (c == 'q' && gview != V_TITLE && gview != V_END && gview != V_TERM) {
			quitask = 1;
			msg("QUIT THE SHIFT? Y/N");
			c = -1;
		}
		switch (gview) {
		case V_TITLE:
			if (c == ' ') {
				newgame();
				to_shaft(0, 0);
				msg("FIND THE TILES. GOOD LUCK, JUNO.");
			} else if (c == 'q')
				goto out;
			break;
		case V_END:
			if (c == ' ')
				setview(V_TITLE);
			else if (c == 'q')
				goto out;
			break;
		case V_SHAFT:
			if (c > 0)
				shaft_key(c);
			shaft_step();
			break;
		case V_TERM:
			if (c > 0 && pz_key(c))
				to_shaft(curshaft, curlev);
			break;
		case V_ROOM:
			if (c > 0)
				p_key(c);
			p_step();
			break;
		}
		tick();
#ifdef HOST
		trace();
#endif
		g_flush();
		pl_frame();
		gframe++;
	}
out:
	gview = -1;
	g_dirty(0, 0, SCRW, SCRH);
	g_flush();
	pl_done();
	return 0;
}
