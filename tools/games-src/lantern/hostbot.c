/*
 * hostbot.c - host-only autopilot for testing Lantern Line routes
 * (-DGKHOST builds only; never part of the Coherent build).
 * $GKBOT names a file of steps, run one after another:
 *   go X | fall | fire [l|r] | up Y | down Y | off l|r | ham | wait N
 *   shot NAME | say TEXT
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern int p_x, p_y, p_st, p_vy, r_len, pt_on, crew_on, pitons, lives;
extern long frame, score, wlev;
extern int rm_c, rm_r;
void gh_shot(char *);

static FILE *bf;
static char cur[128];
static int have, t0, stuck, lastx, lasty;

static int nexts(void)
{
	while (bf && fgets(cur, sizeof cur, bf)) {
		cur[strcspn(cur, "\r\n")] = 0;
		if (cur[0] && cur[0] != '#') {
			fprintf(stderr, "bot: [%ld] %s   (x%d y%d st%d pit%d crew%d lv%d)\n",
			    frame, cur, p_x, p_y, p_st, pitons, crew_on, lives);
			t0 = (int)frame;
			stuck = 0;
			return 1;
		}
	}
	fprintf(stderr, "bot: script done at frame %ld (x%d y%d st%d crew%d lv%d score %ld)\n",
	    frame, p_x, p_y, p_st, crew_on, lives, score);
	exit(0);
}

int botkeys(char *kb)
{
	int n = 0, a = 0;
	char op[16], arg[64];

	if (!bf) {
		bf = fopen(getenv("GKBOT"), "r");
		nexts();
	}
	for (;;) {
		op[0] = arg[0] = 0;
		sscanf(cur, "%15s %63s", op, arg);
		a = atoi(arg);
		if (frame - t0 > 600) {
			fprintf(stderr, "bot: TIMEOUT on '%s'\n", cur);
			exit(2);
		}
		if (!strcmp(op, "go")) {
			if (p_st != 0) return 0;
			if (p_vy != 0 || p_y != lasty) {   /* still falling */
				lasty = p_y;
				return 0;
			}
			/* a press keeps her walking for HOLD frames (24 px) */
			if (p_x < a - 26) { kb[n++] = 'd'; }
			else if (p_x > a + 26) { kb[n++] = 'a'; }
			else if (frame - t0 > 2 && lastx == p_x) {
				if (p_x < a - 10 && p_x > a - 40) kb[n++] = 'd';
				else if (p_x > a + 10 && p_x < a + 40) kb[n++] = 'a';
				else { nexts(); continue; }
			}
			if (p_x == lastx && ++stuck > 60) {
				fprintf(stderr, "bot: STUCK at x%d going to %d\n", p_x, a);
				exit(2);
			}
			if (p_x != lastx) stuck = 0;
			lastx = p_x;
			return n;
		}
		if (!strcmp(op, "drop")) {
			/* edge forward until she starts to fall */
			if (p_vy > 0 || frame - t0 > 20) { nexts(); continue; }
			if (frame - t0 > 3) kb[n++] = arg[0] == 'l' ? 'a' : 'd';
			return n;
		}
		if (!strcmp(op, "fall")) {
			if (p_st == 0 && p_vy == 0 && frame - t0 > 2) { nexts(); continue; }
			return 0;
		}
		if (!strcmp(op, "fire")) {
			if (frame == t0) {
				if (arg[0] == 'l') kb[n++] = 'a';
				if (arg[0] == 'r') kb[n++] = 'd';
				kb[n++] = ' ';
				return n;
			}
			if (!pt_on) { nexts(); continue; }
			return 0;
		}
		if (!strcmp(op, "up")) {
			if (p_st != 1 || p_y <= a || r_len <= 20) { nexts(); continue; }
			kb[n++] = 'w';
			return n;
		}
		if (!strcmp(op, "down")) {
			if (p_st != 1 || p_y >= a) { nexts(); continue; }
			kb[n++] = 's';
			return n;
		}
		if (!strcmp(op, "off")) {
			if (p_st == 0) { nexts(); continue; }
			kb[n++] = arg[0] == 'l' ? 'a' : 'd';
			return n;
		}
		if (!strcmp(op, "grab")) {
			if (p_st == 1) { nexts(); continue; }
			kb[n++] = 'w';
			return n;
		}
		if (!strcmp(op, "ham") || !strcmp(op, "dig")) {
			if (frame == t0) {
				if (op[0] == 'd') kb[n++] = 's';
				kb[n++] = 'h';
				return n;
			}
			if (frame - t0 > 4) { nexts(); continue; }
			return 0;
		}
		if (!strcmp(op, "wait")) {
			if (frame - t0 >= a) { nexts(); continue; }
			return 0;
		}
		if (!strcmp(op, "shot")) {
			gh_shot(arg);
			nexts();
			continue;
		}
		if (!strcmp(op, "expect")) {
			if (!strcmp(arg, "crew") && !crew_on) {
				fprintf(stderr, "bot: EXPECT crew failed\n");
				exit(3);
			}
			nexts();
			continue;
		}
		fprintf(stderr, "bot: unknown step '%s'\n", cur);
		exit(2);
	}
}
