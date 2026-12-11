/* sigt.c - signal delivery and return probe for Coherent on the C900 */
#include <stdio.h>
#include <signal.h>
int getpid();
int kill();
int alarm();
int pause();
void exit();
int got;
int h()
{
	signal(SIGINT, h);
	got++;
	return 0;
}
int ha()
{
	signal(SIGALRM, ha);
	got++;
	return 0;
}
long work(n)
int n;
{
	long s;
	int j, neg;

	s = 0;
	neg = 0;
	for (j = 0; j < n; j++) {
		s += j;
		if (s < 0)
			neg++;
		if ((j & 7) == 3)
			s -= 2;
	}
	return s + neg;
}
main()
{
	int i, pid, rounds;
	long ref, v;

	pid = getpid();
	signal(SIGINT, h);
	for (i = 0; i < 5; i++)
		kill(pid, SIGINT);
	printf("sigt kill got=%d\n", got);
	signal(SIGALRM, ha);
	alarm(1);
	pause();
	printf("sigt pause got=%d\n", got);
	ref = work(30000);
	rounds = 0;
	signal(SIGALRM, ha);
	alarm(1);
	i = got;
	while (got == i) {
		v = work(30000);
		rounds++;
		if (v != ref) {
			printf("sigt BAD v=%ld ref=%ld\n", v, ref);
			exit(1);
		}
	}
	printf("sigt async got=%d rounds=%d ok\n", got, rounds);
	printf("sigt DONE\n");
	exit(0);
}
