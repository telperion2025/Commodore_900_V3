/* assembler-syntax probe: cc -S shows how Coherent writes indexed modes */
char tab[256];
int f(i)
register int i;
{
	register char *p;

	p = tab;
	return p[i];
}
