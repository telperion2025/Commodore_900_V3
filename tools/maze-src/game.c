/*
 * game.c - maze raycaster: level setup and the benchmark driver.
 *   ray bench N [noblit]   render N frames turning on the spot
 */
#include <stdio.h>
#include "ray.h"

int atoi();
void exit();
long time();
int plopen();

static char *lvl[16] = {
"################################",
"#......#...........#...........#",
"#......#...........#...........#",
"#..P...D...........D...........#",
"#......#...........#...........#",
"#......#####%%%%####...........#",
"#..........%.......%...........#",
"#..........%.......%....&&&....#",
"###D########.......%....&.&....#",
"#..........%.......%....&&&....#",
"#..........%%%%D%%%%...........#",
"#..............................#",
"#$$$$$$$.......................#",
"#......$.......................#",
"#......$.......................#",
"################################"
};

loadlvl()
{
	int x, y, c;

	for (y = 0; y < MAPH; y++)
		for (x = 0; x < MAPW; x++) {
			c = y < 16 ? lvl[y][x] : '#';
			if (c == '.' || c == 'P')
				map[y][x] = C_EMPTY;
			else if (c == '%')
				map[y][x] = 2;
			else if (c == '&')
				map[y][x] = 3;
			else if (c == '$')
				map[y][x] = 5;
			else if (c == 'D')
				map[y][x] = C_DOOR;
			else
				map[y][x] = 1;
			if (c == 'P') {
				px = x * 256 + 128;
				py = y * 256 + 128;
			}
		}
	doorpos[3][7] = 128;
	nspr = 2;
	sprx[0] = 12 * 256 + 128; spry[0] = 3 * 256 + 128; sprimg[0] = 0;
	sprx[1] = 9 * 256 + 128;  spry[1] = 2 * 256 + 128; sprimg[1] = 1;
}

main(argc, argv)
int argc;
char *argv[];
{
	int n, i, blit;
	long t0, t1;

	if (argc == 2) {
		/* arithmetic probe: how does this cc shift and divide? */
		t0 = -1000L;
		printf("probe a=%ld b=%ld c=%ld d=%d e=%d\n", t0 >> 4, (t0 * 3) >> 4,
			t0 / 16, (int)(t0 >> 4), -100 >> 2);
		t1 = 0x12345L;
		printf("probe f=%d g=%ld h=%d\n", (int)t1 & 255, t1 >> 8, (int)(t1 >> 8));
		exit(0);
	}
	if (argc < 3) {
		printf("usage: ray bench N [noblit]\n");
		exit(2);
	}
	n = atoi(argv[2]);
	blit = argc < 4;
	rinit();
	loadlvl();
	if (plopen() < 0) {
		printf("ray: cannot open /dev/mem\n");
		exit(1);
	}
	if (blit)
		plclear();
	t0 = time((long *)0);
	for (i = 0; i < n; i++) {
		pang = (i * 8) & 1023;
		render();
		if (blit)
			plblit();
	}
	t1 = time((long *)0);
	printf("ray bench frames=%d blit=%d secs=%ld\n", n, blit, t1 - t0);
	exit(0);
}
