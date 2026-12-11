/*
 * tw.h - TIDEWATCH, a mystery-terminal game for the Commodore 900.
 *
 * K&R C for Coherent 0.7.3 cc: no prototypes, stdio.h only, int is
 * 16 bits.  Everything that can pass 32767 is a long.
 */

#define FB_W     1024
#define FB_H     800
#define FB_PITCH 128
#define FB_BASE  0x3E0000L
#define BANDH    16
#define NBANDS   50

/* text flags for gtext() */
#define T_INV    1      /* inverse video */
#define T_BOLD   2      /* smeared one pixel right */
#define T_UL     4      /* underline */

/* screen modes */
#define M_TITLE  0
#define M_TERM   1
#define M_SCHEM  2
#define M_SCOPE  3
#define M_END    4

/* terminal geometry (8x16 cells) */
#define TCOLS    96
#define TROWS    40
#define TX       128    /* left edge, pixels (multiple of 8) */
#define TY       64     /* top edge, pixels (multiple of 16) */

/* key codes beyond ASCII */
#define K_TICK   (-1)   /* one-second timer tick, no key */
#define K_EOF    (-2)

/* game clock: 03:10:00 at the start, high water at 03:50:00 */
#define START_SECS  11400L     /* 03:10:00 */
#define HW_SECS     13800L     /* 03:50:00 */
#define TRIP_PENALTY 120L      /* seconds lost to a breaker trip */

/* relays (schematic) */
#define NRELAY   8

struct state {
	int magic;
	int keeper;        /* said the boat's name */
	int decoded;       /* read LOG.7 in clear */
	int gate;          /* gate 2 closed */
	int lamp;          /* beacon locked and lit */
	int relay[NRELAY]; /* 1 = closed */
	int trips;         /* breaker trips so far */
	int misses;        /* unknown verbs in a row */
	int authfail;      /* bad auth words */
	int freq, phase;   /* scope oscillator */
	int tfreq, tphase; /* the shore light's sync */
	int readmask;      /* which files have been read */
	long elapsed;      /* game seconds since 03:10:00 */
	long penalty;      /* seconds lost to trips */
	int ending;        /* 0 = playing */
	int seed;
};

extern struct state st;
extern unsigned char band[];
extern int bandy;
extern int mode;
extern unsigned char font8x16[];
extern char tbuf[TROWS][TCOLS + 1];
extern char inbuf[];
extern int inlen;

/* gfx.c */
int fbopen();
void fbclose();
void present();
void redraw();
void markdirty();
void markall();
void pset();
void hspan();
void hline();
void vline();
void gline();
void grect();
void gfill();
void gtext();
void gtextc();
void gbigtext();
void gcircle();
void fbcopy();
int sine();

/* term.c */
void tclear();
void tputs();
void tputc();
void tnl();
void tline();
void drawterm();
int dat_print();

/* tw.c */
int getkey();
long now();
void clockstr();
int s_len();
int s_eq();
void s_cpy();
void s_cat();
void s_num();
void s_up();
int s_atoi();
void spend();
void tick();

/* schem.c */
void schem_run();
void drawschem();
int bus_live();
int lamp_power();
int gate_power();

/* scope.c */
void scope_run();
void drawscope();
