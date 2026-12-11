/*
 * room.c - turn a room description (world.c) into the tile map and the
 * lists of furniture, lifts and robots that the game works with.
 */
#include "lr.h"

char wmap[MH][MW];
int wnf, wfx[MAXF], wfy[MAXF], wft[MAXF], wfn[MAXF], wfr[MAXF];
int wnl, wlc[MAXL], wltop[MAXL], wlbot[MAXL];
int wnb, wbt[MAXB], wbs[MAXB], wba[MAXB], wbb[MAXB];
int wvs, wvc, wvk;		/* vault: storey, column, board (0 none) */

static int
dig2(p)
char *p;
{
	return (p[0] - '0') * 10 + (p[1] - '0');
}

static int
fidx(c)
int c;
{
	int i;

	for (i = 0; furnch[i]; i++)
		if (furnch[i] == c)
			return i;
	return 0;
}

static void
put(r, c, t)
int r, c, t;
{
	if (r >= 0 && r < MH && c >= 0 && c < MW)
		wmap[r][c] = t;
}

/* is a door's bulkhead still sealed? */
int
w_sealed(k)
int k;
{
	int i;

	if (k == 0)
		return 0;
	if (k == 9) {
		for (i = 0; i < NBOARD; i++)
			if (!boards[i])
				return 1;
		return 0;
	}
	return !boards[k - 1];
}

void
w_build(ri)
int ri;
{
	struct room *rm;
	char *f, *p;
	int s, c, r, t, k, w, h, x, y, fr, top, bot, d;

	rm = &rooms[ri];
	for (r = 0; r < MH; r++)
		for (c = 0; c < MW; c++)
			wmap[r][c] = T_EMPTY;
	wvk = 0;
	/* floors */
	for (s = 0; s < NSTO; s++) {
		f = rm->fl[s];
		fr = FROW(s);
		for (c = 0; c < MW; c++) {
			t = f[c];
			if (t == '=')
				put(fr, c, T_FLOOR);
			else if (t == '~')
				put(fr, c, T_WATER);
			else if (t >= '1' && t <= '8') {
				put(fr, c, T_FLOOR);
				wvs = s;
				wvc = c;
				wvk = t - '0';
				if (!boards[wvk - 1])
					for (r = fr - 4; r < fr; r++)
						put(r, c, T_BULK);
			}
		}
	}
	/* side walls, doorways and bulkhead doors */
	for (r = 0; r < MH - 1; r++) {
		if (wmap[r][0] == T_EMPTY)
			put(r, 0, T_WALL);
		if (wmap[r][MW - 1] == T_EMPTY)
			put(r, MW - 1, T_WALL);
	}
	for (d = 0; d < 2; d++) {
		s = d ? rm->dr : rm->dl;
		if (s < 0)
			continue;
		c = d ? MW - 1 : 0;
		k = w_sealed(d ? rm->br : rm->bl);
		for (r = FROW(s) - 3; r < FROW(s); r++)
			put(r, c, k ? T_BULK : T_EMPTY);
	}
	/* platform lifts: two-wide 'L' runs in the floor rows */
	wnl = 0;
	for (c = 0; c < MW - 1 && wnl < MAXL; c++) {
		top = bot = -1;
		for (s = 0; s < NSTO; s++) {
			f = rm->fl[s];
			if (f[c] == 'L' && f[c + 1] == 'L' && (c == 0 || f[c - 1] != 'L')) {
				if (top < 0)
					top = s;
				bot = s;
			}
		}
		if (top < 0)
			continue;
		wlc[wnl] = c;
		wltop[wnl] = top;
		wlbot[wnl] = bot;
		wnl++;
		for (r = FROW(top) + 1; r <= FROW(bot); r++) {
			put(r, c, T_RAIL);
			put(r, c + 1, T_RAILR);
		}
	}
	/* decoration first, so furniture wins where they meet */
	for (p = rm->deco; p[0]; p += 4) {
		s = p[1] - '0';
		c = dig2(p + 2);
		fr = FROW(s);
		switch (p[0]) {
		case 'p': t = T_PORT; r = fr - 3; break;
		case 'v': t = T_VENT; r = fr - 3; break;
		case 'g': t = T_GAUGE; r = fr - 3; break;
		case 'l': t = T_LAMP; r = fr - 4; break;
		case 'c': t = T_CABLE; r = fr - 4; break;
		case 'h': t = T_PIPEH; r = fr - 4; break;
		default: t = T_PIPEV; r = fr - 4; break;
		}
		if (wmap[r][c] == T_EMPTY)
			put(r, c, t);
	}
	/* furniture */
	wnf = 0;
	for (p = rm->obj; p[0] && wnf < MAXF; p += 5) {
		k = fidx(p[0]);
		s = p[1] - '0';
		c = dig2(p + 2);
		w = furnw[k];
		h = furnh[k];
		wfx[wnf] = c;
		wfy[wnf] = s;
		wft[wnf] = k;
		wfr[wnf] = p[4] - '0';
		wfn[wnf] = wnf;
		for (y = 0; y < h; y++)
			for (x = 0; x < w; x++)
				put(FROW(s) - h + y, c + x, furnt[k] + y * w + x);
		wnf++;
	}
	/* robots */
	wnb = 0;
	for (p = rm->bots; p[0] && wnb < MAXB; p += 6) {
		switch (p[0]) {
		case 's': wbt[wnb] = 0; break;
		case 't': wbt[wnb] = 1; break;
		case 'h': wbt[wnb] = 2; break;
		default: wbt[wnb] = 3; break;
		}
		wbs[wnb] = p[1] - '0';
		wba[wnb] = dig2(p + 2);
		wbb[wnb] = dig2(p + 4);
		wnb++;
	}
}

/* count of furniture in room ri (without building it) */
int
w_room(ri)
int ri;
{
	char *p;
	int n;

	n = 0;
	for (p = rooms[ri].obj; p[0]; p += 5)
		n++;
	return n;
}
