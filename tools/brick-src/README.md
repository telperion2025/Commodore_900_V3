# Brick Hammerstrom and the Velvet Nebula

An original comic sci-fi graphic adventure for Coherent 0.7.3 on the
Commodore 900: walk-around scenes in dithered monochrome on the
1024x800 hi-res screen, and a type-in parser.

Captain Brick Hammerstrom of the U.E.S. Fabulous is vain, swaggering,
sure he's irresistible, and wrong about nearly everything. His ship is
clamped on a backwater moon, and the glamorous Ambassador Solenne Vey
is hosting a gala he isn't invited to. Seven rooms, three acts, a
score out of 150 and a good many ways to die.

## Playing

    brick            # data from the current dir, else /usr/games/lib/brick
    brick DIR        # data from DIR

Type commands (`look`, `look at mirror`, `take can`, `talk to prim`,
`give medals to tailor`, `inventory`, `save`, `restore`, `help`).
Walk with the arrow keys, or with 8 4 6 2 when the command line is
empty, or type `walk left`. Run as root (the screen is /dev/mem).

## Files

| file | what |
|---|---|
| `brick.c` | the engine: renderer, sprites, parser, rule interpreter (K&R, one source for Coherent and `-DHOST`) |
| `script.py` | the game: rooms, objects, vocabulary, puzzles, all the text |
| `art.py` | room pictures and sprites, drawn from shapes and dithered to 1 bit |
| `mkdata.py` | compiles script + art into `brick.dat`, `brick.msg`, `brick.spr`, `rNN.pic` |
| `mkfont.py` / `brickfont.h` | the 8x16 font (from DejaVu Sans Mono Bold) |
| `walkthrough.py` | a full play-through, for the host gate and the in-emulator gate |

The data files are built in CI, not committed. Host build:

    gcc -DHOST -std=gnu89 -w -o brick-host brick.c
    python3 mkdata.py out --preview
    python3 walkthrough.py --dumps /tmp > keys; (cd out && ../brick-host < ../keys)

The in-emulator gate is `tools/mkbrick.pas` (workflow `brick.yml`).
