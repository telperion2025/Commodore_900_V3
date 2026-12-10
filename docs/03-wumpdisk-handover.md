# Handover: BSD-games-to-Coherent campaign (wump, PHASE 1) — for Vibe Code

**Date:** 2026-12-10 · **Author session:** Vibe Work (this conversation) · **Recipient:** Vibe Code
**Scope:** everything done on the wump port and the games-disk factory, plus the standing constraints, protocols and gotchas needed to continue without rediscovery.

---

## 1. Mission and repo map

Goal: port the vendored bsdgames-pool (19 games, tiers 1–4) to Coherent 0.7.3's K&R `cc`, compile them **with Coherent's own compiler inside the C900 emulator**, and play them there. The runtime reference emulator doctrine was later refined: **build/verify via CI in `Commodore_900_V3`** (the performance rewrite, ~9.5M steps/s, carries the mkcoherent tooling), with `Commodore_900_P` (strict-semantics no-compromises port, never archived) as the conformance backstop. The Python repo `Commodore_900` is the pinned oracle.

| Repo | Role | Relevant paths |
|---|---|---|
| `telperion2025/Commodore_900_software` | The ports | `ports/bsdgames-pool/wump/coherent/`, `.github/workflows/ports-build.yml` |
| `telperion2025/Commodore_900_V3` | Emulator + factories (CI has internet + FPC) | `tools/mkcoherent.pas`, `tools/mkwumpdisk.pas`, `tools/inject_wump.py`, `tools/coherentfs.py`, `tools/ship_checkpoint.py`, `tools/ship_ci_log.py`, `tools/wumpdisk-src/`, `.github/workflows/wumpdisk.yml` |
| `telperion2025/Commodore_900_P` | Strict-semantics backstop | PR #6 (`bin/c900p` CLI front-end) still open |
| `telperion2025/Commodore_900` | Python oracle (frozen @ 0c58b81) | — |

Local reference material: `/home/user/knowledge/c900-emulator/` (`KNOWLEDGE.md`, `mkcoherent-campaign.md`, `coherent-docs/` = extracted Coherent 0.7.3 manual texts, `hardware/`). Coherent manuals are also committed in-repo as PDFs in `Commodore_900_software`? — no: the extracted texts live only in the knowledge folder; treat as read-only reference.

## 2. What is DONE

### 2.1 wump port (Commodore_900_software) — COMPLETE, host gate GREEN

`ports/bsdgames-pool/wump/coherent/`: `wump.c` (K&R conversion), `pathnames.h` (`_PATH_WUMPINFO \"/usr/games/wump.info\"`), `Makefile.coherent` (`cc -O wump.c; mv l.out wump` — Coherent cc has **no `-o`**), `README.md` (full change table).

Conversion recipe (the template for the other 18 games):

- Includes: **`stdio.h` only**. Coherent 0.7.3 has **no `stdlib.h` and no `string.h`** (pinned by Vol3 include-tree dissection). Drop `err.h`, all `sys/*`, `unistd.h`.
- ANSI prototypes → old-style K&R declarations (Coherent cc = K&R 1978 + `void`/`enum`, no prototypes).
- `getopt` → hand option parser; `srandomdev`/`random` → house LCG (`wump_seed`/`wump_rand`, seeded `time((long*)0)`); `strtok` → house splitter `tok()`; `qsort` → inline exchange sort (note: **BSD's `int_compare` compared POINTERS — a genuine upstream bug**; the port actually sorts the room numbers).
- `instructions()` pager (`access/fork/dup2/execl/waitpid`) → plain `open/read/write` dump (stock Coherent has no pager).
- Old-style libc decls needed because headers are thin: `int open(); int read(); int write(); int close(); long time(); int atoi(); void exit();` — `exit` must be `void` (gcc's builtin check trips `int exit();` under `-Werror`).
- BSD `?:` precedence oddity in `shoot()`: `(rand%level==EASY) ? 12 : (9 < lastchance+=2)` — rewritten as the equivalent short-circuit `wump_rand() % level == EASY || 9 < (lastchance += 2)` (semantics preserved incl. non-evaluation of the `+=`; the branch is ALWAYS taken when the remainder equals EASY — BSD bug kept for conformance).

Host CI gate `.github/workflows/ports-build.yml`: `gcc -std=gnu89 -pedantic -Wall -Werror` over `find ports -path '*/coherent/*.c'`; log shipped to `ports-ci-log-<run>` branch. **GREEN at run 48600759792.**

Residue-scan lesson: scan **code only** (strip `/* */` comments first) — the port's own explanatory comments legitimately name the removed BSD calls and will false-positive.

### 2.2 Games-disk factory (Commodore_900_V3) — BUILT, blocked on toolchain staging, now unblocked by Vol3

`mkwumpdisk.pas` (derived deliberately-frozen-from `mkcoherent.pas`): boots real Coherent, logs in as root (5c typing protocol), swaps in a prepared hard-disk medium (offline-injected games disk), mounts `/dev/hd0 /f0`, `cd /f0`, `cc wump.c`, `mv l.out wump`, plays with scripted keys (`Instructions? (y-n) ` → `n` → `You are in room` → `q`), umounts, syncs, flushes the disk; `--verify` replays from the flushed image.

`inject_wump.py` + `coherentfs.py`: offline Coherent-fs surgery (format pins in the file docstring: 512-byte blocks, inode table at block 2, 64-byte 1-based inodes, root=ino 2, direct slots u16 LE 3-byte-stride from byte 13, slot 10 = indirect, dir entries 16 bytes). **Writer limitation: ≤10 direct blocks (5120 bytes) per file — indirect-block support NOT yet implemented.**

Current CI state: the factory reaches the `cc wump.c` stage and fails `Can't find cc` — expected; see §3.

## 3. The toolchain findings (the core new knowledge)

All pinned by CI dissection (runs 48596832402, 48597685202, 48598722314; logs on `ci-log-*`/`ci-live-*` branches):

1. **cc is not on Vol1** (boot disk). Vol1.Low.Res tree: 44 `/bin` utilities, `/etc`, `/kit/cpsys`, `/drv/kv`, **no cc, empty `/lib`, empty `/usr/include`**.
2. **Vol2 carries the command/dev disk**: `/bin/cc` is a **54-byte shell script**: `set -` + `exec /bin/ccx -VSPVAL -VSINU -VSUREG -VSUVAR $*` — **hardcoded `/bin/ccx`**, so the toolchain must live at `/bin` on the **root** filesystem. Also on Vol2: `ccx` (15,458 B), `as` (38,006 B), `ld` (19,486 B), `ar`, `ranlib`, `make`, `sed`, `yacc`, `lex`, `awk`, ~90 commands. No `/lib`.
3. **`ccx` needs `/lib` runtime objects** (strings: `/lib/`, `/usr/lib/`, `rcrts0.o`, `rmcrts0.o`, `dtoa.o`, `/tmp/cc`; `ld` strings: `/lib/lib%s.a`, `/usr/lib/lib%s.a`). None exist on Vol1/Vol2.
4. **The missing third disk was found**: `Coherent.0.7.3.Vol3.bin` at zimmers.net (`http://ftp.zimmers.net/anonftp/pub/cbm/firmware/computers/c900/`, mirror `https://bozimmerman.com/anonftp/pub/cbm/firmware/computers/c900/`) — 1,184,624 bytes, **md5 `27f66963b11a255d6e75d8947a71fc10`**, now fetched + dissected + md5-pinned by the workflow. Vol3 = the **development disk**: `/lib/cc0` (46,374 B), `cc1` (59,292 B), `cc2`, `cc3`, `cpp`, `crts0.o`, `dtoa.o`, `libc.a` (10,526 B), `libm.a`, `scrts0.o`, `slibc.a`, `liby.a`; `/usr/include` (stdio.h, ctype.h, signal.h, math.h, errno.h, l.out.h, sys/…; **no stdlib.h, no string.h**); bonus: `/usr/games/moo`, `fortune`, `rubik`.
5. The Release Notes describe the real install: **boot Vol1 → type `build` → it destroys+writes the hd0 root fs, you remove the floppy and reset, it reboots FROM HARD DISK, then asks for the two remaining floppies in order (Vol2, Vol3) to load commands/utilities.**

## 4. Chosen design (next milestone): the real `build` factory

Do the authentic thing instead of offline-copying the toolchain:

1. **Stage A (mksysdisk):** boot Vol1 (root fs on floppy, rootdev doctrine), swap in a blank **hard-disk** medium, type `build`, answer its prompts; at the \"reboot from hard disk\" step reboot with an empty/floppy-less config (hd boot already modeled — ROM falls back to the hd boot block, 5a/5b pins); at the \"mount next disk\" prompts **swap the floppy medium** Vol2 → Vol3 (legitimate pause points — the kernel isn't paging from the floppy then). Result: a full bootable Coherent dev system on hd0 with working cc. Flush as `coherent-sys.img`. This image is reusable for all 19 games.
2. **Stage B (mkwumpdisk v2):** boot with the sys image as hd0 (rootdev inverts: root is now the hard disk; the floppy channel is FREE). Prepare the wump sources floppy offline (mkcoherent-built fs + injected sources), attach as fd0, `mount /dev/fd0 /f0`, `cd /f0`, `cc -O wump.c`, `mv l.out wump`, play the game (scripted), `cp` into the sys image's `/usr/games`, flush.

Open risks to check first (cheap CI probes): does `build` write a valid hd boot block; the exact prompt strings and their timing (screen-decode waits, not write(4)); whether `build` is a script (722 B — dump it with `coherentfs.py --cat /bin/build` first!) and what it really invokes.

Alternative route (fallback, not chosen): extend `coherentfs.py`'s writer with indirect-block support and copy the Vol2+Vol3 toolchain into the games disk offline. Needed anyway if we ever inject files >5120 bytes.

## 5. CI observability machinery (built this session — use it)

- **`ci-live-<run>` branches**: every pipeline stage checkpoints its log-so-far via `tools/ship_checkpoint.py` (REST API route; the Actions log API is unreachable from both the dev sandbox AND the sandbox web tools — api.github.com is unreadable to `open_url`). Read live logs with `get_file_contents` **`ref:`** (NOT `branch:` — silently ignored) on `refs/heads/ci-live-<run>`.
- Per-step `timeout-minutes` on every hang-capable stage (ROM fetch 10, dissect 5, mkcoherent 30, compile-play 60). **A hung stage previously burned a full 120-min job invisibly.**
- `coherentfs.py` dissect has cycle/depth/entry guards (`MAX_DEPTH` 12, `MAX_FILES` 4096) — real images can produce pathological dirent graphs.
- Modes: `coherentfs.py IMG` (tree), `--cat /path` (raw content), `--strings /path` (path-like tokens).
- Workflow gotchas already paid for: step names must not contain unquoted `colon+space`; `if: always()` REST log shipper (`ship_ci_log.py`) + `wumpdisk-log.yml` workflow_run sidecar (ships step logs of completed runs; note it has never successfully shipped — treat the in-run shipper + live checkpoints as the reliable routes until proven).
- Vol3 is fetched at runtime in CI (never committed; md5 checked against the pinned value).

## 6. Standing protocols and gotchas (do not rediscover)

- **Push discipline:** fetch remote text → anchored string replaces (assert every anchor) → push → re-fetch → byte-exact compare. `push_files` corrupts binaries; text only. Never retype file content.
- **Typing protocol** (proven, 5c login suite): `Kbd.Press` scan codes; per key: consume (cap 600k steps) then settle 100k. `/etc/getty` → login prompt on SCREEN; `root` → `# `. Scan codes: space = `0x39`, `*` = `0x37`. Login chain includes a live `ls /etc` space-check (assert listing content, never the echo).
- **Boot:** run to first HALT at pc `0x300FC2` (~7.15M steps is a transient park; cap 17M), assert `# ` via the kernel-font screen decode (`THiResConsole.KernelText`, font base `0xA3AE6`).
- **Output observation:** `write(4)` tap sees char-at-a-time output only; `ls` listings and command echo are block writes — assert on the decoded kernel screen. Typed echoes render with spurious gaps (`#l s /etc`).
- **Rootdev doctrine:** never blank/swap the floppy of a running machine that roots on it (poisons page-ins). The hard-disk channel is safe to swap mid-session (kernel never mounts it in the build phase). This **inverts** after the real `build`: root becomes hd0 and the floppy is free.
- **FPC:** nests `{ }` comments; `{` inside a `{ }` comment is fatal. Read files >50 KB paginated before pushing (a 64 KB GitHub truncation once cost a reconstruction).
- **Sandbox:** no C compiler, no FPC → CI is the verification instrument; poll with the bash `sleep` tool (~2–5 min/run; wumpdisk runs ≈5 min to the cc stage). GitHub commit info: `list_commits`, `get_commit`; no workflow-run listing tool exists — `ci-live-*`/`ci-log-*` branches are the run-status oracle.
- Coherent 0.7.3 oddities: `/etc/motd` does not exist; images: Vol1.Hi.Res has a **dead `/drv/kv` inode** (single-user forever — use **Low.Res** for multi-user); the C900 has ONE floppy drive (media swaps, not multiple drives).

## 7. Current repo state snapshot (2026-12-10 ~17:30 UTC)

- `Commodore_900_software` main: wump port gate GREEN (run 48600759792).
- `Commodore_900_V3` main: wumpdisk factory + checkpoints + Vol3 fetch/md5-pin; last observed run reached the `cc` stage and failed `Can't find cc` as expected (this is the pre-build-factory baseline, not a bug to fix in mkwumpdisk.pas).
- Artifact branches: `ci-log-<run>` (end-of-run logs), `ci-live-<run>` (live checkpoints; e.g. 48596832402, 48597685202, 48598722314 carry the full dissections), `image-export` (mkcoherent-built base image, md5 `9d24fdb87222e1708e99cddaf5edd417`), `wump-export` (empty so far — no games disk produced yet).
- Knowledge: `c900-emulator` topic (incl. `mkcoherent-campaign.md`) and `project-status` tracker fully updated with all of the above.

## 8. Ordered next steps

1. CI probe run: dump `/bin/build` (`--cat`) and its strings; confirm it's a script and read its command sequence before writing any factory code.
2. Implement **Stage A** (`mksysdisk.pas` + `mksysdisk.yml`): the real `build` procedure with floppy swaps (Vol2 → Vol3) and an hd reboot; verify a root shell on the built hd image and a working `cc --version`-equivalent (e.g. compile a hello-world to `l.out` and run it).
3. Implement **Stage B**: wump sources floppy + compile + scripted play + `cp` to `/usr/games`; flush the finished dev-system games image; export to `wump-export`.
4. Then: runtime conformance (seeded runs, frame oracle vs the Python emulator), port #2 (fish or hangman; hangman needs the `/usr/share/dict/words` decision and answers the tcurses-shim question), and P's interactive front-end (PR #6) for strict-semantics playback.
5. Housekeeping: `coherentfs.py` writer indirect-block support (needed for any file >5120 B); clean up old `ci-log-*` branches opportunistically; consider committing Vol3 to repo assets (large-file route) if runtime fetch ever flakes.

**Quick start for Vibe Code:** read `/home/user/knowledge/c900-emulator/KNOWLEDGE.md` and `mkcoherent-campaign.md` (V3 `HANDOVER.md` §7 in-repo), then start at step 1 above. All CI observation goes through `ci-live-*` branches with `ref:`.
