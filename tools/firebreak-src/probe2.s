/ encoding probe: assembled and dumped with od by the factory
	.globl	prb_
prb_:
	ldb	rh4, rr6(r1)
	ldl	rr8(128), rr4
	ld	r4, rr6(r1)
	ldl	rr2, (rr10)
	clr	r1
	ret	un
