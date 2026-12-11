/*
 * chess.c - a chess game for Coherent 0.7.3 on the Commodore 900.
 *
 * Original engine and front end written for the Commodore_900_V3
 * project (no code from other chess programs).  One source file serves
 * two builds:
 *
 *   Coherent:  cc chess.c         (Mark Williams K&R C, 16-bit int,
 *                                  64 KB small model)
 *   host:      cc -DHOST chess.c  (gcc; used by the test suite)
 *
 * Engine: 0x88 board, alpha-beta (PVS) inside iterative deepening,
 * quiescence search, check extension, null move, late-move
 * reductions, futility pruning, transposition table, killer and
 * history move ordering, tapered evaluation (material, piece-square
 * terms, pawn structure, passed pawns, mobility, rooks on open files,
 * king shelter, endgame mop-up) and a small opening book.
 *
 * Screen: the 1024x800 hi-res bitmap at physical 0x3E0000 written
 * through /dev/mem (128 bytes per scanline, MSB = leftmost pixel,
 * 1 bits are lit).  Keyboard: the console tty in raw mode.
 *
 * House rules for this file (Coherent cc): K&R only - no prototypes,
 * no const, no // comments, no struct assignment, no string
 * concatenation, no #if defined(); int is 16 bits, so anything that
 * can pass 32767 is long, and hash keys only ever use their low 32
 * bits so the 16-bit and host builds search identically.
 */
#include <stdio.h>
#ifdef HOST
#include <stdlib.h>
#include <string.h>
#include <time.h>
#else
#include <sgtty.h>
#include <sys/types.h>
#include <sys/stat.h>
#endif
#include "chessart.h"

#ifndef HOST
int open();
int read();
int write();
int close();
long lseek();
void exit();
int atoi();
long time();
#endif

/* ------------------------------------------------------------------ */
/* Board representation                                                */

#define EMPTY   0
#define PAWN    1
#define KNIGHT  2
#define BISHOP  3
#define ROOK    4
#define QUEEN   5
#define KING    6
#define WHITE   0
#define BLACK   1
#define BLK     8

#define COLOR(p)    ((p) >> 3)
#define TYPE(p)     ((p) & 7)
#define SQ64(s)     (((s) + ((s) & 7)) >> 1)
#define FILEOF(s)   ((s) & 7)
#define RANKOF(s)   ((s) >> 4)
#define OFFB(s)     ((s) & 0x88)
#define ZI(p)       (COLOR(p) * 6 + TYPE(p) - 1)

/* moves: from | to << 7 | promo << 14 (promo 0=Q 1=R 2=B 3=N) */
#define MFROM(m)    ((int)((m) & 127))
#define MTO(m)      ((int)(((m) >> 7) & 127))
#define MPRO(m)     ((int)(((m) >> 14) & 3))
#define MKMOVE(f, t, pr) ((unsigned)(f) | ((unsigned)(t) << 7) | ((unsigned)(pr) << 14))
#define PROPIECE(m) (QUEEN - MPRO(m))

#define INF     32000
#define MATE    30000
#define MATEIN  29000
#define MAXPLY  48
#define MAXM    1600
#define MAXHIST 300
#define TTSIZE  512

#define TT_EXACT 1
#define TT_LOWER 2
#define TT_UPPER 3

int board[128];
int side;               /* side to move */
int castle;             /* 1 WK, 2 WQ, 4 BK, 8 BQ */
int ep;                 /* en-passant target square or -1 */
int fifty;
int ksq[2];
long hkey;
int hply;

unsigned h_move[MAXHIST];
int h_capt[MAXHIST];    /* captured piece; | 32 = en passant */
int h_piece[MAXHIST];   /* the piece that moved */
int h_castle[MAXHIST];
int h_ep[MAXHIST];
int h_fifty[MAXHIST];
long h_key[MAXHIST];

long zob[12][64];
long zcas[16];
long zep[8];
long zside;

int cmask[128];
int aligned[240];       /* [k - f + 119]: k and f share a line */
int lhint = -1;         /* 0: side to move is known not to be in check */

unsigned mlist[MAXM];
int mscore[MAXM];
int first[MAXPLY + 2];

unsigned tt_lock[TTSIZE];
unsigned tt_move[TTSIZE];
int tt_score[TTSIZE];
char tt_depth[TTSIZE];
char tt_flag[TTSIZE];

unsigned killer[MAXPLY][2];
int hist[12][64];

int kdir[8] = { 1, -1, 16, -16, 17, 15, -17, -15 };
int ndir[8] = { 33, 31, 18, 14, -33, -31, -18, -14 };

long nodes;
long maxnodes;
long t_start;
long t_limit;
int stopped;
unsigned rootbest;
unsigned prevbest;

int start_from_initial;     /* book only applies to normal games */
int pondering;              /* searching on the opponent's time */
int key_waiting();

void rebuild();

/* ------------------------------------------------------------------ */
/* Portable 16-bit random numbers                                      */

unsigned rs = 12345;

int rnd16()
{
	rs = (rs * 25173 + 13849) & 0xFFFF;
	return (int)((rs >> 1) & 0x7FFF);
}

long rnd32()
{
	long a, b, c;

	a = (long)(rnd16() >> 3);   /* 12 bits */
	b = (long)(rnd16() >> 3);
	c = (long)(rnd16() >> 7);   /* 8 bits */
	return (a << 20) ^ (b << 8) ^ c;
}

/* ------------------------------------------------------------------ */
/* Setup                                                               */

void init_tables()
{
	int i, j;

	rs = 12345;
	for (i = 0; i < 12; i++)
		for (j = 0; j < 64; j++)
			zob[i][j] = rnd32();
	for (i = 0; i < 16; i++)
		zcas[i] = rnd32();
	for (i = 0; i < 8; i++)
		zep[i] = rnd32();
	zside = rnd32();
	for (i = 0; i < 128; i++)
		cmask[i] = 15;
	cmask[0x04] = 15 & ~3;
	cmask[0x00] = 15 & ~2;
	cmask[0x07] = 15 & ~1;
	cmask[0x74] = 15 & ~12;
	cmask[0x70] = 15 & ~8;
	cmask[0x77] = 15 & ~4;
	for (i = 0; i < 240; i++)
		aligned[i] = 0;
	for (i = 0; i < 8; i++)
		for (j = 1; j < 8; j++)
			aligned[kdir[i] * j + 119] = 1;
}

long zkey_calc()
{
	long k;
	int s, p;

	k = 0L;
	for (s = 0; s < 128; s++) {
		if (OFFB(s))
			continue;
		p = board[s];
		if (p)
			k ^= zob[ZI(p)][SQ64(s)];
	}
	k ^= zcas[castle];
	if (ep >= 0)
		k ^= zep[FILEOF(ep)];
	if (side == BLACK)
		k ^= zside;
	return k;
}

int pchar_to_piece(c)
int c;
{
	int col;

	col = WHITE;
	if (c >= 'a' && c <= 'z') {
		col = BLACK;
		c = c - 'a' + 'A';
	}
	switch (c) {
	case 'P': return PAWN | (col ? BLK : 0);
	case 'N': return KNIGHT | (col ? BLK : 0);
	case 'B': return BISHOP | (col ? BLK : 0);
	case 'R': return ROOK | (col ? BLK : 0);
	case 'Q': return QUEEN | (col ? BLK : 0);
	case 'K': return KING | (col ? BLK : 0);
	}
	return -1;
}

/* returns 1 on success */
int set_fen(f)
char *f;
{
	int r, fl, s, p;

	for (s = 0; s < 128; s++)
		board[s] = EMPTY;
	r = 7;
	fl = 0;
	while (*f && *f != ' ') {
		if (*f == '/') {
			r--;
			fl = 0;
		} else if (*f >= '1' && *f <= '8') {
			fl += *f - '0';
		} else {
			p = pchar_to_piece(*f);
			if (p < 0 || r < 0 || fl > 7)
				return 0;
			s = r * 16 + fl;
			board[s] = p;
			if (TYPE(p) == KING)
				ksq[COLOR(p)] = s;
			fl++;
		}
		f++;
	}
	while (*f == ' ')
		f++;
	side = (*f == 'b') ? BLACK : WHITE;
	if (*f)
		f++;
	while (*f == ' ')
		f++;
	castle = 0;
	while (*f && *f != ' ') {
		if (*f == 'K') castle |= 1;
		if (*f == 'Q') castle |= 2;
		if (*f == 'k') castle |= 4;
		if (*f == 'q') castle |= 8;
		f++;
	}
	while (*f == ' ')
		f++;
	ep = -1;
	if (*f >= 'a' && *f <= 'h' && f[1] >= '1' && f[1] <= '8') {
		ep = (f[1] - '1') * 16 + (f[0] - 'a');
		f += 2;
	} else if (*f) {
		f++;
	}
	while (*f == ' ')
		f++;
	fifty = 0;
	while (*f >= '0' && *f <= '9') {
		fifty = fifty * 10 + (*f - '0');
		f++;
	}
	hply = 0;
	hkey = zkey_calc();
	rebuild();
	start_from_initial = 0;
	return 1;
}

char *initial_fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";

char *test_fens[6] = {
	"rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
	"r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
	"8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1",
	"r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1",
	"rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8",
	"r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4"
};

void new_game()
{
	int i, j;

	set_fen(initial_fen);
	start_from_initial = 1;
	for (i = 0; i < TTSIZE; i++) {
		tt_lock[i] = 0;
		tt_move[i] = 0;
		tt_depth[i] = 0;
		tt_flag[i] = 0;
	}
	for (i = 0; i < 12; i++)
		for (j = 0; j < 64; j++)
			hist[i][j] = 0;
}

/* ------------------------------------------------------------------ */
/* Piece lists and incrementally kept material + piece-square score     */

int val_mg[7] = { 0, 90, 310, 330, 480, 950, 0 };
int val_eg[7] = { 0, 110, 300, 320, 530, 980, 0 };
int phase_w[7] = { 0, 0, 1, 1, 2, 4, 0 };
int pass_mg[8] = { 0, 2, 5, 10, 18, 30, 50, 0 };
int pass_eg[8] = { 0, 8, 14, 24, 40, 65, 100, 0 };

int ph32[25];           /* game phase 0..24 -> 0..32 */
int pst_mg[7][64];
int pst_eg[7][64];

int plist[2][16];       /* squares of each side's pieces */
int pnum[2];
int pindex[128];        /* square -> index in its side's list */
int smg[2], seg[2];     /* material + PST, middlegame / endgame */
int sph;                /* game phase: 0 (bare) .. 24 (all pieces) */
int h_sc[MAXHIST][5];
long pkey;              /* hash of the pawns alone */
long h_pkey[MAXHIST];

void pl_add(s)
int s;
{
	int c;

	c = COLOR(board[s]);
	pindex[s] = pnum[c];
	plist[c][pnum[c]++] = s;
}

void pl_del(s, c)
int s, c;
{
	int i, last;

	i = pindex[s];
	last = plist[c][--pnum[c]];
	plist[c][i] = last;
	pindex[last] = i;
}

void pl_move(f, t, c)
int f, t, c;
{
	int i;

	i = pindex[f];
	plist[c][i] = t;
	pindex[t] = i;
}

void sc_add(p, s)
int p, s;
{
	int t, c, sq;

	t = TYPE(p);
	c = COLOR(p);
	sq = SQ64(s);
	if (c)
		sq ^= 56;
	smg[c] += val_mg[t] + pst_mg[t][sq];
	seg[c] += val_eg[t] + pst_eg[t][sq];
	sph += phase_w[t];
}

void sc_sub(p, s)
int p, s;
{
	int t, c, sq;

	t = TYPE(p);
	c = COLOR(p);
	sq = SQ64(s);
	if (c)
		sq ^= 56;
	smg[c] -= val_mg[t] + pst_mg[t][sq];
	seg[c] -= val_eg[t] + pst_eg[t][sq];
	sph -= phase_w[t];
}

/* rebuild lists and scores from the board */
void rebuild()
{
	int s;

	pnum[0] = 0;
	pnum[1] = 0;
	smg[0] = smg[1] = 0;
	seg[0] = seg[1] = 0;
	sph = 0;
	for (s = 0; s < 120; s++) {
		if (OFFB(s)) {
			s += 7;
			continue;
		}
		if (board[s]) {
			pl_add(s);
			sc_add(board[s], s);
		}
	}
	pkey = 0L;
	for (s = 0; s < 120; s++) {
		if (OFFB(s)) {
			s += 7;
			continue;
		}
		if (TYPE(board[s]) == PAWN)
			pkey ^= zob[ZI(board[s])][SQ64(s)];
	}
}

void save_sc()
{
	h_sc[hply][0] = smg[0];
	h_sc[hply][1] = smg[1];
	h_sc[hply][2] = seg[0];
	h_sc[hply][3] = seg[1];
	h_sc[hply][4] = sph;
	h_pkey[hply] = pkey;
}

/* ------------------------------------------------------------------ */
/* Attacks                                                             */

/* is square s attacked by color c? */
int attacked(s, c)
register int s;
int c;
{
	register int t, p;
	int i, d;

	/* pawns */
	if (c == WHITE) {
		t = s - 15;
		if (!OFFB(t) && board[t] == PAWN) return 1;
		t = s - 17;
		if (!OFFB(t) && board[t] == PAWN) return 1;
	} else {
		t = s + 15;
		if (!OFFB(t) && board[t] == (PAWN | BLK)) return 1;
		t = s + 17;
		if (!OFFB(t) && board[t] == (PAWN | BLK)) return 1;
	}
	for (i = 0; i < 8; i++) {
		t = s + ndir[i];
		if (!OFFB(t)) {
			p = board[t];
			if (p && TYPE(p) == KNIGHT && COLOR(p) == c)
				return 1;
		}
	}
	for (i = 0; i < 8; i++) {
		d = kdir[i];
		t = s + d;
		if (OFFB(t))
			continue;
		p = board[t];
		if (p) {
			if (COLOR(p) == c && TYPE(p) == KING)
				return 1;
		}
		while (!p) {
			t += d;
			if (OFFB(t))
				break;
			p = board[t];
		}
		if (OFFB(t) || !p || COLOR(p) != c)
			continue;
		p = TYPE(p);
		if (p == QUEEN)
			return 1;
		if (i < 4) {
			if (p == ROOK)
				return 1;
		} else {
			if (p == BISHOP)
				return 1;
		}
	}
	return 0;
}

int in_check(c)
int c;
{
	return attacked(ksq[c], c ^ 1);
}

#ifdef CHECKPL
void checkpl(where, m)
char *where; unsigned m;
{
	int c, j, n, s;
	for (c = 0; c < 2; c++) for (j = 0; j < pnum[c]; j++) {
		s = plist[c][j];
		if (!board[s] || COLOR(board[s]) != c || pindex[s] != j) { printf("PL BAD %s move %x c%d j%d s%x hply %d board %d pindex %d ep %d hmove-1 %x\n", where, m, c, j, s, hply, board[s], pindex[s], h_ep[hply-1], h_move[hply-2]); exit(1); }
	}
	n = 0;
	for (s = 0; s < 120; s++) if (!OFFB(s) && board[s]) n++;
	if (n != pnum[0] + pnum[1]) { printf("PL COUNT %s move %x\n", where, m); exit(1); }
}
#define CHK(w, m) checkpl(w, m)
#else
#define CHK(w, m)
#endif

/* ------------------------------------------------------------------ */
/* Move generation                                                     */

int mcnt;

void add_move(f, t, pr)
int f, t, pr;
{
	if (mcnt < MAXM)
		mlist[mcnt++] = MKMOVE(f, t, pr);
}

void add_pawn(f, t, caps)
int f, t, caps;
{
	int r;

	r = RANKOF(t);
	if (r == 7 || r == 0) {
		add_move(f, t, 0);
		if (!caps) {
			add_move(f, t, 1);
			add_move(f, t, 2);
			add_move(f, t, 3);
		}
	} else {
		add_move(f, t, 0);
	}
}

/* generate pseudo-legal moves for side into mlist[ply] */
void gen(ply, caps)
int ply, caps;
{
	register int t, s, d;
	int p, i, dir, r, c, j;

	CHK("gen", 0);
	mcnt = first[ply];
	c = side;
	for (j = 0; j < pnum[c]; j++) {
		s = plist[c][j];
		p = board[s];
		switch (TYPE(p)) {
		case PAWN:
			dir = c == WHITE ? 16 : -16;
			t = s + dir - 1;
			if (!OFFB(t) && ((board[t] && COLOR(board[t]) != c) || t == ep))
				add_pawn(s, t, caps);
			t = s + dir + 1;
			if (!OFFB(t) && ((board[t] && COLOR(board[t]) != c) || t == ep))
				add_pawn(s, t, caps);
			t = s + dir;
			if (board[t] == EMPTY) {
				r = RANKOF(t);
				if (r == 7 || r == 0) {
					add_pawn(s, t, caps);
				} else if (!caps) {
					add_move(s, t, 0);
					r = RANKOF(s);
					if ((c == WHITE && r == 1) || (c == BLACK && r == 6)) {
						if (board[t + dir] == EMPTY)
							add_move(s, t + dir, 0);
					}
				}
			}
			break;
		case KNIGHT:
			for (i = 0; i < 8; i++) {
				t = s + ndir[i];
				if (OFFB(t))
					continue;
				if (board[t] == EMPTY) {
					if (!caps)
						add_move(s, t, 0);
				} else if (COLOR(board[t]) != c)
					add_move(s, t, 0);
			}
			break;
		case KING:
			for (i = 0; i < 8; i++) {
				t = s + kdir[i];
				if (OFFB(t))
					continue;
				if (board[t] == EMPTY) {
					if (!caps)
						add_move(s, t, 0);
				} else if (COLOR(board[t]) != c)
					add_move(s, t, 0);
			}
			if (!caps) {
				if (c == WHITE && s == 0x04) {
					if ((castle & 1) && board[5] == EMPTY && board[6] == EMPTY
					    && board[7] == ROOK
					    && !attacked(4, BLACK) && !attacked(5, BLACK))
						add_move(4, 6, 0);
					if ((castle & 2) && board[3] == EMPTY && board[2] == EMPTY
					    && board[1] == EMPTY && board[0] == ROOK
					    && !attacked(4, BLACK) && !attacked(3, BLACK))
						add_move(4, 2, 0);
				}
				if (c == BLACK && s == 0x74) {
					if ((castle & 4) && board[0x75] == EMPTY && board[0x76] == EMPTY
					    && board[0x77] == (ROOK | BLK)
					    && !attacked(0x74, WHITE) && !attacked(0x75, WHITE))
						add_move(0x74, 0x76, 0);
					if ((castle & 8) && board[0x73] == EMPTY && board[0x72] == EMPTY
					    && board[0x71] == EMPTY && board[0x70] == (ROOK | BLK)
					    && !attacked(0x74, WHITE) && !attacked(0x73, WHITE))
						add_move(0x74, 0x72, 0);
				}
			}
			break;
		default:
			for (i = (TYPE(p) == BISHOP ? 4 : 0);
			     i < (TYPE(p) == ROOK ? 4 : 8); i++) {
				d = kdir[i];
				t = s + d;
				while (!OFFB(t)) {
					if (board[t] == EMPTY) {
						if (!caps)
							add_move(s, t, 0);
					} else {
						if (COLOR(board[t]) != c)
							add_move(s, t, 0);
						break;
					}
					t += d;
				}
			}
			break;
		}
	}
	first[ply + 1] = mcnt;
}

/* ------------------------------------------------------------------ */
/* Make / unmake                                                       */

void unmake();

int make(m)
unsigned m;
{
	int f, t, p, capt, np, cs;

	CHK("makestart", m);
	f = MFROM(m);
	t = MTO(m);
	p = board[f];
	capt = board[t];
	h_move[hply] = m;
	h_piece[hply] = p;
	h_castle[hply] = castle;
	h_ep[hply] = ep;
	h_fifty[hply] = fifty;
	h_key[hply] = hkey;
	save_sc();

	hkey ^= zcas[castle];
	if (ep >= 0)
		hkey ^= zep[FILEOF(ep)];

	if (TYPE(p) == PAWN && t == ep) {
		cs = (COLOR(p) == WHITE) ? t - 16 : t + 16;
		capt = board[cs];
		hkey ^= zob[ZI(capt)][SQ64(cs)];
		pkey ^= zob[ZI(capt)][SQ64(cs)];
		sc_sub(capt, cs);
		pl_del(cs, COLOR(capt));
		board[cs] = EMPTY;
		h_capt[hply] = capt | 32;
	} else {
		h_capt[hply] = capt;
		if (capt) {
			hkey ^= zob[ZI(capt)][SQ64(t)];
			if (TYPE(capt) == PAWN)
				pkey ^= zob[ZI(capt)][SQ64(t)];
			sc_sub(capt, t);
			pl_del(t, COLOR(capt));
		}
	}

	np = p;
	if (TYPE(p) == PAWN && (RANKOF(t) == 7 || RANKOF(t) == 0))
		np = PROPIECE(m) | (p & BLK);

	hkey ^= zob[ZI(p)][SQ64(f)];
	hkey ^= zob[ZI(np)][SQ64(t)];
	if (TYPE(p) == PAWN) {
		pkey ^= zob[ZI(p)][SQ64(f)];
		if (np == p)
			pkey ^= zob[ZI(p)][SQ64(t)];
	}
	sc_sub(p, f);
	sc_add(np, t);
	pl_move(f, t, COLOR(p));
	board[t] = np;
	board[f] = EMPTY;

	if (TYPE(p) == KING) {
		ksq[COLOR(p)] = t;
		if (t - f == 2) {
			board[f + 1] = board[f + 3];
			board[f + 3] = EMPTY;
			hkey ^= zob[ZI(board[f + 1])][SQ64(f + 3)];
			hkey ^= zob[ZI(board[f + 1])][SQ64(f + 1)];
			sc_sub(board[f + 1], f + 3);
			sc_add(board[f + 1], f + 1);
			pl_move(f + 3, f + 1, COLOR(p));
		} else if (f - t == 2) {
			board[f - 1] = board[f - 4];
			board[f - 4] = EMPTY;
			hkey ^= zob[ZI(board[f - 1])][SQ64(f - 4)];
			hkey ^= zob[ZI(board[f - 1])][SQ64(f - 1)];
			sc_sub(board[f - 1], f - 4);
			sc_add(board[f - 1], f - 1);
			pl_move(f - 4, f - 1, COLOR(p));
		}
	}

	if (TYPE(p) == PAWN || capt)
		fifty = 0;
	else
		fifty++;

	ep = -1;
	if (TYPE(p) == PAWN && (t - f == 32 || f - t == 32)) {
		/* only record ep if an enemy pawn could take it */
		cs = (COLOR(p) == WHITE) ? (PAWN | BLK) : PAWN;
		if ((!OFFB(t + 1) && board[t + 1] == cs) ||
		    (!OFFB(t - 1) && board[t - 1] == cs))
			ep = (f + t) >> 1;
	}
	castle &= cmask[f] & cmask[t];
	hkey ^= zcas[castle];
	if (ep >= 0)
		hkey ^= zep[FILEOF(ep)];
	side ^= 1;
	hkey ^= zside;
	hply++;
	CHK("make", m);
	/* a move can only expose its own king if the king was in check,
	   the king moved, it was en passant, or the piece left a line
	   through the king */
	np = lhint != 0 || TYPE(p) == KING || (h_capt[hply - 1] & 32)
	    || aligned[ksq[side ^ 1] - f + 119];
	lhint = -1;
	if (np && attacked(ksq[side ^ 1], side)) {
		unmake();
		return 0;
	}
	return 1;
}

void unmake()
{
	unsigned m;
	int f, t, p, capt, cs;

	hply--;
	side ^= 1;
	m = h_move[hply];
	castle = h_castle[hply];
	ep = h_ep[hply];
	fifty = h_fifty[hply];
	hkey = h_key[hply];
	smg[0] = h_sc[hply][0];
	smg[1] = h_sc[hply][1];
	seg[0] = h_sc[hply][2];
	seg[1] = h_sc[hply][3];
	sph = h_sc[hply][4];
	pkey = h_pkey[hply];
	if (m == 0)
		return;     /* null move */
	f = MFROM(m);
	t = MTO(m);
	p = h_piece[hply];
	capt = h_capt[hply];
	board[f] = p;
	pl_move(t, f, COLOR(p));
	if (capt & 32) {
		board[t] = EMPTY;
		cs = (COLOR(p) == WHITE) ? t - 16 : t + 16;
		board[cs] = capt & 31;
		pl_add(cs);
	} else {
		board[t] = capt;
		if (capt)
			pl_add(t);
	}
	if (TYPE(p) == KING) {
		ksq[COLOR(p)] = f;
		if (t - f == 2) {
			board[f + 3] = board[f + 1];
			board[f + 1] = EMPTY;
			pl_move(f + 1, f + 3, COLOR(p));
		} else if (f - t == 2) {
			board[f - 4] = board[f - 1];
			board[f - 1] = EMPTY;
			pl_move(f - 1, f - 4, COLOR(p));
		}
	}
	CHK("unmake", m);
}

void make_null()
{
	h_move[hply] = 0;
	h_piece[hply] = 0;
	h_capt[hply] = 0;
	h_castle[hply] = castle;
	h_ep[hply] = ep;
	h_fifty[hply] = fifty;
	h_key[hply] = hkey;
	save_sc();
	if (ep >= 0)
		hkey ^= zep[FILEOF(ep)];
	ep = -1;
	side ^= 1;
	hkey ^= zside;
	fifty++;
	hply++;
}

/* ------------------------------------------------------------------ */
/* Evaluation                                                          */


int iabs(x)
int x;
{
	return x < 0 ? -x : x;
}

/* piece-square terms computed from simple rules (white's view) */
void init_pst()
{
	int t, s, f, r, fd, rd, cd, mg, eg;

	for (t = 0; t <= 24; t++)
		ph32[t] = (t * 32 + 12) / 24;

	for (t = 1; t <= 6; t++) {
		for (s = 0; s < 64; s++) {
			f = s & 7;
			r = s >> 3;
			fd = f < 4 ? 3 - f : f - 4;
			rd = r < 4 ? 3 - r : r - 4;
			cd = fd + rd;
			mg = 0;
			eg = 0;
			switch (t) {
			case PAWN:
				mg = r * 5;
				if (fd == 0) {
					if (r == 1) mg -= 12;
					if (r >= 3) mg += 12;
				}
				if (fd == 1 && r >= 3) mg += 5;
				if (fd == 3) mg -= 4;
				eg = (r - 1) * 8;
				if (r == 0 || r == 7) { mg = 0; eg = 0; }
				break;
			case KNIGHT:
				mg = 12 - cd * 8;
				if (r == 0) mg -= 10;
				eg = 8 - cd * 6;
				break;
			case BISHOP:
				mg = 6 - cd * 4;
				if (r == 0) mg -= 8;
				if (f == r || f == 7 - r) mg += 6;
				eg = 4 - cd * 3;
				break;
			case ROOK:
				if (r == 6) { mg = 18; eg = 12; }
				if (fd <= 1) mg += 4;
				break;
			case QUEEN:
				mg = 2 - cd * 2;
				eg = 8 - cd * 4;
				break;
			case KING:
				if (r == 0) {
					if (f == 6 || f == 1 || f == 2) mg = 20;
					else if (f == 0 || f == 7) mg = 10;
					else if (f == 4) mg = 0;
					else mg = -5;
				} else {
					mg = -20 * r;
					if (mg < -80) mg = -80;
				}
				eg = 20 - cd * 8;
				break;
			}
			pst_mg[t][s] = mg;
			pst_eg[t][s] = eg;
		}
	}
}

int mob_n[2], mob_b[2];

/* count of squares a piece on s can move to (not own-occupied) */
int mobility(s, t, c)
int s, t, c;
{
	register int u, n, d;
	int i, lo, hi;

	n = 0;
	if (t == KNIGHT) {
		for (i = 0; i < 8; i++) {
			u = s + ndir[i];
			if (!OFFB(u) && (board[u] == EMPTY || COLOR(board[u]) != c))
				n++;
		}
		return n;
	}
	lo = (t == BISHOP) ? 4 : 0;
	hi = (t == ROOK) ? 4 : 8;
	for (i = lo; i < hi; i++) {
		d = kdir[i];
		u = s + d;
		while (!OFFB(u)) {
			if (board[u] == EMPTY) {
				n++;
			} else {
				if (COLOR(board[u]) != c)
					n++;
				break;
			}
			u += d;
		}
	}
	return n;
}


#define LAZY 200
#define PHSIZE 256

unsigned ph_lock[PHSIZE];
int ph_mg[PHSIZE];      /* pawn-structure score, white minus black */
int ph_eg[PHSIZE];
int ph_files[PHSIZE];   /* files with white pawns | files with black << 8 */
int ph_count[PHSIZE];   /* white pawns | black pawns << 8 */

int taper(mg, eg, ph)
int mg, eg, ph;
{
	return (int)(((long)mg * ph32[ph] + (long)eg * (32 - ph32[ph])) >> 5);
}

/* pawn structure, cached by the pawn-only hash key */
int pawn_entry()
{
	int i, c, j, s, f, r, rr, mg, eg;
	int pcnt[2][10], pmax[2][10], pmin[2][10];
	unsigned lock;

	i = (int)(pkey & (long)(PHSIZE - 1));
	lock = (unsigned)((pkey >> 16) & 0xFFFFL) | 1;
	if (ph_lock[i] == lock)
		return i;
	for (c = 0; c < 2; c++)
		for (f = 0; f < 10; f++) {
			pcnt[c][f] = 0;
			pmax[c][f] = -1;
			pmin[c][f] = 8;
		}
	for (c = 0; c < 2; c++) {
		for (j = 0; j < pnum[c]; j++) {
			s = plist[c][j];
			if (TYPE(board[s]) != PAWN)
				continue;
			f = FILEOF(s) + 1;
			r = RANKOF(s);
			pcnt[c][f]++;
			if (r > pmax[c][f]) pmax[c][f] = r;
			if (r < pmin[c][f]) pmin[c][f] = r;
		}
	}
	mg = 0;
	eg = 0;
	ph_files[i] = 0;
	ph_count[i] = 0;
	for (c = 0; c < 2; c++) {
		for (j = 0; j < pnum[c]; j++) {
			s = plist[c][j];
			if (TYPE(board[s]) != PAWN)
				continue;
			f = FILEOF(s) + 1;
			r = RANKOF(s);
			rr = c == WHITE ? r : 7 - r;
			ph_files[i] |= (1 << (f - 1)) << (c * 8);
			ph_count[i] += c ? 256 : 1;
			if (c == WHITE)
				r = pmax[1][f - 1] <= RANKOF(s) && pmax[1][f] <= RANKOF(s)
				    && pmax[1][f + 1] <= RANKOF(s);
			else
				r = pmin[0][f - 1] >= RANKOF(s) && pmin[0][f] >= RANKOF(s)
				    && pmin[0][f + 1] >= RANKOF(s);
			if (c == WHITE) {
				if (pcnt[c][f] > 1) { mg -= 6; eg -= 12; }
				if (pcnt[c][f - 1] == 0 && pcnt[c][f + 1] == 0) { mg -= 10; eg -= 12; }
				if (r) { mg += pass_mg[rr]; eg += pass_eg[rr]; }
			} else {
				if (pcnt[c][f] > 1) { mg += 6; eg += 12; }
				if (pcnt[c][f - 1] == 0 && pcnt[c][f + 1] == 0) { mg += 10; eg += 12; }
				if (r) { mg -= pass_mg[rr]; eg -= pass_eg[rr]; }
			}
		}
	}
	ph_mg[i] = mg;
	ph_eg[i] = eg;
	ph_lock[i] = lock;
	return i;
}

int eval_noise;     /* level 1 adds randomness */

/* static evaluation from the side to move's view; when the material
   + PST score is already more than LAZY outside (alpha, beta) the
   slow terms are skipped */
int eval(alpha, beta)
int alpha, beta;
{
	register int s, j, n;
	int mg[2], eg[2], ph, t, c, f, rr, i, pe, files, own, dir, kf, kr;
	int bishops[2], minors[2], majors[2], pawns[2];
	int sc;

	ph = sph > 24 ? 24 : sph;
	if (ph >= 6) {
		sc = taper(smg[0] - smg[1], seg[0] - seg[1], ph);
		if (side == BLACK)
			sc = -sc;
		sc += 10;
		if (sc - LAZY >= beta || sc + LAZY <= alpha)
			return sc;
	}

	pe = pawn_entry();
	files = ph_files[pe];
	pawns[0] = ph_count[pe] & 255;
	pawns[1] = ph_count[pe] >> 8;
	mg[0] = smg[0] + ph_mg[pe];
	eg[0] = seg[0] + ph_eg[pe];
	mg[1] = smg[1];
	eg[1] = seg[1];

	for (c = 0; c < 2; c++) {
		bishops[c] = 0;
		minors[c] = 0;
		majors[c] = 0;
		own = PAWN | (c ? BLK : 0);
		for (j = 0; j < pnum[c]; j++) {
			s = plist[c][j];
			t = TYPE(board[s]);
			switch (t) {
			case KNIGHT:
				minors[c]++;
#ifndef NOMOBN
				n = mobility(s, t, c);
				mg[c] += (n - 4) * 4;
				eg[c] += (n - 4) * 4;
#endif
				break;
			case BISHOP:
				bishops[c]++;
				minors[c]++;
#ifdef NOMOB
				n = 6;
#else
				n = mobility(s, t, c);
#endif
				mg[c] += (n - 6) * 4;
				eg[c] += (n - 6) * 5;
				break;
			case ROOK:
				majors[c]++;
#ifdef NOMOB
				n = 7;
#else
				n = mobility(s, t, c);
#endif
				mg[c] += (n - 7) * 2;
				eg[c] += (n - 7) * 4;
				f = 1 << FILEOF(s);
				if (!(files & (f << (c * 8)))) {
					if (!(files & (f << ((c ^ 1) * 8)))) {
						mg[c] += 20;
						eg[c] += 10;
					} else {
						mg[c] += 10;
						eg[c] += 5;
					}
				}
				break;
			case QUEEN:
				majors[c]++;
				break;
			case KING:
				rr = c == WHITE ? RANKOF(s) : 7 - RANKOF(s);
				if (rr <= 1) {
					dir = c == WHITE ? 16 : -16;
					for (i = -1; i <= 1; i++) {
						kf = FILEOF(s) + i;
						if (kf < 0 || kf > 7)
							continue;
						kr = s + i + dir;
						if (board[kr] == own)
							mg[c] += 12;
						else if (!OFFB(kr + dir) && board[kr + dir] == own)
							mg[c] += 6;
						else if (!(files & ((1 << kf) << (c * 8))))
							mg[c] -= 15;
					}
				}
				break;
			}
		}
	}

	/* insufficient material */
	if (pawns[0] == 0 && pawns[1] == 0 && majors[0] == 0 && majors[1] == 0
	    && minors[0] <= 1 && minors[1] <= 1)
		return 0;

	for (c = 0; c < 2; c++) {
		if (bishops[c] >= 2) {
			mg[c] += 30;
			eg[c] += 50;
		}
	}

	/* mop-up: drive a bare king to the edge */
	for (c = 0; c < 2; c++) {
		if (pawns[c ^ 1] == 0 && minors[c ^ 1] == 0 && majors[c ^ 1] == 0
		    && majors[c] > 0) {
			s = ksq[c ^ 1];
			f = FILEOF(s);
			rr = RANKOF(s);
			n = (f < 4 ? 3 - f : f - 4) + (rr < 4 ? 3 - rr : rr - 4);
			eg[c] += 20 * n;
			n = iabs(FILEOF(ksq[0]) - FILEOF(ksq[1])) +
			    iabs(RANKOF(ksq[0]) - RANKOF(ksq[1]));
			eg[c] += 8 * (14 - n);
			eg[c] += 200;
		}
	}

	sc = taper(mg[0] - mg[1], eg[0] - eg[1], ph);

	/* drawish: no pawns and only a minor-piece edge */
	if (sc > 0 && pawns[0] == 0 && majors[0] <= majors[1] && minors[0] - minors[1] <= 1)
		sc /= 4;
	if (sc < 0 && pawns[1] == 0 && majors[1] <= majors[0] && minors[1] - minors[0] <= 1)
		sc /= 4;

	if (eval_noise)
		sc += (rnd16() % (2 * eval_noise + 1)) - eval_noise;
	sc = side == WHITE ? sc : -sc;
	return sc + 10;     /* tempo */
}

/* ------------------------------------------------------------------ */
/* Search                                                              */

long now()
{
#ifdef HOST
	return (long)time((time_t *)0);
#else
	return time((long *)0);
#endif
}

void check_limits()
{
	if (maxnodes && nodes >= maxnodes)
		stopped = 1;
	if (t_limit && now() - t_start >= t_limit)
		stopped = 1;
}

int repetition()
{
	int i, lim;

	lim = hply - fifty;
	if (lim < 0)
		lim = 0;
	for (i = hply - 2; i >= lim; i -= 2)
		if (h_key[i] == hkey)
			return 1;
	return 0;
}

int has_pieces(c)
int c;
{
	int j, p;

	for (j = 0; j < pnum[c]; j++) {
		p = TYPE(board[plist[c][j]]);
		if (p != PAWN && p != KING)
			return 1;
	}
	return 0;
}

/* order: tt move, captures by MVV-LVA, killers, history */
void score_moves(ply, ttm)
int ply;
unsigned ttm;
{
	int i, f, t, p, v;
	unsigned m;

	for (i = first[ply]; i < first[ply + 1]; i++) {
		m = mlist[i];
		if (m == ttm) {
			mscore[i] = 30000;
			continue;
		}
		f = MFROM(m);
		t = MTO(m);
		p = board[f];
		v = board[t];
		if (v) {
			mscore[i] = 20000 + TYPE(v) * 100 - TYPE(p);
		} else if (TYPE(p) == PAWN && t == ep) {
			mscore[i] = 20000 + 100 - 1;
		} else if (TYPE(p) == PAWN && (RANKOF(t) == 7 || RANKOF(t) == 0)) {
			mscore[i] = MPRO(m) == 0 ? 19000 : -1000;
		} else if (m == killer[ply][0]) {
			mscore[i] = 15000;
		} else if (m == killer[ply][1]) {
			mscore[i] = 14000;
		} else {
			mscore[i] = hist[ZI(p)][SQ64(t)];
		}
		if (v && TYPE(p) == PAWN && (RANKOF(t) == 7 || RANKOF(t) == 0) && MPRO(m) == 0)
			mscore[i] += 500;
	}
}

/* bring the best remaining move to position i */
unsigned pick(i, ply)
int i, ply;
{
	register int j, bs, b;
	int ts, e;
	unsigned tm;

	b = i;
	bs = mscore[i];
	e = first[ply + 1];
	for (j = i + 1; j < e; j++) {
		if (mscore[j] > bs) {
			bs = mscore[j];
			b = j;
		}
	}
	if (b != i) {
		tm = mlist[i];
		mlist[i] = mlist[b];
		mlist[b] = tm;
		ts = mscore[i];
		mscore[i] = mscore[b];
		mscore[b] = ts;
	}
	return mlist[i];
}

int quiesce(alpha, beta, ply)
int alpha, beta, ply;
{
	int i, stand, s, v;
	unsigned m;

	nodes++;
	if ((nodes & 1023) == 0)
		check_limits();
	if (pondering && (nodes & 31) == 0 && key_waiting())
		stopped = 1;
	if (stopped)
		return 0;
	stand = eval(alpha, beta);
	if (ply >= MAXPLY - 1)
		return stand;
	if (stand >= beta)
		return stand;
	if (stand > alpha)
		alpha = stand;
	gen(ply, 1);
	score_moves(ply, 0);
	for (i = first[ply]; i < first[ply + 1]; i++) {
		m = pick(i, ply);
		v = board[MTO(m)];
		/* delta pruning: hopeless captures */
		if (v && stand + val_eg[TYPE(v)] + 200 < alpha &&
		    !(TYPE(board[MFROM(m)]) == PAWN && (RANKOF(MTO(m)) == 7 || RANKOF(MTO(m)) == 0)))
			continue;
		if (!make(m))
			continue;
		s = -quiesce(-beta, -alpha, ply + 1);
		unmake();
		if (stopped)
			return 0;
		if (s > alpha) {
			if (s >= beta)
				return s;
			alpha = s;
		}
	}
	return alpha;
}

void tt_store(depth, score, flag, m, ply)
int depth, score, flag, ply;
unsigned m;
{
	int i;
	unsigned lock;

	i = (int)(hkey & (long)(TTSIZE - 1));
	lock = (unsigned)((hkey >> 16) & 0xFFFFL);
	if (tt_lock[i] == lock && tt_depth[i] > depth && tt_flag[i] == TT_EXACT)
		return;
	if (score > MATEIN)
		score += ply;
	else if (score < -MATEIN)
		score -= ply;
	tt_lock[i] = lock;
	tt_move[i] = m;
	tt_score[i] = score;
	tt_depth[i] = depth;
	tt_flag[i] = flag;
}

int known_check = -1;   /* set just before a child search call */

int search(alpha, beta, depth, ply, donull)
int alpha, beta, depth, ply, donull;
{
	int i, s, best, legal, incheck, gc, r, ev, pv, ti, flag, oldalpha;
	int kc;
	int iscap, ispro, sc, red, f, t, p;
	unsigned m, bestm, ttm, lock;

	kc = known_check;
	known_check = -1;
	if (ply && (fifty >= 100 || repetition()))
		return 0;
	/* the parent already knows whether this move gave check */
	incheck = kc >= 0 ? kc : in_check(side);
	if (incheck)
		depth++;
	if (depth <= 0)
		return quiesce(alpha, beta, ply);
	nodes++;
	if ((nodes & 1023) == 0)
		check_limits();
	if (pondering && (nodes & 31) == 0 && key_waiting())
		stopped = 1;
	if (stopped)
		return 0;
	if (ply >= MAXPLY - 2)
		return eval(-INF, INF);

	/* mate distance pruning */
	if (ply) {
		if (alpha < -MATE + ply) alpha = -MATE + ply;
		if (beta > MATE - ply - 1) beta = MATE - ply - 1;
		if (alpha >= beta)
			return alpha;
	}

	pv = beta - alpha > 1;
	ttm = 0;
	ti = (int)(hkey & (long)(TTSIZE - 1));
	lock = (unsigned)((hkey >> 16) & 0xFFFFL);
	if (tt_lock[ti] == lock && tt_flag[ti]) {
		ttm = tt_move[ti];
		if (ply && tt_depth[ti] >= depth && !pv) {
			sc = tt_score[ti];
			if (sc > MATEIN) sc -= ply;
			else if (sc < -MATEIN) sc += ply;
			flag = tt_flag[ti];
			if (flag == TT_EXACT)
				return sc;
			if (flag == TT_LOWER && sc >= beta)
				return sc;
			if (flag == TT_UPPER && sc <= alpha)
				return sc;
		}
	}
	if (ply == 0 && prevbest)
		ttm = prevbest;

	ev = 0;
	if (!incheck) {
		ev = eval(alpha, beta);
		if (!pv && ply) {
			/* reverse futility */
			if (depth <= 3 && ev - 100 * depth >= beta && beta < MATEIN && beta > -MATEIN)
				return ev - 100 * depth;
			/* null move */
			if (donull && depth >= 3 && ev >= beta && has_pieces(side)) {
				r = depth > 6 ? 3 : 2;
				first[ply + 1] = first[ply];    /* child list starts here */
				make_null();
				s = -search(-beta, -beta + 1, depth - 1 - r, ply + 1, 0);
				unmake();
				if (stopped)
					return 0;
				if (s >= beta)
					return beta;
			}
		}
	}

	gen(ply, 0);
	score_moves(ply, ttm);
	legal = 0;
	best = -INF;
	bestm = 0;
	oldalpha = alpha;
	for (i = first[ply]; i < first[ply + 1]; i++) {
		m = pick(i, ply);
		f = MFROM(m);
		t = MTO(m);
		p = board[f];
		iscap = board[t] != EMPTY || (TYPE(p) == PAWN && t == ep);
		ispro = TYPE(p) == PAWN && (RANKOF(t) == 7 || RANKOF(t) == 0);
		lhint = incheck;
		if (!make(m))
			continue;
		legal++;
		gc = in_check(side);
		if (legal == 1) {
			known_check = gc;
			s = -search(-beta, -alpha, depth - 1, ply + 1, 1);
		} else {
			/* futility pruning at the frontier */
			if (depth <= 2 && !incheck && !iscap && !ispro && !gc && !pv
			    && ev + 120 * depth <= alpha && alpha > -MATEIN) {
				unmake();
				continue;
			}
			red = 0;
			if (depth >= 3 && legal > 3 && !iscap && !ispro && !incheck && !gc
			    && m != killer[ply][0] && m != killer[ply][1]) {
				red = 1;
				if (legal > 8 && depth >= 5)
					red = 2;
				if (pv && red > 1)
					red = 1;
			}
			known_check = gc;
			s = -search(-alpha - 1, -alpha, depth - 1 - red, ply + 1, 1);
			if (s > alpha && red && !stopped) {
				known_check = gc;
				s = -search(-alpha - 1, -alpha, depth - 1, ply + 1, 1);
			}
			if (s > alpha && s < beta && !stopped) {
				known_check = gc;
				s = -search(-beta, -alpha, depth - 1, ply + 1, 1);
			}
		}
		unmake();
		if (stopped)
			return 0;
		if (s > best) {
			best = s;
			bestm = m;
			if (ply == 0)
				rootbest = m;
			if (s > alpha) {
				alpha = s;
				if (s >= beta) {
					if (!iscap && !ispro) {
						if (killer[ply][0] != m) {
							killer[ply][1] = killer[ply][0];
							killer[ply][0] = m;
						}
						f = ZI(p);
						t = SQ64(t);
						hist[f][t] += depth * depth;
						if (hist[f][t] > 12000) {
							for (f = 0; f < 12; f++)
								for (t = 0; t < 64; t++)
									hist[f][t] >>= 1;
						}
					}
					break;
				}
			}
		}
	}
	if (legal == 0)
		return incheck ? -MATE + ply : 0;
	if (best >= beta)
		flag = TT_LOWER;
	else if (best > oldalpha)
		flag = TT_EXACT;
	else
		flag = TT_UPPER;
	tt_store(depth, best, flag, bestm, ply);
	return best;
}

/* search callback for progress display */
int think_depth;
int think_score;
void show_progress();

/* iterative deepening; returns the best move (0 if none) */
unsigned think(maxdepth, nodelimit, secs)
int maxdepth;
long nodelimit;
long secs;
{
	int d, s, i, nlegal;
	unsigned best, only;

	nodes = 0L;
	maxnodes = nodelimit;
	t_start = now();
	t_limit = secs;
	stopped = 0;
	prevbest = 0;
	best = 0;
	think_depth = 0;
	think_score = 0;
	for (i = 0; i < MAXPLY; i++) {
		killer[i][0] = 0;
		killer[i][1] = 0;
	}
	/* a single legal move needs no search */
	first[0] = 0;
	gen(0, 0);
	nlegal = 0;
	only = 0;
	for (i = first[0]; i < first[1]; i++) {
		if (make(mlist[i])) {
			unmake();
			nlegal++;
			only = mlist[i];
		}
	}
	if (nlegal == 0)
		return 0;
	if (nlegal == 1 && t_limit) {
		think_depth = 0;
		return only;
	}
	for (d = 1; d <= maxdepth; d++) {
		rootbest = 0;
		s = search(-INF, INF, d, 0, 1);
		if (stopped) {
			if (rootbest)
				best = rootbest;
			break;
		}
		best = rootbest;
		prevbest = best;
		think_depth = d;
		think_score = s;
		show_progress(best);
		if (s > MATEIN || s < -MATEIN) {
			if (d >= 4)
				break;
		}
		/* starting another iteration would not finish */
		if (t_limit && (now() - t_start) * 2 >= t_limit && d >= 3)
			break;
	}
	if (!best)
		best = only;
	return best;
}

/* ------------------------------------------------------------------ */
/* Perft (move generator test)                                         */

long perft(depth, ply)
int depth, ply;
{
	int i, ic;
	long n;

	if (depth == 0)
		return 1L;
	gen(ply, 0);
	ic = in_check(side);
	n = 0L;
	for (i = first[ply]; i < first[ply + 1]; i++) {
		lhint = ic;
		if (!make(mlist[i]))
			continue;
		n += perft(depth - 1, ply + 1);
		unmake();
	}
	return n;
}

/* ------------------------------------------------------------------ */
/* Notation                                                            */

char pletter[7] = { ' ', 'P', 'N', 'B', 'R', 'Q', 'K' };
char prolet[4] = { 'q', 'r', 'b', 'n' };

/* coordinate notation, e.g. e2e4, e7e8q */
void move_str(m, buf)
unsigned m;
char *buf;
{
	int f, t;

	f = MFROM(m);
	t = MTO(m);
	buf[0] = 'a' + FILEOF(f);
	buf[1] = '1' + RANKOF(f);
	buf[2] = 'a' + FILEOF(t);
	buf[3] = '1' + RANKOF(t);
	buf[4] = 0;
	if (TYPE(board[f]) == PAWN && (RANKOF(t) == 7 || RANKOF(t) == 0)) {
		buf[4] = prolet[MPRO(m)];
		buf[5] = 0;
	}
}

/* number of legal moves in the current position (uses ply slot p) */
int count_legal(p)
int p;
{
	int i, n;

	gen(p, 0);
	n = 0;
	for (i = first[p]; i < first[p + 1]; i++) {
		if (make(mlist[i])) {
			n++;
			unmake();
		}
	}
	return n;
}

/* is m legal right now? */
int is_legal(m)
unsigned m;
{
	int i;

	first[MAXPLY] = 0;
	gen(MAXPLY, 0);
	for (i = first[MAXPLY]; i < first[MAXPLY + 1]; i++) {
		if (mlist[i] == m) {
			if (make(m)) {
				unmake();
				return 1;
			}
			return 0;
		}
	}
	return 0;
}

/* standard algebraic notation, computed before the move is made */
void san_str(m, buf)
unsigned m;
char *buf;
{
	int f, t, p, i, n, amb, samef, samer, f2, gcnt;
	unsigned m2;
	char *b;

	f = MFROM(m);
	t = MTO(m);
	p = TYPE(board[f]);
	b = buf;
	if (p == KING && t - f == 2) {
		*b++ = 'O'; *b++ = '-'; *b++ = 'O';
	} else if (p == KING && f - t == 2) {
		*b++ = 'O'; *b++ = '-'; *b++ = 'O'; *b++ = '-'; *b++ = 'O';
	} else {
		if (p != PAWN) {
			*b++ = pletter[p];
			/* disambiguation */
			amb = 0;
			samef = 0;
			samer = 0;
			first[MAXPLY] = 0;
			gen(MAXPLY, 0);
			gcnt = first[MAXPLY + 1];
			for (i = 0; i < gcnt; i++) {
				m2 = mlist[i];
				f2 = MFROM(m2);
				if (m2 == m || MTO(m2) != t || f2 == f)
					continue;
				if (TYPE(board[f2]) != p)
					continue;
				if (!make(m2))
					continue;
				unmake();
				amb = 1;
				if (FILEOF(f2) == FILEOF(f)) samef = 1;
				if (RANKOF(f2) == RANKOF(f)) samer = 1;
			}
			if (amb) {
				if (!samef)
					*b++ = 'a' + FILEOF(f);
				else if (!samer)
					*b++ = '1' + RANKOF(f);
				else {
					*b++ = 'a' + FILEOF(f);
					*b++ = '1' + RANKOF(f);
				}
			}
			if (board[t])
				*b++ = 'x';
		} else if (board[t] || t == ep) {
			*b++ = 'a' + FILEOF(f);
			*b++ = 'x';
		}
		*b++ = 'a' + FILEOF(t);
		*b++ = '1' + RANKOF(t);
		if (p == PAWN && (RANKOF(t) == 7 || RANKOF(t) == 0)) {
			*b++ = '=';
			*b++ = pletter[PROPIECE(m)];
		}
	}
	if (make(m)) {
		if (in_check(side)) {
			first[MAXPLY] = 0;
			n = count_legal(MAXPLY);
			*b++ = n ? '+' : '#';
		}
		unmake();
	}
	*b = 0;
}

/* parse coordinate notation; returns 0 if not a legal move */
unsigned parse_move(s)
char *s;
{
	int f, t, pr, i;
	unsigned m;

	if (s[0] < 'a' || s[0] > 'h' || s[1] < '1' || s[1] > '8' ||
	    s[2] < 'a' || s[2] > 'h' || s[3] < '1' || s[3] > '8')
		return 0;
	f = (s[1] - '1') * 16 + (s[0] - 'a');
	t = (s[3] - '1') * 16 + (s[2] - 'a');
	pr = 0;
	for (i = 0; i < 4; i++)
		if (s[4] == prolet[i])
			pr = i;
	m = MKMOVE(f, t, pr);
	if (is_legal(m))
		return m;
	return 0;
}

/* ------------------------------------------------------------------ */
/* Opening book: chessbook.h, generated from book.txt                  */

#include "chessbook.h"

int book_on = 1;

/* square in the book's encoding -> 0x88 */
int bsq(ch)
int ch;
{
	ch -= 48;
	return (ch >> 3) * 16 + (ch & 7);
}

/* pick a random book reply for the current game, or 0 */
unsigned book_move()
{
	int i, j, ok, ncand, f, t;
	char *line;
	unsigned cand[24], m;

	if (!book_on || !start_from_initial)
		return 0;
	ncand = 0;
	for (i = 0; book[i]; i++) {
		line = book[i];
		ok = 1;
		for (j = 0; j < hply; j++) {
			if (!line[0] || bsq(line[0]) != MFROM(h_move[j]) ||
			    bsq(line[1]) != MTO(h_move[j])) {
				ok = 0;
				break;
			}
			line += 2;
		}
		if (!ok || !line[0])
			continue;
		f = bsq(line[0]);
		t = bsq(line[1]);
		m = MKMOVE(f, t, 0);
		if (is_legal(m) && ncand < 24)
			cand[ncand++] = m;
	}
	if (ncand == 0)
		return 0;
	return cand[rnd16() % ncand];
}

/* ------------------------------------------------------------------ */
/* Game state                                                          */

#define G_PLAYING   0
#define G_MATE      1
#define G_STALE     2
#define G_FIFTY     3
#define G_REP       4
#define G_MATERIAL  5

int game_state()
{
	int i, reps, n, s, p, minors, other;

	first[MAXPLY] = 0;
	n = count_legal(MAXPLY);
	if (n == 0)
		return in_check(side) ? G_MATE : G_STALE;
	if (fifty >= 100)
		return G_FIFTY;
	reps = 0;
	for (i = hply - 2; i >= 0 && i >= hply - fifty; i -= 2)
		if (h_key[i] == hkey)
			reps++;
	if (reps >= 2)
		return G_REP;
	minors = 0;
	other = 0;
	for (s = 0; s < 120; s++) {
		if (OFFB(s)) {
			s += 7;
			continue;
		}
		p = TYPE(board[s]);
		if (p == KNIGHT || p == BISHOP)
			minors++;
		else if (p == PAWN || p == ROOK || p == QUEEN)
			other++;
	}
	if (other == 0 && minors <= 1)
		return G_MATERIAL;
	return G_PLAYING;
}

/* ------------------------------------------------------------------ */
/* Screen: the hi-res bitmap through /dev/mem                          */

#define FB_PITCH 128
#define FB_H     800
#define BX       5      /* board left edge, in bytes (x = 40) */
#define BY       48     /* board top edge */
#define SQ       88
#define SQB      11
#define PX       98     /* panel left edge, in bytes (x = 784) */
#define PCOLS    29

#define L_TITLE  40
#define L_SIDES  92
#define L_LEVEL  108
#define L_STATUS 140
#define L_INPUT  156
#define L_THINK  172
#define L_MOVHDR 204
#define L_MOVES  222
#define NMOVROWS 20
#define L_CLOCK  552
#define L_HELP   592

#ifdef HOST
char fbmem[FB_PITCH * FB_H];
char *dumpfile = 0;
#else
#define FB_BASE 0x3E0000L
int memfd = -1;
#endif

char lbuf[FB_PITCH];

void fbput(y, xb, buf, n)
int y, xb, n;
char *buf;
{
	int i;

	if (y < 0 || y >= FB_H)
		return;
#ifdef HOST
	for (i = 0; i < n; i++)
		fbmem[y * FB_PITCH + xb + i] = buf[i];
#else
	i = 0;
	lseek(memfd, FB_BASE + (long)y * FB_PITCH + xb, 0);
	write(memfd, buf, n);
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

/* text in the 8x16 font; scale 1 or 2; inv = black on white */
void draw_text(xb, y, s, scale, inv)
int xb, y, scale, inv;
char *s;
{
	int n, row, i, g, c, k, b2, rep;

	n = 0;
	while (s[n])
		n++;
	if (xb + n * scale > FB_PITCH)
		n = (FB_PITCH - xb) / scale;
	for (row = 0; row < 16; row++) {
		for (i = 0; i < n; i++) {
			c = s[i] & 0x7F;
			if (c < 32)
				c = 32;
			g = font16[(c - 32) * 16 + row] & 0xFF;
			if (inv)
				g = ~g & 0xFF;
			if (scale == 1) {
				lbuf[i] = g;
			} else {
				b2 = 0;
				for (k = 0; k < 4; k++)
					if (g & (0x80 >> k))
						b2 |= 0xC0 >> (k * 2);
				lbuf[i * 2] = b2;
				b2 = 0;
				for (k = 0; k < 4; k++)
					if (g & (0x08 >> k))
						b2 |= 0xC0 >> (k * 2);
				lbuf[i * 2 + 1] = b2;
			}
		}
		for (rep = 0; rep < scale; rep++)
			fbput(y + row * scale + rep, xb, lbuf, n * scale);
	}
}

/* a panel line, padded to the panel width */
void panel(y, s, inv)
int y, inv;
char *s;
{
	char b[PCOLS + 1];
	int i;

	for (i = 0; i < PCOLS && s[i]; i++)
		b[i] = s[i];
	for (; i < PCOLS; i++)
		b[i] = ' ';
	b[PCOLS] = 0;
	draw_text(PX, y, b, 1, inv);
}

/* ------------------------------------------------------------------ */
/* Board drawing                                                       */

int flip;
int cur = 0x14;     /* cursor square */
int sel = -1;       /* selected square */
int lastf = -1, lastt = -1;
int dirty[8];

int disp_sq(dr, dc)
int dr, dc;
{
	if (flip)
		return dr * 16 + (7 - dc);
	return (7 - dr) * 16 + dc;
}

int disp_row(s)
int s;
{
	return flip ? RANKOF(s) : 7 - RANKOF(s);
}

void mark(s)
int s;
{
	if (s >= 0 && !OFFB(s))
		dirty[disp_row(s)] = 1;
}

void draw_rank(dr)
int dr;
{
	int yy, dc, s, p, k, light, bg, sv, lv, o, v;
	char *b;

	for (yy = 0; yy < SQ; yy++) {
		for (dc = 0; dc < 8; dc++) {
			s = disp_sq(dr, dc);
			p = board[s];
			b = lbuf + dc * SQB;
			light = (FILEOF(s) + RANKOF(s)) & 1;
			if (s == sel)
				bg = 0x00;
			else if (light)
				bg = 0xFF;
			else
				bg = (yy & 1) ? 0xAA : 0x55;
			for (k = 0; k < SQB; k++)
				b[k] = bg;
			if (p && yy >= 8 && yy < 8 + PCW) {
				o = (TYPE(p) - 1) * (PCW * PCB) + (yy - 8) * PCB;
				for (k = 0; k < PCB; k++) {
					sv = pc_s[o + k] & 0xFF;
					lv = pc_l[o + k] & 0xFF;
					v = b[k + 1] & 0xFF;
					if (COLOR(p) == WHITE)
						v = (v & ~sv) | (sv & ~lv);
					else
						v = (v & ~sv) | (sv & lv);
					b[k + 1] = v;
				}
			}
			if (s == lastf || s == lastt) {
				if (yy < 2 || yy >= SQ - 2) {
					for (k = 0; k < SQB; k++)
						b[k] = 0;
				}
				b[0] &= 0x3F;
				b[SQB - 1] &= 0xFC;
			}
			if (s == cur) {
				if (yy < 4 || yy >= SQ - 4) {
					for (k = 0; k < SQB; k++)
						b[k] = 0;
				} else {
					if (yy < 6 || yy >= SQ - 6)
						for (k = 0; k < SQB; k++)
							b[k] = 0xFF;
					b[0] = (b[0] | 0x0C) & 0x0F;
					b[SQB - 1] = (b[SQB - 1] | 0x30) & 0xF0;
				}
			}
		}
		fbput(BY + dr * SQ + yy, BX, lbuf, 8 * SQB);
	}
	dirty[dr] = 0;
}

void draw_labels()
{
	int i;
	char t[2];

	t[1] = 0;
	for (i = 0; i < 8; i++) {
		t[0] = flip ? '1' + i : '8' - i;
		draw_text(BX - 2, BY + i * SQ + 36, t, 1, 0);
		t[0] = flip ? 'h' - i : 'a' + i;
		draw_text(BX + i * SQB + 5, BY + 8 * SQ + 6, t, 1, 0);
	}
}

void draw_board()
{
	int i;

	for (i = 0; i < 8; i++)
		draw_rank(i);
}

void flush_board()
{
	int i;

	for (i = 0; i < 8; i++)
		if (dirty[i])
			draw_rank(i);
}

/* ------------------------------------------------------------------ */
/* Front end                                                           */

int human = WHITE;
int level = 4;
int over;
long clk[2];
long turn_start;
char san_hist[MAXHIST][8];
int gstart_ply;
int quiet;          /* no screen (test modes) */

#define NLEVELS 8
int lv_depth[NLEVELS + 1] = { 0, 1, 2, 64, 64, 64, 64, 64, 64 };
int lv_noise[NLEVELS + 1] = { 0, 80, 25, 0, 0, 0, 0, 0, 0 };
long lv_secs[NLEVELS + 1] = { 0L, 0L, 1L, 3L, 10L, 30L, 60L, 120L, 300L };

void itoa_(n, b)
long n;
char *b;
{
	char t[12];
	int i, j;

	i = 0;
	if (n < 0) {
		*b++ = '-';
		n = -n;
	}
	do {
		t[i++] = '0' + (int)(n % 10L);
		n /= 10L;
	} while (n && i < 11);
	for (j = 0; j < i; j++)
		b[j] = t[i - 1 - j];
	b[i] = 0;
}

/* append helpers */
char *cat(d, s)
char *d, *s;
{
	while (*d)
		d++;
	while (*s)
		*d++ = *s++;
	*d = 0;
	return d;
}

void catn(d, n)
char *d;
long n;
{
	char t[14];

	itoa_(n, t);
	cat(d, t);
}

void score_str(s, b)
int s;
char *b;
{
	char t[12];

	b[0] = 0;
	if (s > MATEIN) {
		cat(b, "mate in ");
		catn(b, (long)((MATE - s + 1) / 2));
		return;
	}
	if (s < -MATEIN) {
		cat(b, "mated in ");
		catn(b, (long)((MATE + s) / 2));
		return;
	}
	if (s < 0) {
		cat(b, "-");
		s = -s;
	} else
		cat(b, "+");
	catn(b, (long)(s / 100));
	cat(b, ".");
	itoa_((long)(s % 100), t);
	if (s % 100 < 10)
		cat(b, "0");
	cat(b, t);
}

void show_status(s, inv)
char *s;
int inv;
{
	if (!quiet)
		panel(L_STATUS, s, inv);
}

void show_progress(best)
unsigned best;
{
	char b[40], t[16];
	int sc;

	if (quiet)
		return;
	b[0] = 0;
	cat(b, pondering ? "Ponder " : "Depth ");
	catn(b, (long)think_depth);
	cat(b, "  ");
	sc = think_score;
	if (side == BLACK)
		sc = -sc;   /* show from white's view */
	score_str(sc, t);
	cat(b, t);
	cat(b, "  ");
	san_str(best, t);
	cat(b, t);
	panel(L_THINK, b, 0);
}

void draw_sides()
{
	char b[40];

	b[0] = 0;
	cat(b, "You play ");
	cat(b, human == WHITE ? "White" : "Black");
	panel(L_SIDES, b, 0);
	b[0] = 0;
	cat(b, "Level ");
	catn(b, (long)level);
	if (lv_secs[level]) {
		cat(b, "  (");
		if (lv_secs[level] >= 60L) {
			catn(b, lv_secs[level] / 60L);
			cat(b, " min a move)");
		} else {
			catn(b, lv_secs[level]);
			cat(b, " s a move)");
		}
	} else {
		cat(b, "  (beginner)");
	}
	panel(L_LEVEL, b, 0);
}

void draw_moves()
{
	int startrow, row, i, ply0, mv, nfull;
	char b[40];

	/* full moves from the game start (ply 0 = white's first) */
	nfull = (hply + 1) / 2;
	startrow = nfull > NMOVROWS ? nfull - NMOVROWS : 0;
	for (row = 0; row < NMOVROWS; row++) {
		b[0] = 0;
		mv = startrow + row;
		ply0 = mv * 2 - gstart_ply;
		if (mv < nfull) {
			catn(b, (long)(mv + 1));
			cat(b, ". ");
			if (ply0 >= 0 && ply0 < hply)
				cat(b, san_hist[ply0]);
			else
				cat(b, "...");
			for (i = 0; b[i]; i++)
				;
			while (i < 13)
				b[i++] = ' ';
			b[i] = 0;
			if (ply0 + 1 < hply)
				cat(b, san_hist[ply0 + 1]);
		}
		panel(L_MOVES + row * 16, b, 0);
	}
}

void clock_str(b, t)
char *b;
long t;
{
	catn(b, t / 60L);
	cat(b, ":");
	if (t % 60L < 10L)
		cat(b, "0");
	catn(b, t % 60L);
}

void draw_clock()
{
	char b[40];

	b[0] = 0;
	cat(b, "White ");
	clock_str(b, clk[WHITE]);
	cat(b, "   Black ");
	clock_str(b, clk[BLACK]);
	panel(L_CLOCK, b, 0);
}

char inbuf[8];
int inlen;

void draw_input()
{
	char b[40];

	b[0] = 0;
	cat(b, "Move: ");
	cat(b, inbuf);
	cat(b, "_");
	panel(L_INPUT, b, 0);
}

char *helptext[] = {
	"e2e4 Return   make a move",
	"i j k l       move cursor",
	"Space         pick up / drop",
	"u undo  r flip  t hint",
	"s swap sides  n new game",
	"- =  level    q quit",
	(char *)0
};

void draw_all()
{
	int i;

	if (quiet)
		return;
	fill_rect(0, 0, FB_PITCH, FB_H, 0);
	draw_text(PX, L_TITLE, "C900 CHESS", 2, 0);
	for (i = 0; helptext[i]; i++)
		panel(L_HELP + i * 16, helptext[i], 0);
	panel(L_MOVHDR, "Moves", 1);
	draw_labels();
	draw_board();
	draw_sides();
	draw_moves();
	draw_clock();
	draw_input();
}

void tick_clock()
{
	long t;

	t = now();
	clk[side] += t - turn_start;
	turn_start = t;
}

void announce()
{
	int st;
	char b[40];

	st = game_state();
	over = st != G_PLAYING;
	b[0] = 0;
	switch (st) {
	case G_MATE:
		cat(b, "Checkmate. ");
		cat(b, side == human ? "You lose." : "You win!");
		break;
	case G_STALE:    cat(b, "Stalemate. Draw."); break;
	case G_FIFTY:    cat(b, "Draw by the 50-move rule."); break;
	case G_REP:      cat(b, "Draw by repetition."); break;
	case G_MATERIAL: cat(b, "Draw: not enough material."); break;
	default:
		if (in_check(side))
			cat(b, "Check! ");
		cat(b, side == human ? "Your move." : "");
		break;
	}
	show_status(b, over || in_check(side));
}

void do_move(m)
unsigned m;
{
	if (hply >= MAXHIST - 2)
		return;
	tick_clock();
	san_str(m, san_hist[hply]);
	mark(lastf);
	mark(lastt);
	lastf = MFROM(m);
	lastt = MTO(m);
	make(m);
	mark(lastf);
	mark(lastt);
	if (sel >= 0) {
		mark(sel);
		sel = -1;
	}
	if (quiet)
		return;
	flush_board();
	draw_moves();
	draw_clock();
}

unsigned cpu_think(lv)
int lv;
{
	unsigned m;

	m = book_move();
	if (m)
		return m;
	eval_noise = lv_noise[lv];
	m = think(lv_depth[lv], 0L, lv_secs[lv]);
	eval_noise = 0;
	return m;
}

void cpu_move()
{
	unsigned m;
	char b[40];

	show_status("Thinking...", 0);
	m = cpu_think(level);
	if (!m)
		return;
	do_move(m);
	b[0] = 0;
	cat(b, "I play ");
	cat(b, san_hist[hply - 1]);
	show_status(b, 0);
	announce();
}

void undo()
{
	if (hply <= 0)
		return;
	unmake();
	if (side != human && hply > 0)
		unmake();
	lastf = -1;
	lastt = -1;
	if (hply > 0) {
		lastf = MFROM(h_move[hply - 1]);
		lastt = MTO(h_move[hply - 1]);
	}
	sel = -1;
	over = 0;
	draw_board();
	draw_moves();
	announce();
}

void try_move(m)
unsigned m;
{
	if (!m) {
		show_status("That move is not legal.", 1);
		return;
	}
	do_move(m);
	announce();
}

/* square from cursor-relative movement */
void move_cursor(ddr, ddc)
int ddr, ddc;
{
	int dr, dc;

	dr = disp_row(cur);
	dc = flip ? 7 - FILEOF(cur) : FILEOF(cur);
	dr += ddr;
	dc += ddc;
	if (dr < 0 || dr > 7 || dc < 0 || dc > 7)
		return;
	mark(cur);
	cur = disp_sq(dr, dc);
	mark(cur);
	flush_board();
}

void space_key()
{
	int p, i;
	unsigned m;

	p = board[cur];
	if (sel < 0 || (p && COLOR(p) == side && cur != sel)) {
		if (p && COLOR(p) == side) {
			mark(sel);
			sel = cur;
			mark(sel);
			flush_board();
		}
		return;
	}
	if (cur == sel) {
		mark(sel);
		sel = -1;
		flush_board();
		return;
	}
	m = MKMOVE(sel, cur, 0);
	for (i = 0; i < 1; i++)
		;
	if (!is_legal(m))
		m = 0;
	try_move(m);
}

#ifndef HOST
/*
 * Keys come through a reader process so the game can think while the
 * player does.  The child copies console keys into a pipe; the parent
 * reads the pipe, and while it searches on the player's time it polls
 * the pipe with fstat, which reports the unread byte count of a pipe
 * (checked once at startup: if it does not, there is no pondering).
 */
int keypipe[2];
int kidpid;
int pipe_ok;

int pipe_bytes()
{
	struct stat sb;

	if (fstat(keypipe[0], &sb) < 0)
		return -1;
	return (int)sb.st_size;
}

void start_reader()
{
	char c;

	kidpid = -1;
	pipe_ok = 0;
	if (pipe(keypipe) < 0)
		return;
	c = 'x';
	write(keypipe[1], &c, 1);
	if (pipe_bytes() == 1)
		pipe_ok = 1;
	read(keypipe[0], &c, 1);
	if (!pipe_ok || pipe_bytes() != 0) {
		pipe_ok = 0;
		return;     /* plain blocking reads from the console */
	}
	kidpid = fork();
	if (kidpid == 0) {
		for (;;) {
			if (read(0, &c, 1) != 1)
				c = 'q';
			write(keypipe[1], &c, 1);
		}
	}
	if (kidpid < 0)
		pipe_ok = 0;
}

void stop_reader()
{
	if (kidpid > 0) {
		kill(kidpid, 9);
		wait((int *)0);
	}
	kidpid = 0;
}

int key_waiting()
{
	if (!pipe_ok)
		return 0;
	return pipe_bytes() > 0;
}
#else
int key_waiting()
{
	return 0;
}
#endif

int getkey()
{
#ifdef HOST
	int k;

	k = getchar();
	if (k == EOF)
		return -1;
	return k;
#else
	char c;
	int n;

	if (kidpid <= 0) {
		if (read(0, &c, 1) != 1)
			return -1;
		return c & 0x7F;
	}
	n = read(keypipe[0], &c, 1);
	if (n != 1)
		return -1;
	return c & 0x7F;
#endif
}

/* think on the player's time: assume they play the move the last
   search expected, and search the reply until a key arrives; the
   transposition table keeps the result for the real search */
void ponder()
{
	unsigned pm;
	int ti;

#ifdef HOST
	return;
#else
	if (kidpid <= 0 || !pipe_ok || over || level < 3 || key_waiting())
		return;
#endif
	ti = (int)(hkey & (long)(TTSIZE - 1));
	pm = 0;
	if (tt_lock[ti] == (unsigned)((hkey >> 16) & 0xFFFFL) && tt_move[ti]
	    && is_legal(tt_move[ti]))
		pm = tt_move[ti];
	pondering = 1;
	if (pm && make(pm)) {
		if (game_state() == G_PLAYING)
			think(MAXPLY - 8, 0L, 0L);
		unmake();
	} else {
		think(MAXPLY - 8, 0L, 0L);
	}
	pondering = 0;
}

void hint()
{
	unsigned m;
	char b[40], t[12];

	show_status("Thinking about a hint...", 0);
	m = cpu_think(level < 3 ? 3 : level - 1);
	if (!m)
		return;
	san_str(m, t);
	b[0] = 0;
	cat(b, "Hint: ");
	cat(b, t);
	show_status(b, 0);
	mark(cur);
	cur = MFROM(m);
	mark(cur);
	flush_board();
}

void start_game()
{
	new_game();
	over = 0;
	hply = 0;
	gstart_ply = 0;
	lastf = -1;
	lastt = -1;
	sel = -1;
	cur = human == WHITE ? 0x14 : 0x64;
	clk[0] = 0L;
	clk[1] = 0L;
	turn_start = now();
	flip = human == BLACK;
	draw_all();
	announce();
}

void play()
{
	int k;

	start_game();
	for (;;) {
		if (!over && side != human) {
			cpu_move();
			continue;
		}
		ponder();
		k = getkey();
		if (k < 0)
			break;
		if (k >= 'A' && k <= 'Z')
			k = k - 'A' + 'a';
		if (((inlen == 0 || inlen == 2) && k >= 'a' && k <= 'h') ||
		    ((inlen == 1 || inlen == 3) && k >= '1' && k <= '8') ||
		    (inlen == 4 && (k == 'q' || k == 'r' || k == 'b' || k == 'n'))) {
			inbuf[inlen++] = k;
			inbuf[inlen] = 0;
			draw_input();
			continue;
		}
		if (k == '\r' || k == '\n') {
			if (inlen >= 4 && !over)
				try_move(parse_move(inbuf));
			else if (inlen)
				show_status("Type a move like e2e4.", 1);
			inlen = 0;
			inbuf[0] = 0;
			draw_input();
			continue;
		}
		if (k == 8 || k == 127 || k == 'x') {
			if (inlen)
				inlen--;
			inbuf[inlen] = 0;
			draw_input();
			continue;
		}
		switch (k) {
		case 'i': move_cursor(-1, 0); break;
		case 'k': move_cursor(1, 0); break;
		case 'j': move_cursor(0, -1); break;
		case 'l': move_cursor(0, 1); break;
		case ' ':
			if (!over)
				space_key();
			break;
		case 'u':
			undo();
			break;
		case 'r':
			flip = !flip;
			draw_labels();
			draw_board();
			break;
		case 't':
			if (!over)
				hint();
			break;
		case 's':
			if (!over) {
				human ^= 1;
				draw_sides();
			}
			break;
		case 'n':
			human = WHITE;
			start_game();
			break;
		case '-':
			if (level > 1) level--;
			draw_sides();
			break;
		case '=':
		case '+':
			if (level < NLEVELS) level++;
			draw_sides();
			break;
		case 'q':
			return;
		}
	}
}

/* ------------------------------------------------------------------ */
/* Test modes (also run inside Coherent by the CI harness)             */

long perft_expect[6][4] = {
	{ 20L, 400L, 8902L, 197281L },
	{ 48L, 2039L, 97862L, 0L },
	{ 14L, 191L, 2812L, 43238L },
	{ 6L, 264L, 9467L, 0L },
	{ 44L, 1486L, 62379L, 0L },
	{ 42L, 0L, 0L, 0L }
};

int selftest()
{
	int i, d, bad;
	long n;
	unsigned m;
	char b[8];

	bad = 0;
	for (i = 0; i < 5; i++) {
		for (d = 1; d <= 2; d++) {
			set_fen(test_fens[i]);
			first[0] = 0;
			n = perft(d, 0);
			if (n != perft_expect[i][d - 1]) {
				printf("selftest: perft pos %d depth %d = %ld, want %ld\n",
				       i + 1, d, n, perft_expect[i][d - 1]);
				bad++;
			}
		}
	}
	/* mate in one: Qxf7# */
	set_fen(test_fens[5]);
	m = think(3, 0L, 0L);
	move_str(m, b);
	if (b[0] != 'h' || b[1] != '5' || b[2] != 'f' || b[3] != '7') {
		printf("selftest: mate in one: got %s\n", b);
		bad++;
	}
	if (bad == 0)
		printf("selftest ok\n");
	return bad;
}

void bench(pos, nodelim, secs)
int pos;
long nodelim, secs;
{
	unsigned m;
	char b[8];
	long t0, t;

	set_fen(test_fens[pos]);
	t0 = now();
	m = think(64, nodelim, secs);
	t = now() - t0;
	move_str(m, b);
	printf("bestmove %s depth %d score %d nodes %ld secs %ld\n",
	       b, think_depth, think_score, nodes, t);
}

#ifdef HOST
#include "hostmain.c"
#else
struct sgttyb tty_saved;

void tty_raw()
{
	struct sgttyb sg;

	gtty(0, &tty_saved);
	gtty(0, &sg);
#ifdef RAWIN
	sg.sg_flags |= RAWIN;
#else
	sg.sg_flags |= RAW;
#endif
#ifdef ECHO
	sg.sg_flags &= ~ECHO;
#endif
	stty(0, &sg);
}

void tty_restore()
{
	stty(0, &tty_saved);
}

main(argc, argv)
int argc;
char *argv[];
{
	int d, pos;
	long n;

	if (argc > 1 && argv[1][0] == '-' && argv[1][1] == 'v') {
		write(1, "chess alive\n", 12);
		start_reader();
		printf("pipe check %d\n", pipe_ok);
		fflush(stdout);
		stop_reader();
		exit(0);
	}
	init_tables();
	init_pst();
	quiet = 1;
	if (argc > 1 && argv[1][0] == '-' && argv[1][1] == 'a') {
		printf("fa attacked=%lx gen=%lx make=%lx unmake=%lx\n", (long)attacked, (long)gen, (long)make, (long)unmake);
		printf("fa eval=%lx mobility=%lx search=%lx quiesce=%lx\n", (long)eval, (long)mobility, (long)search, (long)quiesce);
		printf("fa pick=%lx score_moves=%lx sc_add=%lx sc_sub=%lx\n", (long)pick, (long)score_moves, (long)sc_add, (long)sc_sub);
		printf("fa pl_move=%lx pl_add=%lx pl_del=%lx repetition=%lx\n", (long)pl_move, (long)pl_add, (long)pl_del, (long)repetition);
		printf("fa in_check=%lx check_limits=%lx tt_store=%lx save_sc=%lx\n", (long)in_check, (long)check_limits, (long)tt_store, (long)save_sc);
		printf("fa has_pieces=%lx add_move=%lx add_pawn=%lx think=%lx\n", (long)has_pieces, (long)add_move, (long)add_pawn, (long)think);
		fflush(stdout);
		exit(0);
	}
	if (argc > 1 && argv[1][0] == '-') {
		switch (argv[1][1]) {
		case 'p':
			d = argc > 2 ? atoi(argv[2]) : 3;
			pos = argc > 3 ? atoi(argv[3]) : 1;
			set_fen(test_fens[pos - 1]);
			first[0] = 0;
			n = perft(d, 0);
			printf("perft %d %d = %ld\n", pos, d, n);
			fflush(stdout);
			exit(0);
		case 't':
			exit(selftest() ? 1 : 0);
		case 'b':
			pos = argc > 2 ? atoi(argv[2]) : 1;
			n = argc > 3 ? (long)atoi(argv[3]) * 100L : 2000L;
			bench(pos - 1, n, 0L);
			exit(0);
		case 's':
			n = argc > 2 ? (long)atoi(argv[2]) : 30L;
			bench(0, 0L, n);
			exit(0);
		}
	}
	rs = (unsigned)(now() & 0x7FFFL);
	memfd = open("/dev/mem", 2);
	if (memfd < 0) {
		printf("chess: cannot open /dev/mem\n");
		exit(1);
	}
	quiet = 0;
	tty_raw();
	start_reader();
	play();
	stop_reader();
	fill_rect(0, 0, FB_PITCH, FB_H, 0);
	tty_restore();
	printf("Thanks for playing.\n");
	exit(0);
}
#endif
