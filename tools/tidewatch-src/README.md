# TIDEWATCH

An original mystery-terminal game for the Commodore 900 under Coherent 0.7.3.

December 1986. A Commodore 900 from a house clearance in Penvarra has a phone
number taped under its keyboard. You dial it, and the unmanned tidal station on
Kestle Rock answers. Nobody tells you what to type. The station's sea gate 2 is
jammed open, and the spring tide overtops the basin at high water, 03:50.

## Playing

The game runs on the hi-res console as root (it draws straight into the
1024x800 bitmap through `/dev/mem`).

```
./bin/c900p --interactive --config hires --hd tidewatch-sysdisk.img
# at the # prompt:
tidewatch
```

`tidewatch-sysdisk.img` is the hard disk the `tidewatch` CI workflow builds
(artifact `tidewatch-<run>`, gunzip it). It boots straight to a root shell
with `/bin/tidewatch` and `/usr/games/lib/tidewatch.dat` installed. The SDL
build (`USE_SDL=1 ./build.sh release`) shows the hi-res window; type there.

- Type what you would say to a station. Unknown verbs get terse answers that
  slowly become hints. `SAVE`, `LOAD` and `QUIT` always work.
- The station clock is turn-based: commands, relay throws and oscillator
  nudges each cost station seconds, and a tripped breaker costs two minutes.
- In the schematic (`SCAN`), keys 1-8 throw relays R1-R8 and Q returns.
- On the oscilloscope (`TUNE`), `,` `.` set frequency, `[` `]` set phase,
  L locks and Q returns.
- Four endings.

## Files

| file | what |
|---|---|
| `tw.c` | main loop, parser, verbs, clock, saving, endings |
| `term.c` | the glass-teletype terminal, status bar, tide gauge, data-file reader |
| `gfx.c` | band renderer: each 16-line band is drawn in 2 KB and sent with one write |
| `schem.c` | `SCAN`: power schematic and relay logic |
| `scope.c` | `TUNE`: oscilloscope and lamp lock |
| `twfont.c` | Spleen 8x16 glyphs (BSD-2, Frederic Cambus; see `FONT-LICENSE`), made by `mkfont.py` |
| `tidewatch.txt` | all the long text; `mkdat.py` turns it into `tidewatch.dat` and enciphers LOG.7 |
| `alarmt.c` | probe: SIGALRM delivery (crashes in-emulator, see below) |

K&R C for Coherent `cc`: `stdio.h` (plus `sgtty.h`) only, 16-bit `int`, no
struct assignment, external names unique in 7 characters. The same sources
build on a host with `gcc -std=gnu89 -DHOST`, reading keys from stdin
(`|` dumps a PBM screenshot, `~` advances the clock a minute).

## Findings from the in-emulator build

- **Signal delivery crashes.** Any caught signal (`alarmt.c`, both static and
  external handlers) dies with `Privileged instruction -- core dumped`. That
  is why the clock is turn-based rather than real-time. It may be an emulator
  bug in the signal-return path; worth a look on its own.
- **Floppy blocks from 2376 up read back as errors** in-session, so the
  sources floppy is built with `mkcoherent --blocks 2000` and the injected
  files land below that.
- Size: `26086+0+0+0+7272+10198 43556` (text+data+bss), well inside one
  64 KB segment.
