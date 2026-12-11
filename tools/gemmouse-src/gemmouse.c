/*
 * gemmouse.c - serial mouse reader for Coherent 0.7.3 on the C900.
 *
 * The old-fashioned way: a user process opens the tty the mouse is
 * plugged into, puts it in raw mode, decodes Mouse Systems 5-byte
 * packets (Genius-style 3-button mouse, 1200 baud 8N1) and draws an
 * XOR arrow straight into the hi-res bitmap (1024x800, 128 bytes
 * per scanline), which the kernel maps into user space.
 *
 * This is the input half of the GEM VDI server; for now it runs
 * standalone:  gemmouse /dev/tty52 NPACKETS
 * and prints the final position and buttons when done.
 *
 * K&R C for Coherent cc: no prototypes, stdio.h + sgtty.h only.
 */
#include <stdio.h>
#include <sgtty.h>

#define FB_W    1024
#define FB_H    800
#define FB_PITCH 128

int open();
int read();
int write();
int close();
void exit();
int atoi();

/* 16x16 arrow, one word per row, MSB = leftmost pixel */
static unsigned arrow[16] = {
	0x8000, 0xC000, 0xE000, 0xF000, 0xF800, 0xFC00, 0xFE00, 0xFF00,
	0xFF80, 0xFC00, 0xEC00, 0xC600, 0x8600, 0x0300, 0x0300, 0x0000
};

/*
 * The kernel maps the bitmap into every process as segments 0x3A
 * (rows 0-511) and 0x3B (rows 512-799), 128 bytes per row (BMS in
 * /usr/include/machine.h), so the arrow is drawn with plain stores.
 */
char *fbrow(row)
int row;
{
	if (row < 512)
		return (char *)0x3A000000L + row * FB_PITCH;
	return (char *)0x3B000000L + (row - 512) * FB_PITCH;
}

/* XOR the arrow at (x,y); calling twice restores the screen */
xorarrow(x, y)
int x, y;
{
	int r, row, sh, col;
	long bits;
	char *p;

	col = x >> 3;
	sh = x & 7;
	for (r = 0; r < 16; r++) {
		row = y + r;
		if (row >= FB_H)
			break;
		bits = ((long)arrow[r]) << (8 - sh);
		p = fbrow(row) + col;
		p[0] ^= (bits >> 16) & 0xFF;
		if (col + 1 < FB_PITCH)
			p[1] ^= (bits >> 8) & 0xFF;
		if (col + 2 < FB_PITCH)
			p[2] ^= bits & 0xFF;
	}
}

int sx(c)
int c;
{
	c &= 0xFF;
	return (c & 0x80) ? c - 256 : c;
}

main(argc, argv)
int argc;
char *argv[];
{
	int tty, n, want, got, i, x, y, b;
	char c, pk[5];
	struct sgttyb sg;

	if (argc < 3) {
		printf("usage: gemmouse tty npackets\n");
		exit(2);
	}
	want = atoi(argv[2]);
	tty = open(argv[1], 2);
	if (tty < 0) {
		printf("gemmouse: cannot open %s\n", argv[1]);
		exit(1);
	}
	gtty(tty, &sg);
	sg.sg_ispeed = sg.sg_ospeed = B1200;
	sg.sg_flags = RAW;
	stty(tty, &sg);

	x = FB_W / 2;
	y = FB_H / 2;
	b = 0;
	xorarrow(x, y);
	for (got = 0; got < want; ) {
		/* resync on the 10000xxx header byte */
		if (read(tty, &c, 1) != 1)
			break;
		if (((c & 0xFF) & 0xF8) != 0x80)
			continue;
		pk[0] = c;
		for (i = 1; i < 5; i++) {
			if (read(tty, &c, 1) != 1)
				break;
			pk[i] = c;
		}
		if (i < 5)
			break;
		xorarrow(x, y);
		x += sx(pk[1]) + sx(pk[3]);
		y -= sx(pk[2]) + sx(pk[4]);
		if (x < 0) x = 0;
		if (x > FB_W - 1) x = FB_W - 1;
		if (y < 0) y = 0;
		if (y > FB_H - 1) y = FB_H - 1;
		b = (~pk[0]) & 7;
		xorarrow(x, y);
		got++;
	}
	printf("gemmouse x=%d y=%d b=%d packets=%d\n", x, y, b, got);
	exit(0);
}
