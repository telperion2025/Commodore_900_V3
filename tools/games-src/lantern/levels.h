/*
 * levels.h - cavern table for Lantern Line.
 *
 * A cavern is a grid of rooms (cv_w x cv_h, at most 9). Each room is
 * 24 strings of 32 characters in g_room[], one character per 32x32
 * tile. cv_room[] lists room numbers row by row; -1 is solid rock.
 *
 * Tiles:  ' ' open   '#' rock   '%' soft rock (hammer breaks it)
 *         '=' crumbling ledge    '^' steam vent (floor)
 * Things: 'S' the lantern: start point and exit    'R' trapped crew
 *         'B' bat   'C' blind cricket   'V' stalactite
 *         '$' ore (points)   'P' piton crate (+3 pitons)
 */
#define MAXRM 9

struct cave {
	char *cv_name;
	int cv_w, cv_h;
	int cv_room[MAXRM];
	int cv_wst;      /* water starts this many pixels below the bottom */
	int cv_wrt;      /* frames per pixel of rise */
	int cv_pit;      /* pitons at the start */
};

extern struct cave g_cave[];
extern int g_ncave;
extern char *g_room[];
