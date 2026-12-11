/*
 * mb.c - micro benchmarks for the Lantern Line speed work: what a
 * /dev/mem write, a read and a few copy loops cost on Coherent's cc.
 * Timed from outside with mkgamekit's cyc command.
 *   mb MODE N [SZ]
 */
#include <stdio.h>

int open();
int read();
int write();
long lseek();
void exit();
int atoi();

short srcw[4096];
short dstw[4096];
long *tp[32];

void
cpchar(d, s)
char *d, *s;
{
	int i;

	for (i = 0; i < 128; i++)
		d[i] = s[i];
}

void
cplong(d, s)
register long *d, *s;
{
	d[0] = s[0]; d[1] = s[1]; d[2] = s[2]; d[3] = s[3];
	d[4] = s[4]; d[5] = s[5]; d[6] = s[6]; d[7] = s[7];
	d[8] = s[8]; d[9] = s[9]; d[10] = s[10]; d[11] = s[11];
	d[12] = s[12]; d[13] = s[13]; d[14] = s[14]; d[15] = s[15];
	d[16] = s[16]; d[17] = s[17]; d[18] = s[18]; d[19] = s[19];
	d[20] = s[20]; d[21] = s[21]; d[22] = s[22]; d[23] = s[23];
	d[24] = s[24]; d[25] = s[25]; d[26] = s[26]; d[27] = s[27];
	d[28] = s[28]; d[29] = s[29]; d[30] = s[30]; d[31] = s[31];
}

void
cploop(d, s)
register long *d, *s;
{
	register int n;

	for (n = 32; n; n--)
		*d++ = *s++;
}

void
cptile(d, ty)
register long *d;
register int ty;
{
	register long **p;
	register int n;

	p = tp;
	for (n = 32; n; n--)
		*d++ = (*p++)[ty];
}

void
cptile2(d, ty)
register long *d;
int ty;
{
	register long **p;

	p = tp;
	d[0] = p[0][ty]; d[1] = p[1][ty]; d[2] = p[2][ty]; d[3] = p[3][ty];
	d[4] = p[4][ty]; d[5] = p[5][ty]; d[6] = p[6][ty]; d[7] = p[7][ty];
	d[8] = p[8][ty]; d[9] = p[9][ty]; d[10] = p[10][ty]; d[11] = p[11][ty];
	d[12] = p[12][ty]; d[13] = p[13][ty]; d[14] = p[14][ty]; d[15] = p[15][ty];
	d[16] = p[16][ty]; d[17] = p[17][ty]; d[18] = p[18][ty]; d[19] = p[19][ty];
	d[20] = p[20][ty]; d[21] = p[21][ty]; d[22] = p[22][ty]; d[23] = p[23][ty];
	d[24] = p[24][ty]; d[25] = p[25][ty]; d[26] = p[26][ty]; d[27] = p[27][ty];
	d[28] = p[28][ty]; d[29] = p[29][ty]; d[30] = p[30][ty]; d[31] = p[31][ty];
}

int
main(argc, argv)
int argc;
char *argv[];
{
	int fd, n, sz, i;
	char m;
	unsigned long ul;
	long *ls;

	if (argc < 3)
		exit(2);
	m = argv[1][0];
	n = atoi(argv[2]);
	sz = argc > 3 ? atoi(argv[3]) : 128;
	ls = (long *)srcw;
	for (i = 0; i < 32; i++)
		tp[i] = ls + 32 * (i & 7);
	ul = 0xF0000000L;
	ul >>= 4;
	fd = open("/dev/mem", 2);
	for (i = 0; i < n; i++) {
		switch (m) {
		case 'w':       /* lseek + write SZ bytes */
			lseek(fd, 0x3E0000L + 128L * 600, 0);
			write(fd, (char *)dstw, sz);
			break;
		case 'W':       /* write SZ bytes, no seek (fb region stays) */
			if ((i & 15) == 0)
				lseek(fd, 0x3E0000L + 128L * 600, 0);
			write(fd, (char *)dstw, sz);
			break;
		case 'r':
			lseek(fd, 0x3E0000L + 128L * 600, 0);
			read(fd, (char *)dstw, sz);
			break;
		case 's':       /* lseek alone */
			lseek(fd, 0x3E0000L + 128L * 600, 0);
			break;
		case 'c':
			cpchar((char *)dstw, (char *)srcw);
			break;
		case 'l':
			cplong((long *)dstw, (long *)srcw);
			break;
		case 'o':
			cploop((long *)dstw, (long *)srcw);
			break;
		case 't':
			cptile((long *)dstw, i & 31);
			break;
		case 'u':
			cptile2((long *)dstw, i & 31);
			break;
		}
	}
	printf("mb %c %d %d ul %lx\n", m, n, sz, ul);
	exit(0);
}
