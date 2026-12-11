/ indexed-mode probe: the factory assembles this, dumps it with od,
/ and runs both forms from probe3.c to see which one Coherent means
	.globl	bxa_
bxa_:
	ldl	rr6, $ptab_
	ld	r2, $5
	clr	r1
	ldb	rl1, rr6(r2)
	ret	un
	.globl	bxb_
bxb_:
	ldl	rr6, $ptab_
	ld	r2, $5
	clr	r1
	ldb	rl1, r2(rr6)
	ret	un
