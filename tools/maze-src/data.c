/*
 * data.c - wall textures and sprite images (placeholder art).
 * Shade per cell: 0 black .. g (16) white; '.' transparent (sprites).
 */
#include "ray.h"

char *textab[NTEX][8] = {
	/* 0: dressed stone, staggered joints */
	{ "eeee3eee", "eeee3eee", "33333333", "3eeeeee3",
	  "3eeeeee3", "33333333", "eeee3eee", "eeee3eee" },
	/* 1: timber panelling */
	{ "22222222", "c9c9c9c9", "cac9cac9", "c9c9c9c9",
	  "c9cac9ca", "c9c9c9c9", "c9c9c9c9", "22222222" },
	/* 2: rough rock */
	{ "aa9caaba", "9cbaa9ca", "baa8caab", "ac9aabca",
	  "a9bca9ab", "caab9aca", "9acbaa9c", "abaca9ba" },
	/* 3: arch / recess */
	{ "dd8888dd", "d888888d", "d888888d", "d888888d",
	  "d888888d", "d888888d", "d888888d", "dddddddd" },
	/* 4: banner on stone */
	{ "eee11eee", "ee1661ee", "ee1661ee", "ee1661ee",
	  "ee1661ee", "ee1111ee", "eee11eee", "eeeeeeee" },
	/* 5: grille */
	{ "40404040", "40404040", "40404040", "40404040",
	  "40404040", "40404040", "40404040", "40404040" },
	/* 6: unused */
	{ 0, 0, 0, 0, 0, 0, 0, 0 },
	/* 7: door (iron-bound) */
	{ "22222222", "2bbbbbb2", "2b2222b2", "2bbbbbb2",
	  "2bbbb4b2", "2b2222b2", "2bbbbbb2", "22222222" }
};

char *sprtab[][16] = {
	/* 0: placeholder enemy */
	{
	"......0000......",
	"....00gggg00....",
	"...0gg0gg0gg0...",
	"...0gg0gg0gg0...",
	"...0gggggggg0...",
	"....0gg00gg0....",
	".....0gggg0.....",
	"..0000888800000.",
	".0888888888888..",
	".08880888808880.",
	".0880.0880.0880.",
	"..00..0880..00..",
	"......0880......",
	".....088880.....",
	"....0880.0880...",
	"....000...000..."
	},
	/* 1: placeholder pickup */
	{
	"................",
	"................",
	"................",
	"................",
	"................",
	"................",
	"................",
	"................",
	"................",
	"................",
	".....000000.....",
	"....0gggggg0....",
	"....0g0000g0....",
	"....0gggggg0....",
	".....000000.....",
	"................"
	}
};
