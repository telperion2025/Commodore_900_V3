# Hi-res games for Coherent on the C900

- `gamekit/` - a tiny shared engine (K&R C for Coherent's own `cc`):
  hi-res drawing in whole-scanline bands through `/dev/mem` (physical
  0x3E0000, 1024x800, 1 bit per pixel; 1 = black), raw keyboard input
  that never blocks (a reader child plus a self-marker in a pipe),
  frame pacing from `time()`, a 5x7 font and a small random generator.
  `gkhost.c` is a host-only backend (an in-memory screen that writes
  PBM files and scripted keys) for testing game logic with gcc.
- `lantern/` - **Lantern Line**, an original cave-rescue action game.
  `mkgfx.py` makes `gfx.c`/`gfx.h` from the ASCII art inside it,
  `levels.py` makes `levels.c` from the cavern maps inside it (and
  `--check` proves every cavern can be finished with its pitons).

Built and tested in Coherent by `.github/workflows/lantern.yml`
(`tools/mkgamekit.pas` + `tools/games/lantern.script`); the screens, log
and the finished game disk land on the `lantern-out` branch.

Host test build (game logic only):

    cd tools/games-src/lantern
    python3 mkgfx.py . && python3 levels.py . --check
    gcc -std=gnu89 -w -DGKHOST -I../gamekit -o /tmp/lantern \
        lantern.c levels.c gfx.c hostbot.c ../gamekit/gk.c ../gamekit/gkhost.c
    printf '2 _\n5 x\n' > keys.txt
    GKSCRIPT=keys.txt GKBOT=route.txt /tmp/lantern

Playing it on the emulator: boot Coherent hi-res, mount the game disk
(`/etc/mount /dev/hd0 /f0` when it is on the hard-disk channel) and run
`/f0/lantern/lantern` as root (it needs `/dev/mem`). Keys: A/D walk and
swing, W/S climb and lower (W grabs a hanging line), SPACE fires a piton
(or lets go), H hammer, P pause, Q quit.
