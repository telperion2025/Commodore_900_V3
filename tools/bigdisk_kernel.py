#!/usr/bin/env python3
"""Re-size the hard-disk partition table of a Coherent 0.7.3 kernel.

usage: bigdisk_kernel.py VOL1_IN VOL1_OUT [--kernel /hdcoherent]
                         [--cyl 1024 --heads 9 --spt 17] [--check]

The stock C900 Coherent 0.7.3 kernel only knows the ST225 (612 x 4 x 17,
41,616 blocks, ~21 MB). The 'wd' hard-disk driver takes every partition
from a 16-entry table in its initialised data, wdbtab_ (start, size
pairs of big-endian longs, indexed by minor & 15):

    stock:  hd0 = 0     +10336   (root, /kit/hdproto's mkfs size)
            hd1 = 10336 +10336   (/u in /etc/rc)
            hd2 = 20672 +10336   (/v)
            hd3 = 31008 +10336   (/tmp and swap)
            minor 15 (rhdall0) = 0 +41344  (whole drive less 4 cylinders)

and the controller parameters from wdparam_ (6 bytes, stock
0f 42 64 08 08 11 = ?, heads<<4 | cyl>>8, cyl & 255, ?, ?, spt).

This tool reads a Vol1 floppy image, finds the kernel file (default
/hdcoherent, the kernel /bin/build installs on the hard disk as
/coherent), locates wdbtab_ and wdparam_ through the kernel's OWN l.out
symbol table (nothing is at a hard-coded offset), refuses to touch
anything that is not exactly the stock table, and writes a copy of the
floppy with the table re-sized for the new drive. The patch is the same
one a 1985 owner would have made with db(1) on /coherent; the floppy's
own boot kernel (/coherent) is left alone, so /bin/build still runs on
the stock kernel and only the installed hard-disk system sees the big
drive.

New layout (same scheme as stock: hd0 stays the size /kit/hdproto's mkfs
expects, the last 4 cylinders stay unused, hd1 takes the rest):

    hd0 = 0 +10336, hd1 = 10336 +BIG, hd2 and hd3 +10336 each at the end,
    rhdall0 = whole drive less 4 cylinders.

Format pins (all from the image, checked at run time):
  - fs: 512-byte blocks, inodes at block 2 (64 bytes, 1-based), size =
    PDP-11 long at inode+8, 13 three-byte block addresses at inode+12
    (byte order hi, lo, mid), 10 direct + single + double indirect;
    indirect blocks hold PDP-11 longs.
  - l.out: 48-byte header, magic 0x0107 (LE word), 9 segment sizes as
    PDP-11 longs from +8 (SHRI PRVI BSSI SHRD PRVD BSSD DEBUG SYM REL);
    file = header + SHRI + PRVI + SHRD + PRVD + SYM; symbols are 22 bytes
    (16-byte name, LE type word, address as PDP-11 long whose high word
    carries the Z8001 segment in bits 8-14). Text is segment 0x30, data
    segment 0x31 starts with SHRD then PRVD.
"""
import sys

BLK = 512
# The table and the drive parameters of the unchanged kernel. Finding
# exactly these bytes proves that the right place was found.
STOCK_WDBTAB = [(0, 10336), (10336, 10336), (20672, 10336),
                (31008, 10336)] + [(0, 0)] * 11 + [(0, 41344)]
STOCK_WDPARAM = bytes.fromhex('0f4264080811')
HD0_BLOCKS = 10336     # /kit/hdproto: "10336 1480"
RESERVED_CYLS = 4      # stock: 41616 - 41344 = 272 = 4 x 68


def canon32(b, o):
    """PDP-11 long: high word first, each word little-endian."""
    return ((b[o] | (b[o + 1] << 8)) << 16) | b[o + 2] | (b[o + 3] << 8)


# Just enough of a Coherent file system to find a file, read it, and change
# bytes in it without moving anything.
class Fs:
    def __init__(self, data):  # data: the floppy image
        self.d = bytearray(data)

    # Block n of the image.
    def blk(self, n):
        return self.d[n * BLK:(n + 1) * BLK]

    # The 64 bytes of inode i. Numbers start at 1, and the table starts at
    # block 2.
    def inode(self, i):
        o = (2 + (i - 1) // 8) * BLK + ((i - 1) % 8) * 64
        return self.d[o:o + 64]

    # The size of a file and the list of all its blocks, in order. A 0 in
    # the list is a hole, which reads as zeros.
    def blocks(self, i):
        raw = self.inode(i)
        size = canon32(raw, 8)
        n = (size + BLK - 1) // BLK
        addr = []
        for k in range(13):
            x = raw[12 + k * 3:15 + k * 3]
            addr.append((x[0] << 16) | x[1] | (x[2] << 8))

        # The addresses in an indirect block. With lvl 2 they are again
        # indirect blocks, so the lists of those are joined.
        def ind(b, lvl):
            if b == 0:
                return [0] * (128 ** lvl)
            bb = self.blk(b)
            out = []
            for k in range(128):
                v = canon32(bb, k * 4)
                out += [v] if lvl == 1 else ind(v, lvl - 1)
            return out
        bl = addr[:10]
        if n > 10:  # more than the ten direct addresses
            bl += ind(addr[10], 1)
        if n > 10 + 128:  # more than one indirect block holds
            bl += ind(addr[11], 2)
        return size, bl[:n]

    # The contents of a file.
    def read(self, i):
        size, bl = self.blocks(i)
        return bytes(b''.join(self.blk(b) if b else bytes(BLK)
                              for b in bl)[:size])

    # Follow a path from the root directory (inode 2) and return the inode
    # number. A directory is a file with entries of 16 bytes: the inode
    # number, then a name of up to 14 characters.
    def lookup(self, path):
        ino = 2
        for comp in path.strip('/').split('/'):
            raw = self.read(ino)
            found = 0
            for o in range(0, len(raw) - 15, 16):
                i = raw[o] | (raw[o + 1] << 8)
                name = raw[o + 2:o + 16].split(b'\0')[0].decode('latin1')
                if i and name == comp:
                    found = i
                    break
            if not found:
                sys.exit(f'bigdisk_kernel: {path}: no such file')
            ino = found
        return ino

    def write_file_bytes(self, ino, off, data):
        """Overwrite bytes inside an existing file (no allocation)."""
        size, bl = self.blocks(ino)
        if off + len(data) > size:
            sys.exit('bigdisk_kernel: patch past end of file')
        for k, v in enumerate(data):
            p = off + k
            b = bl[p // BLK]
            if b == 0:
                sys.exit('bigdisk_kernel: patch lands in a sparse hole')
            self.d[b * BLK + p % BLK] = v


# Read the symbol table of the kernel file k. Return the symbols as name ->
# (segment, offset), and the position in the file at which the data segment
# begins. The layout is described at the top of this file.
def lout_symbols(k):
    if (k[0] | (k[1] << 8)) != 0x0107:
        sys.exit('bigdisk_kernel: kernel is not an l.out (magic)')
    seg = [canon32(k, 8 + 4 * j) for j in range(9)]
    shri, prvi, bssi, shrd, prvd, bssd, debug, sym, rel = seg
    symoff = 48 + shri + prvi + shrd + prvd
    if symoff + sym + rel + debug != len(k):  # a check that the header was understood
        sys.exit(f'bigdisk_kernel: l.out sizes {seg} do not add up to '
                 f'{len(k)} bytes')
    if sym % 22:
        sys.exit('bigdisk_kernel: symbol table is not 22-byte entries')
    syms = {}
    for p in range(symoff, symoff + sym, 22):
        name = k[p:p + 16].split(b'\0')[0].decode('latin1')
        a = canon32(k, p + 18)  # segment number in the high word, offset in the low
        syms[name] = ((a >> 24) & 0x7F, a & 0xFFFF)
    data_file_base = 48 + shri + prvi   # data segment 0x31 offset 0
    return syms, data_file_base


# Compute the partition table for a drive. Return the total number of
# blocks and the 16 entries as (start, size).
def layout(cyl, heads, spt):
    total = cyl * heads * spt
    usable = total - RESERVED_CYLS * heads * spt
    big = usable - 3 * HD0_BLOCKS
    if big < HD0_BLOCKS:
        sys.exit('bigdisk_kernel: drive too small for this layout')
    if total >= 1 << 21:
        sys.exit('bigdisk_kernel: drive exceeds the PDMAC 21-bit LBA')
    tab = [(0, HD0_BLOCKS), (HD0_BLOCKS, big),
           (HD0_BLOCKS + big, HD0_BLOCKS),
           (2 * HD0_BLOCKS + big, HD0_BLOCKS)] + [(0, 0)] * 11 + \
          [(0, usable)]
    return total, tab


def main(argv):
    args = argv[1:]
    opts = {'--kernel': '/hdcoherent', '--cyl': '1024', '--heads': '9',
            '--spt': '17'}
    check = '--check' in args
    args = [a for a in args if a != '--check']
    pos = []  # the file names
    i = 0
    while i < len(args):
        if args[i] in opts:
            opts[args[i]] = args[i + 1]
            i += 2
        else:
            pos.append(args[i])
            i += 1
    if len(pos) != 2 and not (check and len(pos) == 1):
        sys.exit(__doc__.split('\n\n')[1])
    cyl, heads, spt = (int(opts[x]) for x in ('--cyl', '--heads', '--spt'))
    # The parameters go into fields of limited width in the kernel.
    if not (0 < cyl < 4096 and 0 < heads < 16 and 0 < spt < 256):
        sys.exit('bigdisk_kernel: geometry does not fit wdparam_ '
                 '(12-bit cylinders, 4-bit heads, 8-bit sectors)')
    fs = Fs(open(pos[0], 'rb').read())
    ino = fs.lookup(opts['--kernel'])
    k = fs.read(ino)
    # Find the two tables by their names, and show what they contain now.
    syms, dbase = lout_symbols(k)
    for need in ('wdbtab_', 'wdparam_'):
        if need not in syms or syms[need][0] != 0x31:
            sys.exit(f'bigdisk_kernel: {need} not found in data segment')
    tab_off = dbase + syms['wdbtab_'][1]
    par_off = dbase + syms['wdparam_'][1]
    cur = [(int.from_bytes(k[tab_off + 8 * j:tab_off + 8 * j + 4], 'big'),
            int.from_bytes(k[tab_off + 8 * j + 4:tab_off + 8 * j + 8], 'big'))
           for j in range(16)]
    par = k[par_off:par_off + 6]
    print(f'{opts["--kernel"]}: inode {ino}, {len(k)} bytes; wdbtab_ at '
          f'file +0x{tab_off:x}, wdparam_ at +0x{par_off:x}')
    print('  wdbtab_ :', ' '.join(f'{s}+{n}' for s, n in cur if n))
    print('  wdparam_:', par.hex(' '))
    if check:  # --check only looks
        return
    if cur != STOCK_WDBTAB or par != STOCK_WDPARAM:
        sys.exit('bigdisk_kernel: not the stock 612x4x17 table - refusing '
                 'to patch')
    total, tab = layout(cyl, heads, spt)
    # Build the new table and the new parameters, and write them over the
    # old ones. The sizes do not change, so nothing else in the file moves.
    newtab = b''.join(s.to_bytes(4, 'big') + n.to_bytes(4, 'big')
                      for s, n in tab)
    newpar = bytes([par[0], (heads << 4) | (cyl >> 8), cyl & 0xFF,
                    par[3], par[4], spt])
    fs.write_file_bytes(ino, tab_off, newtab)
    fs.write_file_bytes(ino, par_off, newpar)
    open(pos[1], 'wb').write(fs.d)
    print(f'  patched for {cyl}x{heads}x{spt} = {total} blocks '
          f'({total * BLK / 1e6:.1f} MB):')
    names = {0: 'hd0', 1: 'hd1', 2: 'hd2', 3: 'hd3', 15: 'rhdall0'}
    for j, (s, n) in enumerate(tab):
        if n:
            print(f'    {names[j]:8s} start {s:7d} size {n:7d}')
    print('  wdparam_:', newpar.hex(' '))


if __name__ == '__main__':
    main(sys.argv)
