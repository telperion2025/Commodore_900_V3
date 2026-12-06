# Commodore_900_P — the Free Pascal port of the Commodore 900 emulator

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

Status: spec landed; port not yet started (bite P0 next).

House conventions (carried over): spec before code; [C]/[S]/[TBD] evidence
marks; never guess hardware — unimplemented behaviour raises a visible
error; no ROM dumps committed (`assets/roms/` is gitignored; fetch per
the spec's §2 when running the real-ROM gates).
