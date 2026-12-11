# tools/

House tooling for the port. Emulator binary stays RTL-only (spec 01
§4.1); anything here may use the Python_to_Pascal house library.

- `gen_opmap/` — **lands in M1**: generates `src/opmap.inc` from the
  Python oracle's `c900/cpu/opmap.json` (house `Json` unit). The
  generated table carries the MAME Z8000 BSD-3 attribution (spec 01 §2).
- Phase B differential trace emitter + Pascal replay comparator —
  **land in M4** (strategy doc §4, risk R3: committed here, tools-side
  only, so the oracle comparison cannot rot).
- `mkcoherent.pas` (workflow `.github/workflows/mkcoherent.yml`) - **landed
  2026-12-08**: headless Coherent disk-image factory. Boots real Coherent 0.7.3,
  logs in as root, swaps in a blank hard-disk medium at runtime, builds a
  working filesystem with Coherent's own `/etc/mkfs` (Release Notes section 4),
  seeds it with `cp`, flushes the medium, and verifies the image with a second
  boot + mount + `ls`. The workflow uploads the image (md5 + gz) and the run log as
  the run artifact `mkcoherent-<run>`. See
  HANDOVER section 7 for the design and the debugging history.
- `mkwumpdisk.pas` + `inject_wump.py` + `coherentfs.py` + `wumpdisk-src/`
  (workflow `.github/workflows/wumpdisk.yml`) - **2026-12-10, C900 software
  campaign PHASE 1**: games-disk factory. `mkcoherent.pas` builds the base
  filesystem image; `inject_wump.py` (offline Coherent-fs surgery, format
  pins in `coherentfs.py`: appended blocks past s_fsize, tail-of-table
  inodes, root-dir dirent growth) injects the vendored wump sources;
  `mkwumpdisk.pas` boots Coherent, mounts the games disk, compiles wump.c
  with Coherent's OWN cc (the self-hosting gate), renames l.out, plays the
  game with scripted keyboard input (the runtime gate: instructions prompt,
  room stats, quit), and flushes the finished games disk; `--verify`
  reboots a second machine and replays the game from the flushed disk.
  The workflow uploads the disk (md5 + gz) and the run log as the run
  artifact `wumpdisk-<run>`; `mksysdisk.pas` fails the run if Coherent's
  `wc` does not report the injected wump.c's exact byte count.
