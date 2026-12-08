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
  boot + mount + `ls`. The workflow ships the image (md5 + gz) to the
  `image-export` branch and the run log to a `ci-log-<run>` branch. See
  HANDOVER section 7 for the design and the debugging history.
