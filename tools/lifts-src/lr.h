/*
 * lr.h - Lifts and Robots, a platform puzzler for the Commodore 900
 * hi-res screen under Coherent 0.7.3.
 *
 * K&R C for Coherent's cc (no prototypes, no const, no void *).
 * int is 16 bits on the Z8001: screen offsets and times are long.
 * External names are kept unique in their first seven characters.
 */
#include <stdio.h>

/* ---- screen */
#define SCRW	1024
#define SCRH	800
#define PITCH	128		/* bytes per scanline */
#define PY0	32		/* top of the play area */
#define PLH	640		/* play area height (20 tile rows) */
#define SBY	672		/* status bar top */
#define BANDH	80		/* rows in the compose buffer */

/* ---- room grid */
#define TS	32
#define MW	32
#define MH	20
#define NSTO	4		/* storeys per room */
#define NROOM	33		/* 32 rooms + the core */
#define CORE	32
#define NSHAFT	8
#define NLEVEL	5
#define NBOARD	8
#define MAXF	8		/* furniture per room */
#define MAXB	4		/* robots per room */
#define MAXL	3		/* platform lifts per room */
#define NITEM	72		/* hidden items */

/* floor row of storey s */
#define FROW(s)	(4 + 5 * (s))

/* tiles */
#define T_EMPTY	0
#define T_FLOOR	1
#define T_WALL	2
#define T_RAIL	3
#define T_PIPEH	4
#define T_PIPEV	5
#define T_PORT	6
#define T_VENT	7
#define T_WATER	8
#define T_BULK	9
#define T_CABLE	10
#define T_LAMP	11
#define T_GAUGE	12
#define T_RAILR	13

/* views */
#define V_TITLE	0
#define V_ROOM	1
#define V_SHAFT	2
#define V_TERM	3
#define V_END	4

/* items hidden in furniture */
#define IT_NONE	0
#define IT_JAM	100
#define IT_RESET 101

struct room {
	char	*name;
	int	gap;		/* between shaft gap and gap+1 */
	int	lev;		/* level 0 (top) .. 4 */
	int	dl, dr;		/* door storey left/right, -1 = none */
	int	bl, br;		/* bulkhead: 0 open, 1..8 board, 9 all */
	char	*fl[NSTO];	/* floor rows: = floor, space gap, L lift, ~ water */
	char	*obj;		/* furniture: letter storey col col */
	char	*bots;		/* robots: type storey colA colB */
	char	*deco;		/* decoration: letter storey col col */
};

/* art.c */
extern int ntiles;
extern unsigned tiles[], plspr[], rbspr[], font[];
extern char furnch[];
extern int furnw[], furnh[], furnt[];
extern char *furnname[];

/* plat.c */
int	pl_init();
void	pl_done();
void	pl_put();
void	pl_get();
char	*pl_row();
extern int pl_fps;
int	pl_key();
long	pl_time();
void	pl_frame();

/* gfx.c */
extern char gband[];
extern int gbx0, gbx1, gby0, gby1, gbw;
void	g_init();
void	g_paint();
void	g_rect();
void	g_box();
void	g_hline();
void	g_vline();
void	g_spr();
void	g_text();
int	g_tlen();
void	g_tiles();
void	g_dirty();
void	g_flush();
void	g_num();
extern char g_nbuf[];

/* world.c */
extern struct room rooms[];
extern char wmap[MH][MW];
extern int wnf, wfx[], wfy[], wft[], wfn[], wfr[];
extern int wvs, wvc, wvk;
extern int bdin[], bdout[], rmreg[];
extern char *bdcell[], *bdneed[];
extern int wnl, wlc[], wltop[], wlbot[];
extern int wnb, wbt[], wbs[], wba[], wbb[];
void	w_build();
int	w_room();
int	w_sealed();

/* game.c */
extern int gview, curroom, curshaft, curlev;
extern int boards[], nhave;
extern long gclock;
extern int ndeath;
extern char fsrch[NROOM][MAXF], fitem[NROOM][MAXF];
extern int itkind[];
extern int ihave[];
void	sc_draw();
void	msg();

/* puzzle.c */
void	pz_init();
void	pz_draw();
int	pz_key();
int	pz_solved();
int	pz_count();
void	pz_name();
