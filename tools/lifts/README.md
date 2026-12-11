# Lifts and Robots: the in-emulator harness

The game itself lives in telperion2025/Commodore_900_Software under
`own/lifts_and_robots` (source, art and station generators, host build,
README with keys and how to play). This directory keeps what needs the
emulator:

- `../../.github/workflows/lifts.yml` fetches the source (`LIFTS_REF`,
  falling back to `main`), builds it with Coherent's own `cc` on a fresh
  Vol1+Vol2+Vol3 system, plays `lifts.script` and prints the screenshots
  and the binary into the log; `lifts-hd.img.gz` is uploaded with the run.
- `pack.sh SRC` packs the source onto a blank Coherent floppy.
- `run_local.sh BINARY [SCRIPT]` runs a workflow-built binary on the Vol1
  system locally (no Vol3), by default with `local.script`.
- `../mklifts.pas` is the session factory: `type`, `press`, `run`, `pbm`,
  `dump`, `flush`, plus `profile` (PC histogram), `cycles STEPS LO HI`
  (estimated Z8001 cycles a frame, leaving out the pacing wait) and
  `itrace STEPS LO HI` (per-instruction counts with mnemonics).

Play it with `./bin/c900p --interactive --config hires --hd lifts-hd.img
--speed 1500000` and run `/work/lifts/lifts` as root.
