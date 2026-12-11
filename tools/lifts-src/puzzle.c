/*
 * puzzle.c - the circuit terminal in every lift cabin.
 *
 * Each of the eight boards is a 4x4 grid. Power comes in on the left at
 * one row and must leave on the right at another. Some cells are burnt
 * out, some hold fixed tiles; the rest take the tiles Juno finds, each
 * carrying a straight, corner or tee trace, turned any way. A board is
 * restored when an unbroken trace joins input to output. Cracked decoy
 * tiles look the part but carry no current.
 */
#include "lr.h"

#define GX	384
#define GY	(PY0 + 112)
#define CS	112
#define IX	872

extern int nhave;
int rnd();

static int pcell[NBOARD][16];	/* 0 free, -1 burnt, -2 fixed, else item */
static char prot[NBOARD][16];
static char pfix[NBOARD][16];	/* fixed tile type 1..3 */
static char irot[NITEM];
static char pwr[16];
static int pzb, pzc, pzi;

static int base[4] = { 0, 5, 3, 7 };	/* straight N|S, corner N|E, tee N|E|S */

static int
rotm(m, r)
int m, r;
{
	while (r-- > 0)
		m = ((m << 1) | (m >> 3)) & 15;
	return m;
}

static int
ttype(c)
int c;
{
	return c == 'S' ? 1 : (c == 'C' ? 2 : 3);
}

void
pz_init()
{
	int b, i;
	char *p;

	for (b = 0; b < NBOARD; b++) {
		p = bdcell[b];
		for (i = 0; i < 16; i++) {
			prot[b][i] = 0;
			pfix[b][i] = 0;
			if (p[2 * i] == '#')
				pcell[b][i] = -1;
			else if (p[2 * i] == '.')
				pcell[b][i] = 0;
			else {
				pcell[b][i] = -2;
				pfix[b][i] = ttype(p[2 * i]);
				prot[b][i] = p[2 * i + 1] - '0';
			}
		}
	}
	for (i = 0; i < NITEM; i++)
		irot[i] = rnd(4);
	pzb = pzc = pzi = 0;
}

/* electrical connections of a cell */
static int
cmask(b, i)
int b, i;
{
	int it;

	it = pcell[b][i];
	if (it == -2)
		return rotm(base[pfix[b][i]], prot[b][i]);
	if (it <= 0 || (itkind[it] & 8))
		return 0;
	return rotm(base[itkind[it] & 3], prot[b][i]);
}

/* flood the power from the input; returns 1 when it reaches the output */
static int
flood(b)
int b;
{
	int todo[16], n, i, r, c, m, j, done;

	for (i = 0; i < 16; i++)
		pwr[i] = 0;
	done = 0;
	n = 0;
	i = bdin[b] * 4;
	if (cmask(b, i) & 8) {
		pwr[i] = 1;
		todo[n++] = i;
	}
	while (n > 0) {
		i = todo[--n];
		m = cmask(b, i);
		r = i >> 2;
		c = i & 3;
		if (r == bdout[b] && c == 3 && (m & 2))
			done = 1;
		if ((m & 1) && r > 0) {
			j = i - 4;
			if (!pwr[j] && (cmask(b, j) & 4)) { pwr[j] = 1; todo[n++] = j; }
		}
		if ((m & 4) && r < 3) {
			j = i + 4;
			if (!pwr[j] && (cmask(b, j) & 1)) { pwr[j] = 1; todo[n++] = j; }
		}
		if ((m & 2) && c < 3) {
			j = i + 1;
			if (!pwr[j] && (cmask(b, j) & 8)) { pwr[j] = 1; todo[n++] = j; }
		}
		if ((m & 8) && c > 0) {
			j = i - 1;
			if (!pwr[j] && (cmask(b, j) & 2)) { pwr[j] = 1; todo[n++] = j; }
		}
	}
	return done;
}

int
pz_solved(b)
int b;
{
	return flood(b);
}

/* tiles in hand for board b, and the n-th of them */
static int
inv(b, n)
int b, n;
{
	int i, k;

	k = 0;
	for (i = 1; i < NITEM; i++) {
		if (ihave[i] == 1 && (itkind[i] >> 4) == b) {
			if (k == n)
				return i;
			k++;
		}
	}
	return n < 0 ? k : 0;
}

int
pz_count(b)
int b;
{
	return inv(b, -1);
}

/* draw one tile: m = visual trace, mode 1 lit/3 dull, crack for decoys */
static void
drawtile(x, y, s, m, mode, crack)
int x, y, s, m, mode, crack;
{
	int c, t;

	c = s / 2;
	t = s / 8;
	if (m & 1)
		g_rect(x + c - t / 2, y, t, c, mode);
	if (m & 4)
		g_rect(x + c - t / 2, y + c, t, s - c, mode);
	if (m & 8)
		g_rect(x, y + c - t / 2, c, t, mode);
	if (m & 2)
		g_rect(x + c, y + c - t / 2, s - c, t, mode);
	if (m)
		g_rect(x + c - t, y + c - t, 2 * t, 2 * t, mode);
	if (crack) {
		g_rect(x + c - t - 2, y + c - 1, 2 * t + 4, 3, 0);
		g_rect(x + c - 1, y + c - t - 2, 3, 2 * t + 4, 0);
	}
}

void
pz_draw()
{
	int b, i, x, y, it, m, n, k;
	char d[2];

	b = pzb;
	flood(b);
	d[1] = 0;
	/* board list */
	g_text(24, PY0 + 40, "BOARDS", 2);
	for (k = 0; k < NBOARD; k++) {
		y = PY0 + 80 + k * 40;
		if (k == b)
			g_box(16, y - 6, 300, 30);
		d[0] = '1' + k;
		g_text(28, y + 4, "BOARD", 1);
		g_text(80, y + 4, d, 1);
		if (boards[k])
			g_text(112, y + 4, "RESTORED", 1);
		else {
			g_num(pz_count(k), 0);
			g_text(112, y + 4, g_nbuf, 1);
			g_text(136, y + 4, "IN HAND", 1);
		}
	}
	/* the grid, with input and output terminals */
	g_text(GX, PY0 + 56, "BOARD", 2);
	d[0] = '1' + b;
	g_text(GX + 96, PY0 + 56, d, 2);
	if (boards[b])
		g_text(GX + 144, PY0 + 56, "RESTORED", 2);
	y = GY + bdin[b] * CS + CS / 2;
	g_rect(GX - 64, y - 7, 64, 14, 1);
	g_text(GX - 72, y - 24, "IN", 1);
	y = GY + bdout[b] * CS + CS / 2;
	g_rect(GX + 4 * CS, y - 7, 64, 14, boards[b] ? 1 : 3);
	g_text(GX + 4 * CS + 40, y - 24, "OUT", 1);
	for (i = 0; i < 16; i++) {
		x = GX + (i & 3) * CS;
		y = GY + (i >> 2) * CS;
		g_box(x, y, CS, CS);
		it = pcell[b][i];
		if (it == -1) {
			g_rect(x + 4, y + 4, CS - 8, CS - 8, 4);
			g_text(x + 32, y + 52, "BURNT", 1);
		} else if (it == -2) {
			g_box(x + 3, y + 3, CS - 6, CS - 6);
			drawtile(x, y, CS, rotm(base[pfix[b][i]], prot[b][i]),
			    pwr[i] ? 1 : 3, 0);
		} else if (it > 0) {
			m = rotm(base[itkind[it] & 3], prot[b][i]);
			drawtile(x, y, CS, m, pwr[i] ? 1 : 3, itkind[it] & 8);
		}
		if (i == pzc) {
			g_box(x + 6, y + 6, CS - 12, CS - 12);
			g_box(x + 8, y + 8, CS - 16, CS - 16);
		}
	}
	/* tiles in hand for this board */
	g_text(IX - 8, PY0 + 40, "IN HAND", 1);
	n = pz_count(b);
	for (k = 0; k < n && k < 8; k++) {
		it = inv(b, k);
		x = IX;
		y = PY0 + 64 + k * 68;
		g_box(x, y, 64, 64);
		drawtile(x, y, 64, rotm(base[itkind[it] & 3], irot[it]), 1,
		    itkind[it] & 8);
		if (k == pzi) {
			g_box(x - 4, y - 4, 72, 72);
			g_box(x - 6, y - 6, 76, 76);
		}
	}
	if (n == 0)
		g_text(IX - 8, PY0 + 72, "NONE", 1);
}

int
pz_key(c)
int c;
{
	int b, it, n, was;

	b = pzb;
	n = pz_count(b);
	was = boards[b];
	switch (c) {
	case 't':
	case 'q':
		return 1;
	case 'w': if (pzc >= 4) pzc -= 4; break;
	case 's': if (pzc < 12) pzc += 4; break;
	case 'a': if (pzc & 3) pzc--; break;
	case 'd': if ((pzc & 3) < 3) pzc++; break;
	case 'z': if (pzi > 0) pzi--; break;
	case 'x': if (pzi < n - 1) pzi++; break;
	case 'e':
		if (boards[b])
			break;
		it = pcell[b][pzc];
		if (it > 0) {
			ihave[it] = 1;
			irot[it] = prot[b][pzc];
			pcell[b][pzc] = 0;
			nhave++;
		} else if (it == 0 && n > 0) {
			it = inv(b, pzi);
			ihave[it] = 2;
			pcell[b][pzc] = it;
			prot[b][pzc] = irot[it];
			nhave--;
			if (pzi >= n - 1 && pzi > 0)
				pzi--;
		}
		break;
	case 'r':
		if (!boards[b] && pcell[b][pzc] > 0)
			prot[b][pzc] = (prot[b][pzc] + 1) & 3;
		break;
	default:
		if (c >= '1' && c <= '8') {
			pzb = c - '1';
			pzi = 0;
		}
		break;
	}
	if (!was && flood(b)) {
		boards[b] = 1;
		for (n = 0; n < NBOARD && boards[n]; n++)
			;
		msg(n == NBOARD ? "ALL EIGHT BOARDS: THE CORE IS OPEN" :
		    "BOARD RESTORED: A BULKHEAD OPENS");
	}
	g_dirty(0, PY0, SCRW, PLH);
	g_dirty(0, SBY + 36, 600, 16);
	return 0;
}

void
pz_name()
{
}

#ifdef HOST
/* host check: can each board be solved with the tiles hidden for it?
 * A path search from the input: each cell is entered from one side and
 * left by another, using a fixed tile or one of the board's good tiles. */
static int st_cnt[4], st_vis[16], st_n;
static int st_it[4][NITEM];

static int
st_go(b, i, e)
int b, i, e;
{
	int t, r, m, x, j, ok;
	static int dr[4] = { -4, 1, 4, -1 };	/* N E S W as bits 1 2 4 8 */

	if (i < 0 || i > 15 || st_vis[i] || pcell[b][i] == -1)
		return 0;
	st_vis[i] = 1;
	for (t = 1; t <= 3; t++) {
		if (pcell[b][i] == -2 && t != pfix[b][i])
			continue;
		if (pcell[b][i] == 0 && st_cnt[t] == 0)
			continue;
		for (r = 0; r < 4; r++) {
			if (pcell[b][i] == -2 && r != prot[b][i])
				continue;
			m = rotm(base[t], r);
			if (!(m & e))
				continue;
			if (pcell[b][i] == 0) {
				pcell[b][i] = st_it[t][--st_cnt[t]];
				prot[b][i] = r;
			}
			for (x = 0; x < 4; x++) {
				if (!(m & (1 << x)) || (1 << x) == e)
					continue;
				if (x == 1 && (i & 3) == 3) {
					ok = (i >> 2) == bdout[b];
				} else if ((x == 1 && (i & 3) == 3) || (x == 3 && (i & 3) == 0))
					ok = 0;
				else {
					j = i + dr[x];
					ok = st_go(b, j, 1 << ((x + 2) & 3));
				}
				if (ok && flood(b))
					return 1;
			}
			if (pcell[b][i] > 0) {
				st_cnt[t]++;
				pcell[b][i] = 0;
				prot[b][i] = 0;
			}
		}
	}
	st_vis[i] = 0;
	return 0;
}

void
pz_selftest()
{
	extern int nitems;
	extern char fitem[NROOM][MAXF];
	int b, i, ok, r, k, n;

	for (i = 1; i < nitems; i++) {
		n = 0;
		for (r = 0; r < NROOM; r++)
			for (k = 0; k < MAXF; k++)
				n += fitem[r][k] == i;
		if (n != 1)
			fprintf(stderr, "item %d (board %d) hidden %d times\n", i,
			    (itkind[i] >> 4) + 1, n);
	}
	for (b = 0; b < NBOARD; b++) {
		n = 0;
		for (i = 0; i < 4; i++)
			st_cnt[i] = 0;
		for (i = 0; i < 16; i++)
			st_vis[i] = 0;
		for (i = 1; i < nitems; i++)
			if ((itkind[i] >> 4) == b) {
				n++;
				if (!(itkind[i] & 8)) {
					k = itkind[i] & 3;
					st_it[k][st_cnt[k]++] = i;
				}
			}
		st_n = n;
		ok = st_go(b, bdin[b] * 4, 8);
		fprintf(stderr, "board %d: %d tiles, %s\n", b + 1, st_n,
		    ok ? "solvable" : "NOT SOLVABLE");
	}
}
#endif
