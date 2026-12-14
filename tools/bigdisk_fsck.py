#!/usr/bin/env python3
"""Host-side consistency check of a Coherent 0.7.3 filesystem inside a
hard-disk image (block accounting, like icheck, but with 32-bit maps).

usage: bigdisk_fsck.py IMAGE START_LBA

Coherent 0.7.3's own icheck keeps its block map in 16 bits, so on a
filesystem past 65,535 blocks it reports (fsize - 65536) blocks missing
and as many duplicates in the free list even when the filesystem is
sound. This walk is the independent check tools/mkbigdisk.pas relies on.

Every block of the data area must be either in exactly one file (direct,
single, double or triple indirect, indirect blocks included) or on the
free list exactly once. Exit 1 on any duplicate, missing or out-of-range
block.

Format pins (as tools/bigdisk_kernel.py): 512-byte blocks; superblock at
fs block 1 = s_isize u16 LE @0, s_fsize PDP-11 long @2, s_nfree u16 LE
@6, s_free[] PDP-11 longs @8 (s_free[0] chains to the next free-list
block, which holds a u16 count then that many longs); 64-byte inodes
from block 2, mode u16 LE @0, 13 three-byte addresses @12 (hi, lo, mid);
indirect blocks hold 128 PDP-11 longs. Device inodes carry a device
number, not blocks.
"""
import sys

BLK = 512


def canon32(b, o):
    return ((b[o] | (b[o + 1] << 8)) << 16) | b[o + 2] | (b[o + 3] << 8)


def u16(b, o):
    return b[o] | (b[o + 1] << 8)


def main(argv):
    if len(argv) != 3:
        sys.exit(__doc__.split('\n\n')[1])
    d = open(argv[1], 'rb').read()
    base = int(argv[2])

    def blk(n):
        return d[(base + n) * BLK:(base + n + 1) * BLK]

    sb = blk(1)
    isize, fsize, nfree = u16(sb, 0), canon32(sb, 2), u16(sb, 6)
    problems = []
    used = {}

    def mark(b, who):
        if b < isize or b >= fsize:
            problems.append(f'block {b} out of range (inode {who})')
        elif b in used:
            problems.append(f'block {b} in inode {who} and {used[b]}')
        else:
            used[b] = who

    for ino in range(1, (isize - 2) * 8 + 1):
        o = (base + 2 + (ino - 1) // 8) * BLK + ((ino - 1) % 8) * 64
        raw = d[o:o + 64]
        mode = u16(raw, 0)
        if mode == 0 or (mode & 0xF000) in (0x2000, 0x6000):
            continue
        addr = [(raw[12 + k * 3] << 16) | raw[13 + k * 3] |
                (raw[14 + k * 3] << 8) for k in range(13)]

        def walk(b, lvl):
            if b == 0:
                return
            mark(b, ino)
            if lvl and b < fsize:
                bb = blk(b)
                for k in range(128):
                    walk(canon32(bb, k * 4), lvl - 1)
        for k in range(10):
            walk(addr[k], 0)
        walk(addr[10], 1)
        walk(addr[11], 2)
        walk(addr[12], 3)

    free = set()
    lst = [canon32(sb, 8 + 4 * k) for k in range(nfree)]
    hops = 0
    while lst:
        for b in lst[1:] + [lst[0]]:
            if b == 0:
                continue
            if b < isize or b >= fsize:
                problems.append(f'free block {b} out of range')
            elif b in free or b in used:
                problems.append(f'free block {b} duplicated')
            free.add(b)
        nxt = lst[0]
        hops += 1
        if nxt == 0 or nxt >= fsize or hops > fsize:
            break
        bb = blk(nxt)
        lst = [canon32(bb, 2 + 4 * k) for k in range(u16(bb, 0))]

    missing = (fsize - isize) - len(used) - len(free)
    print(f'fs at LBA {base}: s_isize {isize} ({(isize - 2) * 8} inodes), '
          f's_fsize {fsize}; in files {len(used)}, free {len(free)}, '
          f'missing {missing}; highest block in a file '
          f'{max(used) if used else 0} (LBA {base + max(used, default=0)})')
    for p in problems[:20]:
        print('  ' + p)
    if problems or missing:
        sys.exit(f'bigdisk_fsck: {len(problems)} problems, {missing} missing')
    print('bigdisk_fsck: OK')


if __name__ == '__main__':
    main(sys.argv)
