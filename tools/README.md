# tools/

House tooling for the port. Emulator binary stays RTL-only (spec 01
§4.1); anything here may use the Python_to_Pascal house library.

- `gen_opmap/` — **lands in M1**: generates `src/opmap.inc` from the
  Python oracle's `c900/cpu/opmap.json` (house `Json` unit). The
  generated table carries the MAME Z8000 BSD-3 attribution (spec 01 §2).
- Phase B differential trace emitter + Pascal replay comparator —
  **land in M4** (strategy doc §4, risk R3: committed here, tools-side
  only, so the oracle comparison cannot rot).
