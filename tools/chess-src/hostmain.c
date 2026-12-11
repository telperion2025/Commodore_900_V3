/*
 * hostmain.c - host-only driver for chess.c (cc -DHOST chess.c).
 * Not used on Coherent.  Adds FEN input, a UCI loop for engine
 * matches, PBM screen dumps and scripted play from stdin.
 *
 *   chess -t                     self-test (same as on Coherent)
 *   chess -p DEPTH [POS|-f FEN]  perft
 *   chess -b NODES [-f FEN]      search with a node limit
 *   chess -u                     UCI engine
 *   chess -x OUT.pbm [-h]        play from stdin, dump the screen
 *                                (-h: you play black)
 */

void dump_pbm(path)
char *path;
{
	FILE *f;
	int i;

	f = fopen(path, "wb");
	if (!f)
		return;
	fprintf(f, "P4\n1024 800\n");
	/* PBM: 1 = black; our bitmap: 1 = lit (white) */
	for (i = 0; i < FB_PITCH * FB_H; i++)
		fputc(~fbmem[i] & 0xFF, f);
	fclose(f);
}

void uci_position(line)
char *line;
{
	char *p;
	unsigned m;

	p = strstr(line, "startpos");
	if (p) {
		new_game();
	} else {
		p = strstr(line, "fen ");
		if (!p)
			return;
		set_fen(p + 4);
	}
	p = strstr(line, " moves ");
	if (!p)
		return;
	p += 7;
	while (*p) {
		while (*p == ' ')
			p++;
		if (!*p || *p == '\n')
			break;
		m = parse_move(p);
		if (!m)
			break;
		make(m);
		/* keep the history short so repetition checks stay valid */
		while (*p && *p != ' ')
			p++;
	}
}

void uci()
{
	char line[8192];
	char b[8];
	char *p;
	long nl, mt, wt, bt;
	int dl;
	unsigned m;

	setvbuf(stdout, 0, _IONBF, 0);
	new_game();
	while (fgets(line, sizeof line, stdin)) {
		if (!strncmp(line, "uci", 3) && (line[3] == '\n' || line[3] == '\r')) {
			printf("id name C900 Chess\nid author Commodore_900_V3\nuciok\n");
		} else if (!strncmp(line, "isready", 7)) {
			printf("readyok\n");
		} else if (!strncmp(line, "ucinewgame", 10)) {
			new_game();
		} else if (!strncmp(line, "setoption name Book value false", 31)) {
			book_on = 0;
		} else if (!strncmp(line, "position", 8)) {
			uci_position(line);
		} else if (!strncmp(line, "go", 2)) {
			nl = 0;
			mt = 0;
			dl = 64;
			wt = bt = 0;
			if ((p = strstr(line, "nodes ")))
				nl = atol(p + 6);
			if ((p = strstr(line, "depth ")))
				dl = atoi(p + 6);
			if ((p = strstr(line, "movetime ")))
				mt = atol(p + 9);
			m = book_move();
			if (!m) {
				m = think(dl, nl, mt ? (mt + 999) / 1000 : 0L);
				printf("info depth %d score cp %d nodes %ld\n",
				       think_depth, think_score, nodes);
			}
			move_str(m, b);
			printf("bestmove %s\n", m ? b : "0000");
		} else if (!strncmp(line, "quit", 4)) {
			break;
		}
	}
}

int main(argc, argv)
int argc;
char **argv;
{
	int i, d, pos, black;
	long n;
	char *fen;

	init_tables();
	init_pst();
	quiet = 1;
	fen = 0;
	pos = 1;
	black = 0;
	for (i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "-f") && i + 1 < argc)
			fen = argv[++i];
		if (!strcmp(argv[i], "-h"))
			black = 1;
	}
	if (argc > 1 && !strcmp(argv[1], "-t"))
		return selftest() ? 1 : 0;
	if (argc > 2 && !strcmp(argv[1], "-p")) {
		d = atoi(argv[2]);
		if (argc > 3 && argv[3][0] != '-')
			pos = atoi(argv[3]);
		if (fen)
			set_fen(fen);
		else
			set_fen(test_fens[pos - 1]);
		first[0] = 0;
		n = perft(d, 0);
		printf("perft %ld\n", n);
		return 0;
	}
	if (argc > 2 && !strcmp(argv[1], "-b")) {
		n = atol(argv[2]);
		set_fen(fen ? fen : initial_fen);
		{
			unsigned m;
			char b[8];
			m = think(64, n, 0L);
			move_str(m, b);
			printf("bestmove %s depth %d score %d nodes %ld\n",
			       b, think_depth, think_score, nodes);
		}
		return 0;
	}
	if (argc > 1 && !strcmp(argv[1], "-u")) {
		rs = (unsigned)(time(0) & 0x7FFF);
		uci();
		return 0;
	}
	if (argc > 2 && !strcmp(argv[1], "-x")) {
		dumpfile = argv[2];
		quiet = 0;
		if (black)
			human = BLACK;
		play();
		dump_pbm(dumpfile);
		return 0;
	}
	fprintf(stderr, "usage: see hostmain.c\n");
	return 2;
}
