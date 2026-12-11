/*
 * gkhost.c - host test backend for gamekit (-DGKHOST, modern cc only;
 * never built by Coherent). The screen is an in-memory 1024x800
 * bitmap; keys and screenshots come from a script named by $GKSCRIPT:
 *
 *   FRAME KEYS       deliver KEYS at that frame ('_' = space)
 *   FRAME !NAME      write the screen to NAME.pbm at that frame
 *   FRAME quit       exit the program
 *
 * One frame = one gk_poll() call.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "gk.h"

static unsigned char fb[GK_PITCH * GK_H];
static FILE *sf;
static long frame;
static long nf = -1;
static char nl[256];

int gh_open()
{
	char *p = getenv("GKSCRIPT");

	memset(fb, 0, sizeof fb);
	sf = p ? fopen(p, "r") : 0;
	return 0;
}

void gh_band(int y, int n, char *buf)
{
	memcpy(fb + y * GK_PITCH, buf, n * GK_PITCH);
}

void gh_shot(char *name);
static void dump(const char *name)
{
	char path[300];
	FILE *f;

	snprintf(path, sizeof path, "%s.pbm", name);
	f = fopen(path, "wb");
	fprintf(f, "P4\n1024 800\n");
	fwrite(fb, 1, sizeof fb, f);
	fclose(f);
	fprintf(stderr, "gkhost: frame %ld -> %s\n", frame, path);
}

static int nextline(void)
{
	char *sp;

	while (sf && fgets(nl, sizeof nl, sf)) {
		nl[strcspn(nl, "\r\n")] = 0;
		if (!nl[0] || nl[0] == '#')
			continue;
		nf = strtol(nl, &sp, 10);
		memmove(nl, sp + 1, strlen(sp + 1) + 1);
		return 1;
	}
	nf = -1;
	return 0;
}

int gh_poll(char *buf, int max)
{
	int got = 0, i;

	if (nf < 0 && frame == 0)
		nextline();
	while (nf >= 0 && nf <= frame) {
		if (nl[0] == '!')
			dump(nl + 1);
		else if (strcmp(nl, "quit") == 0) {
			fprintf(stderr, "gkhost: quit at frame %ld\n", frame);
			exit(0);
		} else
			for (i = 0; nl[i] && got < max; i++)
				buf[got++] = nl[i] == '_' ? ' ' : nl[i];
		nextline();
	}
	frame++;
	if (frame > 200000) {
		fprintf(stderr, "gkhost: frame limit\n");
		exit(1);
	}
	return got;
}

void gh_shot(char *name)
{
	dump(name);
}
