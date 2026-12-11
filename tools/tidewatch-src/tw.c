/*
 * TIDEWATCH - a mystery-terminal game for the Commodore 900.
 *
 * You have dialled a number found taped under a second-hand
 * keyboard.  Something answers.  Nobody tells you what to type.
 *
 * Original game, (c) 2026, written for Coherent 0.7.3 cc (K&R).
 * Build:   cc tw.c term.c gfx.c schem.c scope.c twfont.c
 *          mv l.out /bin/tidewatch
 * Data:    /usr/games/lib/tidewatch.dat (or ./tidewatch.dat)
 */
#include <stdio.h>
#ifndef HOST
#include <sgtty.h>
#endif
#include <signal.h>
#include "tw.h"

int open();
int read();
int write();
int close();
int creat();
long time();
int alarm();
void exit();

struct state st;
int mode = -1;
char inbuf[90];
int inlen;

extern int crow, ccol, cursor_on;

static long t0;            /* host time at start / load */
static long base;          /* st.elapsed at t0 */
#ifndef HOST
static struct sgttyb sg0, sg1;
#endif
static int ttyok;
static void show7();

#define SAVEFILE "tidewatch.sav"
#define MAGIC    0x7E57

/* ---------------------------------------------------------- strings */

int s_len(s)
char *s;
{
	int n;

	for (n = 0; s[n]; n++)
		;
	return n;
}

int s_eq(a, b)
char *a, *b;
{
	while (*a && *a == *b) {
		a++;
		b++;
	}
	return *a == *b;
}

void s_cpy(d, s)
char *d, *s;
{
	while ((*d++ = *s++) != 0)
		;
}

void s_cat(d, s)
char *d, *s;
{
	while (*d)
		d++;
	s_cpy(d, s);
}

/* append n as decimal, zero-padded to w digits */
void s_num(d, n, w)
char *d;
long n;
int w;
{
	char t[12];
	int i;

	while (*d)
		d++;
	if (n < 0) {
		*d++ = '-';
		n = -n;
	}
	i = 0;
	do {
		t[i++] = '0' + (int)(n % 10);
		n /= 10;
	} while (n > 0 && i < 11);
	while (i < w && i < 11)
		t[i++] = '0';
	while (i > 0)
		*d++ = t[--i];
	*d = 0;
}

static char hexd[] = "0123456789ABCDEF";

static void s_hex(d, v, w)
char *d;
int v, w;
{
	while (*d)
		d++;
	while (w-- > 0)
		*d++ = hexd[(v >> (4 * w)) & 15];
	*d = 0;
}

void s_up(s)
char *s;
{
	for (; *s; s++)
		if (*s >= 'a' && *s <= 'z')
			*s -= 'a' - 'A';
}

int s_atoi(s)
char *s;
{
	int n, neg;

	n = neg = 0;
	if (*s == '-') {
		neg = 1;
		s++;
	}
	while (*s >= '0' && *s <= '9')
		n = n * 10 + *s++ - '0';
	return neg ? -n : n;
}

static int isnum(s)
char *s;
{
	if (!*s)
		return 0;
	for (; *s; s++)
		if (*s < '0' || *s > '9')
			return 0;
	return 1;
}

static int hexval(s)
char *s;
{
	int v, c;

	v = 0;
	if (!*s)
		return -1;
	for (; *s; s++) {
		c = *s;
		if (c >= '0' && c <= '9')
			v = v * 16 + c - '0';
		else if (c >= 'A' && c <= 'F')
			v = v * 16 + c - 'A' + 10;
		else
			return -1;
		if (v > 255)
			return -1;
	}
	return v;
}

static void mcopy(s, d, n)
char *s, *d;
int n;
{
	while (n-- > 0)
		*d++ = *s++;
}

/* ------------------------------------------------------------ clock */

#ifdef HOST
long hostskew;
#endif

long now()
{
	long t;

	t = time((long *)0);
#ifdef HOST
	t += hostskew;
#endif
	return t;
}

/*
 * The station clock is turn-based: every command, relay throw and
 * oscillator nudge costs station seconds.  (The emulated C900 runs
 * faster than a real one and has no wall-clock pacing, and signal
 * delivery crashes in-emulator, so wall time would be meaningless.)
 */
void spend(secs)
int secs;
{
	st.elapsed += secs;
}

void tick()
{
}

/* "03:14:27" for game seconds g since midnight */
void clockstr(d, g)
char *d;
long g;
{
	d[0] = 0;
	s_num(d, (g / 3600L) % 24, 2);
	s_cat(d, ":");
	s_num(d, (g / 60) % 60, 2);
	s_cat(d, ":");
	s_num(d, g % 60, 2);
}

static long gametime()
{
	return START_SECS + st.elapsed + st.penalty;
}

static int tidecm()
{
	long t;

	t = st.elapsed + st.penalty;
	if (t > HW_SECS - START_SECS)
		t = HW_SECS - START_SECS;
	return 420 + (int)((t * 190L) / (HW_SECS - START_SECS));
}

void statusline(d)
char *d;
{
	char t[12];
	int cm;

	s_cpy(d, "KR/7 KESTLE ROCK      ");
	clockstr(t, gametime());
	s_cat(d, t);
	s_cat(d, "      HIGH WATER 03:50:00      TIDE ");
	cm = tidecm();
	s_num(d, (long)(cm / 100), 1);
	s_cat(d, ".");
	s_num(d, (long)(cm % 100), 2);
	s_cat(d, " M      GATE 2 ");
	s_cat(d, st.gate ? "SHUT" : "OPEN");
	s_cat(d, "      LAMP ");
	s_cat(d, st.lamp ? "LIT " : "DARK");
	if (st.keeper)
		s_cat(d, "      KEEPER");
}

/* ------------------------------------------------------------ input */

static int ticked;

static int onalrm()
{
	signal(SIGALRM, onalrm);
	ticked = 1;
	return 0;
}

#ifdef HOST
extern unsigned char hostfb[];
static int shotno;

static void hostdump()
{
	FILE *f;
	char name[32];
	long i;

	name[0] = 0;
	s_cat(name, "shot");
	s_num(name, (long)shotno++, 2);
	s_cat(name, ".pbm");
	f = fopen(name, "w");
	fprintf(f, "P4\n1024 800\n");
	for (i = 0; i < 102400L; i++)
		putc(~hostfb[i] & 0xFF, f);
	fclose(f);
}
#endif

/* next key, K_TICK after a second of silence, K_EOF on hangup */
int getkey()
{
	char c;
	int n;

#ifdef HOST
	for (;;) {
		n = getchar();
		if (n == EOF)
			return K_EOF;
		if (n == '|') {
			hostdump();
			continue;
		}
		if (n == '~') {         /* host only: jump the clock 1 min */
			st.elapsed += 60;
			return K_TICK;
		}
		if (n == '\n')
			n = '\r';
		return n;
	}
#else
#ifdef USE_ALARM
	/* a one-second tick through SIGALRM.  Off by default: on the
	   emulated C900 any signal delivery dies with "Privileged
	   instruction" (CI probe alarmt.c, run 48880773525), so the
	   clock advances when keys arrive instead. */
	ticked = 0;
	signal(SIGALRM, onalrm);
	alarm(1);
	n = read(0, &c, 1);
	alarm(0);
	if (n == 1)
		return c & 0x7F;
	if (n == 0)
		return K_EOF;
	return K_TICK;
#else
	n = read(0, &c, 1);
	if (n == 1)
		return c & 0x7F;
	return K_EOF;
#endif
#endif
}

static void rawtty()
{
#ifndef HOST
	if (gtty(0, &sg0) < 0)
		return;
	ttyok = 1;
	mcopy((char *)&sg0, (char *)&sg1, sizeof sg0);
#ifdef RAWIN
	sg1.sg_flags |= RAWIN;
#else
	sg1.sg_flags |= RAW;
#endif
	sg1.sg_flags &= ~ECHO;
	stty(0, &sg1);
#endif
}

static void cookedtty()
{
#ifndef HOST
	if (ttyok)
		stty(0, &sg0);
#endif
}

/* ------------------------------------------------------- the scene */

static int titlephase;

static void drawtitle()
{
	int x, y, i;

	/* sky dots */
	for (i = 0; i < 60; i++) {
		x = (i * 397 + 71) % FB_W;
		y = (i * 211 + 37) % 300;
		pset(x, y);
	}
	gbigtext(512 - 9 * 24, 120, "TIDEWATCH", 6);
	gtextc(512, 230, "A MYSTERY FOR THE COMMODORE 900", T_BOLD);
	/* the rock and the station tower */
	gfill(380, 560, 660, 640, 3, 0);
	gfill(470, 420, 560, 560, 2, 0);
	grect(470, 420, 560, 560);
	gfill(490, 380, 540, 420, 0, 1);
	grect(490, 380, 540, 420);
	gline(482, 380, 548, 380);
	gline(515, 360, 482, 380);
	gline(515, 360, 548, 380);
	/* the lamp: lit on the title, as a promise */
	gfill(505, 392, 525, 408, 4, 0);
	gline(540, 395, 900, 330);
	gline(540, 405, 900, 470);
	gline(490, 395, 130, 330);
	gline(490, 405, 130, 470);
	/* the sea */
	for (y = 600; y < 700; y += 12)
		for (x = 0; x < FB_W; x += 4)
			pset(x, y + sine((x >> 3) + y + titlephase) / 250);
	gtextc(512, 730, "PRESS ANY KEY", titlephase & 1 ? T_INV : 0);
	gtextc(512, 770, "FONT: SPLEEN 8X16 (C) FREDERIC CAMBUS, BSD-2", 0);
}

static void drawend()
{
	drawterm();
}

void drawscene()
{
	switch (mode) {
	case M_TITLE:
		drawtitle();
		break;
	case M_TERM:
		drawterm();
		break;
	case M_SCHEM:
		drawschem();
		break;
	case M_SCOPE:
		drawscope();
		break;
	case M_END:
		drawend();
		break;
	}
}

static void setmode(m)
int m;
{
	mode = m;
	redraw();
}

/* --------------------------------------------------------- saving */

static void dosave()
{
	int fd;

	st.magic = MAGIC;
	fd = creat(SAVEFILE, 0644);
	if (fd < 0) {
		tline("SAVE FAILED: CANNOT CREATE TIDEWATCH.SAV HERE.");
		return;
	}
	write(fd, (char *)&st, sizeof st);
	close(fd);
	tline("STATE SAVED TO TIDEWATCH.SAV. THE TIDE DOES NOT WAIT FOR SAVES.");
}

static void doload()
{
	int fd;
	struct state t;

	fd = open(SAVEFILE, 0);
	if (fd < 0) {
		tline("NOTHING SAVED HERE.");
		return;
	}
	if (read(fd, (char *)&t, sizeof t) != sizeof t || t.magic != MAGIC) {
		close(fd);
		tline("TIDEWATCH.SAV IS DAMAGED.");
		return;
	}
	close(fd);
	mcopy((char *)&t, (char *)&st, sizeof st);
	base = st.elapsed;
	t0 = now();
	tline("STATE RESTORED.");
	markall();
}

/* ------------------------------------------------------------ verbs */

static char *w[6];
static int nw;
static char wbuf[90];

static void split()
{
	char *p;

	s_cpy(wbuf, inbuf);
	s_up(wbuf);
	nw = 0;
	p = wbuf;
	while (*p && nw < 6) {
		while (*p == ' ' || *p == ',')
			p++;
		if (!*p)
			break;
		w[nw++] = p;
		while (*p && *p != ' ' && *p != ',')
			p++;
		if (*p)
			*p++ = 0;
	}
	while (nw < 6)
		w[nw++] = "";
	nw = 0;
	while (nw < 6 && *w[nw])
		nw++;
}

static int is(v, list)
char *v;
char **list;
{
	for (; *list; list++)
		if (s_eq(v, *list))
			return 1;
	return 0;
}

static char *v_help[] = { "HELP", "?", "MENU", "COMMANDS", "INFO", 0 };
static char *v_stat[] = { "STATUS", "STAT", "ST", "REPORT", 0 };
static char *v_who[] = { "WHO", "WHOAMI", "USERS", "FINGER", 0 };
static char *v_time[] = { "TIME", "DATE", "CLOCK", 0 };
static char *v_login[] = { "LOGIN", "LOGON", "LOG", "HELLO", "HI", "USER",
	"PASSWORD", "PASS", "SIGNON", 0 };
static char *v_dir[] = { "DIR", "LS", "CAT", "LIST", "FILES", "CATALOG",
	"CATALOGUE", 0 };
static char *v_read[] = { "READ", "TYPE", "MORE", "SHOW", "OPEN",
	"VIEW", "PRINT", 0 };
static char *v_quit[] = { "BYE", "QUIT", "EXIT", "LOGOFF", "LOGOUT", "OFF",
	"HANGUP", 0 };
static char *v_clear[] = { "CLS", "CLEAR", "HOME", 0 };
static char *v_scan[] = { "SCAN", "SCHEMATIC", "PLANT", "MAP", 0 };
static char *v_tune[] = { "TUNE", "SCOPE", 0 };
static char *v_dump[] = { "DUMP", "PEEK", "MEM", "HEX", 0 };
static char *v_decode[] = { "DECODE", "DECIPHER", "DECRYPT", 0 };
static char *v_engage[] = { "ENGAGE", "CLOSE", "SHUT", 0 };

static char *misses[] = {
	"?VERB",
	"NOT A STATION VERB.",
	"?",
	"UNKNOWN. THIS STATION SPEAKS PLAINLY: TRY WHAT YOU WOULD ASK A KEEPER.",
	"?VERB",
	"NO SUCH VERB. STATUS IS ALWAYS ANSWERED.",
	"?",
	"UNKNOWN. THE STATION ANSWERS WHO, STATUS AND TIME TO STRANGERS.",
	0
};

static void unknown()
{
	int i;

	i = st.misses++ % 8;
	tline(misses[i]);
}

static void keeperonly()
{
	tline("KEEPER ONLY.");
}

static void v_status()
{
	char t[100];

	t[0] = 0;
	s_cat(t, "KR/7 KESTLE ROCK TIDAL STATION - UNATTENDED SINCE 14 NOV 1984");
	tline(t);
	t[0] = 0;
	s_cat(t, "TIDE ");
	s_num(t, (long)(tidecm() / 100), 1);
	s_cat(t, ".");
	s_num(t, (long)(tidecm() % 100), 2);
	s_cat(t, " M RISING. SPRING TIDE. HIGH WATER 03:50:00 AT 6.10 M.");
	tline(t);
	tline("SEA WALL CREST 6.00 M.");
	if (st.gate)
		tline("SEA GATE 1 SEATED. GATE 2 SEATED. GATE 3 SEATED. GATE 4 SEATED.");
	else {
		tline("SEA GATE 1 SEATED. GATE 2 *FAULT* OPEN 40%. GATE 3 SEATED. GATE 4 SEATED.");
		tline("*** BASIN WILL OVERTOP THROUGH GATE 2 AT HIGH WATER ***");
	}
	t[0] = 0;
	s_cat(t, "TURBINE 6 KW. BATTERY 3 KW. BREAKER TRIPS TONIGHT: ");
	s_num(t, (long)st.trips, 1);
	tline(t);
	tline(st.lamp ? "CHANNEL LAMP LIT, SLAVED TO PENVARRA LIGHT." :
	    "CHANNEL LAMP DARK.");
}

static void v_whois()
{
	tline("LINE 1   YOU            DIALLED IN 03:10");
	tline("LINE 2   (IDLE)");
	if (st.keeper)
		tline("KEEPER   J. ORMOND      ON LINE 1, THE STATION BELIEVES");
	else
		tline("KEEPER   J. ORMOND      LAST ON 14 NOV 1984 23:58");
	tline("CREW     1");
	tline("VESSEL   KR/7-B 'PETREL', 18 FT, MOORED EAST STEPS");
}

static void v_dirlist()
{
	if (!st.keeper) {
		tline("THE CATALOGUE IS CLOSED TO STRANGERS.");
		return;
	}
	dat_print("DIR", 0);
}

/* file names: NOTICE GATES BEACON TIDES LOG.1 .. LOG.7 */
static char *fnames[] = { "NOTICE", "GATES", "BEACON", "TIDES",
	"LOG.1", "LOG.2", "LOG.3", "LOG.4", "LOG.5", "LOG.6", "LOG.7", 0 };

static char fname[16];

/* normalise "LOG 3", "LOG3", "LOG.3" -> "LOG.3"; returns index or -1 */
static int findfile(a, b)
char *a, *b;
{
	int i;

	s_cpy(fname, a);
	if (s_eq(a, "LOG") && *b >= '1' && *b <= '7' && !b[1]) {
		s_cpy(fname, "LOG.");
		s_cat(fname, b);
	} else if (a[0] == 'L' && a[1] == 'O' && a[2] == 'G' &&
	    a[3] >= '1' && a[3] <= '7' && !a[4]) {
		s_cpy(fname, "LOG.");
		fname[4] = a[3];
		fname[5] = 0;
	}
	for (i = 0; fnames[i]; i++)
		if (s_eq(fname, fnames[i]))
			return i;
	return -1;
}

static void v_readfile()
{
	int i;

	if (!st.keeper) {
		keeperonly();
		return;
	}
	if (!*w[1]) {
		tline("READ WHICH FILE? (DIR LISTS THEM)");
		return;
	}
	i = findfile(w[1], w[2]);
	if (i < 0) {
		tline("NO SUCH FILE.");
		return;
	}
	st.readmask |= 1 << i;
	spend(25);
	if (i == 10) {
		if (st.decoded)
			show7(7);
		else {
			tline("LOG.7 IS ENCIPHERED BY THE KEEPER. THE STATION CANNOT READ IT EITHER.");
			dat_print("LOG.7X", 1);
		}
		return;
	}
	dat_print(fname, 1);
}

/* ------- DECODE: shift the enciphered log back by n letters ------- */

static int unshift(c, n)
int c, n;
{
	if (c >= 'A' && c <= 'Z')
		return 'A' + (c - 'A' + 26 - n) % 26;
	if (c >= 'a' && c <= 'z')
		return 'a' + (c - 'a' + 26 - n) % 26;
	return c;
}

/* print the cipher text, then shift what was printed in place */
static void show7(n)
int n;
{
	char t[40];
	int lines, r, c;

	t[0] = 0;
	s_cat(t, "LOG.7, LETTERS MOVED BACK BY ");
	s_num(t, (long)n, 1);
	s_cat(t, ":");
	tline(t);
	lines = dat_print("LOG.7X", 0);
	for (r = crow - lines; r < crow; r++)
		if (r >= 0)
			for (c = 0; c < TCOLS; c++)
				tbuf[r][c] = unshift(tbuf[r][c], n);
	markdirty(TY, TY + TROWS * 16 - 1);
	present();
}

static void v_decodefile()
{
	int n, i;

	if (!st.keeper) {
		keeperonly();
		return;
	}
	if (!*w[1] || !isnum(w[nw - 1]) || nw < 3) {
		tline("DECODE <FILE> <SHIFT>    E.G. DECODE LOG.7 3");
		return;
	}
	i = findfile(w[1], nw > 3 ? w[2] : "");
	if (i < 0) {
		tline("NO SUCH FILE.");
		return;
	}
	if (i != 10) {
		tline("THAT FILE IS IN CLEAR.");
		return;
	}
	n = s_atoi(w[nw - 1]) % 26;
	spend(25);
	show7(n);
	if (n == 7) {
		if (!st.decoded) {
			st.decoded = 1;
			tline("-- CLEAR. THE STATION WILL SHOW LOG.7 IN CLEAR FROM NOW ON. --");
		}
	}
}

/* -------------------------- DUMP: controller memory, 32 pages ---- */

static char secret[] = "YLLOHAES";   /* written backwards */
static unsigned char tidetbl[] = {
	0x54, 0x49, 0x44, 0x45, 0x2E, 0x54, 0x42, 0x4C,      /* TIDE.TBL */
	0x0E, 0x0B, 0x2A, 0x3D, 0x13, 0x07, 0x2E, 0x3C,
	0x12, 0x05, 0x31, 0x3D, 0x15, 0x04, 0x33, 0x3D,
	0x17, 0x02, 0x35, 0x3E, 0x19, 0x01, 0x36, 0x3D,
	0xFF, 0xFF
};

static int membyte(page, off)
int page, off;
{
	unsigned v;
	int i;
	char *hdr;

	if (page == 0x0A) {
		if (off < sizeof tidetbl)
			return tidetbl[off];
		i = off - sizeof tidetbl;
		if (i >= 0 && i < 8)
			return secret[i];
		if (off < 0x40)
			return 0;
	}
	if (page == 0) {
		hdr = "KR/7 CTL 2.1 (C) 1979 TIDAL BOARD.";
		if (off < s_len(hdr))
			return hdr[off];
	}
	if (page == 0x1F && off >= 0xE0 && off < 0xE0 + 13)
		return "JO WAS HERE. "[off - 0xE0];
	v = (unsigned)(page * 256 + off) * 25173 + 13849;
	v ^= v >> 7;
	v = v * 3 + page;
	if (page >= 0x10 && page < 0x1F)
		return (v >> 3) & 0x3F;   /* log ring: low values */
	return (v >> 5) & 0xFF;
}

static void v_dumpmem()
{
	char t[100];
	int pg, r, c, b;

	if (!st.keeper) {
		keeperonly();
		return;
	}
	pg = *w[1] ? hexval(w[1]) : -1;
	if (pg < 0 || pg > 0x1F) {
		tline("DUMP <PAGE>   PAGES 00-1F OF CONTROLLER MEMORY, IN HEX.");
		tline("00 HEADER  01-09 PROGRAM  0A TABLES  0B-0F WORK  10-1E LOG RING  1F SPARE");
		return;
	}
	spend(10);
	for (r = 0; r < 16; r++) {
		t[0] = 0;
		s_hex(t, pg, 2);
		s_hex(t, r * 16, 2);
		s_cat(t, "  ");
		for (c = 0; c < 16; c++) {
			s_hex(t, membyte(pg, r * 16 + c), 2);
			s_cat(t, c == 7 ? "  " : " ");
		}
		s_cat(t, " |");
		for (c = 0; c < 16; c++) {
			b = membyte(pg, r * 16 + c);
			b = (b >= 32 && b < 127) ? b : '.';
			t[s_len(t) + 1] = 0;
			t[s_len(t)] = b;
		}
		s_cat(t, "|");
		tline(t);
	}
}

/* ------------------------------------------------- ENGAGE G2 WORD -- */

static void v_engagegate()
{
	char *g, *word;

	if (!st.keeper) {
		keeperonly();
		return;
	}
	g = w[1];
	word = w[2];
	if (s_eq(g, "GATE")) {
		g = w[2];
		word = w[3];
	}
	if (g[0] == 'G' && g[1])
		g++;
	if (!*g || g[1] || *g < '1' || *g > '4') {
		tline("ENGAGE G<N> <AUTH WORD>    CLOSES SEA GATE N.");
		return;
	}
	if (*g != '2') {
		tline("THAT GATE IS SEATED. NO ACTION.");
		return;
	}
	if (st.gate) {
		tline("GATE 2 IS ALREADY SEATED.");
		return;
	}
	if (!gate_power()) {
		tline("G2 MOTOR: NO SUPPLY. THE GATE MOTOR HANGS OFF BUS A, RELAY 5.");
		return;
	}
	if (!*word) {
		tline("AUTH WORD REQUIRED.");
		return;
	}
	if (!s_eq(word, "SEAHOLLY")) {
		st.authfail++;
		tline("AUTH REFUSED.");
		if (st.authfail == 3)
			tline("(THE KEEPER KEPT HIS WORDS SOMEWHERE THE CONTROLLER COULD READ THEM.)");
		return;
	}
	tline("AUTH ACCEPTED. G2 MOTOR RUNNING.");
	tline("GATE 2  40% .. 30% .. 20% .. 10% .. 0%");
	tline("GATE 2 SEATED. BASIN SECURE.");
	st.gate = 1;
	markdirty(0, 47);
	present();
}

static void v_tunelamp()
{
	if (!st.keeper) {
		keeperonly();
		return;
	}
	if (st.lamp) {
		tline("THE LAMP IS ALREADY LOCKED TO PENVARRA.");
		return;
	}
	if (!lamp_power()) {
		tline("NO SIGNAL: THE LAMP IS UNPOWERED. IT HANGS OFF BUS B, RELAY 6.");
		return;
	}
	scope_run();
	setmode(M_TERM);
	if (st.lamp) {
		tline("LOCKED. KR/7 SHOWS A LIGHT FOR THE FIRST TIME IN TWO YEARS.");
		markdirty(0, 47);
		present();
	} else
		tline("NO LOCK.");
}

static int quitting;

static void v_quitgame()
{
	int k;

	tputs("SAVE BEFORE YOU HANG UP? (Y/N) ");
	present();
	do
		k = getkey();
	while (k == K_TICK);
	if (k == 'y' || k == 'Y') {
		tnl();
		dosave();
	} else
		tnl();
	tline("CARRIER LOST.");
	quitting = 1;
}

static void command()
{
	split();
	if (nw == 0)
		return;
	spend(20);
	if (s_eq(w[0], "PETREL") || s_eq(w[1], "PETREL")) {
		if (st.keeper)
			tline("YES, JORY. I KNOW.");
		else {
			st.keeper = 1;
			st.misses = 0;
			dat_print("KEEPER", 1);
			markdirty(0, 47);
		}
	} else if (is(w[0], v_help))
		tline(st.keeper ? "HELP WITHDRAWN. ORDER TB/84/117. YOU WROTE THE MANUAL, JORY." :
		    "HELP WITHDRAWN. ORDER TB/84/117.");
	else if (is(w[0], v_stat))
		v_status();
	else if (is(w[0], v_who))
		v_whois();
	else if (is(w[0], v_time)) {
		char t[40];

		t[0] = 0;
		clockstr(t, gametime());
		s_cat(t, " FRIDAY 12 DECEMBER 1986");
		tline(t);
	} else if (is(w[0], v_login))
		tline(st.keeper ? "YOU ARE THE KEEPER." :
		    "NO ACCOUNTS ON THIS STATION. IT KNOWS ITS KEEPER BY HIS BOAT.");
	else if (s_eq(w[0], "BOAT") || s_eq(w[0], "VESSEL"))
		tline(st.keeper ? "PETREL IS MOORED AT THE EAST STEPS." :
		    "WHICH BOAT? SAY HER NAME.");
	else if (is(w[0], v_dir))
		v_dirlist();
	else if (is(w[0], v_read))
		v_readfile();
	else if (is(w[0], v_scan)) {
		if (!st.keeper)
			keeperonly();
		else {
			schem_run();
			setmode(M_TERM);
		}
	} else if (is(w[0], v_tune))
		v_tunelamp();
	else if (is(w[0], v_dump))
		v_dumpmem();
	else if (is(w[0], v_decode))
		v_decodefile();
	else if (is(w[0], v_engage))
		v_engagegate();
	else if (s_eq(w[0], "SAVE"))
		dosave();
	else if (s_eq(w[0], "LOAD") || s_eq(w[0], "RESTORE"))
		doload();
	else if (is(w[0], v_clear)) {
		tclear();
		present();
	} else if (is(w[0], v_quit))
		v_quitgame();
	else if (s_eq(w[0], "ORMOND") || s_eq(w[0], "JORY") || s_eq(w[0], "JO"))
		tline(st.keeper ? "STILL HERE, IN A MANNER OF SPEAKING." :
		    "THE KEEPER IS NOT ON THE ROCK.");
	else if (s_eq(w[0], "LAMP") || s_eq(w[0], "LIGHT") || s_eq(w[0], "BEACON"))
		tline(st.lamp ? "THE LAMP IS LIT." :
		    "THE CHANNEL LAMP HAS BEEN DARK SINCE NOVEMBER 1984.");
	else if (s_eq(w[0], "GATE") || s_eq(w[0], "GATES"))
		tline(st.gate ? "ALL FOUR GATES SEATED." :
		    "GATE 2 IS JAMMED 40% OPEN. THE BASIN FILLS THROUGH IT.");
	else if (s_eq(w[0], "SEAHOLLY"))
		tline("A GOOD WORD. IT WANTS A VERB AND A GATE.");
	else if (s_eq(w[0], "XYZZY") || s_eq(w[0], "PLUGH"))
		tline("WRONG CAVE.");
	else
		unknown();
}

/* ------------------------------------------------------------ flow */

static void prompt()
{
	tputs("> ");
	present();
}

static int checkend()
{
	if (st.ending)
		return 1;
	if (st.gate && st.lamp)
		st.ending = st.decoded ? 1 : 2;
	else if (st.elapsed + st.penalty >= HW_SECS - START_SECS)
		st.ending = st.gate ? 3 : 4;
	return st.ending;
}

static void ending()
{
	static char *names[] = { "", "END.1", "END.2", "END.3", "END.4" };
	int k;

	setmode(M_END);
	tnl();
	tline("----------------------------------------------------------------");
	dat_print(names[st.ending], 1);
	tline("----------------------------------------------------------------");
	tputs("PRESS ANY KEY.");
	present();
	do
		k = getkey();
	while (k == K_TICK);
}

static void play()
{
	int k;
	long shown;

	setmode(M_TERM);
	tclear();
	dat_print("INTRO", 1);
	dat_print("CONNECT", 1);
	t0 = now();
	base = st.elapsed;
	prompt();
	inlen = 0;
	shown = -1;
	for (;;) {
		k = getkey();
		if (k == K_EOF)
			break;
		tick();
		if (st.elapsed != shown) {
			/* the clock and the tide move on with each key */
			shown = st.elapsed;
			markdirty(8, 39);
			markdirty(720, 799);
		}
		if (k == K_TICK) {
			markdirty(8, 39);
			markdirty(720, 799);
			if (checkend())
				break;
			present();
			continue;
		}
		if (k == '\r' || k == '\n') {
			inbuf[inlen] = 0;
			tnl();
			command();
			inlen = 0;
			if (quitting)
				break;
			markdirty(8, 39);
			markdirty(720, 799);
			if (checkend())
				break;
			prompt();
		} else if (k == 8 || k == 127) {
			if (inlen > 0) {
				inlen--;
				tputc('\b');
			}
		} else if (k == 21) {     /* ^U */
			while (inlen > 0) {
				inlen--;
				tputc('\b');
			}
		} else if (k >= 32 && k < 127 && inlen < 80) {
			if (k >= 'a' && k <= 'z')
				k -= 'a' - 'A';
			inbuf[inlen++] = k;
			tputc(k);
		}
		present();
	}
	if (st.ending)
		ending();
}

static void title()
{
	int k;

	titlephase = 0;
	setmode(M_TITLE);
	for (;;) {
		k = getkey();
		if (k != K_TICK)
			break;
		titlephase++;
		markdirty(590, 750);
		present();
	}
}

static void cleanup()
{
	mode = -1;
	redraw();
	fbclose();
	cookedtty();
}


main(argc, argv)
int argc;
char **argv;
{
	if (fbopen() < 0) {
		printf("tidewatch: cannot open /dev/mem (run as root)\n");
		exit(1);
	}
	rawtty();
#ifdef HOST
	st.seed = 0;
#else
	st.seed = (int)(time((long *)0) & 0x7FFF);
#endif
	/* tidewatch -sN: fixed seed (scripted play-throughs) */
	if (argc > 1 && argv[1][0] == '-' && argv[1][1] == 's')
		st.seed = s_atoi(argv[1] + 2);
	st.relay[0] = 1;   /* turbine -> bus A */
	st.relay[6] = 1;   /* bus A -> drainage pumps */
	st.relay[3] = 1;   /* battery -> bus B */
	st.relay[7] = 1;   /* bus B -> quarters heating */
	st.freq = 4;
	st.phase = 0;
	st.tfreq = 7 + st.seed % 3;
	st.tphase = 3 + st.seed % 11;
	title();
	play();
	cleanup();
	printf("\nTIDEWATCH: CARRIER LOST AT ");
	{
		char t[12];

		clockstr(t, gametime());
		printf("%s, ENDING %d\n", t, st.ending);
	}
	exit(0);
}
