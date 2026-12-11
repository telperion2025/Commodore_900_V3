/*
 * term.c - the terminal screen: a 96x40 glass teletype drawn into
 * the hi-res bitmap, a status bar above it and a tide gauge below.
 */
#include <stdio.h>
#include "tw.h"

int open();
int read();
int close();

char tbuf[TROWS][TCOLS + 1];
int crow, ccol;
int cursor_on = 1;

#define BZ_X0 (TX - 14)
#define BZ_X1 (TX + TCOLS * 8 + 13)
#define BZ_Y0 (TY - 12)
#define BZ_Y1 (TY + TROWS * 16 + 11)
#define GY0   736
#define GY1   791

void tclear()
{
	int r, c;

	for (r = 0; r < TROWS; r++) {
		for (c = 0; c < TCOLS; c++)
			tbuf[r][c] = ' ';
		tbuf[r][TCOLS] = 0;
	}
	crow = ccol = 0;
	markdirty(TY, TY + TROWS * 16 - 1);
}

static void rowdirty(r)
int r;
{
	markdirty(TY + r * 16, TY + r * 16 + 15);
}

static void scroll()
{
	int r, c;

	/* the screen must match tbuf, without the cursor, before it is
	   shifted up a row */
	if (mode == M_TERM) {
		cursor_on = 0;
		rowdirty(crow);
		present();
		cursor_on = 1;
	}
	for (r = 1; r < TROWS; r++) {
		for (c = 0; c < TCOLS; c++)
			tbuf[r - 1][c] = tbuf[r][c];
		if (mode == M_TERM)
			fbcopy(TY + r * 16, TY + (r - 1) * 16);
	}
	for (c = 0; c < TCOLS; c++)
		tbuf[TROWS - 1][c] = ' ';
	if (mode == M_TERM)
		rowdirty(TROWS - 1);
	else
		markdirty(TY, TY + TROWS * 16 - 1);
}

void tnl()
{
	rowdirty(crow);
	ccol = 0;
	if (crow == TROWS - 1)
		scroll();
	else
		crow++;
	rowdirty(crow);
}

void tputc(c)
int c;
{
	if (c == '\n') {
		tnl();
		return;
	}
	if (c == '\b') {
		if (ccol > 0) {
			ccol--;
			tbuf[crow][ccol] = ' ';
			rowdirty(crow);
		}
		return;
	}
	if (ccol >= TCOLS)
		tnl();
	tbuf[crow][ccol++] = c;
	rowdirty(crow);
}

void tputs(s)
char *s;
{
	while (*s)
		tputc(*s++);
}

/* a whole line, then a newline, shown at once (teletype pacing) */
void tline(s)
char *s;
{
	tputs(s);
	tnl();
	present();
}

/* ------------------------------------------------------------ */

extern void statusline();

static void drawgauge()
{
	long lvl;
	int wy, x, i, ph;

	if (bandy + BANDH <= GY0 - 16 || bandy > FB_H)
		return;
	gtext(BZ_X0, GY0 - 18, "TIDE", T_BOLD);
	gtext(BZ_X1 - 8 * 15, GY0 - 18, "SEA WALL  6.0 M", 0);
	/* frame */
	grect(BZ_X0, GY0, BZ_X1, GY1);
	/* the wall at the right-hand end */
	gfill(BZ_X1 - 40, GY0 + 1, BZ_X1 - 1, GY1 - 1, 6, 0);
	/* water: 4.2 m at 03:10 rising to 6.1 m at high water */
	lvl = st.elapsed + st.penalty;
	if (lvl > HW_SECS - START_SECS)
		lvl = HW_SECS - START_SECS;
	wy = GY1 - 4 - (int)((lvl * 36L) / (HW_SECS - START_SECS)) - 12;
	if (wy < GY0 + 2)
		wy = GY0 + 2;
	gfill(BZ_X0 + 1, wy, BZ_X1 - 41, GY1 - 1, 2, 0);
	/* a moving crest along the top of the water */
	ph = (int)(st.elapsed & 63);
	for (x = BZ_X0 + 1; x < BZ_X1 - 41; x += 2) {
		i = (x >> 2) + ph;
		pset(x, wy - 1 - sine(i) / 500);
	}
	/* the wall's crest line marks 6.0 m */
	hline(BZ_X1 - 44, BZ_X1, GY0 + 4);
}

void drawterm()
{
	char sb[130];
	int r, x;

	/* status bar */
	if (bandy < 40 && bandy + BANDH > 8) {
		gfill(0, 8, FB_W - 1, 39, 4, 0);
		statusline(sb);
		gtext(16, 16, sb, T_INV);
	}
	/* bezel */
	grect(BZ_X0, BZ_Y0, BZ_X1, BZ_Y1);
	grect(BZ_X0 + 3, BZ_Y0 + 3, BZ_X1 - 3, BZ_Y1 - 3);
	/* text */
	if (bandy >= TY && bandy < TY + TROWS * 16) {
		r = (bandy - TY) / 16;
		gtext(TX, TY + r * 16, tbuf[r], 0);
		if (r == crow && cursor_on) {
			x = TX + ccol * 8;
			if (ccol >= TCOLS)
				x = TX + (TCOLS - 1) * 8;
			gfill(x, TY + r * 16 + 1, x + 7, TY + r * 16 + 14, 4, 2);
		}
	}
	drawgauge();
}

/* ------------------------------------------------------------ */
/* the data file: sections "@NAME" followed by text lines         */

static char *datpaths[] = {
	"/usr/games/lib/tidewatch.dat",
	"tidewatch.dat",
	0
};

static int dfd;
static char dbuf[512];
static int dpos, dlen;

static int dgetc()
{
	if (dpos >= dlen) {
		dlen = read(dfd, dbuf, 512);
		dpos = 0;
		if (dlen <= 0)
			return -1;
	}
	return dbuf[dpos++] & 0xFF;
}

/* read one line (no newline); -1 at end of file */
static int dgetline(s, max)
char *s;
int max;
{
	int c, n;

	n = 0;
	while ((c = dgetc()) >= 0 && c != '\n')
		if (n < max - 1)
			s[n++] = c;
	s[n] = 0;
	if (c < 0 && n == 0)
		return -1;
	return n;
}

/*
 * Print section NAME.  Lines starting with '%' are skipped unless
 * flag char after % matches cond ("%7" shows only when cond == '7').
 * Returns the number of lines printed, -1 if there is no data file,
 * 0 if the section is missing.
 */
int dat_print(name, pace)
char *name;
int pace;
{
	char line[TCOLS + 8];
	int i, found, n;

	dfd = -1;
	for (i = 0; datpaths[i]; i++)
		if ((dfd = open(datpaths[i], 0)) >= 0)
			break;
	if (dfd < 0)
		return -1;
	dpos = dlen = 0;
	found = 0;
	n = 0;
	while (dgetline(line, sizeof line) >= 0) {
		if (line[0] == '@') {
			if (found)
				break;
			if (s_eq(line + 1, name))
				found = 1;
			continue;
		}
		if (!found)
			continue;
		tputs(line);
		tnl();
		n++;
		if (pace)
			present();
	}
	close(dfd);
	present();
	return n;
}
