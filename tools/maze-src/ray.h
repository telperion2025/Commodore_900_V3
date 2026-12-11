/*
 * ray.h - shared definitions for the maze raycaster.
 *
 * K&R C for Coherent cc on the Z8000: int is 16 bits, no prototypes,
 * no const, no string.h.  Every product that can pass 32767 is done
 * in long.  Positions are 8.8 fixed point (256 = one map cell),
 * directions are 1.14 (16384 = 1.0), angles are 0..1023.
 */

/* view geometry, in screen pixels; one ray per 4-pixel nibble */
#define VWB	48		/* view width in bytes */
#define VW	(VWB * 8)	/* view width in pixels */
#define NRAY	(VWB * 2)	/* rays: two per byte */
#define VH	240		/* view height in rows */
#define VMID	(VH / 2)

/* where the view sits on the 1024x800 screen */
#define SCR_X	((128 - VWB) / 2)	/* byte column of the view */
#define SCR_Y	120			/* first row of the view */

#define MAPW	32
#define MAPH	32

/* map cells */
#define C_EMPTY	0
#define C_WALL	1	/* 1..7: wall textures */
#define C_DOOR	8	/* sliding door, state in doorpos[] */
#define C_SOLID(c)	((c) != C_EMPTY)

#define NTEX	8
#define MAXRUN	24
#define MAXSPR	32

extern unsigned char fb[VH][VWB];	/* the 1-bit view, MSB leftmost */
extern unsigned char map[MAPH][MAPW];
extern unsigned char doorpos[MAPH][MAPW];	/* 0 shut .. 255 open */
extern int zbuf[NRAY];			/* perpendicular distance per ray, 8.8 */

extern int px, py, pang;		/* player: 8.8 cell coords, angle */

/* sprites to draw this frame */
extern int nspr;
extern int sprx[MAXSPR], spry[MAXSPR], sprimg[MAXSPR];
