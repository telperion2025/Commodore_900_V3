/*
 * brick.c - "Brick Hammerstrom and the Velvet Nebula", an original
 * comic sci-fi graphic adventure for Coherent 0.7.3 on the C900.
 *
 * The engine is a small interpreter: the game itself (rooms, objects,
 * vocabulary, puzzle rules, all the text) is compiled by mkdata.py
 * from script.py into data files, so this program stays well inside
 * the 64 KB small model:
 *
 *   brick.dat   vocabulary, objects, rooms, rules, message index
 *   brick.msg   all message text (read on demand)
 *   brick.spr   sprites (Brick's walk frames, objects)
 *   rNN.pic     room pictures: walk mask + RLE rows (streamed)
 *
 * One source serves two builds:
 *   Coherent:  cc brick.c           (K&R, 16-bit int)
 *   host:      cc -DHOST brick.c    (gcc; scripted keys on stdin,
 *                                    "!dump F.pbm" lines dump frames)
 *
 * Screen: the 1024x800 hi-res bitmap at physical 0x3E0000 through
 * /dev/mem, 128 bytes per scanline, MSB leftmost, 1 = lit.
 * Layout: status bar rows 0-15, scene rows 16-591 (1024x576), text
 * panel rows 592-799 (11 message lines + the input line).
 *
 * House rules (Coherent cc): no prototypes, no const, no // comments,
 * no struct assignment, no string.h/stdlib.h; int is 16 bits.
 */
#include <stdio.h>
#ifdef HOST
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#else
#include <sgtty.h>
#endif
#include "brickfont.h"

#ifndef HOST
int open();
int read();
int write();
int close();
int creat();
long lseek();
void exit();
#endif

#define FB_PITCH  128
#define FB_H      800
#define SCENE_Y   16
#define SCENE_H   576
#define PANEL_Y   592
#define NLINES    11
#define INPUT_Y   (PANEL_Y + 16 + NLINES * 16)
#define COLS      126

#define MW        128           /* walk mask: 8x8 cells */
#define MH        72

/* object locations */
#define L_NOWHERE 0
#define L_CARRIED 254

/* special verbs */
#define V_ENTER   250
#define V_TURN    251
#define V_EXITL   252
#define V_EXITR   253
#define V_EXITU   254
#define V_EXITD   255
#define N_ANY     0
#define N_NONE    254

/* built-in word ids (fixed by mkdata.py) */
#define W_LOOK    1
#define W_TAKE    2
#define W_DROP    3
#define W_INV     4
#define W_SCORE   5
#define W_SAVE    6
#define W_RESTORE 7
#define W_RESTART 8
#define W_QUIT    9
#define W_HELP    10
#define W_WALK    11
#define W_LEFT    12
#define W_RIGHT   13
#define W_UP      14
#define W_DOWN    15
#define W_EXAMINE 16
#define W_WEAR    17
#define W_REMOVE  18

#define MAXWORDS  400
#define MAXOBJ    64
#define MAXROOM   24
#define MAXRULE   6000
#define MAXMSG    400
#define MAXSPR    9000
#define NFLAGS    128
#define NCTR      16
#define NSCORE    64

/* ------------------------------------------------------------------ */
/* game data                                                           */

char wtext[MAXWORDS * 13];      /* words, 12 chars + nul */
char wid[MAXWORDS];
int nwords;

int o_loc[MAXOBJ];              /* room, 0 nowhere, 254 carried */
int o_x[MAXOBJ];                /* byte column of the sprite */
int o_y[MAXOBJ];                /* scene row of the sprite top */
int o_spr[MAXOBJ];              /* 255 = drawn in the picture */
int o_flags[MAXOBJ];            /* 1 portable, 2 wearable, 4 worn */
int o_noun[MAXOBJ];
int o_name[MAXOBJ];             /* message: short name */
int o_desc[MAXOBJ];             /* message: description */
int o_loc0[MAXOBJ];
int o_flags0[MAXOBJ];
int nobj;

int r_pic[MAXROOM];
int r_desc[MAXROOM];
int r_name[MAXROOM];
int nroom;

char rules[MAXRULE];
int nrules;                     /* bytes */

long m_off[MAXMSG];
int nmsg;
int maxscore;
int title_msg;
int start_room, start_x, start_y;

char spr[MAXSPR];
int spr_off[48];
int nspr;

/* state */
int flags[NFLAGS];
int ctr[NCTR];
int scored[NSCORE];
int room;
int bx, by;                     /* Brick: x in bytes (left), y = feet row */
int bdir;                       /* 0 down 1 up 2 left 3 right */
int bframe;
int score;
int moves;
int dead, won, quitting;
int need_redraw;
int brick_shown;

char mask[MW * MH / 8];

#define BW 5                    /* Brick: 40 x 96 */
#define BH 96
char under[BW * BH];
int ux, uy;                     /* saved-under rectangle */

char lbuf[FB_PITCH];
char datadir[64];

/* ------------------------------------------------------------------ */
/* small libc                                                          */

int slen(s)
char *s;
{
	int n;

	n = 0;
	while (s[n])
		n++;
	return n;
}

void scpy(d, s)
char *d, *s;
{
	while ((*d++ = *s++) != 0)
		;
}

int seq(a, b)
char *a, *b;
{
	while (*a && *a == *b) {
		a++;
		b++;
	}
	return *a == *b;
}

void path(buf, name)
char *buf, *name;
{
	scpy(buf, datadir);
	scpy(buf + slen(buf), name);
}

/* ------------------------------------------------------------------ */
/* frame buffer                                                        */

#ifdef HOST
char fbmem[FB_PITCH * FB_H];
#else
#define FB_BASE 0x3E0000L
int memfd = -1;
#endif

void fbput(y, xb, buf, n)
int y, xb, n;
char *buf;
{
#ifdef HOST
	int i;

	if (y < 0 || y >= FB_H)
		return;
	for (i = 0; i < n; i++)
		fbmem[y * FB_PITCH + xb + i] = buf[i];
#else
	if (y < 0 || y >= FB_H)
		return;
	lseek(memfd, FB_BASE + (long)y * FB_PITCH + xb, 0);
	write(memfd, buf, n);
#endif
}

void fbget(y, xb, buf, n)
int y, xb, n;
char *buf;
{
#ifdef HOST
	int i;

	for (i = 0; i < n; i++)
		buf[i] = fbmem[y * FB_PITCH + xb + i];
#else
	lseek(memfd, FB_BASE + (long)y * FB_PITCH + xb, 0);
	read(memfd, buf, n);
#endif
}

void fill_rect(xb, y, nb, h, v)
int xb, y, nb, h, v;
{
	int i;

	for (i = 0; i < nb; i++)
		lbuf[i] = v;
	for (i = 0; i < h; i++)
		fbput(y + i, xb, lbuf, nb);
}

/* 8x16 text; inv = dark on light */
void draw_text(xb, y, s, inv)
int xb, y, inv;
char *s;
{
	int n, row, i, c, g;

	n = slen(s);
	if (xb + n > FB_PITCH)
		n = FB_PITCH - xb;
	for (row = 0; row < 16; row++) {
		for (i = 0; i < n; i++) {
			c = s[i] & 0x7F;
			if (c < 32)
				c = 32;
			g = font16[(c - 32) * 16 + row] & 0xFF;
			if (inv)
				g = ~g & 0xFF;
			lbuf[i] = g;
		}
		fbput(y + row, xb, lbuf, n);
	}
}

/* ------------------------------------------------------------------ */
/* data file reading                                                   */

int dfd;
char dbuf[512];
int dpos, dlen;

int dopen(name)
char *name;
{
	char p[96];

	path(p, name);
	dfd = open(p, 0);
	dpos = dlen = 0;
	return dfd;
}

int dbyte()
{
	if (dpos >= dlen) {
		dlen = read(dfd, (char *)dbuf, 512);
		dpos = 0;
		if (dlen <= 0) {
			dlen = 0;
			return -1;
		}
	}
	return dbuf[dpos++] & 0xFF;
}

int dword()
{
	int h;

	h = dbyte();
	return (h << 8) | dbyte();
}

long dlong()
{
	long h;

	h = (long)dword() & 0xFFFFL;
	return (h << 16) | ((long)dword() & 0xFFFFL);
}

void fatal(s)
char *s;
{
#ifndef HOST
	extern void tty_restore();

	tty_restore();
#endif
	printf("brick: %s\n", s);
	exit(1);
}

void load_data()
{
	int i, j, n, c;

	if (dopen("brick.dat") < 0)
		fatal("cannot open brick.dat");
	if (dbyte() != 'B' || dbyte() != 'R' || dbyte() != 'K' || dbyte() != '1')
		fatal("brick.dat: bad magic");
	nwords = dword();
	if (nwords > MAXWORDS)
		fatal("too many words");
	for (i = 0; i < nwords; i++) {
		n = dbyte();
		for (j = 0; j < 13; j++)
			wtext[i * 13 + j] = 0;
		for (j = 0; j < n; j++) {
			c = dbyte();
			if (j < 12)
				wtext[i * 13 + j] = c;
		}
		wid[i] = dbyte();
	}
	nobj = dword();
	if (nobj > MAXOBJ)
		fatal("too many objects");
	for (i = 0; i < nobj; i++) {
		o_loc0[i] = dbyte();
		o_x[i] = dbyte();
		o_y[i] = dword();
		o_spr[i] = dbyte();
		o_flags0[i] = dbyte();
		o_noun[i] = dbyte();
		o_name[i] = dword();
		o_desc[i] = dword();
	}
	nroom = dword();
	if (nroom > MAXROOM)
		fatal("too many rooms");
	for (i = 0; i < nroom; i++) {
		r_pic[i] = dbyte();
		r_name[i] = dword();
		r_desc[i] = dword();
	}
	nrules = dword();
	if (nrules > MAXRULE)
		fatal("rules too big");
	for (i = 0; i < nrules; i++)
		rules[i] = dbyte();
	nmsg = dword();
	if (nmsg > MAXMSG)
		fatal("too many messages");
	for (i = 0; i < nmsg; i++)
		m_off[i] = dlong();
	maxscore = dword();
	title_msg = dword();
	start_room = dbyte();
	start_x = dbyte();
	start_y = dword();
	close(dfd);

	if (dopen("brick.spr") < 0)
		fatal("cannot open brick.spr");
	nspr = dword();
	n = dword();
	if (nspr > 48 || n > MAXSPR)
		fatal("sprites too big");
	for (i = 0; i < nspr; i++)
		spr_off[i] = dword();
	for (i = 0; i < n; i++)
		spr[i] = dbyte();
	close(dfd);
}

/* message text: fetched from brick.msg into mbuf */
char mbuf[1400];
int mfd = -1;

char *msg(m)
int m;
{
	int n;
	long len;

	mbuf[0] = 0;
	if (m < 0 || m >= nmsg - 1)
		return mbuf;
	len = m_off[m + 1] - m_off[m];
	if (len > 1399L)
		len = 1399L;
	lseek(mfd, m_off[m], 0);
	n = read(mfd, mbuf, (int)len);
	if (n < 0)
		n = 0;
	mbuf[n] = 0;
	return mbuf;
}

/* ------------------------------------------------------------------ */
/* text panel                                                          */

char tl[NLINES][COLS + 2];
int tcur;                       /* next line to fill */
int tsince;                     /* lines printed since last input */

void panel_line(i)
int i;
{
	char s[COLS + 3];
	int n;

	s[0] = ' ';
	scpy(s + 1, tl[i]);
	n = slen(s);
	while (n < COLS + 2)
		s[n++] = ' ';
	s[n] = 0;
	draw_text(0, PANEL_Y + 16 + i * 16, s, 0);
}

void panel_all()
{
	int i;

	fill_rect(0, PANEL_Y, FB_PITCH, 16, 0);
	fill_rect(0, PANEL_Y + 6, FB_PITCH, 2, 0xFF);
	for (i = 0; i < NLINES; i++)
		panel_line(i);
}

int getkey();

void more()
{
	draw_text(0, INPUT_Y, " [more]                                                                                                                         ", 1);
	getkey();
	tsince = 0;
}

void put_line(s)
char *s;
{
	int i;

#ifdef HOST
	printf("| %s\n", s);
	if (tsince >= NLINES - 1)
		tsince = 0;
#else
	if (tsince >= NLINES - 1)
		more();
#endif
	if (tcur >= NLINES) {
		for (i = 0; i < NLINES - 1; i++)
			scpy(tl[i], tl[i + 1]);
		tcur = NLINES - 1;
		scpy(tl[tcur], s);
		tcur++;
		panel_all();
	} else {
		scpy(tl[tcur], s);
		panel_line(tcur);
		tcur++;
	}
	tsince++;
}

/* word-wrap a paragraph; '|' forces a line break */
void say(s)
char *s;
{
	char line[COLS + 2];
	int n, i, brk;

	while (*s) {
		n = 0;
		brk = -1;
		while (s[n] && s[n] != '|' && n < COLS) {
			if (s[n] == ' ')
				brk = n;
			n++;
		}
		if (s[n] && s[n] != '|' && brk > 0)
			n = brk;
		for (i = 0; i < n; i++)
			line[i] = s[i];
		line[n] = 0;
		put_line(line);
		s += n;
		if (*s == '|' || *s == ' ')
			s++;
	}
}

void saym(m)
int m;
{
	char copy[1400];

	scpy(copy, msg(m));
	say(copy);
}

void blank_line()
{
	put_line("");
}

void status()
{
	char s[140];
	char *t;
	int n;

	t = msg(title_msg);
	s[0] = ' ';
	scpy(s + 1, t);
	n = slen(s);
	while (n < 100)
		s[n++] = ' ';
	sprintf(s + n, "Score: %d of %d   ", score, maxscore);
	n = slen(s);
	while (n < FB_PITCH)
		s[n++] = ' ';
	s[FB_PITCH] = 0;
	draw_text(0, 0, s, 1);
}

/* ------------------------------------------------------------------ */
/* sprites                                                             */

/* sprite: w (bytes), h, then h*w image, h*w mask */
void spr_draw(n, xb, y)
int n, xb, y;
{
	char *p;
	int w, h, r, i, k;
	char row[16];

	if (n < 0 || n >= nspr)
		return;
	p = spr + spr_off[n];
	w = p[0] & 0xFF;
	h = p[1] & 0xFF;
	p += 2;
	for (r = 0; r < h; r++) {
		if (y + r < SCENE_Y || y + r >= SCENE_Y + SCENE_H)
			continue;
		fbget(y + r, xb, row, w);
		for (i = 0; i < w; i++) {
			k = p[h * w + r * w + i] & 0xFF;
			row[i] = (row[i] & ~k) | (p[r * w + i] & k);
		}
		fbput(y + r, xb, row, w);
	}
}

/* Brick's frame: 0..1 down, 2..3 up, 4..5 left, 6..7 right */
void brick_draw()
{
	int r, top;

	top = by - BH + 1;
	ux = bx;
	uy = top;
	for (r = 0; r < BH; r++)
		fbget(top + r, bx, under + r * BW, BW);
	spr_draw(bdir * 2 + bframe, bx, top);
	brick_shown = 1;
}

void brick_erase()
{
	int r;

	if (!brick_shown)
		return;
	for (r = 0; r < BH; r++)
		fbput(uy + r, ux, under + r * BW, BW);
	brick_shown = 0;
}

/* ------------------------------------------------------------------ */
/* rooms                                                               */

void draw_room()
{
	char p[16];
	int y, n, c, i, k;
	int pic;

	pic = r_pic[room];
	sprintf(p, "r%02d.pic", pic);
	if (dopen(p) < 0) {
		fill_rect(0, SCENE_Y, FB_PITCH, SCENE_H, 0);
		say("(missing picture)");
		for (i = 0; i < MW * MH / 8; i++)
			mask[i] = 0xFF;
		return;
	}
	for (i = 0; i < MW * MH / 8; i++)
		mask[i] = dbyte();
	for (y = 0; y < SCENE_H; y++) {
		i = 0;
		while (i < FB_PITCH) {
			c = dbyte();
			if (c < 0)
				break;
			if (c & 0x80) {
				n = c & 0x7F;
				for (k = 0; k < n && i < FB_PITCH; k++)
					lbuf[i++] = dbyte();
			} else {
				n = c;
				c = dbyte();
				for (k = 0; k < n && i < FB_PITCH; k++)
					lbuf[i++] = c;
			}
		}
		fbput(SCENE_Y + y, 0, lbuf, FB_PITCH);
	}
	close(dfd);
	for (i = 0; i < nobj; i++)
		if (o_loc[i] == room && o_spr[i] != 255)
			spr_draw(o_spr[i], o_x[i], SCENE_Y + o_y[i]);
	brick_shown = 0;
	brick_draw();
	need_redraw = 0;
}

int walkable(xb, y)
int xb, y;
{
	int cx, cy, i;

	/* feet: the 3 cells under Brick's boots */
	cy = (y - SCENE_Y) / 8;
	if (cy < 0 || cy >= MH)
		return 0;
	for (i = 1; i < BW * 8 - 1; i += 14) {
		cx = (xb * 8 + i) / 8;
		if (cx < 0 || cx >= MW)
			return 0;
		if (!(mask[cy * (MW / 8) + cx / 8] & (0x80 >> (cx & 7)) & 0xFF))
			return 0;
	}
	return 1;
}

/* ------------------------------------------------------------------ */
/* rule interpreter                                                    */

int cur_verb, cur_noun, cur_noun2;
int run_actions();

int obj_present(o)
int o;
{
	return o_loc[o] == room || o_loc[o] == L_CARRIED;
}

int rnd()
{
	static unsigned s = 4321;

	s = s * 25173 + 13849;
	return (int)((s >> 4) % 100);
}

int cond(op, a, b)
int op, a, b;
{
	switch (op) {
	case 1: return o_loc[a] == L_CARRIED;
	case 2: return o_loc[a] != L_CARRIED;
	case 3: return o_loc[a] == room;
	case 4: return o_loc[a] != room;
	case 5: return flags[a] != 0;
	case 6: return flags[a] == 0;
	case 7: return bx >= a && bx <= b;
	case 8: return rnd() < a;
	case 9: return obj_present(a);
	case 10: return ctr[a] == b;
	case 11: return ctr[a] > b;
	case 12: return (by - SCENE_Y) / 4 >= a && (by - SCENE_Y) / 4 <= b;
	case 13: return (o_flags[a] & 4) != 0;
	case 14: return (o_flags[a] & 4) == 0;
	case 15: return !obj_present(a);
	}
	return 0;
}

void walk_to();
void enter_room();

/* returns 1 to stop matching further rules */
int act(op, a, b)
int op, a, b;
{
	int i;

	switch (op) {
	case 1:
		saym((a << 8) | b);
		break;
	case 2:
		if (o_loc[a] == room && o_spr[a] != 255)
			need_redraw = 1;
		o_loc[a] = L_CARRIED;
		break;
	case 3:
		o_loc[a] = room;
		o_flags[a] &= ~4;
		if (o_spr[a] != 255)
			need_redraw = 1;
		break;
	case 4:
		if (o_loc[a] == room && o_spr[a] != 255)
			need_redraw = 1;
		o_loc[a] = L_NOWHERE;
		o_flags[a] &= ~4;
		break;
	case 5:
		if ((o_loc[a] == room || b == room) && o_spr[a] != 255)
			need_redraw = 1;
		o_loc[a] = b;
		break;
	case 6: flags[a] = 1; break;
	case 7: flags[a] = 0; break;
	case 8:
		room = a;
		need_redraw = 2;
		break;
	case 9:
		bx = a;
		by = SCENE_Y + b * 4;
		if (need_redraw == 0)
			need_redraw = 1;
		break;
	case 10:
		if (!scored[a]) {
			scored[a] = 1;
			score += b;
			status();
		}
		break;
	case 11:
		saym((a << 8) | b);
		dead = 1;
		return 1;
	case 12:
		saym((a << 8) | b);
		won = 1;
		return 1;
	case 13: need_redraw = 1; break;
	case 14: ctr[a] = b; break;
	case 15: if (ctr[a]) ctr[a]--; break;
	case 16: walk_to(a, SCENE_Y + b * 4); break;
	case 17:
		brick_erase();
		bdir = a;
		bframe = 0;
		brick_draw();
		break;
	case 18: o_flags[a] |= 4; break;
	case 19: o_flags[a] &= ~4; break;
	case 20: if (ctr[a] < 255) ctr[a]++; break;
	}
	i = 0;
	return i;
}

/* run the rules for (verb, noun, noun2); all = run every match
   (events) instead of stopping at the first. Returns 1 if any ran. */
int run_rules(verb, noun, noun2, all)
int verb, noun, noun2, all;
{
	int p, r, v, n, n2, nc, na, i, ok, any, pass;
	char *q;

	any = 0;
	for (pass = 0; pass < 2; pass++) {
		p = 0;
		while (p < nrules) {
			q = rules + p;
			r = q[0] & 0xFF;
			v = q[1] & 0xFF;
			n = q[2] & 0xFF;
			n2 = q[3] & 0xFF;
			nc = q[4] & 0xFF;
			na = q[5] & 0xFF;
			p += 6 + 3 * (nc + na);
			if (pass == 0 && r != room)
				continue;
			if (pass == 1 && r != 255)
				continue;
			if (v != verb)
				continue;
			if (n == N_NONE) {
				if (noun != 0)
					continue;
			} else if (n != N_ANY && n != noun)
				continue;
			if (n2 == N_NONE) {
				if (noun2 != 0)
					continue;
			} else if (n2 != N_ANY && n2 != noun2)
				continue;
			ok = 1;
			for (i = 0; i < nc && ok; i++)
				ok = cond(q[6 + 3 * i] & 0xFF, q[7 + 3 * i] & 0xFF,
				    q[8 + 3 * i] & 0xFF);
			if (!ok)
				continue;
			any = 1;
			q += 6 + 3 * nc;
			for (i = 0; i < na; i++)
				if (act(q[3 * i] & 0xFF, q[3 * i + 1] & 0xFF,
				    q[3 * i + 2] & 0xFF))
					break;
			if (dead || won)
				return 1;
			if (!all)
				return 1;
		}
	}
	return any;
}

void enter_room()
{
	draw_room();
	run_rules(V_ENTER, 0, 0, 1);
	if (need_redraw)
		draw_room();
}

void settle()
{
	int guard;

	guard = 0;
	while (need_redraw && !dead && !won && guard++ < 4) {
		if (need_redraw == 2) {
			need_redraw = 0;
			blank_line();
			enter_room();
		} else
			draw_room();
	}
}

/* ------------------------------------------------------------------ */
/* walking                                                             */

/* one step in direction d; returns 0 if blocked */
int step(d)
int d;
{
	int nx, ny, ev;

	nx = bx;
	ny = by;
	if (d == 2)
		nx--;
	else if (d == 3)
		nx++;
	else if (d == 0)
		ny += 6;
	else
		ny -= 6;
	ev = V_EXITD;
	if (d == 1)
		ev = V_EXITU;
	else if (d == 2)
		ev = V_EXITL;
	else if (d == 3)
		ev = V_EXITR;
	if (nx < 0 || nx > FB_PITCH - BW || ny >= SCENE_Y + SCENE_H ||
	    ny - BH < SCENE_Y - 40 || !walkable(nx, ny)) {
		/* blocked: an exit rule for this direction may fire (doors and
		   screen edges are exit rules with position conditions) */
		if (run_rules(ev, 0, 0, 0)) {
			settle();
			return 0;
		}
		brick_erase();
		bdir = d;
		bframe = 0;
		brick_draw();
		return 0;
	}
	brick_erase();
	bx = nx;
	by = ny;
	bdir = d;
	bframe ^= 1;
	brick_draw();
	return 1;
}

void walk_to(tx, ty)
int tx, ty;
{
	int guard, moved;

	if (need_redraw)
		settle();
	guard = 0;
	while ((bx != tx || by / 6 != ty / 6) && guard++ < 200) {
		moved = 0;
		if (bx < tx)
			moved = step(3);
		else if (bx > tx)
			moved = step(2);
		if (by + 5 < ty)
			moved |= step(0);
		else if (by - 5 > ty)
			moved |= step(1);
		if (!moved)
			break;
		if (dead || won || need_redraw)
			break;
	}
	brick_erase();
	bframe = 0;
	brick_draw();
}

/* ------------------------------------------------------------------ */
/* parser                                                              */

char inbuf[80];
int inlen;
char badword[16];

int lookup(w)
char *w;
{
	char k[13];
	int i;

	for (i = 0; i < 12 && w[i]; i++)
		k[i] = w[i];
	k[i] = 0;
	for (i = 0; i < nwords; i++)
		if (seq(wtext + i * 13, k))
			return wid[i] & 0xFF;
	return -1;
}

/* noise words are in the vocabulary with id 255 */
int parse(s)
char *s;
{
	char w[24];
	int n, id, slot;

	cur_verb = cur_noun = cur_noun2 = 0;
	slot = 0;
	while (*s) {
		while (*s == ' ' || *s == ',' || *s == '.' || *s == '?' || *s == '!')
			s++;
		if (!*s)
			break;
		n = 0;
		while (*s && *s != ' ' && *s != ',' && *s != '.' && *s != '?' && *s != '!') {
			if (n < 23) {
				w[n] = *s;
				if (w[n] >= 'A' && w[n] <= 'Z')
					w[n] += 32;
				n++;
			}
			s++;
		}
		w[n] = 0;
		id = lookup(w);
		if (id < 0) {
			scpy(badword, w);
			badword[15] = 0;
			return -1;
		}
		if (id == 255)
			continue;
		/* "pick up the can", "put down the medals": a direction
		   word after a verb other than WALK is a particle */
		if (slot == 1 && (id == W_UP || id == W_DOWN) &&
		    cur_verb != W_WALK && *s)
			continue;
		if (slot == 0)
			cur_verb = id;
		else if (slot == 1)
			cur_noun = id;
		else if (slot == 2)
			cur_noun2 = id;
		slot++;
	}
	return slot;
}

/* ------------------------------------------------------------------ */
/* keyboard                                                            */

#ifdef HOST
int dumpn = 0;

void dump_pbm(name)
char *name;
{
	FILE *f;

	f = fopen(name, "wb");
	if (!f)
		return;
	fprintf(f, "P4\n1024 800\n");
	fwrite(fbmem, 1, FB_PITCH * FB_H, f);
	fclose(f);
}

int getkey()
{
	int c;
	char line[80];
	int n;

	for (;;) {
		c = getchar();
		if (c == EOF) {
			printf("brick: end of input (score %d, dead %d, won %d)\n",
			    score, dead, won);
			exit(won ? 0 : 3);
		}
		if (c == '!') {
			n = 0;
			while ((c = getchar()) != EOF && c != '\n')
				if (n < 79)
					line[n++] = c;
			line[n] = 0;
			if (line[0] == 'd')
				dump_pbm(line + 5);
			else if (line[0] == 's')
				printf("brick: room %d x %d y %d score %d\n",
				    room, bx, by, score);
			continue;
		}
		if (c == '\n')
			return '\r';
		return c;
	}
}

void tty_raw() {}
void tty_restore() {}
#else
struct sgttyb tty_saved;

int getkey()
{
	char c;

	if (read(0, &c, 1) != 1)
		return 'q';
	return c & 0x7F;
}

void tty_raw()
{
	struct sgttyb sg;

	gtty(0, &tty_saved);
	gtty(0, &sg);
	sg.sg_flags |= RAW;
	sg.sg_flags &= ~ECHO;
	stty(0, &sg);
}

void tty_restore()
{
	stty(0, &tty_saved);
}
#endif

void show_input()
{
	char s[FB_PITCH + 1];
	int n;

	s[0] = '>';
	scpy(s + 1, inbuf);
	n = slen(s);
	s[n++] = '_';
	while (n < FB_PITCH)
		s[n++] = ' ';
	s[n] = 0;
	draw_text(0, INPUT_Y, s, 0);
}

/* read a command line; digits on an empty line walk Brick */
void read_line()
{
	int c, d;

	inlen = 0;
	inbuf[0] = 0;
	show_input();
	tsince = 0;
	for (;;) {
		c = getkey();
		d = -1;
		if (c == 27) {
			c = getkey();
			if (c == '[' || c == 'O')
				c = getkey();
			if (c == 'A') d = 1;
			if (c == 'B') d = 0;
			if (c == 'C') d = 3;
			if (c == 'D') d = 2;
			if (d < 0)
				continue;
		} else if (inlen == 0) {
			if (c == '8') d = 1;
			if (c == '2') d = 0;
			if (c == '4') d = 2;
			if (c == '6') d = 3;
		}
		if (d >= 0) {
			step(d);
			if (dead || won) {
				inbuf[0] = 0;
				return;
			}
			continue;
		}
		if (c == '\r' || c == '\n')
			break;
		if (c == 8 || c == 127) {
			if (inlen > 0)
				inbuf[--inlen] = 0;
		} else if (c >= 32 && c < 127 && inlen < 60) {
			inbuf[inlen++] = c;
			inbuf[inlen] = 0;
		}
		show_input();
	}
	draw_text(0, INPUT_Y, "                                                                                                                                ", 0);
}

/* ------------------------------------------------------------------ */
/* save / restore                                                      */

int save_game()
{
	char p[96];
	char b[NFLAGS + NCTR + NSCORE + 3 * MAXOBJ + 16];
	int fd, i, n;

	n = 0;
	for (i = 0; i < NFLAGS; i++) b[n++] = flags[i];
	for (i = 0; i < NCTR; i++) b[n++] = ctr[i];
	for (i = 0; i < NSCORE; i++) b[n++] = scored[i];
	for (i = 0; i < MAXOBJ; i++) {
		b[n++] = o_loc[i];
		b[n++] = o_flags[i];
	}
	b[n++] = room;
	b[n++] = bx;
	b[n++] = by >> 8;
	b[n++] = by;
	b[n++] = score >> 8;
	b[n++] = score;
	b[n++] = moves >> 8;
	b[n++] = moves;
	b[n++] = bdir;
	scpy(p, "brick.sav");
	fd = creat(p, 0644);
	if (fd < 0)
		return 0;
	write(fd, b, n);
	close(fd);
	return 1;
}

int restore_game()
{
	char b[NFLAGS + NCTR + NSCORE + 3 * MAXOBJ + 16];
	int fd, i, n;

	fd = open("brick.sav", 0);
	if (fd < 0)
		return 0;
	if (read(fd, b, NFLAGS + NCTR + NSCORE + 2 * MAXOBJ + 9) !=
	    NFLAGS + NCTR + NSCORE + 2 * MAXOBJ + 9) {
		close(fd);
		return 0;
	}
	close(fd);
	n = 0;
	for (i = 0; i < NFLAGS; i++) flags[i] = b[n++] & 0xFF;
	for (i = 0; i < NCTR; i++) ctr[i] = b[n++] & 0xFF;
	for (i = 0; i < NSCORE; i++) scored[i] = b[n++] & 0xFF;
	for (i = 0; i < MAXOBJ; i++) {
		o_loc[i] = b[n++] & 0xFF;
		o_flags[i] = b[n++] & 0xFF;
	}
	room = b[n++] & 0xFF;
	bx = b[n++] & 0xFF;
	by = (b[n] & 0xFF) << 8 | (b[n + 1] & 0xFF);
	n += 2;
	score = (b[n] & 0xFF) << 8 | (b[n + 1] & 0xFF);
	n += 2;
	moves = (b[n] & 0xFF) << 8 | (b[n + 1] & 0xFF);
	n += 2;
	bdir = b[n++];
	return 1;
}

void new_game()
{
	int i;

	for (i = 0; i < NFLAGS; i++) flags[i] = 0;
	for (i = 0; i < NCTR; i++) ctr[i] = 0;
	for (i = 0; i < NSCORE; i++) scored[i] = 0;
	for (i = 0; i < nobj; i++) {
		o_loc[i] = o_loc0[i];
		o_flags[i] = o_flags0[i];
	}
	room = start_room;
	bx = start_x;
	by = SCENE_Y + start_y;
	bdir = 0;
	bframe = 0;
	score = 0;
	moves = 0;
	dead = won = 0;
}

/* ------------------------------------------------------------------ */
/* built-in verbs                                                      */

int find_obj(noun, carried_only)
int noun, carried_only;
{
	int i;

	for (i = 0; i < nobj; i++) {
		if (o_noun[i] != noun)
			continue;
		if (o_loc[i] == L_CARRIED)
			return i;
	}
	if (carried_only)
		return -1;
	for (i = 0; i < nobj; i++)
		if (o_noun[i] == noun && o_loc[i] == room)
			return i;
	return -1;
}

void inventory()
{
	int i, any;
	char s[COLS + 2];

	any = 0;
	say("You are carrying:");
	for (i = 0; i < nobj; i++) {
		if (o_loc[i] != L_CARRIED)
			continue;
		s[0] = ' ';
		s[1] = ' ';
		scpy(s + 2, msg(o_name[i]));
		if (o_flags[i] & 4)
			scpy(s + slen(s), " (wearing)");
		put_line(s);
		any = 1;
	}
	if (!any)
		say("  Nothing but your natural charm.");
}

int builtin()
{
	int o;

	switch (cur_verb) {
	case W_LOOK:
	case W_EXAMINE:
		if (cur_noun == 0) {
			saym(r_desc[room]);
			return 1;
		}
		o = find_obj(cur_noun, 0);
		if (o >= 0) {
			saym(o_desc[o]);
			return 1;
		}
		say("You see nothing like that here. You do see your reflection in it, though, and it's magnificent.");
		return 1;
	case W_TAKE:
		o = find_obj(cur_noun, 0);
		if (o >= 0 && o_loc[o] == L_CARRIED) {
			say("You already have it. Possession is nine-tenths of the law, and you're ten-tenths of the captain.");
			return 1;
		}
		if (o < 0) {
			say("You don't see that here.");
			return 1;
		}
		if (!(o_flags[o] & 1)) {
			say("Even a man of your considerable upper-body strength can't take that.");
			return 1;
		}
		if (o_spr[o] != 255 && (bx + 2 < o_x[o] - 9 || bx + 2 > o_x[o] + 12)) {
			say("You're not close enough. Swagger over there first.");
			return 1;
		}
		act(2, o, 0);
		say("Taken. Smoothly.");
		return 1;
	case W_DROP:
		o = find_obj(cur_noun, 1);
		if (o < 0) {
			say("You aren't carrying that.");
			return 1;
		}
		act(3, o, 0);
		say("Dropped.");
		return 1;
	case W_WEAR:
		o = find_obj(cur_noun, 1);
		if (o < 0 || !(o_flags[o] & 2)) {
			say("That's not a look even you could pull off.");
			return 1;
		}
		if (o_flags[o] & 4) {
			say("You're already wearing it. Beautifully.");
			return 1;
		}
		o_flags[o] |= 4;
		say("You put it on and check your reflection in the nearest shiny surface. Devastating.");
		return 1;
	case W_REMOVE:
		o = find_obj(cur_noun, 1);
		if (o < 0 || !(o_flags[o] & 4)) {
			say("You aren't wearing that.");
			return 1;
		}
		o_flags[o] &= ~4;
		say("You take it off. The galaxy is a little less dazzling.");
		return 1;
	case W_INV:
		inventory();
		return 1;
	case W_SCORE:
		{
			char s[80];

			sprintf(s, "Your score is %d of %d, in %d moves.", score, maxscore, moves);
			say(s);
		}
		return 1;
	case W_HELP:
		say("Type commands like LOOK, LOOK AT MIRROR, TAKE CAN, TALK TO PRIM, GIVE MEDALS TO TAILOR.");
		say("Walk with the arrow keys, or 8 4 6 2 on an empty line (up, left, right, down), or type WALK LEFT.");
		say("Also: INVENTORY, SCORE, SAVE, RESTORE, RESTART, QUIT.");
		return 1;
	case W_SAVE:
		say(save_game() ? "Game saved. A wise precaution, Captain." : "Couldn't save the game.");
		return 1;
	case W_RESTORE:
		if (restore_game()) {
			say("Game restored.");
			status();
			need_redraw = 2;
		} else
			say("There is no saved game.");
		return 1;
	case W_RESTART:
		new_game();
		status();
		need_redraw = 2;
		return 1;
	case W_QUIT:
		quitting = 1;
		return 1;
	case W_WALK:
		{
			int d, i;

			d = -1;
			if (cur_noun == W_LEFT) d = 2;
			if (cur_noun == W_RIGHT) d = 3;
			if (cur_noun == W_UP) d = 1;
			if (cur_noun == W_DOWN) d = 0;
			if (d < 0) {
				say("Walk where? LEFT, RIGHT, UP or DOWN.");
				return 1;
			}
			for (i = 0; i < (d >= 2 ? 16 : 10); i++)
				if (!step(d) || need_redraw || dead || won)
					break;
		}
		return 1;
	}
	return 0;
}

/* ------------------------------------------------------------------ */
/* main loop                                                           */

void title_screen()
{
	fill_rect(0, 0, FB_PITCH, FB_H, 0);
	status();
	tcur = 0;
	panel_all();
}

/* after death: restore, restart or quit */
int after_death()
{
	int c;

	blank_line();
	say("** Well, that's the end of that. Type R to restore, S to start again, or Q to quit. **");
	for (;;) {
		c = getkey();
		if (c == 'r' || c == 'R') {
			if (restore_game()) {
				dead = 0;
				status();
				say("Game restored. Try to be less fatal this time.");
				need_redraw = 2;
				return 1;
			}
			say("There is no saved game. Type S or Q.");
		}
		if (c == 's' || c == 'S') {
			new_game();
			status();
			need_redraw = 2;
			return 1;
		}
		if (c == 'q' || c == 'Q')
			return 0;
	}
}

void play()
{
	int n;
	char s[80];

	new_game();
	title_screen();
	enter_room();
	while (!quitting) {
		read_line();
		if (dead || won) {
			/* walking killed or finished us */
		} else if (inbuf[0]) {
			blank_line();
			s[0] = '>';
			scpy(s + 1, inbuf);
			put_line(s);
			n = parse(inbuf);
			if (n < 0) {
				sprintf(s, "I don't know the word \"%s\".", badword);
				say(s);
			} else if (n > 0) {
				moves++;
				if (!run_rules(cur_verb, cur_noun, cur_noun2, 0) &&
				    !builtin())
					say("You can't do that. Not even with your rugged good looks.");
				if (!dead && !won && !quitting)
					run_rules(V_TURN, 0, 0, 1);
			}
		}
		settle();
		if (dead) {
			if (!after_death())
				break;
			settle();
		}
		if (won) {
			blank_line();
			sprintf(s, "Final score: %d of %d, in %d moves. Press any key.", score, maxscore, moves);
			say(s);
			getkey();
			break;
		}
	}
}

int main(argc, argv)
int argc;
char *argv[];
{
	char p[96];

	scpy(datadir, "");
	/* data: the directory named on the command line, else the
	   current directory, else the installed copy */
	if (argc <= 1) {
		dfd = open("brick.dat", 0);
		if (dfd < 0)
			scpy(datadir, "/usr/games/lib/brick/");
		else
			close(dfd);
	}
	if (argc > 1) {
		scpy(datadir, argv[1]);
		if (datadir[slen(datadir) - 1] != '/')
			scpy(datadir + slen(datadir), "/");
	}
	load_data();
	path(p, "brick.msg");
	mfd = open(p, 0);
	if (mfd < 0)
		fatal("cannot open brick.msg");
#ifndef HOST
	memfd = open("/dev/mem", 2);
	if (memfd < 0) {
		printf("brick: cannot open /dev/mem (run as root)\n");
		exit(1);
	}
#endif
	tty_raw();
	play();
	fill_rect(0, 0, FB_PITCH, FB_H, 0);
	tty_restore();
	printf("Brick Hammerstrom: score %d of %d in %d moves%s.\n", score,
	    maxscore, moves, won ? ", the galaxy is saved" : "");
	printf("Thanks for playing Brick Hammerstrom.\n");
	exit(0);
	return 0;
}
