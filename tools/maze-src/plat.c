/*
 * plat.c - C900 platform layer: the view goes to the hi-res bitmap
 * through /dev/mem (physical 0x3E0000, 1024x800, 128 bytes a row).
 */
#include "ray.h"

#define FB_BASE 0x3E0000L
#define FB_PITCH 128

int open();
int write();
long lseek();

static int memfd = -1;

int plopen()
{
	memfd = open("/dev/mem", 2);
	return memfd;
}

/* clear the whole screen to black, 1 KB at a time */
plclear()
{
	static char z[1024];
	int i;

	lseek(memfd, FB_BASE, 0);
	for (i = 0; i < 100; i++)
		write(memfd, z, 1024);
}

/* copy fb to the screen: one seek and one write per row */
plblit()
{
	int y;
	long off;

	off = FB_BASE + (long)SCR_Y * FB_PITCH + SCR_X;
	for (y = 0; y < VH; y++) {
		lseek(memfd, off, 0);
		write(memfd, fb[y], VWB);
		off += FB_PITCH;
	}
}
