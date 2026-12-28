# Commodore_900_V3 — the canonical Free Pascal port of the Commodore 900 emulator

(Commodore_900_P is archived as of 2026-12-10; V3 is the active emulator repo.)

A behaviour-identical [Free Pascal](https://www.freepascal.org/) port of the
from-scratch Commodore 900 emulator
([telperion2025/Commodore_900](https://github.com/telperion2025/Commodore_900),
Python). The Python repo is the reference implementation and behavioural
oracle — the port is a sibling, not a replacement.

The Python emulator is complete (milestones 0-7, 767 checks / 16 suites
ALL GREEN at the handover snapshot `0c58b81`): it boots the real C900 boot
ROM, chain-loads Coherent 0.7.3, reaches multi-user, logs in over the
emulated serial terminal, and mounts/reads a real hard-disk filesystem
in-session. The port's goal is the same behaviour at ≥50× the speed
(~130k → ≥6.5M Z8001 instructions/second), making the machine comfortably
interactive.

**Read [docs/01-pascal-port-spec.md](docs/01-pascal-port-spec.md) first** —
it is the full design spec and handover: architecture map, per-module porting
notes, the trap/interrupt laws, the test strategy (synthetic suites →
differential traces → real-ROM gates), the bite plan, performance notes and
the gotchas ledger. Then
[docs/02-port-strategy.md](docs/02-port-strategy.md) for the execution
strategy: milestones M0–M7 with gates, verification phases, and the risk
register.

Status (2026-12-10): this is the canonical emulator repo (Commodore_900_P is
archived). Suites are enforced green in CI, now including the real-ROM gates
(EPROMs fetched at runtime, pinned MD5). Strict MMU translation is the
default (~7.0M steps/s sandbox boot gate, above the 6.5M gate); the memoised
fast path (~9.5M) is opt-in via `C900P_FAST_XLATE=1`.

## Running locally

Build with FPC >= 3.2.2 (`./build.sh release` -> `bin/c900p`), fetch the
boot EPROMs once (`bash tools/fetch_roms.sh`, untracked, MD5-pinned), then:

- Batch (same CLI as the Python oracle's `c900/cli.py`):
  `./bin/c900p --config lores --fd assets/Coherent.0.7.3.Vol1.Low.Res.bin --steps 20000000 --console`
- Interactive fast run (live input, console streams, Ctrl-] quits;
  log out of Coherent with Ctrl-D, since `exit` does not end an
  interactive 0.7.3 shell, which is real Coherent behaviour):
  `./bin/c900p --interactive --config server --fd assets/Coherent.0.7.3.Vol1.Low.Res.bin`
  On `server` input goes to the serial line (SCC chB, where the `Coherent
  login:` getty listens); on lores/hires it goes to the console keyboard as
  scan codes.  Override with `--input scc|kbd`.
  `--speed N` holds the machine to N steps per wall-clock second (about
  1500000 is a real C900 on hires; the default runs flat out, several
  times faster, which matters for games).
  `--swap PATH` (repeatable) arms extra floppy images; in interactive mode
  Ctrl-F cycles the floppy medium through them (for Coherent `build`'s
  "Insert volume N" prompts on a built hard-disk system).  Ctrl-] quits
  (Ctrl-D goes to Coherent).
  Hard disk changes and the restore copy: by default the guest's writes
  to the `--hd` image live only until you quit.  With `--persist` they
  are kept between runs in a working copy, `HD.work` beside the image
  (loaded in its place when it exists, saved on exit).  The `--hd` image
  itself is never written, so it is always the clean restore copy:
  `--restore` deletes `HD.work` before booting, and in interactive mode
  pressing F2 twice (terminal or SDL window) puts the disk back to the
  image and reboots.  This is the safety net for GEM's D:, which is the
  whole Coherent disk and writable as root.
  On lores/hires the terminal shows the decoded console.  Built with
  `USE_SDL=1 ./build.sh release` (needs SDL2: `brew install sdl2` or
  MacPorts `libsdl2`), hires also opens a 1024x800 monochrome window of
  the real framebuffer, and lores a 1280x800 window of its 80x25 text
  screen (text only, drawn with the BSD-2 Spleen 8x16 font in
  `third_party/spleen`, not the card's character ROM).  Type in either the window or the terminal;
  in the window F1 swaps the floppy and closing it quits (Esc and Ctrl
  keys go to Coherent).
- With the clean-room synthetic ROM instead of the EPROMs:
  `./bin/c900p --interactive --rom <synth.img> --config server --fd assets/Coherent.0.7.3.Vol1.Low.Res.bin`
  (build the image in `Commodore_900_synthrom`: `python3 tools/assemble.py src/rom/boot.asm -o synth.img`).

## Mac app

`Commodore 900.app` is the emulator as a double-clickable macOS app that
needs nothing installed: SDL is inside the bundle, it boots the
clean-room synthetic ROM (the EPROM dumps are never bundled), and it
carries the Coherent floppies plus the playable hard disks from the game
workflows.  Opening it shows a list of machines, grouped by their
labels (System:, Programming:, Game:, Your disk:), with "Add a
hard-disk image..." and "Help: keys and tips" at the end.  A game
disk starts its game by itself once Coherent has booted (`c900p
--autotype`, commands in `tools/macapp/disks.catalog`).  The
window is the whole interface: F1 changes floppy, F2 twice restores the
hard disk, closing the window quits.  Hard disks are kept, with their
changes, in `~/Library/Application Support/Commodore 900/Disks`; the run
log is in `~/Library/Logs/Commodore 900/`.

A note at the bottom of the screen says where the menu is when the
window opens.  F10 (or Cmd-E) opens the emulator menu, which pauses the
machine: speed, CPU clock, full screen, white-on-black text and diagnostics
(these keep the menu open so the new setting shows), change or eject
the floppy, change the hard disk, reboot, restore (asks first), a
keys-and-help page, quit.  Click an entry or press its key; Esc or a
click outside closes it.  The window can be resized (the screen keeps
its shape, letterboxed, and starts shrunk to fit a small desktop), and
Cmd-F, Cmd-Return, Alt-Return or F11 toggle full screen.  The machine
boots flat out, then runs at the speed of its CPU clock, so games keep
their designed pace.  The Z8001 runs at 10 MHz by default (the C900 as
announced; `--cpu-clock`, menu C switches to the shipped machine's
6 MHz: 1.5M steps a second, Coherent's 100 Hz tick every 15,000 steps);
menu T steps through turbo 2x, 4x, 8x, 16x (the clock tick scaled with
it, `--turbo`) and no limit.  Game
disks get `--game-keys`: a held key repeats at once, 20 a second,
instead of after the Mac's repeat delay.  The app bundles `LICENSE`
and `THIRD_PARTY_NOTICES.md` in `Contents/Resources`.

- Download: the `macapp` workflow's artifact (one .dmg for Apple
  silicon, one for Intel).  It is ad-hoc signed, so the first time
  right-click the app and choose Open.
- Build it yourself on a Mac (`brew install fpc sdl2`):
  `bash tools/macapp/fetch_disks.sh disks` (needs `gh auth login`;
  optional), then `bash tools/macapp/make_app.sh --disks disks` ->
  `dist/Commodore 900.app` and `dist/Commodore-900-<date>-<arch>.dmg`.
- Under the hood the app runs `c900p --app --persist`: `--app` is the
  window-only interactive mode (no terminal; notes such as the F2 prompt
  appear at the bottom of the screen and in the window title).  See `tools/macapp/`.

`--hd`/`--fd`/`--rom-lo`/`--rom-hi` default to the committed assets when
present; `--rom` takes the interleaved 32 KB boot image directly.

House conventions (carried over): spec before code; [C]/[S]/[TBD] evidence
marks; never guess hardware — unimplemented behaviour raises a visible
error; no ROM dumps committed (`assets/roms/` is gitignored; fetch per
the spec's §2 when running the real-ROM gates).

Performance note: **strict MMU translation is the default** — every access
routes through `TZ8010.Translate` with full REF/CHG latching (~7.0M steps/s
on the sandbox boot gate). The fetch/data translation memos that skip the
latching on cache hits are opt-in only: `C900P_FAST_XLATE=1` (or
`TCore.MemoXlate := True`) buys ~9.5M steps/s.

## Licence

Copyright (c) 2026 Andrew Christison. Copyright (c) 2026 Dead Silicon.
Released under the MIT licence (`LICENSE`). Third-party components, the
Coherent disk images and the software on game disks keep their own
licences; see `THIRD_PARTY_NOTICES.md`. The Commodore boot EPROMs are
never distributed.
