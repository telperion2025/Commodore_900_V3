# C900 Chess

An original chess game for Coherent 0.7.3 on the Commodore 900, drawn on
the 1024x800 hi-res screen. The engine, the front end and the piece art
were written for this project; no code comes from other chess programs.

| File | What it is |
|---|---|
| `chess.c` | The whole game: engine, hi-res front end, test modes. K&R C for Coherent's `cc`; also builds on the host with `-DHOST`. |
| `chessart.h` | Piece bitmaps (72x72, silhouette + line layers) and the 8x16 text font. Generated, do not edit. |
| `genart.py` | Draws the pieces and rasterises the font into `chessart.h`. |
| `hostmain.c` | Host-only driver: FEN input, a UCI engine loop, PBM screen dumps. |

CI: `.github/workflows/chess.yml` builds and tests the host version, then
`tools/mkchess.pas` compiles `chess.c` with Coherent's own `cc` inside the
emulator, runs the engine gates there, play-tests the game with typed
keys and uploads screenshots.

## Playing

Run `chess` at the Coherent shell (hi-res system). You play White
against the computer at level 4.

| Key | Action |
|---|---|
| `e2e4` then Return | Make a move (add `q`, `r`, `b` or `n` for a promotion; queen is the default) |
| `i` `j` `k` `l` | Move the cursor up, left, down, right |
| Space | Pick up the piece under the cursor, then drop it on the target square |
| `x` | Clear the move being typed |
| `u` | Take back your last move (and the computer's reply) |
| `t` | Hint: the computer suggests a move and puts the cursor on it |
| `s` | Swap sides: the computer plays the side to move |
| `r` | Rotate the board |
| `-` `=` | Lower or raise the level (1 to 8) |
| `n` | New game |
| `q` | Quit |

Levels: 1 and 2 are for beginners (shallow search with some randomness);
3 to 8 think for 3 s, 10 s, 30 s, 1 min, 2 min and 5 min a move. These are
C900 seconds: the emulator's clock follows the emulated machine, so on a
fast host an unthrottled emulator gets through them much quicker. The
computer plays from a small opening book for the first few moves.

## Engine

- 0x88 board, full rules (castling, en passant, promotions, 50-move
  rule, threefold repetition, insufficient material).
- Principal-variation alpha-beta inside iterative deepening, so it always
  moves on time; quiescence search; check extensions; null-move pruning;
  late-move reductions; futility and reverse-futility pruning; mate
  distance pruning.
- 1024-entry transposition table, killer moves, history heuristic,
  MVV-LVA capture ordering.
- Tapered evaluation: material, piece-square terms (computed from
  rules), doubled/isolated/passed pawns, mobility, rooks on open files,
  bishop pair, king shelter, and a mop-up term that drives a bare king to
  the edge.

`int` is 16 bits on the C900, so the engine keeps scores inside
`int`, counts nodes in `long` and only ever uses the low 32 bits of its
hash keys. CI checks that a 2000-node search inside Coherent prints
exactly the same line as the host build.

## Test modes

| Command | Does |
|---|---|
| `chess -t` | Self-test: perft depth 1 and 2 on five standard positions, plus a mate in one |
| `chess -p D N` | Perft to depth D on built-in position N (1 = start) |
| `chess -b N K` | Search position N for K x 100 nodes and print the result |
| `chess -s S` | Search the start position for S seconds and print nodes and time |

Host only (`cc -DHOST -o chess chess.c`): `-f FEN` with `-p`/`-b`, `-u`
for a UCI engine, and `-x out.pbm` to play from stdin and dump the screen.
