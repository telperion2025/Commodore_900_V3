#!/usr/bin/env python3
"""Inject files into a Coherent 0.7.3 hard-disk image (offline fs surgery).

Part of the C900 software campaign games-disk factory: prepares the
source disk that tools/mkwumpdisk.pas then compiles in-emulator.

Strategy (see coherentfs.py for the format pins):
  - data blocks are APPENDED past the end of the image and s_fsize (the
    canonical long at superblock byte 2) is bumped to cover them; no other
    superblock byte changes (checked, and pinned by tests/py).  The kernel allocates blocks only from its
    superblock freelist, which we never touch, so the kernel can never
    hand our blocks out; and any read bound-check sees a legal bno.
  - inodes are taken from the TAIL of the inode table (kernel ialloc
    scans from the front, so a compile session creating a handful of
    temp files cannot collide with ours).
  - directory entries are appended to the image-root directory
    (growth within its already-allocated block(s)).

usage: inject_wump.py BASE_IMAGE OUT_IMAGE FILE [FILE ...]
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from coherentfs import CoherentFs, BLK, SB_FSIZE

# Read the image, write the files into it, save it under a new name, and
# read it again to compare.
def main():
    if len(sys.argv) < 4:
        raise SystemExit(__doc__)
    img_path, out_path, *files = sys.argv[1:]
    fs = CoherentFs(bytearray(open(img_path, 'rb').read()))
    data = fs.data   # single source of truth from here on
    isize = fs.isize   # first data block; inode table = blocks 2..isize-1
    n_inodes = (isize - 2) * 8
    print(f'image: {img_path}: {fs.nblocks} blocks, isize={isize} '
          f'({n_inodes} inodes), fsize={fs.fsize}')
    print('root before:', fs.listdir(2))

    # tail inodes, reverse order so the first file gets the very last
    inos = [n_inodes - i for i in range(len(files))]
    for ino in inos:
        mode = fs.inode_mode(ino)
        if mode != 0:
            raise SystemExit(f'ABORT: tail inode {ino} not free (mode {mode:#x})')

    contents = [open(p, 'rb').read() for p in files]  # the files as they are on the host
    nblocks = [(len(c) + BLK - 1)//BLK for c in contents]

    # ---- plan block numbers (appended, in append order) ----
    cursor = fs.nblocks  # the next block number to give out
    plan = []   # (kind, blocks_list, indirect_block)
    for nb in nblocks:
        fblocks = list(range(cursor, cursor + nb))
        cursor += nb
        ind = None
        if nb > 10:  # the indirect block follows the data
            ind = cursor
            cursor += 1
        plan.append((fblocks, ind))

    # ---- append blocks in exact number order, build inode metadata ----
    for (fblocks, ind), content, ino, nb in zip(plan, contents, inos, nblocks):
        base = fs.inode_block(ino)*BLK + fs.inode_off(ino)  # position of the inode in the image
        data[base:base+64] = bytes(64)
        fs._put16(data, base + 0, 0x81A4)   # regular file, 0644
        fs._put16(data, base + 2, 1)        # nlink
        fs._put16(data, base + 6, 1)        # owner (mirrors the success inode)
        fs._put16(data, base + 10, len(content))
        for k in range(min(nb, 10)):
            # A block address has three bytes, high, low, middle, and
            # starts at offset 12. No block number here needs more than 16
            # bits, so writing a word at offset 13 is enough.
            fs._put16(data, base + 13 + k*3, fblocks[k])
        if nb > 10:
            fs._put16(data, base + 13 + 10*3, ind)
        for k in range(nb):
            chunk = content[k*BLK:(k+1)*BLK]
            data.extend(chunk + bytes(BLK - len(chunk)))
        if ind is not None:
            ib = bytearray(BLK)
            for k in range(nb - 10):  # the addresses that did not fit into the inode
                fs._put32(ib, 2 + k*4, fblocks[10 + k])
            data.extend(ib)
        name = files[0]  # placeholder, fixed below in printout
        print(f'  inode {ino}: {len(content)} bytes, {nb} blocks '
              f'(direct {min(nb,10)}, indirect {max(0,nb-10)} at blk {ind})')

    # ---- directory entries in the image root ----
    for path, ino in zip(files, inos):
        name = path.rsplit('/', 1)[-1]
        fs.add_dirent(2, name, ino)
        print(f'  dirent: /{name} -> inode {ino}')

    # bump s_fsize (canonical long @2) to cover the appended blocks; touch
    # NOTHING else in the superblock (s_nfree @6 and the free list must
    # survive, or the kernel's first block allocation on this disk fails)
    sb_before = bytes(data[BLK:2*BLK])
    fs._put_canon32(data, BLK + SB_FSIZE, len(data)//BLK)
    changed = [i for i in range(BLK) if data[BLK + i] != sb_before[i]]
    if any(i not in range(SB_FSIZE, SB_FSIZE + 4) for i in changed):
        raise SystemExit(f'ABORT: superblock bytes outside s_fsize changed: {changed}')
    print(f'appended to {len(data)//BLK} blocks (was {fs.nblocks}); '
          f'new fsize={len(data)//BLK}')

    open(out_path, 'wb').write(bytes(data))

    # ---- validation: re-read and byte-compare ----
    fs2 = CoherentFs(bytearray(open(out_path, 'rb').read()))
    ok = True
    for path, ino in zip(files, inos):
        name = path.rsplit('/', 1)[-1]
        expect = open(path, 'rb').read()
        dirs = dict(fs2.listdir(2))
        got = fs2.read_file(ino)
        match = got == expect
        # A file is right when its contents agree and the directory lists
        # it.
        ok = ok and match and dirs.get(name) == ino
        print(f'verify /{name}: listed={dirs.get(name)} ino={ino} '
              f'content_match={match} ({len(got)}/{len(expect)} bytes)')
    if fs2.fsize != len(data)//BLK or fs2.nfree != fs.nfree:
        print(f'superblock: fsize {fs2.fsize} (want {len(data)//BLK}), '
              f'nfree {fs2.nfree} (want {fs.nfree})')
        ok = False
    if not ok:
        raise SystemExit('VALIDATION FAILED')
    print('VALIDATED:', out_path)

if __name__ == '__main__':
    main()
