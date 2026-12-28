#!/usr/bin/env python3
"""Offline Coherent-fs checks against the committed real disks.

Pins the superblock layout (s_fsize is a PDP-11 canonical long at byte 2,
s_nfree a u16 at byte 6) and checks that inject_wump.py changes nothing in
the superblock except s_fsize: the earlier u32-LE-at-4 write zeroed
s_nfree, which breaks the kernel's first block allocation on that disk.
Run: python3 tests/py/test_coherentfs.py   (exit 1 on any failure)
"""
import os, subprocess, sys, tempfile
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
sys.path.insert(0, os.path.join(ROOT, 'tools'))
from coherentfs import CoherentFs, BLK, SB_FSIZE  # noqa: E402

fails = 0
# Print one result line; the detail only when the check failed.
def check(label, cond, detail=''):
    global fails
    print(('ok   ' if cond else 'FAIL ') + label + (f'  [{detail}]' if detail and not cond else ''))
    fails += 0 if cond else 1

DISKS = {'Vol1.Low.Res': 42, 'Vol1.Hi.Res': 64, 'Vol2': 60}   # s_nfree as dumped
for name, nfree in DISKS.items():
    fs = CoherentFs(bytearray(open(os.path.join(ROOT, f'assets/Coherent.0.7.3.{name}.bin'), 'rb').read()))
    check(f'{name}: s_fsize = 2300 (mkfs recipe)', fs.fsize == 2300, fs.fsize)
    check(f'{name}: s_nfree = {nfree}', fs.nfree == nfree, fs.nfree)
    check(f'{name}: s_fsize within image', fs.fsize <= fs.nblocks, (fs.fsize, fs.nblocks))

# inject a >10-block file (needs the indirect block) into a copy of Vol1
src = os.path.join(ROOT, 'assets/Coherent.0.7.3.Vol1.Low.Res.bin')
wump = os.path.join(ROOT, 'tools/wumpdisk-src/wump.c')
with tempfile.TemporaryDirectory() as td:
    # The committed image can have an incomplete last block; cut it off
    # first.
    base = os.path.join(td, 'base.img')
    raw = open(src, 'rb').read()
    open(base, 'wb').write(raw[:len(raw) - len(raw) % BLK])  # work on a copy, never on the committed file
    out = os.path.join(td, 'out.img')
    r = subprocess.run([sys.executable, os.path.join(ROOT, 'tools/inject_wump.py'), base, out, wump],
                       capture_output=True, text=True)
    check('inject_wump.py succeeds and self-validates', r.returncode == 0, r.stdout[-400:] + r.stderr[-400:])
    if r.returncode == 0:
        b, a = open(base, 'rb').read(), open(out, 'rb').read()
        # Compare the superblock (block 1) byte by byte.
        diff = [i for i in range(BLK) if b[BLK + i] != a[BLK + i]]
        check('superblock: only s_fsize bytes changed', set(diff) <= set(range(SB_FSIZE, SB_FSIZE + 4)), diff)
        fs2 = CoherentFs(bytearray(a))
        check('superblock: s_nfree preserved (42)', fs2.nfree == 42, fs2.nfree)
        check('superblock: s_fsize covers the appended blocks', fs2.fsize == len(a) // BLK, (fs2.fsize, len(a) // BLK))
        ino = dict(fs2.listdir(2)).get('wump.c')
        check('wump.c listed in root and reads back byte-exact',
              ino is not None and fs2.read_file(ino) == open(wump, 'rb').read())

print(f'coherentfs: {fails} failure(s)')
sys.exit(1 if fails else 0)
