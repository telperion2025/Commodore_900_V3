# Lifts and Robots

An original platform puzzler for the Commodore 900 hi-res screen under
Coherent 0.7.3, written in K&R C for Coherent's own `cc`.

Meridian Deep tidal station, night shift. The maintenance robots have
sealed the station and are draining the reactor core. You are Juno
Vasquez, the engineer on watch. Search the station's 32 rooms for
circuit tiles, lay them on the eight boards at the terminal in any lift
cabin, and restore the master circuit before the eight-hour shift ends.

- Each solved board opens one bulkhead, and with it more of the station.
  All eight open the reactor core; reach its console to win.
- Tiles are straights, corners and tees. Turn them to join the board's
  input to its output. Cracked tiles are decoys and carry no current.
- Sweepers shove you, sentries fire bolts (jump them), hoppers bounce
  and drones home in. Being knocked out costs ten minutes of the shift.
- Jammer charges freeze every robot in the room for a while. Lift reset
  codes send the room's platform lifts back to the bottom.

## Keys

| In a room | |
|---|---|
| A / D | walk left / right (X stops) |
| Space | jump |
| W / S | ride a platform lift up / down |
| E | search the furniture you stand at |
| J / R | use a jammer / a lift reset code |

| In the lift shaft | |
|---|---|
| W / S | ride the cabin up / down |
| A / D | leave by the left / right door |
| T | the circuit terminal |

| At the terminal | |
|---|---|
| 1 to 8 | pick a board |
| W A S D | move the cursor |
| Z / X | choose the tile in hand |
| E | lay the tile, or pick it back up |
| R | turn it |
| T | back to the shaft |

Q asks to end the shift. `lifts -d` adds a debug line (frame, last
key, frames a second) at the top of the screen. `lifts -m` draws
through `/dev/mem` instead of the mapped screen segments.

## Playing it on the emulator

The `lifts` workflow (`.github/workflows/lifts.yml`) builds a complete
Coherent hard disk with the game compiled on it, `lifts-hd.img.gz` in
the run's artifacts. Unpack it and boot it in the hi-res window
(`USE_SDL=1 ./build.sh release`):

    ./bin/c900p --interactive --config hires --hd lifts-hd.img --speed 1500000

Log in as root and run `/work/lifts/lifts` (it needs `/dev/mem`).
`--speed 1500000` holds the machine to about real time. Without it the
emulator runs flat out, several times faster than a real C900, and so
does the game.

## How it is built

- `gen_art.py` draws the tiles, furniture, Juno, the robots and the font
  with Pillow and writes `art.c`. `gen_world.py` lays out the station
  (rooms, lifts, furniture, robots, vaults and the eight boards), checks
  that every room can be reached and every board solved, and writes
  `world.c`. Both outputs are committed, so Coherent only needs the C.
- `mk` is the Coherent build script: `cc -c -O` per file, then
  `cc -i` (separate code and data, 64 KB each).
- `gfx.c` repaints dirty rectangles in bands: the scene is drawn into
  a small buffer, clipped to the rectangle, and the dirty bytes are
  copied straight into the screen, which Coherent maps into every
  process as segments 0x3A (rows 0-511) and 0x3B (rows 512-799).
  `lifts -m` falls back to `/dev/mem` (physical 0x3E0000). `plat.c` holds the Coherent and host back ends: raw
  keyboard through a reader child and an unlinked file, and frame
  pacing from `time()`.

Host build for testing the game logic (gcc, writes PBM snapshots):

    bash tools/lifts-src/build_host.sh
    LRSELFTEST=1 /tmp/lifts-host/lifts          # every board solvable
    /tmp/lifts-host/lifts '_~~d~~~~!$' shot      # scripted keys

Script keys: a character is a key press for one frame (`_` is Space),
`.` an idle frame, `~` twenty idle frames, `!` a snapshot, `$` the end.
`LRWARP=n` starts in room n (`-1` is the first lift shaft, `-2` the
second and so on), `LRGIVE=1`
hands over every tile and `LRBOARDS=n` marks the first n boards solved.

`tools/lifts/run_local.sh BINARY` runs a binary built by the workflow on
the Vol1 system locally (no Vol3 needed) with `tools/lifts/local.script`.
`tools/mklifts.pas` adds `press`, `pbm` and `profile` (a PC histogram)
to the session script commands.
