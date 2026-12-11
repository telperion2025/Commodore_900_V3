/*
 * firebreak.c - FIREBREAK, a vertically scrolling run-and-gun for the
 * Commodore 900 hi-res screen under Coherent 0.7.3.
 *
 * Original game: Kestrel Okafor, a wildfire-drone pilot, crash-lands in
 * a burning forest reserve and fights north on foot through a rogue
 * logging consortium's machines to the relay tower, to call in the
 * water bombers.  Foam canisters smother fires and stun machines.
 *
 * Tech: K&R C for Coherent's own cc (compile with: cc -i firebreak.c).
 * The 1024x800 1bpp bitmap at physical 0x3E0000 is written through
 * /dev/mem.  The playfield is a 512x384 logical bitmap (24 KB, fits the
 * 64 KB data space) blitted pixel-doubled into screen rows 32..799 in
 * 2 KB chunks; rows 0..31 hold the status bar.  Keys come from the
 * console in RAW mode via a forked reader that appends them to a small
 * ring file, so the game loop never blocks on the keyboard.
 *
 * Build on a host for testing with: cc -DHOST -o fbhost firebreak.c
 * (the frame buffer is then a memory array dumped as PBM snapshots).
 */
#include <stdio.h>
#ifdef HOST
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <signal.h>
#include <time.h>
#define UW unsigned short
#else
#include <sgtty.h>
#define UW unsigned
int open();
int creat();
int read();
int write();
int close();
long lseek();
int fork();
int kill();
int wait();
int getpid();
int unlink();
long time();
void exit();
int atoi();
char *strcpy();
char *strcat();
int strlen();
int strcmp();
#endif

#include "art.h"

#define FB_BASE 0x3E0000L
#define PITCH   128
#define LW      64              /* logical playfield bytes per row */
#define LH      384             /* logical playfield rows */
#define PXW     512
#define PFTOP   32              /* first screen row of the playfield */
/* Coherent maps the hi-res bitmap into every process as segments 0x3A
   (screen rows 0-511) and 0x3B (rows 512-799), so the game writes the
   screen directly instead of copying through /dev/mem */
#ifdef HOST
#define FBROW(y) ((UW *)&hostfb[(long)(y) * PITCH])
#else
#define FBROW(y) ((UW *)((y) < 512 ? (char *)0x3A000000L + (y) * PITCH : \
			(char *)0x3B000000L + ((y) - 512) * PITCH))
#endif
#define CHROWS  32              /* logical rows per blit chunk */
#define CHBYTES (CHROWS * 2 * PITCH)

#define QPX(q)  ((((q) + 4096) >> 2) - 1024)    /* quarter px -> px */
#define TCOL(x) ((((x) + 512) >> 3) - 64)       /* px -> tile column */

/* tile flags */
#define F_SOLID 1
#define F_BLKB  2
#define F_FLAM  4
#define F_FIRE  8

/* game states */
#define G_TITLE 0
#define G_PLAY  1
#define G_OVER  2
#define G_CLEAR 3
#define G_WIN   4
#define G_QUIT  5

/* entity types */
#define E_NONE  0
#define E_CUT   1
#define E_TUR   2
#define E_HAUL  3
#define E_DRONE 4
#define E_RNG   5
#define E_CRATE 6
#define E_BOSS  7

#define NENT    24
#define NPB     12
#define NEB     32
#define NEXP    16
#define NFIRE   64
#define NSPAWN  48

/* ------------------------------------------------------------ state */
UW pfw[LW * LH / 2];            /* logical playfield (word aligned) */
#define pf ((char *)pfw)
UW cbw[CHBYTES / 2];            /* blit chunk: 2*CHROWS screen rows */
UW dblt[256];                   /* byte -> doubled word, memory order */
char dbhi[256], dblo[256];      /* byte -> doubled word, high and low */
UW dbx[256];                    /* byte -> doubled word, as a value */
UW ringw[64 * 32];              /* tile rows, indexed by world row & 63 */
#define ring ((char *)ringw)
char tflag[NTILE];
char tmap[NTILE];
int toff[NTILE];

int camy;                       /* world y (px) of the playfield top */
char rdirty[LH];                /* playfield rows to redraw this frame */
char rover[LH];                 /* rows with sprites or text this frame */
char rlo[LH], rhi[LH];          /* dirty 4-byte column groups (0-15) */
int fusing;                     /* blit clean tile rows straight from the map */
int nofuse;                     /* host check: render through pf only */
int alwaysfull;                 /* host check: redraw every row */
int nfull, npart, nrowd, ngrp;  /* frame statistics for the demo report */
char ranim[64];                 /* ring row holds animated tiles */
int fullr = 1;                  /* redraw everything this frame */
int lastcam = -1, lastanim = -1;
int markp;                      /* scene pass: 1 = only mark rows */
int spy[96], sph[96], nsp;      /* sprite rectangles this frame */
int spc0[96], spc1[96];
int lspy[96], lsph[96], nlsp;   /* ... and last frame */
int lspc0[96], lspc1[96];
int gentop;                     /* lowest world tile row not generated */
int nrows;                      /* tile rows in this stage */
int frame;
int gstate;
int stage;                      /* 0..2 */
int loopn;                      /* completed loops of all three stages */
int god;
int demo;                       /* autopilot frames left (benchmark) */
int demofr;
int hudd;                       /* status bar needs redraw */
int msgt;                       /* stage banner timer */
int bossup;
int clrt;

/* player (quarter-pixel, screen space, top-left of 16x16) */
int px, py, pdir, pmove, pface, pwalk;
int lives, foam, rescued, inv, dead, burst, pcool;
long score, hiscore;

struct ent {
	int e_ty, e_x, e_y, e_hp, e_t, e_st, e_a, e_b, e_fl;
} ents[NENT];

struct bul {
	int b_on, b_x, b_y, b_vx, b_vy;
} pbs[NPB], ebs[NEB];

struct expl {
	int x_on, x_x, x_y, x_t, x_k;
} exps[NEXP];

struct fire {
	int f_on, f_r, f_c, f_life;
} fires[NFIRE];

struct spw {
	int s_on, s_ty, s_x, s_y, s_a;
} spws[NSPAWN];

/* the foam canister in flight */
int gon, gx0, gy0, gx1, gy1, gt;

char hinam[5][4];
long hisco[5];

int dx8[8] = { 0, 1, 1, 1, 0, -1, -1, -1 };
int dy8[8] = { -1, -1, 0, 1, 1, 1, 0, -1 };
int v16x[16] = { 6, 6, 4, 2, 0, -2, -4, -6, -6, -6, -4, -2, 0, 2, 4, 6 };
int v16y[16] = { 0, 2, 4, 6, 6, 6, 4, 2, 0, -2, -4, -6, -6, -6, -4, -2 };

char *stmap[3] = {
	"SSGGTGWGFGTPGGDGWTGFGPGTGWGGTTGFGAAB",
	"SSGRGCDGWRGPCGDRGFGCWGRGDGPGRCWGGAAB",
	"SSKGKWLKFGPKDKWLKGFKPKLWKFKGKLKWGAAB"
};
char *stname[3] = { "FOREST EDGE", "RIVER CAMP", "RIDGE AND TOWER" };

/* ------------------------------------------------------------ random */
UW rs = 0x2545;

int rnd()
{
	rs ^= (rs << 7) & 0xFFFF;
	rs ^= rs >> 9;
	rs ^= (rs << 8) & 0xFFFF;
	rs &= 0xFFFF;
	return rs & 0x7FFF;
}

int rn(n)
int n;
{
	return rnd() % n;
}

int iabs(v)
int v;
{
	return v < 0 ? -v : v;
}

/* ---------------------------------------------------------- platform */
int kseen;
char kb[34];
#ifdef HOST
char hostfb[PITCH * 800];
int memfd;
int hkf[256], hkk[256], nhk, hki;
int hsnap[64], nhs;
int hmax = 2000;

int fbwrite(off, buf, n)
long off;
char *buf;
int n;
{
	memcpy(hostfb + (off - FB_BASE), buf, n);
	return 0;
}

int fbclear()
{
	memset(hostfb, 0, sizeof hostfb);
	return 0;
}

int pinit()
{
	return 0;
}

int pdone()
{
	return 0;
}

int getkey()
{
	if (hki < nhk && hkf[hki] <= demofr) {
		hki++;
		return hkk[hki - 1];
	}
	return -1;
}

int snap(name)
char *name;
{
	FILE *f;
	int i;

	f = fopen(name, "wb");
	fprintf(f, "P4\n1024 800\n");
	for (i = 0; i < PITCH * 800; i++)
		putc((~hostfb[i]) & 0xFF, f);
	fclose(f);
	return 0;
}

int hosttick()
{
	int i;
	char nm[32];

	if (getenv("FBDEBUG") && demofr % 500 == 0)
		fprintf(stderr, "fr=%d st=%d camy=%d px=%d py=%d boss=%d lives=%d\n",
			demofr, stage, camy, px / 4, py / 4, bossup, lives);

	for (i = 0; i < nhs; i++)
		if (hsnap[i] == demofr) {
			sprintf(nm, "snap%05d.pbm", demofr);
			snap(nm);
		}
	demofr++;
	if (demofr > hmax)
		gstate = G_QUIT;
	return 0;
}
#else
int memfd = -1;
int kfd = -1;
int kid = 0;
char kname[24];
struct sgttyb osg, nsg;

int fbwrite(off, buf, n)
long off;
char *buf;
int n;
{
	lseek(memfd, off, 0);
	write(memfd, buf, n);
	return 0;
}

int fbclear()
{
	int i;
	char *c;

	c = (char *)cbw;
	for (i = 0; i < 2048; i++)
		c[i] = 0;
	for (i = 0; i < 50; i++)
		fbwrite(FB_BASE + (long)i * 2048, c, 2048);
	return 0;
}

int pinit()
{
	int i, n, fd, pid;
	char c;

	memfd = open("/dev/mem", 2);
	if (memfd < 0) {
		printf("firebreak: cannot open /dev/mem (run as root)\n");
		exit(1);
	}
	pid = getpid();
	sprintf(kname, "/tmp/fbk%d", pid);
	fd = creat(kname, 0666);
	if (fd < 0) {
		printf("firebreak: cannot create %s\n", kname);
		exit(1);
	}
	for (i = 0; i < 34; i++)
		kb[i] = 0;
	write(fd, kb, 34);
	close(fd);
	kfd = open(kname, 0);
	gtty(0, &osg);
	gtty(0, &nsg);
	nsg.sg_flags = RAW;
	stty(0, &nsg);
	kid = fork();
	if (kid == 0) {
		/* the key reader: block on the console, append to the ring */
		fd = open(kname, 1);
		n = 0;
		for (;;) {
			if (read(0, &c, 1) != 1)
				exit(0);
			kb[2 + (n & 31)] = c;
			n = (n + 1) & 0x7FFF;
			kb[0] = n >> 8;
			kb[1] = n & 0xFF;
			lseek(fd, 0L, 0);
			write(fd, kb, 34);
		}
	}
	kseen = 0;
	return 0;
}

int pdone()
{
	int st;

	if (kid > 0) {
		kill(kid, 9);
		wait(&st);
	}
	stty(0, &osg);
	if (kfd >= 0)
		close(kfd);
	unlink(kname);
	fbclear();
	return 0;
}

int kpend, kpos;
char kq[32];

int getkey()
{
	int n;

	if (kpos < kpend)
		return kq[kpos++] & 0xFF;
	lseek(kfd, 0L, 0);
	if (read(kfd, kb, 34) != 34)
		return -1;
	n = ((kb[0] & 0xFF) << 8) | (kb[1] & 0xFF);
	kpend = kpos = 0;
	if (((n - kseen) & 0x7FFF) > 31)
		kseen = (n - 31) & 0x7FFF;
	while (kseen != n) {
		kq[kpend++] = kb[2 + (kseen & 31)];
		kseen = (kseen + 1) & 0x7FFF;
	}
	if (kpos < kpend)
		return kq[kpos++] & 0xFF;
	return -1;
}
#endif

/* ------------------------------------------------------------ drawing */
UW expand(b)
int b;
{
	UW w;
	int i;

	w = 0;
	for (i = 7; i >= 0; i--) {
		w <<= 2;
		if (b & (1 << i))
			w |= 3;
	}
	return w & 0xFFFF;
}

int mktabs()
{
	int i;
	UW w;

	for (i = 0; i < 256; i++) {
		w = expand(i);
#ifdef HOST
		w = ((w >> 8) | (w << 8)) & 0xFFFF;     /* store big-endian */
#endif
		dblt[i] = w;
		w = expand(i);
		dbx[i] = w;
		dbhi[i] = (w >> 8) & 0xFF;
		dblo[i] = w & 0xFF;
	}
	for (i = 0; i < NTILE; i++) {
		tflag[i] = 0;
		tmap[i] = i;
	}
	tflag[T_GRASS] = F_FLAM;
	tflag[T_BRUSH] = F_FLAM;
	tflag[T_TREETL] = tflag[T_TREETR] = F_SOLID | F_BLKB;
	tflag[T_TREEBL] = tflag[T_TREEBR] = F_SOLID | F_BLKB;
	tflag[T_ROCK] = F_SOLID | F_BLKB;
	tflag[T_WATER1] = tflag[T_WATER2] = F_SOLID;
	tflag[T_WALL] = F_SOLID | F_BLKB;
	tflag[T_FIRE1] = tflag[T_FIRE2] = F_FIRE;
	tflag[T_TENTTL] = tflag[T_TENTTR] = F_SOLID | F_BLKB;
	tflag[T_TENTBL] = tflag[T_TENTBR] = F_SOLID | F_BLKB;
	tflag[T_FENCE] = F_SOLID;
	tflag[T_CLIFF] = F_SOLID | F_BLKB;
	tflag[T_TOWER] = F_SOLID | F_BLKB;
	return 0;
}

/* parameters of the assembly inner loops (fbasm.s) */
char *dbsrc, *trsrc, *trdst, *trlut, *frsrc;
UW *dbdst, *frdst, *frlut;
char tlut[8 * 32];              /* tile id -> pixels, per tile line */
UW fwl[8 * 32];                 /* tile id -> doubled pixels, per line */
int tphase = -1;
int ncnt;                       /* 4-byte groups per asm call */
int dblit(), trow(), frow();     /* fbasm.s (C versions for HOST) */

#ifdef HOST
int dblit()
{
	register char *s;
	register UW *o1, *o2;
	int j;

	s = dbsrc;
	o1 = dbdst;
	o2 = o1 + 64;
	for (j = 0; j < ncnt * 4; j++)
		*o1++ = *o2++ = dblt[*s++ & 0xFF];
	return 0;
}

int frow()
{
	register char *s;
	register UW *o1, *o2;
	int j;

	s = frsrc;
	o1 = frdst;
	o2 = o1 + 64;
	for (j = 0; j < ncnt * 4; j++)
		*o1++ = *o2++ = frlut[*s++ & 0xFF];
	return 0;
}

int trow()
{
	int c;

	for (c = 0; c < ncnt * 4; c++)
		trdst[c] = trlut[trsrc[c] & 0xFF];
	return 0;
}
#endif

int markrows(y, h)
int y, h;
{
	register char *p;
	int e;

	e = y + h;
	if (y < 0)
		y = 0;
	if (e > LH)
		e = LH;
	for (; y < e; y++) {
		rdirty[y] = 1;
		rlo[y] = 0;
		rhi[y] = 15;
	}
	return 0;
}

/* rows y..y+h-1, byte columns c0..c1 only */
int markspan(y, h, c0, c1)
int y, h, c0, c1;
{
	int e;

	e = y + h;
	if (y < 0)
		y = 0;
	if (e > LH)
		e = LH;
	if (c0 < 0)
		c0 = 0;
	if (c1 > 63)
		c1 = 63;
	if (c0 > c1)
		return 0;
	c0 >>= 2;
	c1 >>= 2;
	for (; y < e; y++)
		if (!rdirty[y]) {
			rdirty[y] = 1;
			rlo[y] = c0;
			rhi[y] = c1;
		} else {
			if (rlo[y] > c0)
				rlo[y] = c0;
			if (rhi[y] < c1)
				rhi[y] = c1;
		}
	return 0;
}

/* blit the dirty playfield rows, pixel-doubled, into the frame buffer */
int nowrite;

/* rows that sprites or text cover this frame */
int markov(y, h, c0, c1)
int y, h, c0, c1;
{
	register char *p;
	int e;

	markspan(y, h, c0, c1);
	e = y + h;
	if (y < 0)
		y = 0;
	if (e > LH)
		e = LH;
	p = &rover[y];
	while (y++ < e)
		*p++ = 1;
	return 0;
}

/* draw the dirty playfield rows, pixel-doubled, straight into the
   frame buffer. While fusing, rows with no sprite or text on them go
   from the tile map to the screen and never touch the playfield. */
int blitpf()
{
	int r, wy, c;

	if (fullr)
		markrows(0, LH);
	for (r = 0; r < LH; r++) {
		if (!rdirty[r])
			continue;
		rdirty[r] = 0;
		nrowd++;
		c = rlo[r] * 4;
		ncnt = rhi[r] - rlo[r] + 1;
		ngrp += ncnt;
		if (fusing && !rover[r]) {
			wy = camy + r;
			frsrc = &ring[((wy >> 3) & 63) * 64 + c];
			frlut = &fwl[(wy & 7) * 32];
			frdst = FBROW(PFTOP + r * 2) + c;
			frow();
		} else {
			dbsrc = &pf[r * LW + c];
			dbdst = FBROW(PFTOP + r * 2) + c;
			dblit();
		}
	}
	fullr = 0;
	return 0;
}

int blitall()
{
	fullr = 1;
	blitpf();
	fullr = 1;
	return 0;
}

/* status bar line (0 or 1): 64 doubled 8x8 characters, 16 rows */
int hudline(ln, s)
int ln;
char *s;
{
	char *c, *g;
	int i, r, col, ch;
	UW w;

	c = (char *)cbw;
	for (i = 0; i < 2048; i++)
		c[i] = 0;
	for (col = 0; col < 64 && s[col]; col++) {
		ch = s[col] & 0x7F;
		if (ch < 32)
			ch = 32;
		g = &fontgfx[(ch - 32) * 8];
		for (r = 0; r < 8; r++) {
			w = dbx[g[r] & 0xFF];
			c[(2 * r) * PITCH + col * 2] = w >> 8;
			c[(2 * r) * PITCH + col * 2 + 1] = w & 0xFF;
			c[(2 * r + 1) * PITCH + col * 2] = w >> 8;
			c[(2 * r + 1) * PITCH + col * 2 + 1] = w & 0xFF;
		}
	}
	fbwrite(FB_BASE + (long)ln * 16 * PITCH, c, 2048);
	return 0;
}

int numstr(buf, v, w)
char *buf;
long v;
int w;
{
	int i;

	for (i = w - 1; i >= 0; i--) {
		buf[i] = '0' + (int)(v % 10);
		v /= 10;
	}
	buf[w] = 0;
	return 0;
}

int drawhud()
{
	char l[80], n[12];
	int i;

	strcpy(l, " FIREBREAK   SCORE ");
	numstr(n, score, 7);
	strcat(l, n);
	strcat(l, "   HI ");
	numstr(n, hiscore, 7);
	strcat(l, n);
	strcat(l, "   STAGE ");
	n[0] = '1' + stage;
	n[1] = 0;
	strcat(l, n);
	hudline(0, l);
	strcpy(l, " LIVES ");
	for (i = 0; i < 5; i++)
		n[i] = i < lives ? '*' : ' ';
	n[5] = 0;
	strcat(l, n);
	strcat(l, "   FOAM ");
	numstr(n, (long)foam, 2);
	strcat(l, n);
	strcat(l, "   RANGERS ");
	numstr(n, (long)rescued, 2);
	strcat(l, n);
	strcat(l, "   ");
	strcat(l, stname[stage]);
	hudline(1, l);
	hudd = 0;
	return 0;
}

int pfclear()
{
	register int i;
	register char *p;

	p = pf;
	for (i = 0; i < LW * LH; i++)
		*p++ = 0;
	return 0;
}

/* text into the playfield at byte column bx, logical row y, scale sc */
int pftext(bx, y, s, sc)
int bx, y, sc;
char *s;
{
	int i, r, b, xs, ys, ch, x0;
	char *g;

	for (i = 0; s[i]; i++) {
		ch = s[i] & 0x7F;
		if (ch < 32)
			ch = 32;
		g = &fontgfx[(ch - 32) * 8];
		x0 = (bx + i * sc) * 8;
		if (sc <= 2 && bx + i * sc >= 0 && bx + (i + 1) * sc <= LW) {
			/* fast paths: whole bytes */
			for (r = 0; r < 8; r++)
				for (ys = 0; ys < sc; ys++) {
					int yy, w;
					yy = y + r * sc + ys;
					if (yy < 0 || yy >= LH)
						continue;
					if (sc == 1)
						pf[yy * LW + bx + i] |= g[r];
					else {
						w = dbx[g[r] & 0xFF];
						pf[yy * LW + bx + i * 2] |= (w >> 8) & 0xFF;
						pf[yy * LW + bx + i * 2 + 1] |= w & 0xFF;
					}
				}
			continue;
		}
		for (r = 0; r < 8; r++)
			for (b = 0; b < 8; b++)
				if (g[r] & (0x80 >> b))
					for (ys = 0; ys < sc; ys++)
						for (xs = 0; xs < sc; xs++) {
							int xx, yy;
							xx = x0 + b * sc + xs;
							yy = y + r * sc + ys;
							if (xx >= 0 && xx < PXW && yy >= 0 && yy < LH)
								pf[yy * LW + (xx >> 3)] |= 0x80 >> (xx & 7);
						}
	}
	return 0;
}

/* text centred, with a cleared backing box */
int pfmsg(y, s, sc)
int y, sc;
char *s;
{
	int n, bx, r, c;

	if (markp) {
		markov(y - 3, 8 * sc + 5, 0, 63);
		return 0;
	}
	n = strlen(s);
	bx = (LW - n * sc) / 2;
	for (r = y - 3; r < y + 8 * sc + 2; r++)
		if (r >= 0 && r < LH)
			for (c = bx - 1; c < bx + n * sc + 1; c++)
				if (c >= 0 && c < LW)
					pf[r * LW + c] = 0;
	pftext(bx, y, s, sc);
	return 0;
}

/* masked sprite at logical (x, y) */
int drawspr(id, x, y)
int id, x, y;
{
	register UW *d;
	register char *row;
	int nw, h, sh, bx, r, c, col, yy;
	UW m, g;
	int m0, m1, m2, g0, g1, g2;

	nw = sprw[id];
	h = sprh[id];
	if (markp) {
		bx = TCOL(x);
		markov(y, h, bx, bx + 2 * nw);
		if (nsp < 96) {
			spy[nsp] = y;
			sph[nsp] = h;
			spc0[nsp] = bx;
			spc1[nsp++] = bx + 2 * nw;
		}
		return 0;
	}
	d = &sprd[sprofs[id]];
	sh = x & 7;
	bx = TCOL(x);
	for (r = 0; r < h; r++) {
		yy = y + r;
		if (yy < 0 || yy >= LH) {
			d += 2 * nw;
			continue;
		}
		row = &pf[yy * LW];
		for (c = 0; c < nw; c++) {
			m = d[0];
			g = d[1];
			d += 2;
			m0 = (m >> (8 + sh)) & 0xFF;
			m1 = (m >> sh) & 0xFF;
			m2 = (m << (8 - sh)) & 0xFF;
			g0 = (g >> (8 + sh)) & 0xFF;
			g1 = (g >> sh) & 0xFF;
			g2 = (g << (8 - sh)) & 0xFF;
			col = bx + c * 2;
			if (col >= 0 && col < LW)
				row[col] = (row[col] & ~m0) | g0;
			if (col + 1 >= 0 && col + 1 < LW)
				row[col + 1] = (row[col + 1] & ~m1) | g1;
			if (col + 2 >= 0 && col + 2 < LW)
				row[col + 2] = (row[col + 2] & ~m2) | g2;
		}
	}
	return 0;
}

/* render the visible tile rows into the playfield */
int drawtiles()
{
	int sy, wy, i, ln;

	i = ((frame >> 3) & 1) | ((frame >> 3) & 2);
	if (i != tphase) {
		tphase = i;
		tables();
	}
	for (sy = 0; sy < LH; sy++) {
		if (!rdirty[sy] || (fusing && !rover[sy]))
			continue;
		wy = camy + sy;
		i = rlo[sy] * 4;
		ncnt = rhi[sy] - rlo[sy] + 1;
		trsrc = &ring[((wy >> 3) & 63) * 64 + i];
		trdst = &pf[sy * LW + i];
		trlut = &tlut[(wy & 7) * 32];
		trow();
	}
	return 0;
}

/* tile line tables for the current animation phase */
int tables()
{
	int i, ln;

	i = (frame >> 3) & 1;
	tmap[T_FIRE1] = i ? T_FIRE2 : T_FIRE1;
	tmap[T_FIRE2] = i ? T_FIRE1 : T_FIRE2;
	i = (frame >> 4) & 1;
	tmap[T_WATER1] = i ? T_WATER2 : T_WATER1;
	tmap[T_WATER2] = i ? T_WATER1 : T_WATER2;
	for (ln = 0; ln < 8; ln++)
		for (i = 0; i < NTILE; i++)
			tlut[ln * 32 + i] = tilegfx[tmap[i] * 8 + ln];
	for (i = 0; i < 8 * 32; i++)
		fwl[i] = dblt[tlut[i] & 0xFF];
	return 0;
}

/* --------------------------------------------------------------- map */
int tget(wr, c)
int wr, c;
{
	if (c < 0 || c > 63 || wr < 0 || wr >= nrows)
		return T_CLIFF;
	return ring[(wr & 63) * 64 + c];
}

int tset(wr, c, t)
int wr, c, t;
{
	if (c >= 0 && c < 64 && wr >= 0 && wr < nrows) {
		ring[(wr & 63) * 64 + c] = t;
		if (t == T_FIRE1 || t == T_FIRE2 || t == T_WATER1 || t == T_WATER2)
			ranim[wr & 63] = 1;
		markrows(wr * 8 - camy, 8);
	}
	return 0;
}

/* tile flags under logical screen pixel (x, y) */
int tfat(x, y)
int x, y;
{
	int wy;

	wy = camy + y;
	if (wy < 0)
		return F_SOLID | F_BLKB;
	return tflag[tget(wy >> 3, TCOL(x))];
}

int addspawn(ty, wx, wy, a)
int ty, wx, wy, a;
{
	int i;

	for (i = 0; i < NSPAWN; i++)
		if (!spws[i].s_on) {
			spws[i].s_on = 1;
			spws[i].s_ty = ty;
			spws[i].s_x = wx;
			spws[i].s_y = wy;
			spws[i].s_a = a;
			return 0;
		}
	/* full: recycle a spawn that is already below the view */
	for (i = 0; i < NSPAWN; i++)
		if (spws[i].s_y > camy + LH + 64) {
			spws[i].s_on = 0;
			return addspawn(ty, wx, wy, a);
		}
	return 0;
}

int addfire(r, c)
int r, c;
{
	int i;

	for (i = 0; i < NFIRE; i++)
		if (!fires[i].f_on) {
			fires[i].f_on = 1;
			fires[i].f_r = r;
			fires[i].f_c = c;
			fires[i].f_life = 30 + rn(40);
			tset(r, c, T_FIRE1 + (c & 1));
			return 1;
		}
	return 0;
}

int tree(r, c)
int r, c;
{
	if (c < 0 || c > 62)
		return 0;
	tset(r, c, T_TREETL);
	tset(r, c + 1, T_TREETR);
	tset(r + 1, c, T_TREEBL);
	tset(r + 1, c + 1, T_TREEBR);
	return 0;
}

int tent(r, c)
int r, c;
{
	tset(r, c, T_TENTTL);
	tset(r, c + 1, T_TENTTR);
	tset(r + 1, c, T_TENTBL);
	tset(r + 1, c + 1, T_TENTBR);
	return 0;
}

/* scatter: n trees in rows r0..r0+6 avoiding a clear column band */
int trees(r0, n, gap)
int r0, n, gap;
{
	int i, c;

	for (i = 0; i < n; i++) {
		c = rn(31) * 2;
		if (c >= gap - 3 && c <= gap + 3)
			continue;
		tree(r0 + rn(3) * 2, c);
	}
	return 0;
}

/* generate block b (0 = top of stage) into the ring */
int genblock(b)
int b;
{
	int r0, r, c, i, k, nb, ty, gap, wy0, lvl;
	UW save;

	save = rs;
	rs = (stage * 977 + b * 131 + loopn * 71 + 7) & 0xFFFF;
	if (rs == 0)
		rs = 1;
	nb = strlen(stmap[stage]);
	ty = stmap[stage][nb - 1 - b];
	r0 = b * 8;
	wy0 = r0 * 8;
	for (r = r0; r < r0 + 8; r++)
		ranim[r & 63] = 0;
	lvl = stage + loopn * 2;
	/* base ground */
	for (r = r0; r < r0 + 8; r++)
		for (c = 0; c < 64; c++) {
			k = rn(16);
			if (stage == 2)
				i = k < 2 ? T_ROCK : (k < 4 ? T_BRUSH : T_GROUND);
			else if (stage == 1)
				i = k < 2 ? T_GRASS : (k < 3 ? T_BRUSH : T_GROUND);
			else
				i = k < 4 ? T_GRASS : (k < 5 ? T_BRUSH : T_GROUND);
			if (i == T_ROCK && (c < 4 || c > 59 || rn(3)))
				i = T_GROUND;
			ring[(r & 63) * 64 + c] = i;
		}
	gap = 8 + rn(48);
	switch (ty) {
	case 'S':
		for (r = r0; r < r0 + 8; r++)
			for (c = 0; c < 64; c++)
				if (c < 3 || c > 60)
					ring[(r & 63) * 64 + c] = T_TREETL + (r & 1) * 2 + (c & 1);
		break;
	case 'G':
		trees(r0, 6 + rn(4), gap);
		addspawn(E_CUT, rn(480) + 8, wy0 + rn(40), 0);
		if (rn(2))
			addspawn(E_CUT, rn(480) + 8, wy0 + rn(40), 0);
		break;
	case 'T':
		trees(r0, 22, gap);
		for (r = r0; r < r0 + 8; r++)
			for (c = gap - 3; c <= gap + 3; c++)
				tset(r, c, T_GROUND);
		addspawn(E_CUT, gap * 8 - 8, wy0 + 8, 0);
		addspawn(E_CUT, rn(480) + 8, wy0 + 40, 0);
		break;
	case 'W':
		for (c = 0; c < 64; c++)
			tset(r0 + 5, c, T_WALL);
		for (i = 0; i < 2 + rn(2); i++) {
			k = 4 + rn(54);
			tset(r0 + 5, k, T_GROUND);
			tset(r0 + 5, k + 1, T_GROUND);
			tset(r0 + 5, k + 2, T_GROUND);
		}
		addspawn(E_TUR, 64 + rn(380), wy0 + 8, 0);
		if (lvl > 0 || rn(2))
			addspawn(E_TUR, 64 + rn(380), wy0 + 16, 0);
		break;
	case 'F':
		for (r = r0 + 1; r < r0 + 7; r++)
			for (c = 6; c < 58; c++)
				if (rn(3))
					tset(r, c, T_BRUSH);
		for (i = 0; i < 6; i++)
			addfire(r0 + 1 + rn(6), 6 + rn(52));
		addspawn(E_DRONE, 128 + rn(256), wy0, 0);
		break;
	case 'P':
		k = 10 + rn(44);
		for (r = r0 + 1; r < r0 + 7; r++)
			for (c = k - 4; c <= k + 5; c++)
				tset(r, c, T_BRUSH);
		addfire(r0 + 1, k - 2);
		addfire(r0 + 6, k + 3);
		addfire(r0 + 3, k - 4);
		addspawn(E_RNG, k * 8 - 4, wy0 + 24, 0);
		addspawn(E_CRATE, (k > 32 ? k - 14 : k + 12) * 8, wy0 + 24, 0);
		addspawn(E_CUT, rn(480) + 8, wy0, 0);
		break;
	case 'D':
		for (c = 0; c < 64; c++) {
			tset(r0 + 2, c, T_ROAD);
			tset(r0 + 3, c, T_ROADC);
			tset(r0 + 4, c, T_ROADB);
		}
		trees(r0 + 5, 3, gap);
		addspawn(E_HAUL, rn(2), wy0 + 18, 0);
		break;
	case 'R':
		for (r = r0 + 2; r < r0 + 6; r++)
			for (c = 0; c < 64; c++)
				tset(r, c, (c & 1) ? T_WATER2 : T_WATER1);
		for (i = 0; i < 2; i++) {
			k = (i ? 34 : 6) + rn(22);
			for (r = r0 + 2; r < r0 + 6; r++)
				for (c = k; c < k + 3; c++)
					tset(r, c, T_BRIDGE);
		}
		addspawn(E_CUT, rn(480) + 8, wy0, 0);
		addspawn(E_TUR, 64 + rn(380), wy0 + 4, 0);
		break;
	case 'C':
		for (i = 0; i < 3; i++)
			tent(r0 + 1 + rn(4), 4 + i * 20 + rn(10));
		for (c = 0; c < 64; c++)
			if (c < gap - 2 || c > gap + 2)
				tset(r0 + 7, c, T_FENCE);
		addspawn(E_RNG, rn(400) + 40, wy0 + 40, 0);
		addspawn(E_CUT, rn(480) + 8, wy0 + 8, 0);
		addspawn(E_CUT, rn(480) + 8, wy0 + 16, 0);
		if (rn(2))
			addspawn(E_CRATE, rn(400) + 40, wy0 + 32, 0);
		break;
	case 'K':
		for (i = 0; i < 10; i++) {
			r = r0 + rn(8);
			c = rn(64);
			if (c < gap - 4 || c > gap + 4) {
				tset(r, c, T_ROCK);
				tset(r, c + 1, T_ROCK);
			}
		}
		if (rn(2))
			addspawn(E_TUR, 64 + rn(380), wy0 + 8, 0);
		else
			addspawn(E_DRONE, 128 + rn(256), wy0, 0);
		addspawn(E_CUT, rn(480) + 8, wy0 + 24, 0);
		break;
	case 'L':
		for (r = r0; r < r0 + 8; r++)
			for (c = 0; c < 64; c++)
				if (c < gap - 5 || c > gap + 5)
					if (r != r0 + 7 || c < 6 || c > 57)
						tset(r, c, T_CLIFF);
		addspawn(E_TUR, gap * 8 - 8, wy0 - 16, 0);
		break;
	case 'A':
		for (r = r0; r < r0 + 8; r++) {
			tset(r, 0, T_CLIFF);
			tset(r, 63, T_CLIFF);
			for (c = 1; c < 63; c++)
				if (rn(4) == 0)
					tset(r, c, T_ASH);
		}
		if (b & 1)
			addspawn(E_CRATE, 200 + rn(100), wy0 + 32, 0);
		break;
	case 'B':
		for (r = r0; r < r0 + 8; r++)
			for (c = 0; c < 64; c++)
				tset(r, c, (c < 2 || c > 61) ? T_CLIFF :
					(stage == 2 && r < r0 + 3 ? T_TOWER : T_PAD));
		addspawn(E_BOSS, 232, wy0 + 24, stage);
		break;
	}
	rs = save;
	return 0;
}

int genahead()
{
	while (gentop > 0 && gentop * 8 > camy - 64) {
		gentop -= 8;
		genblock(gentop / 8);
	}
	return 0;
}

/* ---------------------------------------------------------- entities */
int newent(ty, x, y)
int ty, x, y;
{
	int i;
	struct ent *e;

	for (i = 0; i < NENT; i++) {
		e = &ents[i];
		if (e->e_ty == E_NONE) {
			e->e_ty = ty;
			e->e_x = x;
			e->e_y = y;
			e->e_hp = 1;
			e->e_t = rn(60);
			e->e_st = 0;
			e->e_a = 0;
			e->e_b = 0;
			e->e_fl = 0;
			return i;
		}
	}
	return -1;
}

int boom(x, y, k)
int x, y, k;
{
	int i;

	for (i = 0; i < NEXP; i++)
		if (!exps[i].x_on) {
			exps[i].x_on = 1;
			exps[i].x_x = x;
			exps[i].x_y = y;
			exps[i].x_t = 0;
			exps[i].x_k = k;
			return 0;
		}
	return 0;
}

int efire(x, y, d)
int x, y, d;
{
	int i, sp;

	sp = 4 + (stage + loopn * 2 > 2 ? 1 : 0);
	for (i = 0; i < NEB; i++)
		if (!ebs[i].b_on) {
			ebs[i].b_on = 1;
			ebs[i].b_x = x;
			ebs[i].b_y = y;
			ebs[i].b_vx = v16x[d & 15] * sp / 4;
			ebs[i].b_vy = v16y[d & 15] * sp / 4;
			return 0;
		}
	return 0;
}

int aim16(dx, dy)
int dx, dy;
{
	int ax, ay, a;

	ax = iabs(dx);
	ay = iabs(dy);
	if (ay * 5 <= ax)
		a = 0;
	else if (ay * 3 <= ax * 2)
		a = 1;
	else if (ay * 2 <= ax * 3)
		a = 2;
	else if (ay <= ax * 5)
		a = 3;
	else
		a = 4;
	if (dx >= 0 && dy >= 0)
		return a;
	if (dx < 0 && dy >= 0)
		return 8 - a;
	if (dx < 0)
		return 8 + a;
	return (16 - a) & 15;
}

/* aim from quarter-px point (x, y) at the player's middle */
int aimp(x, y)
int x, y;
{
	return aim16((px + 32 - x) >> 2, (py + 32 - y) >> 2);
}

int ew(e)
struct ent *e;
{
	if (e->e_ty == E_HAUL)
		return 32;
	if (e->e_ty == E_BOSS)
		return 48;
	return 16;
}

int eh(e)
struct ent *e;
{
	if (e->e_ty == E_BOSS)
		return 32;
	return 16;
}

int killp()
{
	int i;

	if (inv || dead || god)
		return 0;
	dead = 90;
	boom(px, py, 0);
	boom(px - 24, py + 8, 0);
	boom(px + 24, py - 8, 0);
	for (i = 0; i < NEB; i++)
		ebs[i].b_on = 0;
	return 0;
}

/* foam lands: smother fires, stun or wreck machines */
int foamhit(x, y)
int x, y;
{
	int i, r, c, wr, cx, cy;
	struct ent *e;

	boom(x - 32, y - 32, 1);
	cx = TCOL(QPX(x));
	wr = (camy + QPX(y)) >> 3;
	for (r = wr - 2; r <= wr + 2; r++)
		for (c = cx - 2; c <= cx + 2; c++)
			if (tflag[tget(r, c)] & F_FIRE)
				tset(r, c, T_ASH);
	for (i = 0; i < NFIRE; i++)
		if (fires[i].f_on && !(tflag[tget(fires[i].f_r, fires[i].f_c)] & F_FIRE))
			fires[i].f_on = 0;
	for (i = 0; i < NENT; i++) {
		e = &ents[i];
		if (e->e_ty == E_NONE || e->e_ty == E_RNG || e->e_ty == E_CRATE)
			continue;
		cx = e->e_x + ew(e) * 2;
		cy = e->e_y + eh(e) * 2;
		if (iabs(cx - x) < (ew(e) * 2 + 80) && iabs(cy - y) < (eh(e) * 2 + 80)) {
			e->e_hp -= 4;
			e->e_fl = 6;
		}
	}
	for (i = 0; i < NEB; i++)
		if (iabs(ebs[i].b_x - x) < 96 && iabs(ebs[i].b_y - y) < 96)
			ebs[i].b_on = 0;
	return 0;
}

int edie(e)
struct ent *e;
{
	int pts;

	pts = 100;
	if (e->e_ty == E_TUR)
		pts = 300;
	if (e->e_ty == E_DRONE)
		pts = 250;
	if (e->e_ty == E_HAUL) {
		pts = 800;
		boom(e->e_x + 64, e->e_y, 0);
	}
	if (e->e_ty == E_BOSS) {
		pts = 10000;
		clrt = 150;
	}
	score += pts;
	hudd = 1;
	boom(e->e_x, e->e_y, 0);
	e->e_ty = E_NONE;
	return 0;
}

int boss(e)
struct ent *e;
{
	int k, i, x, y;

	k = e->e_a;
	x = e->e_x + 96;
	y = e->e_y + 112;
	e->e_t++;
	if (k == 0) {
		/* harvester: sweeps, sprays a fan, drops cutters */
		if (e->e_st == 0)
			e->e_st = 4;
		e->e_x += e->e_st;
		if (e->e_x < 64 || e->e_x > (PXW - 64) * 4)
			e->e_st = -e->e_st;
		if (e->e_t % 70 == 0)
			for (i = -2; i <= 2; i++)
				efire(x, y, 4 + i);
		if (e->e_t % 160 == 80)
			newent(E_CUT, e->e_x + 64, e->e_y + 128);
	} else if (k == 1) {
		/* dozer rig: charges down, backs off, aimed triples */
		if (e->e_st == 0 && e->e_t % 220 == 200)
			e->e_st = 1;
		if (e->e_st == 1) {
			e->e_y += 10;
			if (e->e_y > 260 * 4)
				e->e_st = 2;
		} else if (e->e_st == 2) {
			e->e_y -= 4;
			if (e->e_y <= e->e_b) {
				e->e_y = e->e_b;
				e->e_st = 0;
			}
		} else {
			e->e_x += (px > e->e_x + 64) ? 2 : -2;
			if (e->e_t % 45 == 0) {
				i = aimp(x, y);
				efire(x, y, i - 1);
				efire(x, y, i);
				efire(x, y, i + 1);
			}
		}
	} else {
		/* relay tower guard: rotating rings, launches drones */
		if (e->e_t % 40 == 0)
			for (i = 0; i < 16; i += 2)
				efire(x, y - 32, i + ((e->e_t / 40) & 1));
		if (e->e_t % 25 == 0)
			efire(x, y, aimp(x, y));
		if (e->e_t % 300 == 150)
			newent(E_DRONE, e->e_x, e->e_y + 64);
	}
	return 0;
}

int movent(e, dx, dy)
struct ent *e;
int dx, dy;
{
	int nx, ny, x, y, ok;

	ok = 1;
	nx = e->e_x + dx;
	x = QPX(nx);
	y = QPX(e->e_y);
	if (!((tfat(x + 3, y + 12) | tfat(x + 12, y + 12) | tfat(x + 3, y + 15) |
	    tfat(x + 12, y + 15)) & F_SOLID) && x > 0 && x < PXW - 16)
		e->e_x = nx;
	else
		ok = 0;
	ny = e->e_y + dy;
	x = QPX(e->e_x);
	y = QPX(ny);
	if (!((tfat(x + 3, y + 12) | tfat(x + 12, y + 12) | tfat(x + 3, y + 15) |
	    tfat(x + 12, y + 15)) & F_SOLID))
		e->e_y = ny;
	else
		ok = 0;
	return ok;
}

int upents()
{
	int i, d, x, y, lvl;
	struct ent *e;

	lvl = stage + loopn * 2;
	for (i = 0; i < NENT; i++) {
		e = &ents[i];
		if (e->e_ty == E_NONE)
			continue;
		if (e->e_fl)
			e->e_fl--;
		if (e->e_hp <= 0 && e->e_ty != E_RNG && e->e_ty != E_CRATE) {
			edie(e);
			continue;
		}
		if (e->e_y > (LH + 24) * 4 || e->e_x < -160 || e->e_x > (PXW + 40) * 4) {
			e->e_ty = E_NONE;
			continue;
		}
		x = QPX(e->e_x);
		y = QPX(e->e_y);
		switch (e->e_ty) {
		case E_CUT:
			e->e_t++;
			if (e->e_st > 0) {
				e->e_st--;
				d = e->e_b;
			} else
				d = aim16(px - e->e_x, py - e->e_y) >> 1;
			if (!movent(e, (v16x[d * 2] * (2 + (lvl > 1))) / 4,
			    (v16y[d * 2] * (2 + (lvl > 1))) / 4)) {
				e->e_st = 20 + rn(20);
				e->e_b = rn(8);
			}
			if (tfat(x + 8, y + 12) & F_FIRE)
				e->e_hp = 0;
			break;
		case E_TUR:
			e->e_t++;
			if (e->e_st == 0 && e->e_t > 100) {
				e->e_st = 1;
				e->e_t = 0;
			} else if (e->e_st == 1) {
				if (e->e_t % (40 - lvl * 5) == 10) {
					d = aimp(e->e_x + 32, e->e_y + 16);
					efire(e->e_x + 32, e->e_y + 16, d);
					efire(e->e_x + 32, e->e_y + 16, d - 2);
					efire(e->e_x + 32, e->e_y + 16, d + 2);
				}
				if (e->e_t > 90) {
					e->e_st = 0;
					e->e_t = 0;
				}
			}
			break;
		case E_HAUL:
			e->e_t++;
			if (e->e_st == 0) {
				e->e_st = e->e_a ? -5 : 5;
				e->e_hp = 8;
			}
			e->e_x += e->e_st;
			if (e->e_t % 90 == 45 && e->e_x > 64 && e->e_x < (PXW - 48) * 4)
				newent(E_CUT, e->e_x + 32, e->e_y + 64);
			break;
		case E_DRONE:
			e->e_t++;
			if (e->e_st == 0) {
				e->e_st = 1;
				e->e_a = e->e_x;
			}
			d = (e->e_t >> 2) & 15;
			e->e_x = e->e_a + v16x[d] * 40;
			e->e_y += (d < 8) ? 2 : -1;
			if (e->e_t % 50 == 25) {
				int wr, c;
				wr = (camy + y + 12) >> 3;
				c = TCOL(x + 8);
				if (tflag[tget(wr, c)] & F_FLAM)
					addfire(wr, c);
			}
			if (e->e_t % (110 - lvl * 15) == 0)
				efire(e->e_x + 32, e->e_y + 48, aimp(e->e_x + 32, e->e_y + 48));
			break;
		case E_RNG:
		case E_CRATE:
			if (!dead && iabs(e->e_x - px) < 48 && iabs(e->e_y - py) < 48) {
				if (e->e_ty == E_RNG) {
					rescued++;
					foam += 2;
					score += 1000;
				} else {
					foam += 3;
					score += 200;
				}
				if (foam > 99)
					foam = 99;
				hudd = 1;
				boom(e->e_x, e->e_y, 1);
				e->e_ty = E_NONE;
			}
			e->e_t++;
			break;
		case E_BOSS:
			bossup = 1;
			boss(e);
			break;
		}
		/* body contact */
		if (e->e_ty != E_NONE && e->e_ty != E_RNG && e->e_ty != E_CRATE &&
		    !(e->e_ty == E_TUR && e->e_st == 0) && !dead) {
			if (px + 48 > e->e_x + 8 && px + 16 < e->e_x + ew(e) * 4 - 8 &&
			    py + 56 > e->e_y + 8 && py + 12 < e->e_y + eh(e) * 4 - 8)
				killp();
		}
	}
	return 0;
}

/* activate spawns whose world position has scrolled into view */
int upspawn()
{
	int i, j;
	struct spw *s;

	for (i = 0; i < NSPAWN; i++) {
		s = &spws[i];
		if (!s->s_on)
			continue;
		if (s->s_y >= camy - 32) {
			s->s_on = 0;
			if (s->s_y > camy + LH)
				continue;
			if (s->s_ty == E_HAUL) {
				j = newent(E_HAUL, s->s_x ? (PXW - 8) * 4 : -120,
					(s->s_y - camy) * 4);
				if (j >= 0)
					ents[j].e_a = s->s_x;
				continue;
			}
			j = newent(s->s_ty, s->s_x * 4, (s->s_y - camy) * 4);
			if (j >= 0) {
				if (s->s_ty == E_TUR)
					ents[j].e_hp = 3 + stage;
				if (s->s_ty == E_BOSS) {
					ents[j].e_hp = 30 + stage * 15 + loopn * 15;
					ents[j].e_a = s->s_a;
					ents[j].e_b = (s->s_y - camy) * 4;
				}
			}
		}
	}
	return 0;
}

int upfire()
{
	int i, r, c, k;

	if (frame % 5 == 0) {
		k = rn(NFIRE);
		for (i = 0; i < NFIRE; i++, k = (k + 1) % NFIRE)
			if (fires[k].f_on)
				break;
		if (i < NFIRE) {
			r = fires[k].f_r;
			c = fires[k].f_c;
			if (!(tflag[tget(r, c)] & F_FIRE) || r > ((camy + LH) >> 3) + 1)
				fires[k].f_on = 0;
			else {
				i = rn(4);
				r += (i == 0) - (i == 1);
				c += (i == 2) - (i == 3);
				if ((tflag[tget(r, c)] & F_FLAM) && rn(3) == 0 &&
				    r >= (camy >> 3) - 1)
					addfire(r, c);
			}
		}
	}
	if (frame % 16 == 0)
		for (i = 0; i < NFIRE; i++)
			if (fires[i].f_on && --fires[i].f_life <= 0) {
				fires[i].f_on = 0;
				if (tflag[tget(fires[i].f_r, fires[i].f_c)] & F_FIRE)
					tset(fires[i].f_r, fires[i].f_c, T_ASH);
			}
	return 0;
}

int upbul()
{
	int i, j, x, y;
	struct bul *b;
	struct ent *e;

	for (i = 0; i < NPB; i++) {
		b = &pbs[i];
		if (!b->b_on)
			continue;
		b->b_x += b->b_vx;
		b->b_y += b->b_vy;
		x = QPX(b->b_x);
		y = QPX(b->b_y);
		if (x < 0 || x >= PXW || y < 0 || y >= LH || (tfat(x, y) & F_BLKB)) {
			b->b_on = 0;
			continue;
		}
		for (j = 0; j < NENT; j++) {
			e = &ents[j];
			if (e->e_ty == E_NONE || e->e_ty == E_RNG || e->e_ty == E_CRATE)
				continue;
			if (e->e_ty == E_TUR && e->e_st == 0)
				continue;
			if (b->b_x >= e->e_x && b->b_x < e->e_x + ew(e) * 4 &&
			    b->b_y >= e->e_y && b->b_y < e->e_y + eh(e) * 4) {
				e->e_hp--;
				e->e_fl = 3;
				b->b_on = 0;
				score += 10;
				hudd = 1;
				break;
			}
		}
	}
	for (i = 0; i < NEB; i++) {
		b = &ebs[i];
		if (!b->b_on)
			continue;
		b->b_x += b->b_vx;
		b->b_y += b->b_vy;
		x = QPX(b->b_x);
		y = QPX(b->b_y);
		if (x < 0 || x >= PXW || y < 0 || y >= LH || (tfat(x, y) & F_BLKB)) {
			b->b_on = 0;
			continue;
		}
		if (!dead && x >= QPX(px) + 4 && x < QPX(px) + 12 &&
		    y >= QPX(py) + 3 && y < QPX(py) + 15) {
			b->b_on = 0;
			killp();
		}
	}
	return 0;
}

int shoot()
{
	int i, vx, vy, d;

	d = pdir;
	vx = dx8[d] * 14;
	vy = dy8[d] * 14;
	if (dx8[d] && dy8[d]) {
		vx = dx8[d] * 10;
		vy = dy8[d] * 10;
	}
	for (i = 0; i < NPB; i++)
		if (!pbs[i].b_on) {
			pbs[i].b_on = 1;
			pbs[i].b_x = px + 30 + dx8[d] * 24;
			pbs[i].b_y = py + 30 + dy8[d] * 24;
			pbs[i].b_vx = vx;
			pbs[i].b_vy = vy;
			return 0;
		}
	return 0;
}

int lob()
{
	if (gon || foam <= 0 || dead)
		return 0;
	foam--;
	hudd = 1;
	gon = 1;
	gt = 0;
	gx0 = px + 32;
	gy0 = py + 32;
	gx1 = gx0 + dx8[pdir] * 220;
	gy1 = gy0 + dy8[pdir] * 220;
	if (dx8[pdir] && dy8[pdir]) {
		gx1 = gx0 + dx8[pdir] * 160;
		gy1 = gy0 + dy8[pdir] * 160;
	}
	return 0;
}

int upplayer()
{
	int nx, ny, x, y, sp, d;

	if (dead) {
		dead--;
		if (dead == 0) {
			lives--;
			hudd = 1;
			if (lives <= 0) {
				gstate = G_OVER;
				return 0;
			}
			inv = 120;
			pmove = 0;
			/* respawn on safe ground near the bottom middle */
			px = (PXW / 2 - 8) * 4;
			py = (LH - 40) * 4;
			for (d = 0; d < 40; d++) {
				x = QPX(px);
				y = QPX(py);
				if (!((tfat(x + 4, y + 8) | tfat(x + 11, y + 15)) &
				    (F_SOLID | F_FIRE)))
					break;
				px += (d & 1 ? -d : d) * 16;
				if (px < 32 || px > (PXW - 24) * 4)
					px = (PXW / 2 - 8) * 4;
			}
		}
		return 0;
	}
	if (inv)
		inv--;
	if (pmove) {
		d = pdir;
		sp = (dx8[d] && dy8[d]) ? 5 : 7;
		nx = px + dx8[d] * sp;
		ny = py + dy8[d] * sp;
		x = QPX(nx);
		y = QPX(py);
		if (x >= 0 && x <= PXW - 16 && !((tfat(x + 4, y + 9) |
		    tfat(x + 11, y + 9) | tfat(x + 4, y + 15) |
		    tfat(x + 11, y + 15)) & F_SOLID))
			px = nx;
		x = QPX(px);
		y = QPX(ny);
		if (y >= 0 && y <= LH - 16 && !((tfat(x + 4, y + 9) |
		    tfat(x + 11, y + 9) | tfat(x + 4, y + 15) |
		    tfat(x + 11, y + 15)) & F_SOLID))
			py = ny;
		pwalk++;
	}
	x = QPX(px);
	y = QPX(py);
	if (!inv && (tfat(x + 8, y + 12) & F_FIRE))
		killp();
	if (pcool)
		pcool--;
	if (burst > 0 && pcool == 0) {
		shoot();
		burst--;
		pcool = 4;
	}
	return 0;
}

/* scroll so the player stays in the upper part of the field */
int scroll()
{
	int d, i;

	if (camy <= 0 || dead)
		return 0;
	/* move in 8-pixel steps: frames between steps redraw only the
	   rows sprites touch, which is far cheaper than a full redraw */
	d = (160 * 4 - py) >> 2;
	if (d < 8 && !(bossup && (frame & 7) == 0))
		return 0;
	d = 8;
	if (d > camy)
		d = camy;
	camy -= d;
	d *= 4;
	py += d;
	for (i = 0; i < NENT; i++)
		if (ents[i].e_ty != E_NONE) {
			ents[i].e_y += d;
			if (ents[i].e_ty == E_BOSS)
				ents[i].e_b += d;
		}
	for (i = 0; i < NPB; i++)
		pbs[i].b_y += d;
	for (i = 0; i < NEB; i++)
		ebs[i].b_y += d;
	for (i = 0; i < NEXP; i++)
		exps[i].x_y += d;
	if (gon) {
		gy0 += d;
		gy1 += d;
	}
	genahead();
	return 0;
}

/* ambient pressure: cutters walk in from the top */
int trickle()
{
	int lvl;

	if (bossup || camy <= 0)
		return 0;
	lvl = stage + loopn * 2;
	if (frame % (200 - lvl * 30) == 0)
		newent(E_CUT, (16 + rn(PXW - 48)) * 4, -64);
	return 0;
}

int drawall()
{
	int i, id, x, y, h;
	struct ent *e;

	for (i = 0; i < NENT; i++) {
		e = &ents[i];
		if (e->e_ty == E_NONE)
			continue;
		if (e->e_fl & 1)
			continue;
		x = QPX(e->e_x);
		y = QPX(e->e_y);
		switch (e->e_ty) {
		case E_CUT:
			id = S_CUT0 + ((e->e_t >> 3) & 1);
			break;
		case E_TUR:
			id = e->e_st ? S_TURO : S_TURS;
			break;
		case E_HAUL:
			id = (e->e_st < 0 ? S_HAULL0 : S_HAULR0) + ((e->e_t >> 2) & 1);
			break;
		case E_DRONE:
			id = S_DRN0 + ((e->e_t >> 1) & 1);
			break;
		case E_RNG:
			id = S_RNG0 + ((e->e_t >> 4) & 1);
			break;
		case E_CRATE:
			id = S_CRATE;
			break;
		default:
			id = (e->e_a == 0 ? S_HARV0 : (e->e_a == 1 ? S_DOZ0 : S_TOW0)) +
				((e->e_t >> 3) & 1);
			break;
		}
		drawspr(id, x, y);
	}
	if (!dead && !(inv & 2))
		drawspr(pface * 2 + ((pwalk >> 3) & 1), QPX(px), QPX(py));
	if (gon) {
		x = gx0 + (gx1 - gx0) * gt / 24;
		y = gy0 + (gy1 - gy0) * gt / 24;
		h = (gt * (24 - gt)) / 6;
		drawspr(S_CAN, QPX(x) - 8, QPX(y) - 8 - h);
	}
	for (i = 0; i < NPB; i++)
		if (pbs[i].b_on)
			drawspr(S_PBUL, QPX(pbs[i].b_x) - 2, QPX(pbs[i].b_y) - 2);
	for (i = 0; i < NEB; i++)
		if (ebs[i].b_on)
			drawspr(S_EBUL, QPX(ebs[i].b_x) - 2, QPX(ebs[i].b_y) - 2);
	for (i = 0; i < NEXP; i++)
		if (exps[i].x_on) {
			if (exps[i].x_k)
				id = S_FOAM0 + (exps[i].x_t >= 6);
			else
				id = S_EXP0 + exps[i].x_t / 4;
			drawspr(id, QPX(exps[i].x_x), QPX(exps[i].x_y));
		}
	return 0;
}

int upexp()
{
	int i;

	for (i = 0; i < NEXP; i++)
		if (exps[i].x_on && ++exps[i].x_t >= 12)
			exps[i].x_on = 0;
	if (gon && ++gt >= 24) {
		gon = 0;
		foamhit(gx1, gy1);
	}
	return 0;
}

/* --------------------------------------------------------- high scores */
char *hifile = "/usr/games/firebreak.hi";

int hiload()
{
	int fd, i;

	for (i = 0; i < 5; i++) {
		strcpy(hinam[i], "KES");
		hisco[i] = (long)(5 - i) * 10000L;
	}
	fd = open(hifile, 0);
	if (fd >= 0) {
		read(fd, (char *)hinam, 20);
		read(fd, (char *)hisco, 5 * sizeof(long));
		close(fd);
	}
	for (i = 0; i < 5; i++)
		hinam[i][3] = 0;
	hiscore = hisco[0];
	return 0;
}

int hisave()
{
	int fd;

	fd = creat(hifile, 0666);
	if (fd >= 0) {
		write(fd, (char *)hinam, 20);
		write(fd, (char *)hisco, 5 * sizeof(long));
		close(fd);
	}
	return 0;
}

int waitkey()
{
	int k;

	for (;;) {
		k = getkey();
		if (k >= 0)
			return k;
#ifdef HOST
		hosttick();
		if (gstate == G_QUIT)
			return 27;
#endif
	}
}

int nament(rank)
int rank;
{
	char nm[4], l[40];
	int n, k;

	n = 0;
	nm[0] = nm[1] = nm[2] = '.';
	nm[3] = 0;
	for (;;) {
		pfmsg(150, "NEW HIGH SCORE!", 2);
		pfmsg(190, "TYPE YOUR INITIALS", 1);
		strcpy(l, "   ");
		l[0] = nm[0];
		l[1] = nm[1];
		l[2] = nm[2];
		pfmsg(210, l, 3);
		blitall();
		if (demo)
			k = 13;
		else
			k = waitkey();
		if (k == 13 || k == 10 || k == 27)
			break;
		if ((k == 8 || k == 127) && n > 0) {
			nm[--n] = '.';
			continue;
		}
		if (k >= 'a' && k <= 'z')
			k -= 32;
		if (((k >= 'A' && k <= 'Z') || (k >= '0' && k <= '9')) && n < 3)
			nm[n++] = k;
	}
	for (k = 4; k > rank; k--) {
		strcpy(hinam[k], hinam[k - 1]);
		hisco[k] = hisco[k - 1];
	}
	for (k = 0; k < 3; k++)
		hinam[rank][k] = nm[k] == '.' ? ' ' : nm[k];
	hinam[rank][3] = 0;
	hisco[rank] = score;
	hiscore = hisco[0];
	hisave();
	return 0;
}

/* ----------------------------------------------------------- screens */
int title()
{
	int i, k;
	char l[40], n[12];

	pfclear();
	for (i = 0; i < 8; i++) {
		drawspr(S_DRN0, 40 + i * 60, 6 + (i & 1) * 10);
	}
	pftext(5, 30, "FIREBREAK", 6);
	pfmsg(90, "A WILDFIRE RUN-AND-GUN FOR THE COMMODORE 900", 1);
	pfmsg(112, "KESTREL OKAFOR'S DRONE IS DOWN IN THE BURNING RESERVE.", 1);
	pfmsg(124, "FIGHT NORTH THROUGH THE LOGGING MACHINES TO THE RELAY", 1);
	pfmsg(136, "TOWER AND CALL IN THE WATER BOMBERS.", 1);
	pfmsg(160, "MOVE  Q W E / A S D / Z X C    (S STOPS)", 1);
	pfmsg(172, "FIRE  SPACE      FOAM  F OR RETURN", 1);
	pfmsg(184, "PAUSE P          QUIT  ESC", 1);
	pfmsg(206, "FOAM PUTS OUT FIRES AND WRECKS MACHINES. RESCUE RANGERS!", 1);
	pfmsg(232, "BEST FIREFIGHTERS", 1);
	for (i = 0; i < 5; i++) {
		strcpy(l, hinam[i]);
		strcat(l, "  ");
		numstr(n, hisco[i], 7);
		strcat(l, n);
		pfmsg(248 + i * 12, l, 1);
	}
	drawspr(P_DN0, 120, 300);
	drawspr(S_CUT0, 170, 296);
	drawspr(S_TURO, 330, 300);
	drawspr(S_RNG0, 380, 300);
	for (i = 0; i < 64; i++) {
		pf[(LH - 8) * LW + i] = 0;
		for (k = 0; k < 8; k++)
			pf[(LH - 24 + k) * LW + i] = tilegfx[(i & 3 ? T_FIRE1 : T_BRUSH) * 8 + k];
	}
	pfmsg(340, "PRESS SPACE TO START", 2);
	blitall();
	if (demo)
		return 0;
	for (;;) {
		k = waitkey();
		if (k == ' ')
			return 0;
		if (k == 27)
			return 1;
	}
}

int clrstage()
{
	int i;

	for (i = 0; i < NENT; i++)
		ents[i].e_ty = E_NONE;
	for (i = 0; i < NPB; i++)
		pbs[i].b_on = 0;
	for (i = 0; i < NEB; i++)
		ebs[i].b_on = 0;
	for (i = 0; i < NEXP; i++)
		exps[i].x_on = 0;
	for (i = 0; i < NFIRE; i++)
		fires[i].f_on = 0;
	for (i = 0; i < NSPAWN; i++)
		spws[i].s_on = 0;
	gon = 0;
	return 0;
}

int jump, stage0, benchb, bencht, benchw;

int stagein()
{
	clrstage();
	nrows = strlen(stmap[stage]) * 8;
	camy = nrows * 8 - LH;
	if (jump && camy > jump)
		camy = jump;
	gentop = nrows;
	genahead();
	px = (PXW / 2 - 8) * 4;
	py = (LH - 48) * 4;
	pdir = 0;
	pface = 0;
	pmove = 0;
	dead = 0;
	inv = 60;
	burst = 0;
	bossup = 0;
	clrt = 0;
	msgt = 150;
	hudd = 1;
	return 0;
}

int dokey(k)
int k;
{
	int d;

	d = -1;
	if (k >= 'A' && k <= 'Z')
		k += 32;
	switch (k) {
	case 'w': case '8': d = 0; break;
	case 'e': case '9': d = 1; break;
	case 'd': case '6': d = 2; break;
	case 'c': case '3': d = 3; break;
	case 'x': case '2': d = 4; break;
	case 'z': case '1': d = 5; break;
	case 'a': case '4': d = 6; break;
	case 'q': case '7': d = 7; break;
	case 's': case '5':
		pmove = 0;
		break;
	case ' ':
		if (burst < 3)
			burst += 3;
		break;
	case 'f': case 13: case 10: case '0':
		lob();
		break;
	case 'p':
		pfsync();
		pfmsg(180, "PAUSED - PRESS A KEY", 2);
		blitall();
		waitkey();
		break;
	case 27:
		gstate = G_TITLE;
		break;
	}
	if (d >= 0) {
		pdir = d;
		pmove = 1;
		if (d == 0)
			pface = 0;
		else if (d == 4)
			pface = 2;
		else
			pface = d < 4 ? 1 : 3;
	}
	return 0;
}

/* scripted pilot for the benchmark/demo run */
int apx, apy, apstuck;

int autop()
{
	int k;

	if (frame % 6 == 0)
		dokey(' ');
	if (frame % 300 == 150)
		dokey('f');
	if (iabs(px - apx) + iabs(py - apy) < 2)
		apstuck++;
	else
		apstuck = 0;
	apx = px;
	apy = py;
	if (apstuck > 6 || frame % 50 == 0) {
		k = rn(10);
		if (apstuck > 6)
			dokey(k < 5 ? 'a' : 'd');
		else
			dokey(k < 6 ? 'w' : (k < 8 ? 'q' : 'e'));
		apstuck = 0;
	} else if (bossup && py < 220 * 4) {
		dokey('x');
	} else if (bossup && frame % 30 == 0) {
		dokey(rn(2) ? 'q' : 'e');
	} else if (frame % 50 == 25 && bossup)
		dokey(rn(2) ? 'a' : 'd');
	else if (frame % 50 == 25)
		dokey('w');
	return 0;
}

int play()
{
	int k;
	char l[40];

	while (gstate == G_PLAY) {
		while ((k = getkey()) >= 0)
			dokey(k);
		if (gstate != G_PLAY)
			break;
		if (demo) {
			autop();
			if (--demo == 0) {
				gstate = G_QUIT;
				break;
			}
		}
		frame++;
		upplayer();
		scroll();
		upspawn();
		upents();
		upbul();
		upexp();
		upfire();
		trickle();
		render();
		if (msgt)
			msgt--;
		if (clrt) {
			if (clrt % 10 == 0)
				boom((40 + rn(400)) * 4, (20 + rn(120)) * 4, 0);
			if (--clrt == 0) {
				score += (long)rescued * 500L + (long)lives * 1000L;
				gstate = (stage == 2) ? G_WIN : G_CLEAR;
				hudd = 1;
			}
		}
		if (score > hiscore)
			hiscore = score;
		if (hudd)
			drawhud();
#ifdef HOST
		hosttick();
#endif
	}
	return 0;
}

/* banner text over the playfield (both scene passes) */
int banners()
{
	char l[40];

	if (msgt) {
			strcpy(l, "STAGE ");
			l[6] = '1' + stage;
			l[7] = 0;
			pfmsg(124, l, 2);
			pfmsg(160, stname[stage], 2);
		}
	if (clrt)
		pfmsg(180, "MACHINE WRECKED!", 2);
	return 0;
}

/* bring the whole playfield up to date (render() leaves rows with no
   sprites stale in pf), before text is drawn over a frozen frame */
int pfsync()
{
	markrows(0, LH);
	drawtiles();
	drawall();
	return 0;
}

/* one frame of the playfield: mark, redraw dirty rows, blit */
int render()
{
	int i, ph, r, r0, r1;

	nsp = 0;
	markp = 1;
	drawall();
	banners();
	markp = 0;
	if (camy != lastcam || alwaysfull)
		fullr = 1;
	if (fullr)
		markrows(0, LH);
	else {
		for (i = 0; i < nlsp; i++)
			markspan(lspy[i], lsph[i], lspc0[i], lspc1[i]);
		ph = ((frame >> 3) & 1) | ((frame >> 3) & 2);
		if (ph != lastanim) {
			r0 = camy >> 3;
			r1 = (camy + LH - 1) >> 3;
			for (r = r0; r <= r1; r++)
				if (ranim[r & 63])
					markrows(r * 8 - camy, 8);
		}
	}
	lastanim = ((frame >> 3) & 1) | ((frame >> 3) & 2);
	lastcam = camy;
	if (fullr)
		nfull++;
	else
		npart++;
	fusing = !nofuse;
	drawtiles();
	drawall();
	banners();
	blitpf();
	fusing = 0;
	for (i = 0; i < LH; i++)
		rover[i] = 0;
	for (i = 0; i < nsp; i++) {
		lspy[i] = spy[i];
		lsph[i] = sph[i];
		lspc0[i] = spc0[i];
		lspc1[i] = spc1[i];
	}
	nlsp = nsp;
	return 0;
}

int game()
{
	int i, rank;

	score = 0;
	lives = 3;
	foam = 5;
	rescued = 0;
	stage = stage0;
	loopn = 0;
	for (;;) {
		stagein();
		drawhud();
		gstate = G_PLAY;
		play();
		if (gstate == G_CLEAR) {
			pfsync();
			pfmsg(140, "STAGE CLEAR", 3);
			pfmsg(190, "RANGER BONUS AND LIFE BONUS ADDED", 1);
			blitall();
			drawhud();
			for (i = 0; i < 400 && !demo; i++)
				if (getkey() >= 0 && i > 60)
					break;
			stage++;
			continue;
		}
		if (gstate == G_WIN) {
			pfclear();
			pfmsg(100, "THE RELAY TOWER IS YOURS", 2);
			pfmsg(140, "KESTREL CALLS IT IN. THE WATER BOMBERS", 1);
			pfmsg(152, "ROAR OVER THE RIDGE AND THE RESERVE IS SAVED.", 1);
			pfmsg(180, "BUT THE FIRE SEASON IS NOT OVER...", 1);
			pfmsg(220, "PRESS SPACE", 2);
			blitall();
			drawhud();
			if (!demo)
				while (waitkey() != ' ')
					;
			stage = 0;
			loopn++;
			lives++;
			continue;
		}
		break;
	}
	if (gstate == G_OVER) {
		pfsync();
		pfmsg(150, "GAME OVER", 4);
		blitall();
		for (i = 0; i < 300 && !demo; i++)
			getkey();
	}
	for (rank = 0; rank < 5; rank++)
		if (score > hisco[rank])
			break;
	if (rank < 5 && gstate != G_QUIT) {
		pfclear();
		nament(rank);
	}
	return gstate == G_QUIT;
}

main(argc, argv)
int argc;
char *argv[];
{
	int i;
	long t;

	demo = 0;
#ifdef HOST
	for (i = 1; i < argc; i++) {
		if (strcmp(argv[i], "-k") == 0 && i + 2 < argc) {
			hkf[nhk] = atoi(argv[i + 1]);
			hkk[nhk] = argv[i + 2][0] == '_' ? ' ' :
				(argv[i + 2][0] == '^' ? 13 :
				(argv[i + 2][0] == '~' ? 27 : argv[i + 2][0]));
			nhk++;
			i += 2;
		} else if (strcmp(argv[i], "-p") == 0 && i + 1 < argc)
			hsnap[nhs++] = atoi(argv[++i]);
		else if (strcmp(argv[i], "-n") == 0 && i + 1 < argc)
			hmax = atoi(argv[++i]);
		else if (strcmp(argv[i], "-d") == 0 && i + 1 < argc)
			demo = atoi(argv[++i]);
		else if (strcmp(argv[i], "-G") == 0)
			god = 1;
		else if (strcmp(argv[i], "-j") == 0 && i + 1 < argc)
			jump = atoi(argv[++i]);
		else if (strcmp(argv[i], "-g") == 0 && i + 1 < argc)
			stage0 = atoi(argv[++i]);
	}
	nofuse = getenv("FBNOFUSE") != 0;
	alwaysfull = getenv("FBFULL") != 0;
	hifile = "firebreak.hi";
#else
	for (i = 1; i < argc; i++)
		if (argv[i][0] == '-' && i + 1 < argc) {
			if (argv[i][1] == 'd')
				demo = atoi(argv[i + 1]);
			else if (argv[i][1] == 'b')
				benchb = atoi(argv[i + 1]);
			else if (argv[i][1] == 't')
				bencht = atoi(argv[i + 1]);
			else if (argv[i][1] == 'c') {
				benchb = atoi(argv[i + 1]);
				nowrite = 1;
			} else if (argv[i][1] == 'w')
				benchw = atoi(argv[i + 1]);
			i++;
		}
#endif
	t = time((long *)0);
	rs = (UW)(t ^ (t >> 16)) & 0xFFFF;
	if (rs == 0)
		rs = 1;
	if (demo)
		rs = 0x1234;
	mktabs();
	if (benchb || bencht || benchw) {
		/* profiling: n blits, or n tile renders, then exit */
		memfd = open("/dev/mem", 2);
		stage = 0;
		stagein();
		for (i = 0; i < benchb; i++)
			blitall();
		for (i = 0; i < bencht; i++)
			drawtiles();
		for (i = 0; i < benchw * (LH / CHROWS); i++)
			fbwrite(FB_BASE + (long)PFTOP * PITCH, (char *)cbw, CHBYTES);
		printf("firebreak bench done\n");
		exit(0);
	}
	hiload();
	pinit();
	fbclear();
	if (demo) {
		i = demo;
		frame = 0;
		game();
		pdone();
		printf("firebreak demo frames=%d stage=%d score=%ld\n",
			i - demo, stage + 1, score);
		printf("frames full=%d partial=%d rows=%d bytes=%ld\n", nfull, npart,
			nrowd, (long)ngrp * 4);
#ifndef HOST
		/* code addresses, to name the profiler's PC buckets */
		printf("at spr=%lx all=%lx til=%lx mrk=%lx\n", (long)drawspr,
			(long)drawall, (long)drawtiles, (long)markrows);
		printf("at blt=%lx dbx=%lx ent=%lx bul=%lx\n", (long)blitpf,
			(long)expand, (long)upents, (long)upbul);
		printf("at aut=%lx ren=%lx ply=%lx spn=%lx\n", (long)autop,
			(long)render, (long)play, (long)upspawn);
		printf("at fir=%lx plr=%lx exp=%lx txt=%lx\n", (long)upfire,
			(long)upplayer, (long)upexp, (long)pftext);
		printf("at dbl=%lx tro=%lx fro=%lx key=%lx\n", (long)dblit,
			(long)trow, (long)frow, (long)getkey);
#endif
		exit(0);
	}
	for (;;) {
		gstate = G_TITLE;
		drawhud();
		if (title())
			break;
		frame = 0;
		game();
	}
	pdone();
	printf("Thanks for fighting the fire.\n");
	exit(0);
}
