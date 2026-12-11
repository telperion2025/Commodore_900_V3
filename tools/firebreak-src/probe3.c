/* run one indexed-load form (1 or 2); prints tab[5] = 105 when right */
char ptab[16];
int bxa(), bxb();
main(argc, argv)
int argc;
char *argv[];
{
	int i;

	for (i = 0; i < 16; i++)
		ptab[i] = 100 + i;
	if (argv[1][0] == '1')
		printf("probe form1 gives %d\n", bxa());
	else
		printf("probe form2 gives %d\n", bxb());
	exit(0);
}
