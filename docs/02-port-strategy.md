# C900 Pascal Port — Execution Strategy & Milestones

Strategy v1.0, 2026-12-06. Companion to [docs/01-pascal-port-spec.md](01-pascal-port-spec.md)
(the binding design spec and handover); this document is the *how and when*.
If the two ever conflict, the spec wins on behaviour and this document wins on
sequencing only.

## 1. Inputs and constraints

- **Oracle:** Python repo `telperion2025/Commodore_900` @ `0c58b81`
  (767 checks / 16 suites green). Every gate below is judged against it.
- **House rules (inherited):** spec before code; `[C]`/`[S]`/`[TBD]` evidence
  marks; never guess hardware — unimplemented behaviour raises a visible
  error; emulator binary is RTL-only FPC; the Python_to_Pascal library is
  used by tools/tests only, never vendored into the hot path (spec §4.1).
- **Environment:** FPC 3.2.2+ (`fpc -O3 -Xs` release, `{$mode objfpc}` +
  `{$H+}`), RTL only, no network dependencies at runtime. Boot ROMs are
  fetched locally into `assets/roms/` (gitignored) for the Phase C gates
  only. CI runs on every push: build + full synthetic suite run.

## 2. Guiding principles for execution

1. **Port semantics, not syntax.** The Python dict-of-lambdas dispatch
   becomes a `case` over a generated handler-index table (spec §4); what
   must match is observable behaviour, per spec §8.
2. **One bite at a time, gate before proceeding.** No milestone is "done"
   until its gate is green *and* the diff is reviewed against the Python
   module it ports.
3. **Differential before ego.** When a ported suite disagrees with Python,
   the bug is in the port until proven otherwise; bugs found in Python go
   back to the Python repo first (spec §1).
4. **Keep the gotchas ledger (§12 of the spec) pinned at the top of every
   relevant unit.** These 15 items are the accumulated cost of relearning.

## 3. Milestone plan

Milestones map 1:1 onto the spec's bite plan P0–P7, with explicit entry and
exit (gate) criteria. Counts in gates are the Python suite counts at
`0c58b81` (spec §9).

| MS | Name | Scope | Gate (exit criteria) |
|---|---|---|---|
| M0 | Environment & skeleton | FPC toolchain in CI, repo layout, `.gitignore` (`assets/roms/`, `*.o`, `*.ppu`, `c900p`), build script (`build.sh` release + debug), `C900P.Bus` + `C900P.Cpu` scaffolding with the memory laws (spec §3.1: big-endian words, segmented linear = `(seg & 0x7F) << 16 \| offset`, 8 MB flat `PByteArray`, interleaved ROM window) | Hello-world binary builds in release and debug; conformance data ported as data, suite present but red |
| M1 | Z8001 core | Full core from `z8001_native`/`z8001_k`/`z8001_impl`/`_impl2`: registers, byte/long/quad views, PC/FCW/PSA arithmetic, flag kernels (`k_add`/`k_sub`/…) as functions, `opmap.inc` generated from `opmap.json` via `tools/gen_opmap` (house `Json` unit), trap machinery incl. the two-word PSA PC law (spec §5.2) | **Phase A:** conformance (129) + edge (112) green, identical counts |
| M2 | Board, regions & traps | `PhysicalMemory` region-aware model, `Board.step` = instruction + segment-trap ack + VI poll every step, level-sensitive VI chain with the §5.3 priority order (keyboard → CT3 → every SCC in attach order → disk), `Board.reset` | trap-ack (60) + board (26) + block-io (19) + mmu-wiring (27) + mmu (75) green |
| M3 | I/O devices | CIO with the zero-read contract (§6.1), SCC register law incl. aux bases (§6.2), CRTC 6545-1 model (§6.3), MMU Z8010 with Special-I/O port-low wrap-around (§5.3) | cio (56) + crtc (36) + aux-scc (45) synthetic checks green |
| M4 | Storage & machine assembly | PDMAC card + doorbell + armed-command-block law (§6.5), geometry sidecar, loader/interleave, `make_machine` equivalent with exact attach order, CLI | pdmac (56) green; **Phase B** differential harness green over the full synthetic corpus |
| M5 | Real-ROM gates | Fetch boot ROMs per spec §2; boot-block, kernel-boot, login, aux-login gates | Transcripts match Python @ `0c58b81` byte-for-byte |
| M6 | Full machine & performance | 7b full-machine gate (server boot → serial login → mount → `ls /hd`); then optimisation per spec §11 | Byte-identical transcript + command log; **≥6.5M steps/s sustained** on the kernel-boot gate |
| M7 | Video renderers (optional) | Lo-res (byte-order auto-detect) and hi-res decoders for interactive use | video (50) + hires (45) green; visual parity with Python decoders |

## 4. Verification strategy (spec §9, operationalised)

- **Phase A (M1–M4):** port each Python suite assertion-for-assertion into
  `tests/` with the same suite names, counts, and house print format
  (`<suite>: <n> pass, <n> fail, <n> skipped`), using the house `HarnessX`
  unit for check/skip accounting. A suite is green only at the *identical*
  count — a lower count means unported assertions, not success.
- **Phase B (M4):** a tools-side Python trace emitter (per-step pc/FCW/rw/
  last-write, capped N steps) and a Pascal replay comparator (house `Csv`
  unit). Gate: zero divergence over the full synthetic corpus.
- **Phase C (M5–M6):** real-ROM gates, ROMs fetched locally, never committed;
  transcripts and PDMAC command logs compared byte-for-byte against the
  Python reference. Pinned step counts transfer (spec §8).
- **Debug discipline (spec §11):** correctness is proven with `{$R+}{$Q+}`
  debug builds; `{$R-}{$Q-}` release only after Phase A is green, and CI
  runs the suites under both.

## 5. Risk register

| # | Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|---|
| R1 | Trap/segment-ack machinery (§5.2) mis-ported — the campaign's hardest bug class | High | Blocks M1–M2 | Port the 60 trap-ack assertions first inside M1/M2; keep the two-word PSA PC law as a named constant layout with a unit test |
| R2 | Performance target (≥50×) missed despite correct core | Medium | Mission failure at M6 | Profile against the kernel-boot gate, not micro-tests; keep dispatch as a `const` handler-index array, no virtuals, no heap in `step()`; MMU `_xlate` is the known second-hottest path |
| R3 | Phase B differential tooling rots if left uncommitted | Medium | Weakens M4 gate | Commit the trace emitter + comparator as `tools/` programs in this repo (tools-side only; the "uncommitted" convention applies to the Python repo) |
| R4 | ROM fetch/licensing friction blocks Phase C | Low | Blocks M5–M6 | MD5s and source URL pinned in spec §2; `.gitignore` enforced; gates skip cleanly without ROMs (96-skip behaviour mirrors Python fresh-clone) |
| R5 | Subtle device-law drift (CIO zero-read, SCC poll order, CIO2-around-MMU attach) | Medium | Silent boot failure | Each gotcha (§12) gets a dedicated synthetic check in M3 before any ROM gate runs |
| R6 | Environment drift (no FPC in a fresh sandbox) | Medium | Blocks all builds | `build.sh` checks `fpc -iV` ≥ 3.2.2 first with a clear message; CI installs FPC from the official tarball |

## 6. Progress tracking

- This document and the spec carry a changelog in the Python repo's style
  (versioned entries appended at the foot).
- Each milestone lands as one focused PR (or one commit on a short-lived
  branch) with the gate output pasted in the PR body; no milestone merges
  with a red gate.
- Suite counts are re-measured, not trusted from this document: run the
  Python `tests/run_all.py` at `0c58b81` and the Pascal runner side by side
  at every gate.

## 7. Definition of done (whole port)

1. All 16 Phase A suites green at identical counts (767 checks, with the
   same 96 real-ROM skips on a fresh clone).
2. Phase B: zero divergence over the synthetic corpus.
3. Phase C: boot/kernel/login/aux/7b transcripts byte-identical to Python
   @ `0c58b81`.
4. ≥6.5M Z8001 steps/s sustained on the kernel-boot gate.
5. RTL-only emulator binary; house-library use confined to tools/tests;
   MAME BSD-3 attribution carried on the generated opcode table.

---

*Strategy v1.0, 2026-12-06 — initial execution plan derived from spec v1.1.*
