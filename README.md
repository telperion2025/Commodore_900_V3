# Commodore_900_V3 — the performance rewrite of the Commodore 900 emulator

The fast line of the Free Pascal port of the from-scratch Commodore 900
emulator ([telperion2025/Commodore_900](https://github.com/telperion2025/Commodore_900),
Python reference/oracle). This is the **canonical** emulator repo;
[Commodore_900_P](https://github.com/telperion2025/Commodore_900_P) is archived
(2026-12-10). Same behaviour, ~9.5M Z8001 steps/s vs the
Python oracle's ~130k — the machine is comfortably interactive. It boots
the real boot ROM, chain-loads Coherent 0.7.3 to a multi-user root shell,
and carries the campaign's factories (mkcoherent, mksysdisk, mkwumpdisk).

## Running locally

Build with FPC >= 3.2.2 (`./build.sh release` -> `bin/c900p`), fetch the
boot EPROMs once (`bash tools/fetch_roms.sh`, untracked, MD5-pinned), then:

- Batch (same CLI as the Python oracle's `c900/cli.py`):
  `./bin/c900p --config lores --fd assets/Coherent.0.7.3.Vol1.Low.Res.bin --steps 20000000 --console`
- Interactive fast run (live keyboard, console streams, Ctrl-D quits):
  `./bin/c900p --interactive --config server --fd assets/Coherent.0.7.3.Vol1.Low.Res.bin`
- With the clean-room synthetic ROM instead of the EPROMs (no copyrighted
  material): `./bin/c900p --interactive --rom <synth.img> --config server --fd assets/Coherent.0.7.3.Vol1.Low.Res.bin`
  (build the image in `Commodore_900_synthrom`: `python3 tools/assemble.py src/rom/boot.asm -o synth.img`).

`--hd`/`--fd`/`--rom-lo`/`--rom-hi` default to the committed assets when
present. `--rom` takes the interleaved 32 KB boot image directly.

## Fidelity vs speed

MMU translation is **strict by default**: every access latches the
Z8010's A_REF/A_CHG bits through `TZ8010.Translate`. The translation memos
that skip that latching on cache hits are opt-in only:
`C900P_FAST_XLATE=1` (or `TCore.MemoXlate := True`) — ~9.5M vs ~7.0M
steps/s on the sandbox boot gate. The strict-semantics sibling P has no
fast path at all.

## Layout

- `src/` — the emulator (same unit map as P, plus `C900P.Vi.pas`)
- `tools/` — factories and CI observability: `mkcoherent.pas` (base fs
  image), `mksysdisk.pas` (real Coherent `build` -> dev system on hd),
  `mkwumpdisk.pas`, `coherentfs.py` / `inject_wump.py` (offline fs
  surgery), `ship_checkpoint.py` / `ship_ci_log.py` (ci-live-*/ci-log-*
  branches — the Actions log API is unreachable from dev sandboxes)
- `tests/` — ported suites; CI enforces them green
- `docs/` — handover docs (03-wumpdisk-handover.md is the campaign handover)

House conventions (carried over): spec before code; [C]/[S]/[TBD] evidence
marks; never guess hardware; no ROM dumps committed (`assets/roms/` is
gitignored; fetch per `tools/fetch_roms.sh`).
