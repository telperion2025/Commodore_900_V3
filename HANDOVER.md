# HANDOVER — Commodore_900_V3 (performance rewrite of the Pascal C900 emulator)

Status at `v1.0.0` (2026-12-07): **mission complete, all PRs merged, 16 suites green.**
This document is the in-repo map of what V3 changed vs `Commodore_900_P` and why.

## 1. Project map

- `telperion2025/Commodore_900` — the **Python oracle** (reference emulator + suites, pinned at `0c58b81`). Do not modify.
- `telperion2025/Commodore_900_P` — the Free Pascal port this repo was seeded from.
- `telperion2025/Commodore_900_V3` — **this repo**. Perf rewrite + CLI + hi-res bite.
- `telperion2025/Python_to_Pascal` — shared porting libs (tools/tests only).

In-repo docs: `docs/01-pascal-port-spec.md` (design spec), `docs/02-port-strategy.md`
(milestones M0–M7 — pre-V3 plan, kept for history), `README.md`.

## 2. What V3 changed (PRs #1–#4, all merged to `main`)

| PR | Change | Effect |
|---|---|---|
| #1 | Static-dispatch VI poll in `TBoard.Step` (new `C900P.Vi` unit breaks the unit cycle; typed `FCios/FSccs/FHdcs` arrays; per-class loops preserve the exact VI priority order; `Pending` = exact per-device OR; `NeedsTick` skips no-op `Tick`s), inlined fetch-memo hit in `FetchW`, leaner `TPhysicalMemory` fast paths | boot gate 4.97M → 8.3M steps/s (sandbox) |
| #2 | Data-access translation memo in `TCore` (4096 entries, keyed by logical 256 B line + MMU `Rev` epoch), `inline` sweep on hot `TCore` accessors, `tools/bench_boot.pas` | 8.3M → ~9.5M steps/s (sandbox) |
| #3 | `TCore.MemoXlate` / `C900P_STRICT_XLATE=1` — makes the memos' REF/CHG-latch skip optional (strict mode = full `TZ8010.Translate` latching); 2 new mmu-wiring checks pin both modes | the one semantic shortcut is now opt-in |
| #4 | CLI boot in `c900p.dpr` (ports `c900/cli.py`: `--config`, `--rom-lo/--rom-hi`, `--hd/--fd`, `--ram-kb`, `--steps`, `--console`, `--cpu-clock`) + standalone `C900P.HiRes` unit + `tests/test_hires.pp` (24 checks) | `./bin/c900p` boots the real machine from the command line |

Measured-and-rejected (do not re-litigate without new data): phys-keyed decoded-opcode
cache (conflict misses, no gain), phys-pointer fast paths (neutral/negative), larger
data memo (hit rate saturated at 4K), helper inlining in `Cpu.Ops` (neutral).

## 3. Performance numbers (measured 2026-12-07)

Boot gate = 6,993,018 steps, real ROMs + Coherent 0.7.3, to HALT at `pc=0x300FC2`:

| host | steps/s (median) | emu MIPS | × real C900 (~1 MIPS, Z8001 @ 6 MHz) | × Python (~130k) |
|---|---|---|---|---|
| sandbox / CI-class vCPU | ~9.5M | ~9.5 | ~9.5× | ~72× |
| 2019 Mac Pro (8-core, 96 GB) | 5.40M (7 runs) | 5.40 | **~5.4×** | ~41× |
| pre-V3 baseline (Mac Pro) | 3.2M | 3.2 | ~3.2× | ~25× |

- Boot wall time: 0.74 s sandbox / **1.30 s Mac Pro** (spec target 1–2 s — met).
- Strict mode (`C900P_STRICT_XLATE=1`): 7.04M sandbox — still above 6.5M there.
- **Known open item:** the absolute `>= 6.5M steps/s` gate in `test_boot_coherent.pas`
  passes on CI-class vCPUs but **fails on the 2019 Mac Pro (5.40M)**. CI stays green
  because it runs fresh-clone (ROM-gated suites skip). The gate is host-dependent;
  recalibrate or host-scope it if that matters.
- Benchmark tools: `tools/bench_boot.pas` (boot-gate median), `tools/bench_emu.pas`
  (classic metrics: emu MIPS, × real C900, × 6 MHz clock, × Python).

## 4. The one semantic compromise

The fetch/data translation memos skip the MMU's `A_REF`/`A_CHG` latching in
`Desc.Attr` on cache hits (same trade-off class as the pre-existing fetch memo from
P's PR #5). No suite observes `Desc.Attr` through the board path (MMU attribute tests
call `TZ8010.Translate` directly; ROM gates + difftest all green). Observable only
by software that reads descriptor Attr back via the Z8010 SIO ports for demand
paging — the shipped Coherent 0.7.3 does not. **Opt out anytime:**
`C900P_STRICT_XLATE=1` env var or `Cpu.MemoXlate := False`.

## 5. How to build / test

- FPC ≥ 3.2.2. `./build.sh release|debug|test|difftest`. CI runs build+test on PRs.
- ROMs are **never committed** (`assets/roms/` gitignored): fetch from
  `github.com/bsdphk/PyReveng3` `examples/CBM900/`; MD5 `3b012295…` (L) /
  `372820db…` (H), 16384 B each. Without them, ROM-gated suites skip (fresh-clone
  green).
- CLI boot example:
  `./bin/c900p --config server --rom-lo assets/roms/EPROM_C_900_boot-L_V_1.0.bin --rom-hi assets/roms/EPROM_C_900_boot-H_V_1.0.bin --hd assets/Coherent.0.7.3.Vol1.Hi.Res.bin --steps 6993018 --console`
- Gotcha: the project builds with `{$B+}` — nest nil-checks, never chain `and`.

## 6. Known landmines

- `{$B+}` short-circuit issue (above).
- `TBoard.Step` VI priority order (Pa → Ct3 → Rxb/SccVector → ViPending/HDC) and the
  per-device `Pending` OR are load-bearing — the typed poll loops rely on each line
  type being owned by exactly one device class.
- Two hi-res implementations now exist (`C900P.Video.Hires` class-based,
  `C900P.HiRes` record-based) — keep them in sync or retire one.
- Perf gate is absolute and host-dependent (see §3).
