/ fbasm.s - Firebreak inner loops in Z8000 assembly for Coherent's as.
/ Called from C with no arguments; parameters are passed in globals.
/ Saves and restores r6-r13 like the code cc generates.

/ dblit: pixel-double dbrows_ playfield rows of 64 bytes from dbsrc_
/ into dbdst_, each row written twice (two screen rows of 128 bytes).
	.globl	dblit_
dblit_:
	sub	r15, $16
	ldm	(rr14), r6, $8
	ldl	rr10, dbsrc_
	ldl	rr8, dbdst_
	ld	r12, dbrows_
L101:
	ldl	rr4, rr8
	add	r5, $128
	ld	r13, $64
L102:
	ldb	rl1, (rr10)
	inc	r11, $1
	clrb	rh1
	add	r1, r1
	ldl	rr2, $dblt_
	add	r3, r1
	ld	r0, (rr2)
	ld	(rr8), r0
	inc	r9, $2
	ld	(rr4), r0
	inc	r5, $2
	djnz	r13, L102
	ldl	rr8, rr4
	djnz	r12, L101
	ldm	r6, (rr14), $8
	add	r15, $16
	ret	un

/ trow: one playfield row of 64 tile bytes: trdst_[c] = trlut_[trsrc_[c]]
	.globl	trow_
trow_:
	sub	r15, $16
	ldm	(rr14), r6, $8
	ldl	rr10, trsrc_
	ldl	rr8, trdst_
	ldl	rr6, trlut_
	ld	r13, $64
L201:
	ldb	rl1, (rr10)
	inc	r11, $1
	clrb	rh1
	ldl	rr2, rr6
	add	r3, r1
	ldb	rl0, (rr2)
	ldb	(rr8), rl0
	inc	r9, $1
	djnz	r13, L201
	ldm	r6, (rr14), $8
	add	r15, $16
	ret	un
