/*
 * plat.c - the machine underneath: screen, keyboard and clock.
 *
 * On Coherent the hi-res bitmap is reached through /dev/mem at physical
 * 0x3E0000 (1024x800, 128 bytes a line, 1 = lit). The keyboard is read
 * without blocking the old-fashioned way: a child process does blocking
 * reads on the raw tty and appends each key to a scratch file; the game
 * polls that file's size with fstat() and reads whatever is new.
 *
 * Built with -DHOST (gcc) it instead keeps the bitmap in memory, takes
 * keys from a script and saves PBM snapshots, for testing off-machine.
 */
#include "lr.h"

#ifdef HOST
#include <stdlib.h>
#include <string.h>

static unsigned char hfb[PITCH * SCRH];
static char *hkeys;
static long hframe;
static int hshot;
static char *hprefix = "shot";
static int hwait;
long hbytes, hputs, hgets;

int
pl_init(argc, argv)
int argc;
char **argv;
{
	hkeys = argc > 1 ? argv[1] : "";
	if (argc > 2)
		hprefix = argv[2];
	return 0;
}

void
pl_snap()
{
	char name[256];
	FILE *f;

	sprintf(name, "%s-%02d.pbm", hprefix, hshot++);
	f = fopen(name, "wb");
	if (!f)
		return;
	fprintf(f, "P4\n%d %d\n", SCRW, SCRH);
	fwrite(hfb, 1, sizeof hfb, f);
	fclose(f);
}

void
pl_done()
{
	pl_snap();
	if (getenv("LRSTATS"))
		fprintf(stderr, "frames %ld bytes %ld puts %ld gets %ld (per frame %ld / %ld / %ld)\n",
		    hframe, hbytes, hputs, hgets, hbytes / (hframe ? hframe : 1),
		    hputs / (hframe ? hframe : 1), hgets / (hframe ? hframe : 1));
}

/* the host screen is always mapped */
char *
pl_row(y)
int y;
{
	if (y < 0 || y >= SCRH)
		abort();
	hputs++;
	return (char *)hfb + y * PITCH;
}

void
pl_put(off, buf, n)
long off;
char *buf;
int n;
{
	if (off < 0 || off + n > (long)sizeof hfb)
		abort();
	memcpy(hfb + off, buf, n);
	hbytes += n;
	hputs++;
}

void
pl_get(off, buf, n)
long off;
char *buf;
int n;
{
	memcpy(buf, hfb + off, n);
	hgets++;
}

/* script: one char per frame; '.' no key, '!' snapshot, '_' space,
 * '~' wait 20 frames, '$' end the run */
int
pl_key()
{
	int c;

	for (;;) {
		if (hwait > 0) {
			hwait--;
			return -1;
		}
		c = *hkeys;
		if (!c) {
			pl_done();
			exit(0);
		}
		hkeys++;
		if (c == '!') {
			pl_snap();
			continue;
		}
		if (c == '~') {
			hwait = 20;
			return -1;
		}
		if (c == '.')
			return -1;
		if (c == '_')
			return ' ';
		if (c == '$') {
			pl_done();
			exit(0);
		}
		return c;
	}
}

long
pl_time()
{
	return hframe / 10;
}

void
pl_frame()
{
	hframe++;
}

int pl_fps;

#else /* Coherent */

#include <sgtty.h>
#include <sys/types.h>
#include <sys/stat.h>

#define FB_BASE	0x3E0000L

int open();
int creat();
int read();
int write();
int close();
long lseek();
int fork();
int kill();
int wait();
int unlink();
int getpid();
long time();
void exit();
char *mktemp();

static int memfd = -1, keyfd = -1;
static int kidpid = -1;
static long keyseen;
static struct sgttyb oldtty;
static char kname[] = "/tmp/lrkXXXXXX";
static int direct = 1;

/*
 * Coherent maps the hi-res bitmap into every process as segments 0x3A
 * (rows 0-511) and 0x3B (rows 512-799), so rows are written in place.
 * 'lifts -m' goes through /dev/mem instead (pl_row then answers 0).
 */
char *
pl_row(y)
int y;
{
	if (!direct)
		return (char *)0;
	if (y < 512)
		return (char *)0x3A000000L + ((unsigned)y << 7);
	return (char *)0x3B000000L + ((unsigned)(y - 512) << 7);
}

int
pl_init(argc, argv)
int argc;
char **argv;
{
	struct sgttyb t;
	int w, i;
	char c, *a;

	for (i = 1; i < argc; i++)
		if (argv[i][0] == '-')
			for (a = argv[i] + 1; *a; a++)
				if (*a == 'm')
					direct = 0;
	memfd = open("/dev/mem", 2);
	if (memfd < 0) {
		printf("lifts: cannot open /dev/mem (run as root)\n");
		return -1;
	}
	mktemp(kname);
	w = creat(kname, 0600);
	keyfd = open(kname, 0);
	unlink(kname);
	if (w < 0 || keyfd < 0) {
		printf("lifts: cannot make the key file in /tmp\n");
		return -1;
	}
	gtty(0, &oldtty);
	gtty(0, &t);
	t.sg_flags |= RAW;
	t.sg_flags &= ~ECHO;
	stty(0, &t);
	kidpid = fork();
	if (kidpid == 0) {
		close(keyfd);
		close(memfd);
		for (;;) {
			if (read(0, &c, 1) == 1)
				write(w, &c, 1);
		}
	}
	close(w);
	keyseen = 0;
	return 0;
}

void
pl_done()
{
	if (kidpid > 0) {
		kill(kidpid, 9);
		wait((int *)0);
	}
	stty(0, &oldtty);
}

void
pl_put(off, buf, n)
long off;
char *buf;
int n;
{
	lseek(memfd, FB_BASE + off, 0);
	write(memfd, buf, n);
}

void
pl_get(off, buf, n)
long off;
char *buf;
int n;
{
	lseek(memfd, FB_BASE + off, 0);
	read(memfd, buf, n);
}

int
pl_key()
{
	struct stat st;
	char c;

	if (fstat(keyfd, &st) < 0)
		return -1;
	if (st.st_size <= keyseen)
		return -1;
	if (read(keyfd, &c, 1) != 1)
		return -1;
	keyseen++;
	return c & 0x7F;
}

long
pl_time()
{
	return time((long *)0);
}

/*
 * Frame pacing. Coherent's only clock here is time(), one-second steps,
 * so count the frames in each second and size a busy-wait to hold the
 * game near FPS whatever the view costs to draw.
 */
#define FPS	20
static long spin, psec;
static int nfr;
int pl_fps;

void
pl_frame()
{
	long t, i;

	for (i = spin; i > 0; i--)
		;
	nfr++;
	t = time((long *)0);
	if (t == psec)
		return;
	if (psec && t == psec + 1) {
		pl_fps = nfr;
		if (nfr > FPS + 1)
			spin += (spin + 200L) * (nfr - FPS) / FPS;
		else if (nfr < FPS - 1)
			spin = spin * nfr / (2 * FPS);
		if (spin > 2000000L)
			spin = 2000000L;
	}
	psec = t;
	nfr = 0;
}

#endif
