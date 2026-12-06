# C900 Pascal Port — Design Spec & Handover

Spec v1.0, 2026-12-06. Author: Vibe (session handover), owner: Andrew Christison.

**Source of truth:** the Python emulator, repo
[telperion2025/Commodore_900](https://github.com/telperion2025/Commodore_900),
branch main, snapshot **commit `0c58b81`** (7b / milestone 7 complete; latest
commit `15c248e`, .gitignore only). State at snapshot: **767 checks /
16 suites ALL GREEN** (fresh clone 655 pass, 96 real-ROM-gated skips),
milestones 0-7 complete, real boot ROM boots Coherent 0.7.3 to a multi-user
serial login with a real hard-disk filesystem mounted in-session. The Python
repo is the **reference implementation and behavioural oracle**; this port
must be judged against it, never against guesswork.

**Mission:** a behaviour-identical Free Pascal (FPC) port of the same machine,
targeting ≥50× CPython sustained instruction throughput (~130k steps/s →
≥6.5M steps/s), so the emulator becomes comfortably interactive: full
Coherent boot in ~1-2 s, shell commands instant.

**Why Pascal:** the pre-1990 campaign doctrine is "Python, or another
compiled language if Python is too slow for a given platform" — the C900 is
the first platform where the interactive clause bites. FPC fits the existing
house ecosystem (the Python_to_Pascal project ports Python stdlib
functionality to FPC units; this port returns the favour in the opposite
direction).

Marks convention (inherited from the Python repo): **[C]** = confirmed
empirically against real hardware/software behaviour, **[S]** = sourced from
a primary document, **[TBD]** = open. Never guess hardware: unimplemented
behaviour must raise a visible error, not a plausible value.

---

## 1. Non-goals

- No cycle timing (the Python core is Tier 1: functional /
  instruction-accurate; so is the port). Milestone 8 (Tier 2 timing) is
  open in the Python repo and explicitly *not* in scope here.
- No new hardware models. Retired/unmodelled in the reference and therefore
  out of scope: the 8563 color card (never touched by surviving software,
  docs/07 §19.2), the blitter (not exercised, docs/07 §20), APU, TOD clock,
  sound (CT2/PB0), single-step latch (0x201), tape controller (command
  block at 0x080020), LAN (0x0700-0x07FF), Aux3/Aux4 chips in non-character
  configs.
- No changes to the Python repo as part of porting (bug fixes found by the
  port go back to Python first as commits, then re-port).

## 2. Provenance & licensing constraints

- The Z8001 encodings derive from the MAME Z8000 decode table
  (BSD-3-Clause, credited in the Python repo's THIRD_PARTY_NOTICES.md and
  `c900/cpu/z8000tbl.hxx` vendored). Any Pascal opcode table generated from
  that source carries the same BSD-3 notice. A from-scratch written core
  in Pascal must still credit the MAME decode-table provenance of the
  *encodings*.
- The Coherent 0.7.3 disk images are committed in the Python repo
  (`assets/*.bin`) for development only (BSD-3 since 2015, but the repo
  claims no abandonware status for Commodore firmware). Same policy here.
- **The boot EPROM dumps are NOT committed** (the GitHub push path mangles
  binaries). They are fetched locally into `assets/roms/` per docs/07 §1
  of the Python repo:
  - `EPROM_C_900_boot-L_V_1.0.bin`, 16384 B, MD5 `3b012295da0f72be7b6eb4c2a28c80e4`
  - `EPROM_C_900_boot-H_V_1.0.bin`, 16384 B, MD5 `372820dbc2e5dca437599febae482807`
  - Source: github.com/bsdphk/PyReveng3 `examples/CBM900/`
  - `.gitignore` this repo's `assets/roms/` the same way (untracked, never
    carried by a branch).

## 3. Machine summary (what is being ported)

Commodore 900: Zilog Z8001 segmented CPU (6 MHz [S: Hughes spec §2.1.1]),
Z8010 MMU, Z8036 CIO (keyboard/TOD/Centronics + IEEE/sound channel), Z80C30
SCC serial console, MOS 6545-1 character console card (lo-res), 1024x800
1bpp bitmap hi-res card, PDMAC disk card (WD1003-class hard disk + floppy
behind one doorbell). Software oracle: Coherent 0.7.3. Three machine
configs: `server` (no video), `lores` (6545-1 card), `hires` (bitmap card).

### 3.1 Project-wide memory/encoding laws [C — reference]

- Memory words stored **big-endian** (matches MAME and the ROM loader).
- Segmented addresses: linear = `(seg & 0x7F) << 16 | offset`.
- Physical address space: 8 MB (`0x000000-0x7FFFFF`).
- The boot ROM window is the **interleaved 32 KB image**: even bytes from
  boot-H, odd from boot-L (`c900.loader.interleave_boot_roms`), placed
  read-only via board reset.

## 4. Architecture map (Python module → Pascal unit)

Python repo layout (sizes at snapshot):

| Python module | Size | Role | Pascal unit (suggested) |
|---|---|---|---|
| `c900/cpu/z8001_native.py` | 22.7 KB | Z8001Native class: registers, memory access, PC/SP/flags, address arithmetic, step() | `C900P.Cpu` |
| `c900/cpu/z8001_k.py` | 11.7 KB | kernel: constants, form decoder, opcode table build, helper kernels (`k_add`, `k_sub`, ...) | `C900P.Cpu.K` (or fold in) |
| `c900/cpu/z8001_impl.py` + `_impl2.py` | 61.3 KB | instruction implementations, registered into `_IMPL` | `C900P.Cpu.Ops` |
| `c900/cpu/_ops.py` | 126 KB | **retained MAME BSD-3 port — differential reference only, NOT ported** | — |
| `c900/cpu/opmap.json` | — | generated opcode table (source of the decode) | generate `opmap.inc` from it |
| `c900/board.py` | 14.7 KB | PhysicalMemory (region-aware), Board: step/run, VI chain, reset, attach | `C900P.Board` |
| `c900/bus.py` | 2.1 KB | Bus: I/O routing to attached devices (byte + word, normal/system) | `C900P.Bus` |
| `c900/cio.py` | 12.3 KB | Z8036CIO: keyboard channel, CT3 100 Hz timer, PA interrupt | `C900P.Cio` |
| `c900/serial.py` | 8.6 KB | SccConsole: Z80C30 register law, Rx VI, output transcript; `base` param makes it the aux chips too | `C900P.Scc` |
| `c900/storage/hdc.py` | 9.6 KB | HardDiskController (PDMAC card) + `_Drive` image container | `C900P.Pdmac` |
| `c900/video/crtc6545.py` | 8.1 KB | MOS 6545-1 full register model | `C900P.Crtc` |
| `c900/video/lores.py` | 8.9 KB | LoresConsole: 16 KB char VRAM at physical 0x370000, renderer | `C900P.LoRes` |
| `c900/video/hires.py` | 12.6 KB | HiresConsole: bitmap VRAM at 0x3E0000, chargen template renderer, kernel font | `C900P.HiRes` |
| `c900/machine.py` | 8.3 KB | `make_machine(config, ram_kb, boot_roms, hd_image, floppy_image, cpu_clock_hz)` | `C900P.Machine` |
| `c900/loader.py` | 1.8 KB | ROM load + interleave | `C900P.Loader` |
| `c900/cli.py` | 2.6 KB | command-line entry | `c900p` program |
| `tests/*.py` (16 suites) | ~120 KB | the test corpus (see §9) | `tests/` (see §9) |

Pascal design decisions (binding for the port):

- **Records + manual ownership**, no classes-with-GC concerns; FPC objects
  fine but plain records/`TObject` minimal. Devices implement a common
  interface: `function Read(mode, addr: LongWord): Byte; procedure Write(mode, addr, value)` plus
  optional word variants (mirror the Python `read/read_w/write/write_w`
  dispatch).
- Memory: one flat `Array[0..MEM_SIZE-1] of Byte` owned by the CPU,
  **moved into the hot path as a `PByteArray` with range checks off** for
  release builds (keep `{$R+}` in debug; the region semantics below must
  be preserved).
- Dispatch: `case` on the fetched opcode word against a generated table
  of handler indices; handlers are small procedures taking a `PCore`
  pointer. Do NOT replicate Python's dict-of-lambdas; replicate its
  *semantics*.
- Build: `fpc -O3 -Xs` release; RTL only (house stdlib-only doctrine);
  no non-RTL dependencies.

### 4.1 The house library: Python_to_Pascal units [S]

The emulator binary stays RTL-only, but the port's TOOLS, generators and
tests do not have to start from nothing: the house FPC unit library
[telperion2025/Python_to_Pascal](https://github.com/telperion2025/Python_to_Pascal)
(own code MIT; units translated from CPython are PSF-2.0 derivative works,
per-unit attribution in its NOTICE.md) is available and should be preferred
over ad-hoc rewrites on the non-hot paths:

| Unit | Use in this port |
|---|---|
| `Json` | parsing `opmap.json` in the table generator (`tools/gen_opmap`) — the emitted `opmap.inc` is static, so the unit never ships in the emulator binary |
| `HarnessX` | the test-harness side of the Phase A suites (check/skip accounting in the house print format) |
| `Csv` | differential trace file I/O (Phase B) |
| `FormatX` | suite output formatting |
| `MachineX` | bit-twiddling helpers in test-side code |
| `ArrayX`, `IterUtils`, `FunctUtils`, `Bisect`, `HashMap`, `Heap` | test-corpus utilities |
| `DateTimeX` | run-summary wall-clock / steps-per-second reporting |

Doctrine for its use here: **depend on the library, do not vendor copies**
(its four-dialect down-port structure is its own project); if a translated
unit's code is ever inlined into this repo, carry the PSF-2.0 attribution
with it. Nothing from the library goes into the CPU dispatch hot path —
the core stays hand-written RTL-only Pascal (§11).

## 5. CPU core porting notes (the hard 20%)

### 5.1 Structure

Registers: 16 words `rw[0..15]`, byte views `rb` map odd/even, longs
`rl = rw pairs`, quads `rq`. FCW, PSAPOFF, PSAPSEG, REFRESH, MODEREG words.
`pc` is kept as a segmented address; `set_pc`/`set_pc_long`/`set_pc_reg`/
`set_pc_addr` and `fetch_addr` define the conversions — port them
verbatim.

The Python module split (native/k/impl/impl2) exists because of a
~64 KB file-size tooling boundary; Pascal can fold them into fewer units
but keep the conceptual split for review diffing.

### 5.2 Trap machinery [C — 5c session, the campaign's hardest bug]

- **PSA entries store the PC as TWO WORDS**: PC-seg word (segment in bits
  14:8) + PC-off word; **PSAPOFF carries the full 16-bit offset**. Not a
  packed long. Getting this wrong is the classic failure (it was, in
  Python 5b).
- Native vectors: vector `n` handler address at `psap + 0x3C + 2*n`,
  vector 0 = fixed VI entry. FCW per vector from PSA word 2 of the entry.
- Trap cycles (each is asserted by the Python trap-ack suite, 60 checks —
  port those assertions first):
  - privileged (incl. `mset/mres/mbit/mreq` in normal mode — a real bug the
    reference fixed),
  - reserved opcode, syscall (pushed PC = *next* instruction),
  - segment trap: **acknowledge cycle** — violation latched in VTR,
    request not yet delivered, suppressed access, delivered via SEGTRAP
    vector, FCW from entry, request re-armed, ack data on stack top, and
    the *faulting one completed* so pushed PC = next instruction; VTR
    retains violation after ack; VTR reset clears it,
  - EPU trap (PC left at second word 0x2002 when EPU absent),
  - bpt (opcode word on stack top).
- Reserved FCW bits are legitimately software-controlled: `ldctl`,
  `ldps`, trap delivery load whole words **without normalization** — do
  not "clean" them [C — fuzzer verdict].
- A program page at address 0 legally clobbers the PSA; trap delivery
  then loads garbage FCW — that is correct machine behaviour, not a bug
  [C].
- The MAME-port differential accepted class (Python docs/05): sc, bpt,
  four EPU escapes, privileged multibus-in-normal-mode representation
  differences. The native core is the reference now; the port must match
  **the native core**, and the accepted class documentation transfers as
  historical context.

### 5.3 Board & interrupt law [C — 5c/7a-3]

- `Board.step()` = one CPU instruction + segment-trap acknowledge +
  interrupt poll. **Every step**. Do not batch.
- VI line is **level-sensitive**: request_vi / deliver_vi per vector;
  delivery loads PC/FCW from the PSA vector slot (two-word PC law above).
- Priority chain, polled in this order [C — 5c, corroborated by Hughes
  §3.13 daisy chain]:
  1. keyboard CIO Port A interrupt,
  2. CIO CT3 (100 Hz system tick — required or Coherent never leaves its
     idle HALT at pc 0x300fc2),
  3. SCC Rx — **poll EVERY SCC in attach order** (main console first,
     then aux chips, each with its own WR2+status vector). The 7a-2 bug
     kept only the last chip and silently dropped the console Rx VI;
     do not repeat it,
  4. disk (vector 0x80, raised by PDMAC completion but **never required
     by Coherent** — the done flag is polled, see §7).
- `PhysicalMemory` is region-aware: device VRAM windows (hi-res 0x3E0000
  16-bit cells big-endian, lo-res 0x370000) are backed by device buffers;
  the ROM window is read-only; **unpopulated reads return 0** and writes
  are dropped [C]. Region lookups happen on every access — use a small
  sorted interval list or a coarse lookup array for speed.
- MMU: Z8010 descriptor model with **Special-I/O port-lows**
  (per-chip port-low values, e.g. 0x03F8/0x03FC for Aux1, 0x06F8/0x06FC
  for Aux3) — devices containing those port-lows attach **AROUND** the
  MMU port-low access so Special I/O still wins [C — 7a-2]. The port
  order of bus attach matters; mirror `make_machine` exactly.
- Board reset marks the ROM window present/read-only and zero-fills RAM.

### 5.4 Clock

6 MHz default (`--cpu-clock 10` for the announce-era rate) [S — Hughes
§2.1.1]. Tier 1 means the clock only feeds reported wall-time, not
behaviour; keep `cpu_clock_hz` as data.

## 6. Device models

### 6.1 Z8036 CIO (`c900/cio.py`) [C — 3f-1, 5c]

- Keyboard channel (CIO1, U78): getchar polls port 0x0011 (reg 8) bit 1
  = key ready; write 0x20 strobe to 0x0011; 7-bit key from 0x001B
  (reg 0xD, reading consumes); aux 0x001F (reg 0xF) bit 2 clear = accept.
- **Zero-read contract**: ALL CIO reads outside the live keyboard
  channel return 0x00, writes are logged, not read back. A
  write/read-back register file **breaks the boot ROM's register test**.
  This is a deliberate fidelity pin, not laziness.
- CIO2 (U66) attaches around the MMU SIO port-lows 0x00F8/0x00FC or it
  shadows MMU setup [C].
- CT3: 100 Hz tick driven from `Board.step` counting; PA interrupt
  from key press. Keyboard scan codes are **PC XT set-1 make codes**;
  shift works but is STICKY (no break handling in surviving software —
  reproduce, don't fix).

### 6.2 Z80C30 SCC (`c900/serial.py`) [C — 3f-2, 5c, 7a]

- Register decode: chan = AD5, reg = AD4:AD1; base 0x0100 for the console
  chip; **the same class instance with `base` 0x0300/0x0380 (+0x0600/0x0680
  on character-mode configs) is the Aux terminal mux** — one register
  law, many chips.
- RR0 = 0x04 idle (Tx empty) | Rx-ready bit when a char waits; RR8 read
  returns the char and clears rx_avail; WR8 write appends to the output
  transcript (the console path). WR2 vector readback; interrupt vector =
  WR2 base + status bits.
- Console output law: the kernel polls RR0 at 0x0101 and writes WR8 at
  0x0111; boot messages AND the server-config console go to **main SCC
  channel B** [C — 7a-1].
- Injection points: `send(ch)` queues one char; `output` is the
  transcript. The Pascal port should expose the same for tests.

### 6.3 MOS 6545-1 CRTC (`c900/video/crtc6545.py`) [S — data sheet, C — 4a]

- 5-bit address register; R0-R11 write-only; R12-R17 read-back with
  6/8-bit masks; status VBLANK 0x40 / LPEN 0x20 (clears on R16/R17
  read); /RES clears scan counters not the register file; character-
  clock counter model (h/row/ra/MA walk; field = (R4+1)x(R9+1) lines +
  R5 adjust in SCAN LINES; MA reloads each field).
- Boot ROM writes its own 16-entry HD6845_PARAMS table (R0=0x61, R1=0x50
  80 cols, R6=0x19 25 rows, R9=0x0D 14-line cells...) via 0x0410 select /
  0x0412 data / 0x0418 strobe.
- Coherent phase touches only R14/R15 (cursor), zero reads [C — 6a].

### 6.4 Video cards

- **Lo-res console**: 16 KB char VRAM at physical 0x370000, 80x25
  16-bit cells (char + attribute). The ROM console writes char in the
  EVEN byte, attr odd (attr 0x20 text); the **Coherent lo-res kernel
  writes cell words BYTE-SWAPPED** (char high byte, attr 0x07 low) — the
  renderer must auto-detect the byte order per cell row [C — 6a-2].
- **Hi-res card**: 1024x800 1bpp bitmap at physical 0x3E0000
  (0x19000 bytes), MSB-first pixel order. ROM glyph console: 66-byte
  chargen records at ROM 0x45FE (word 4 = `(code << 8) | 0x0010`),
  template-match renderer, 64x24 grid, rows at +0x1200 + n*0x1000,
  128-byte scanlines. Kernel console: second chargen in RAM
  (signature-scanned font table, 85x32 grid, 12-px cells, inverted
  polarity). These renderers are test/visual tooling — port them AFTER
  the machine boots; the card's device behaviour is just its RAM window
  (+ the 0x0404 strobe writes, role unknown [TBD], and the hi-res probe
  answered by VRAM presence).

### 6.5 PDMAC disk card (`c900/storage/hdc.py`) [C — 5a/5b/7b]

- One doorbell at I/O **0x0500-0x05FF**: any nonzero write rings it.
- SASI-style 16-byte command blocks at **physical** addresses (no MMU):
  hard disk at 0x080000, floppy at +0x0010 (tape +0x0020, unmodelled).
- **Armed convention**: byte at cb+0x0C == 0xFF arms the block; the
  controller processes, then writes the completion status at cb+0x0C
  and echoes +0x0D/+0x0E. Statuses: 0x00 OK (non-transfer), 0x80
  read/write done, 0x81 bad opcode, 0x92 not ready (no image / LBA out
  of range). Commands: 0x00 TestDriveReady, 0x01 Restore, 0x03
  RequestStatus, 0x05 CheckTrackFormat, 0x0C SetDriveParams, 0x04
  FormatDisk (accepted, not modelled), 0x0F ChangeCmdBlockAddr (new
  base in DMA fields, hd only), 0x08 READ / 0x0A WRITE (LBA-flat,
  byte count 0 means 1 [C — ROM's read uses bcnt=1]).
- **No completion interrupt is ever required by Coherent**: the
  controller never raises it; the Z8000 polls the done flag
  [S — docs/07 §7]. The model raises the disk VI (vector 0x80) anyway;
  keep that, but the gates must not depend on it.
- Image container: LBA-flat, any size loads, short images zero-fill
  past the end. **Geometry sidecar**: `<image>.geom` (one line:
  `cylinders heads sectors_per_track bytes_per_sector`) overrides the
  nominal geometry (default 612x4x17x512, Pleban's hdd.bin law); the
  floppy carries no nominal geometry; sidecar is nominal metadata
  only, malformed/partial files fall back to the default.
- Drive lookup: hd first, then floppy, per doorbell.

## 7. The Coherent boot facts (the port's acceptance oracle)

In rough order, a full reference run on the `server` config with the
Low.Res Vol 1 image attached to **both** hd and floppy (the rootdev
doctrine: the kernel roots on the floppy; a mixed pair breaks the boot):

1. ROM banner: `Commodore C900 diagnostics V1.0 (6/14/85)`, memory test
   `1024K OK`, CIO1/CIO2/SCC/MMU register tests, then `Automatic boot in
   progress`.
2. Floppy READ lba 2 validates the boot block; the kernel chain-loads
   (~112 sector reads) and prints `Coherent (914K, 10754) Version 0.7.3`
   on SCC chB.
3. Kernel one-shot Z8030 init at pc 0x300c98 (~7.1M steps): programs
   Aux1/Aux2 with WR9=0xC1 (MIE clear!), vectors 0x20/0x30 — aux chips
   are never read again by surviving software.
4. Kernel parks at pc 0x300fc2 in HALT awaiting CT3/VI (needs the CT3
   100 Hz tick — the #1 "kernel boots but nothing happens" failure).
5. init: only the **Low.Res** disk reaches MULTI-USER (its /drv/kv is a
   real 9108-byte l.out driver; the Hi.Res disk's /drv/kv is a dead
   inode-0 entry and init respawns the single-user shell forever —
   multi-user is per-DISK, not per-config [C — 7a-3/7b]).
6. init reads /etc/ttys (enabled: tty50 serial + tty80 video), spawns
   gettys; on the server config only the tty50 getty's
   `Coherent login:` appears on the serial console.
7. Login injection over main SCC chB (`send` char-by-char; each char is
   consumed via Rx VI, WR1=0x13/WR9=0x09 armed by the line open):
   `root` + Enter reaches a `# ` shell at ~9.55M steps.
8. In-session disk I/O: `ls /` and `cat /etc/rc` are FLOPPY commands;
   `mkdir /hd; mount /dev/hd0 /hd` issues hd READ lba 1 (superblock);
   `ls /hd` issues hd READs lba 2 + 25 and lists the hd's own root.
9. Startup race [C — 7b]: init may respawn getty right after the first
   banner; a login typed too early is eaten. Let it settle ~2M steps
   (stable banner count) before injecting.

## 8. What "behaviour-identical" means, operationally

For every test in the Python corpus, the Pascal port must produce:

- identical pass/fail per assertion (the assertion bodies port as-is),
- identical transcripts (SCC output byte-for-byte, screen decodes
  identical),
- identical command-block logs (the PDMAC `command_log` tuples),
- identical pins (park PCs, step counts to observable events are
  *allowed to differ only if no pinned assertion reads them* — but the
  reference test corpus pins several step counts; those pins transfer).

## 9. Test strategy (three phases, gates before ROMs)

**Phase A — synthetic suites port to FPC (no ROMs needed).** Port the
assertion corpus of: conformance (129), edge (112), mmu/z8010 (75),
mmu-wiring (27), block-io (19), board reset (26), trap-ack (60),
crtc (36), cio synthetic checks, pdmac synthetic checks (the sidecar +
command-block tests), aux register-law checks, cli (6). Same suite names,
same counts, same house print format
(`<suite>: <n> pass, <n> fail, <n> skipped`). Gate: **all ported suites
green with identical counts**.

**Phase B — differential trace harness.** Add a Python mode
(tools-side, uncommitted per house convention) that emits a per-step
trace (step index, pc, FCW, rw[0..15], last memory write) for the
synthetic conformance tests, capped to the first N steps; the Pascal
side replays the same tests and compares. Gate: **zero divergence over
the full synthetic corpus** (excluding the documented MAME-accepted
class, which does not apply core-vs-core here since both are the
native design).

**Phase C — real-ROM gates (needs assets).** Same gates as Python:
boot-block gate, kernel-boot gate, login gate, aux login gate, and the
7b full-machine gate (server boot → serial login → mount → `ls /hd`).
Gate: **the transcripts and command logs match the Python reference
byte-for-byte** at commit `0c58b81`.

Suite inventory at snapshot (16 suites, 767 checks):
conformance 129, edge 112, mmu 75, mmu-wiring 27, block-io 19,
board 26, cio 56, crtc 36, video 50, hires 45, pdmac 56, trap-ack 60,
boot-coherent 12, login-shell 13, aux-scc 45, cli 6. Fresh clone (no
ROMs): 655 pass, 96 skip in 14 skip sites.

## 10. Porting order (bite plan)

- **P0. Skeleton**: repo layout, .gitignore (`assets/roms/`, `*.o`,
  `*.ppu`, `c900p` binary), build script, `C900P.Bus` + `C900P.Cpu`
  scaffolding with the memory laws (§3.1). *Gate: hello-world binary
  builds; conformance data ported, red.*
- **P1. Core**: full Z8001 core + trap machinery from the k/impl
  split, opmap generated to `opmap.inc`. *Gate: Phase A conformance +
  edge suites green (241 checks).*
- **P2. Board + traps**: PhysicalMemory regions, step/ack cycle,
  VI chain skeleton, Board.reset. *Gate: trap-ack (60) + board (26) +
  block-io (19) + mmu-wiring (27) green.*
- **P3. Devices I/O**: CIO (zero-read contract!), SCC, CRTC model;
  synthetic portions of cio/crtc suites. *Gate: those suites green.*
- **P4. PDMAC + machine**: PDMAC card, loader/interleave, `make_machine`
  equivalents, sidecar. *Gate: pdmac synthetic green; Phase B
  differential harness green.*
- **P5. ROM gates**: with assets fetched, the boot-block, kernel-boot,
  login, aux login gates. *Gate: transcripts match the reference.*
- **P6. Full machine + perf**: the 7b full-machine gate; then
  optimisation (§11). *Gate: `ls /hd` via mounted HD in-session,
  byte-identical transcript; ≥6.5M steps/s sustained.*
- **P7 (optional). Video renderers**: lores/hires decoders for
  interactive use; nice-to-have once the machine is fast.

## 11. Performance engineering notes

- Release: `fpc -O3 -Xs` (or `-O4` on FPC ≥3.2), `{$R-}{$Q-}` after the
  Phase A tests prove correctness; keep a debug mode with all checks on
  and run the suite under it in CI.
- The hot loop is: fetch word → case dispatch → handler. Make the opcode
  table a `const` array of handler indices; avoid virtual dispatch in the
  core.
- Registers in a record passed by `var`/pointer; no heap allocation
  inside step. The `refcount`-free bytearray equivalents:
  `Array[0..8*1024*1024-1] of Byte`.
- 64-bit: long/quad register arithmetic (`rl`/`rq`) needs
  `{$mode objfpc}` + Int64/QWord care on flags (flags are computed on
  32/16/8-bit masks per the `k_add`/`k_sub` kernels — port those
  kernels as functions, not magic constants).
- Profile against the kernel-boot gate, not synthetic micro-tests; the
  MMU translation path (`_xlate`) is the second-hottest path after the
  dispatch loop.
- Keep the reference speeds honest: report steps/s in the run summary
  (the Python CLI prints wall-time from `cpu_clock_hz`).

## 12. Gotchas ledger (do not relearn these)

1. PSA two-word PC entries + full 16-bit PSAPOFF (§5.2) — the 5b bug.
2. CIO zero-read contract (§6.1) — breaks the ROM register test if
   violated.
3. CIO2 must attach around the MMU SIO port-lows, as must aux SCC
   blocks (§5.3).
4. VI chain polls EVERY SCC in attach order (§5.3) — the 7a-2 bug.
5. CT3 100 Hz tick must run — otherwise the kernel parks forever at
   0x300fc2.
6. Disk completion is POLLED (§6.5); the model's VI is auxiliary.
7. hd AND floppy get the SAME Low.Res image for a bootable machine
   (rootdev doctrine, §7).
8. Multi-user is per-disk: only the Low.Res /drv/kv is real (§7.5).
9. Init's getty respawn race: settle before injecting login (§7.9).
10. Words are big-endian everywhere (§3.1).
11. Reserved FCW bits are software-controlled; no normalization (§5.2).
12. The ROM window image is interleaved (boot-H even bytes) (§3.1).
13. Keyboard shift is sticky — reproduce, do not fix (§6.1).
14. Lo-res cell byte order is auto-detected: ROM vs kernel differ (§6.4).
15. `bcnt == 0` means 1 block in PDMAC reads (§6.5).

## 13. References

- Python reference repo (this port's oracle): Commodore_900 @ `0c58b81`;
  docs/02-emulation-spec.md (spec, v1.23), docs/07-memory-map.md (the
  empirical pin book, §1-22), docs/05 (differential method),
  README.md (milestone narrative).
- Frank Hughes, "C900 System Hardware Specification" Rev 1.5 (3/85) —
  the primary hardware document (archive.org scan).
- PHK's PyReveng3 (github.com/bsdphk/PyReveng3, BSD-2) — ROM dumps,
  disassembly labels, the physical machine's provenance.
- Michal Pleban's C900 emulator (bus.c etc.) — DMA/card behaviour
  pins, hdd.bin geometry.
- MAME Z8000 core (BSD-3) — opcode-encoding provenance.
- datamuseum.dk CBM900 wiki — board architecture.

*Spec v1.0, 2026-12-06 — initial handover at Python `0c58b81`
(milestone 7 complete). Changelog entries append here in the Python
repo's style.*

*Spec v1.1, 2026-12-06 — added §4.1: the Python_to_Pascal house unit
library is available to the port's tools/tests (Json for the opmap
generator, HarnessX for the suite harness, Csv for differential traces,
etc.); RTL-only doctrine unchanged for the emulator binary.*
