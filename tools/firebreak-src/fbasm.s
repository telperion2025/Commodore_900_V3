/ fbasm.s - Firebreak inner loops in Z8000 assembly for Coherent's as.
/ Called from C with no arguments; parameters are passed in globals.
/ Saves and restores r6-r13 like the code cc generates.
/ Each loop reads four source bytes with one ldl, looks each byte up
/ with a based-indexed load and stores four or eight bytes at a time.
/ Coherent as writes based-indexed as index(base), e.g. r1(rr6): the
/ other order assembles silently and faults (checked with a probe).
/ r1 is the lookup index: only rl1 is ever loaded, so rh1 stays 0.
/ Every buffer is word aligned (the C side declares them as UW arrays).

/ ncnt_ is the number of 4-byte groups to do (1-16 per row).
/
/ dblit: pixel-double ncnt_*4 playfield bytes from dbsrc_ into two
/ screen rows at dbdst_ (the second 128 bytes below the first).
/ dbhi_/dblo_ give the high and low byte of each doubled source byte.
	.globl	dblit_
dblit_:
	sub	r15, $16
	ldm	(rr14), r6, $8
	ldl	rr10, dbsrc_
	ldl	rr8, dbdst_
	ldl	rr6, $dbhi_
	ldl	rr12, $dblo_
	clr	r1
	ld	r0, ncnt_
L101:
	ldl	rr2, (rr10)
	inc	r11, $4
	ldb	rl1, rh2
	ldb	rh4, r1(rr6)
	ldb	rl4, r1(rr12)
	ldb	rl1, rl2
	ldb	rh5, r1(rr6)
	ldb	rl5, r1(rr12)
	ldl	(rr8), rr4
	ldl	rr8(128), rr4
	ldb	rl1, rh3
	ldb	rh4, r1(rr6)
	ldb	rl4, r1(rr12)
	ldb	rl1, rl3
	ldb	rh5, r1(rr6)
	ldb	rl5, r1(rr12)
	ldl	rr8(4), rr4
	ldl	rr8(132), rr4
	inc	r9, $8
	djnz	r0, L101
	ldm	r6, (rr14), $8
	add	r15, $16
	ret	un

/ trow: ncnt_*4 playfield bytes from the tile ids at trsrc_, through
/ the 32-entry byte table for this tile line at trlut_, into trdst_.
	.globl	trow_
trow_:
	sub	r15, $16
	ldm	(rr14), r6, $8
	ldl	rr10, trsrc_
	ldl	rr8, trdst_
	ldl	rr6, trlut_
	clr	r1
	ld	r0, ncnt_
L201:
	ldl	rr2, (rr10)
	inc	r11, $4
	ldb	rl1, rh2
	ldb	rh4, r1(rr6)
	ldb	rl1, rl2
	ldb	rl4, r1(rr6)
	ldb	rl1, rh3
	ldb	rh5, r1(rr6)
	ldb	rl1, rl3
	ldb	rl5, r1(rr6)
	ldl	(rr8), rr4
	inc	r9, $4
	djnz	r0, L201
	ldm	r6, (rr14), $8
	add	r15, $16
	ret	un

/ frow: part of a tile row with no sprites on it, straight from the
/ tile ids at frsrc_ to two doubled screen rows at frdst_, through the
/ 32-entry word table for this tile line at frlut_ (index = 2 * id).
	.globl	frow_
frow_:
	sub	r15, $16
	ldm	(rr14), r6, $8
	ldl	rr10, frsrc_
	ldl	rr8, frdst_
	ldl	rr6, frlut_
	clr	r1
	ld	r0, ncnt_
L301:
	ldl	rr2, (rr10)
	inc	r11, $4
	ldb	rl1, rh2
	add	r1, r1
	ld	r4, r1(rr6)
	ldb	rl1, rl2
	add	r1, r1
	ld	r5, r1(rr6)
	ldl	(rr8), rr4
	ldl	rr8(128), rr4
	ldb	rl1, rh3
	add	r1, r1
	ld	r4, r1(rr6)
	ldb	rl1, rl3
	add	r1, r1
	ld	r5, r1(rr6)
	ldl	rr8(4), rr4
	ldl	rr8(132), rr4
	inc	r9, $8
	djnz	r0, L301
	ldm	r6, (rr14), $8
	add	r15, $16
	ret	un
