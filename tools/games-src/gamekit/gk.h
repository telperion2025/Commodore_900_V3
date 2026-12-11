/*
 * gk.h - gamekit: a tiny game engine for Coherent 0.7.3 on the
 * Commodore 900 hi-res screen (1024x800, 1 bit per pixel, 128 bytes
 * per scanline, physical 0x3E0000 reached through /dev/mem).
 *
 * K&R C for Coherent cc: no prototypes, int is 16 bits, long and
 * pointers are 32. Every identifier is unique in its first 7
 * characters, because the 1984 linker may keep no more than that.
 *
 * Screen bits: 1 = black, 0 = white (what the SDL window shows).
 *
 * Drawing model: the game never keeps a copy of the whole 100 KB
 * screen (a Coherent process has 64 KB of data). It composes a BAND
 * of whole scanlines into a small buffer and hands it to gk_band(),
 * which writes it to the frame buffer in one lseek + write.
 *
 * Keyboard: gk_kopen() puts the console in raw mode and forks a
 * reader child that copies key bytes into a pipe. gk_poll() never
 * blocks: it writes a NUL marker into the same pipe and reads until
 * the marker comes back, so it returns exactly the keys typed so far.
 */
#ifndef GKINC
#define GKINC

/* a 32-bit word for fast copies: long on the C900, int on a 64-bit host */
#ifdef GKHOST
#define GKL int
#else
#define GKL long
#endif

#define GK_W     1024
#define GK_H     800
#define GK_PITCH 128

int gk_open();     /* () -> 0 ok, -1 no /dev/mem */
void gk_close();   /* () restore the console, stop the key reader */
void gk_band();    /* (y, nrows, buf) write nrows whole scanlines */
void gk_fill();    /* (y, nrows, byte) fill scanlines with a byte */
int gk_kopen();    /* () raw keys + reader child; 0 ok */
int gk_poll();     /* (buf, max) -> number of key bytes, never blocks */
void gk_pace();    /* (fps) call once per frame: adaptive frame delay */
int gk_fps();      /* () frames counted in the last whole second */
void gk_text();    /* (buf, rows, x, y, str, scale, ink) draw text into a
                      band buffer; y is relative to the band; ink 0 =
                      white letters (clear bits), 1 = black (set bits) */
int gk_tlen();     /* (str, scale) -> width in pixels */
void gk_pix();     /* (buf, rows, x, y, ink) one pixel */
void gk_hbar();    /* (buf, rows, x0, x1, y, ink) horizontal run */
long gk_rnd();     /* () 15-bit pseudo random, as a long */
void gk_seed();    /* (long) */

#endif
