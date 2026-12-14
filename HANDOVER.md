# HANDOVER — Commodore_900_V3 (performance rewrite of the Pascal C900 emulator)

Status at 2026-12-10: suites enforced green in CI (incl. real-ROM gates, fetched with pinned MD5); strict MMU translation is the default in V3.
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
| #3 | `TCore.MemoXlate` is now OFF by default (strict = full `TZ8010.Translate` latching); the memoised fast path is opt-in via `C900P_FAST_XLATE=1`; mmu-wiring checks pin both modes | fidelity is the default, speed the opt-in |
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
- Strict mode (default): 7.04M sandbox — still above the 6.5M gate. Fast mode (`C900P_FAST_XLATE=1`): ~9.5M.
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
Default (strict); `C900P_FAST_XLATE=1` env var or `Cpu.MemoXlate := True` for the fast path.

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

## 7. mkcoherent: a Coherent-built disk image (2026-12-08)

`tools/mkcoherent.pas` (driven by `.github/workflows/mkcoherent.yml`) boots real
Coherent 0.7.3 headlessly, logs in as root (5c keyboard latch protocol, park at
`pc=0x300FC2` after ~7.2M steps), types the Release Notes section 4 recipe against
a blank hard-disk medium swapped in at runtime, flushes the medium to
`coherent-fd.img`, and verifies with a second machine that mounts the image and
lists the seeded file.

Recipe typed at the root shell (all work done by Coherent itself):

    /etc/mkfs /dev/hd0 2300
    /etc/mount /dev/hd0 /f0
    cp /etc/passwd /f0/success
    /etc/umount /dev/hd0
    sync

Final result (run 48096370580): `done: coherent-fd.img`, md5
`9d24fdb87222e1708e99cddaf5edd417`, 2300 blocks (1,177,600 bytes). Offline fs
dissection confirms a genuine Coherent fs: root dir contains `.` `..` and
`success`; `success` is inode 3, mode 0x81a4, 232 bytes, content = Coherent's
`/etc/passwd` (`root::0:1:System Administrator:/...`).

### Lessons (each cost one CI run)

1. **Rootdev doctrine**: the C900 boot ROM gives the kernel its root filesystem
   on the FLOPPY. Never blank a running machine's floppy medium; the first
   uncached page-in feeds zeros into the shell (`Argument too long` from
   `bin/sh lex.c`). The build target is the hard disk, `/dev/hd0`, which is
   never the root fs. Mounting hd0 after the medium swap works normally
   (command log shows `hd op=0A lba=1` = fresh superblock read; no stale-cache
   problem in practice).
2. **The write(4) console tap sees only char-at-a-time tty output.** `ls`
   listings and the command echo render via block writes, invisible to the
   tap; assert on the decoded kernel screen (`THiResConsole.KernelText`).
   The screen echoes typed commands with spurious gaps (`#l s /etc`), so
   assert the listing, never the echo.
3. **Errors some commands print are also easy to miss**: dump the build-phase
   screen decode after the recipe (kept under `--verbose`) when debugging.
4. **`/etc/motd` does not exist in Coherent 0.7.3** even though the Release
   Notes recipe mentions it; `cp` printed `can't find` and the fs stayed
   valid but empty. Seed with a file that exists, and pick a destination name
   (`success`) that cannot false-positive against the command echo.
5. **ktab scan codes** (boot ROM logical 0x76a9, even bytes from boot-H):
   space = 0x39 (verified live in-emulator), `*` = 0x37 (NOT 0x36, which is
   0xff).
6. **FPC nests `{ }` comments**: never place `{` inside a `{ }` comment.
7. **Push discipline**: `push_files` corrupts binary payloads (UTF-8
   transit); text is fine but transcription-fragile. Always fetch the remote
   text, do anchored string replaces (assert each anchor), push, re-fetch and
   compare exactly.

### CI verification loop (no FPC in the dev sandbox)

Push to `main` (paths: `tools/mkcoherent.pas`, the workflow) triggers
`mkcoherent-image`: install fpc 3.2.2, fetch boot EPROMs at runtime
(`tools/fetch_roms.sh`, pinned MD5, never committed), build, run the tool with
`--verify --verbose`. Every step tees to `ci-run.log`; the log, the image and
(on a failed boot) park dumps are uploaded as the run artifact
`mkcoherent-<run>` (14-day retention; the workflow is read-only and pushes no
branches). Park memory dumps have the 32 KB boot-ROM window zeroed before
upload, and the step refuses to continue unless it reads back as zeros. A run
takes about 2 minutes; the emulator runs ~7M steps/s (strict MMU) so
a full boot is ~18 s of the budget.

### ROM policy

The C900 boot EPROMs are treated as abandonware for development use. They are
never committed (`assets/roms/` gitignored) and fetched at runtime from
`bsdphk/PyReveng3` `examples/CBM900/` with pinned MD5s `3b012295...` (L) and
`372820db...` (H), 16384 bytes each. Do not redistribute them.

## 8. mkbigdisk: an 80 MB hard disk (2026-12-11)

`tools/mkbigdisk.pas` (workflow `.github/workflows/bigdisk.yml`) installs
Coherent 0.7.3 with its own `/bin/build` on a 1024 x 9 x 17 drive
(156,672 blocks, 80.2 MB, the Seagate ST-4096 shape) and proves the whole
drive is usable. No emulator change was needed: the PDMAC model is
LBA-flat with a 21-bit LBA (1 GiB) and `.geom` is nominal metadata.

What limits the stock system to 21 MB, and what the factory does about it:

1. **The kernel's partition table.** The `wd` driver takes every partition
   from `wdbtab_`, 16 (start, size) pairs of big-endian longs in the
   kernel's initialised data, indexed by minor & 15. Stock: hd0-hd3 =
   10,336 blocks each at 0 / 10,336 / 20,672 / 31,008, minor 15
   (`rhdall0`) = 41,344 (the drive less 4 cylinders). `wdparam_`
   (6 bytes, stock `0f 42 64 08 08 11`) is the payload of the
   SetDriveParams (op 0C) command, confirmed in the PDMAC log; bytes 1-2
   decode as heads << 4 | cyl >> 8, cyl & 255 and byte 5 as sectors per
   track (612 x 4 x 17); bytes 0, 3, 4 are kept as they are.
   `tools/bigdisk_kernel.py` finds both through the kernel's own l.out
   symbol table and patches `/hdcoherent` (the kernel `build` installs as
   the hard disk's `/coherent`) in a copy of Vol1: hd0 10,336 (unchanged,
   `/kit/hdproto` expects it), **hd1 125,052 (64 MB, `/u`)**, hd2 and
   hd3 10,336 each at the end, rhdall0 156,060. The same patch a 1985
   owner would make with `db -w /coherent`. The floppy's boot kernel is
   left stock, so `build` itself runs unpatched.
2. **mkfs's inode table.** Coherent's mkfs keeps a table per inode in
   one 64 KB data segment. Its default (about one inode per 7 blocks,
   ~17,900 for hd1) dies with `Segmentation violation -- core dumped`;
   `-i 16376` or more fails `memory allocation failed`; **`-i 16000`
   works** (and 110,000-block filesystems work with the default).
3. **icheck is 16-bit.** On a filesystem past 65,535 blocks `check`
   reports exactly fsize - 65536 blocks `missing` and as many `dups in
   free` on a sound filesystem. `tools/bigdisk_fsck.py` is the
   independent 32-bit check (0 missing, 0 dups, free count = df's).

Other things learned:

- `/kit/hdproto` gives the hard-disk system no whole-drive node:
  `/etc/mknod /dev/rhdall0 c 2 15` first, or dd quietly makes a plain file.
- Coherent's dd does `seek=` with lseek but `skip=` by reading every
  skipped record (~15k steps per raw block), and a raw read past the end
  of a partition returns `dd: I/O error` (give `count=`).
- Multi-block raw reads from dd (bs=52224) fail `dd: I/O error` with no
  PDMAC command issued; single-block raw I/O is fine. Kernel side, not
  investigated.
- mkfs's free list hands out the LOW end of a partition first.
- The hi-res Vol1 system boots single-user, so `/etc/rc` (which would
  mount hd1 on `/u`) never runs; mount by hand.

Proven by the factory (local run, Vol2 standing in for Vol3; CI runs
the real Vol3): raw writes and read-backs at the last block of hd1
(LBA 135,387) and of the drive (LBA 156,059, written through rhdall0,
read back through rhd3); writes one block past either end refused with
nothing reaching the PDMAC; mkfs + mount + df (`123049/123050`); two
/bin copies and three 5,292,032-byte files with file writes up to LBA
49,846; umount, check; reboot from the hard disk, mount, files and sizes
intact. Run time about 3.5 minutes. Not known: whether the real C900
hard-disk controller (8048 firmware, `MCU_WDC_U10.bin` in PyReveng3)
accepts 9 heads / 1,024 cylinders; the emulator does not model it.

`MKBIGDISK_PROBE='cmd1%cmd2'` runs those shell lines after the install,
dumps the screen, flushes the image and stops (debugging aid).
