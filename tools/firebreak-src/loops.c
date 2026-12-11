/* loops.c - the two hot loops of firebreak.c, alone, to read cc -S */
#define UW unsigned
char pf[24576];
UW cbw[4096];
UW dblt[256];
char ring[4096];
int toff[32];
char tilegfx[256];
int camy;

blit1()
{
	register char *s;
	register UW *o1, *o2;
	int r, j;

	s = pf;
	o1 = cbw;
	for (r = 0; r < 32; r++) {
		o2 = o1 + 64;
		for (j = 0; j < 64; j++)
			*o1++ = *o2++ = dblt[*s++ & 0xFF];
		o1 = o2;
	}
}

tiles1()
{
	register char *d, *t, *g;
	register int *to;
	int sy, wy, c, ln;

	to = toff;
	d = pf;
	for (sy = 0; sy < 384; sy++) {
		wy = camy + sy;
		ln = wy & 7;
		t = &ring[((wy >> 3) & 63) * 64];
		g = &tilegfx[ln];
		for (c = 0; c < 64; c++)
			*d++ = g[to[*t++]];
	}
}
