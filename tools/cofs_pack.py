#!/usr/bin/env python3
"""Pack a host directory tree into a Coherent 0.7.3 filesystem image.

Starts from a filesystem made by Coherent's own mkfs (tools/mkcoherent.pas
output, 2300 blocks) and writes a directory tree into it properly: blocks
come from the free space, directories get '.' and '..', files over ten
blocks get single and double indirect blocks, and the V7 free-block chain,
s_tfree and the inode cache in the superblock are rebuilt, so the image
works mounted read-write as well as read-only.

Format (V7 layout as Coherent 0.7.3 writes it; checked against the
mkfs-built image 9d24fdb8... and the C900 hard-disk dump):
  superblock at block 1: s_isize u16@0, s_fsize long@2, s_nfree u16@6,
    s_free[64] long@8, s_ninode u16@264, s_inode[100] u16@266,
    s_flock,s_ilock,s_fmod,s_ronly @466, s_time long@470,
    s_tfree long@474, s_tinode u16@478
  longs are PDP-11 canonical (high word first, words little-endian)
  inodes: 64 bytes from block 2, 1-based, root = 2: mode u16@0,
    nlink u16@2, uid u16@4, gid u16@6, size long@8, 13 3-byte block
    addresses @12 (byte0 = bits 16-23, then low byte, then bits 8-15),
    atime/mtime/ctime longs @52/56/60; addr 10 = indirect,
    11 = double indirect; indirect blocks hold 128 canonical longs
  free chain: s_free[0] names a block holding u16 nfree + 64 longs

usage: cofs_pack.py BASE_IMG OUT_IMG HOSTDIR [NAME]
  copies HOSTDIR into the image root as directory NAME (default: the
  basename of HOSTDIR). Re-reads the result and checks every file.
"""
import os, sys, time

B = 512  # bytes in a block
NICFREE = 64  # entries in one part of the free list
NICINO = 100  # free inodes that the superblock remembers

# Read and write numbers in the byte order of the disk: 16 bits with the
# low byte first, and 32 bits as on the PDP-11, high word first.
def u16(b, o): return b[o] | b[o+1] << 8
def p16(b, o, v): b[o] = v & 255; b[o+1] = (v >> 8) & 255
def c32(b, o): return ((b[o] | b[o+1] << 8) << 16) | b[o+2] | b[o+3] << 8
def pc32(b, o, v):
    b[o] = (v >> 16) & 255; b[o+1] = (v >> 24) & 255
    b[o+2] = v & 255; b[o+3] = (v >> 8) & 255

# A Coherent file system in memory. It can be read at any time; setup_alloc
# must be called before something is added.
class Fs:
    def __init__(self, data):
        self.d = bytearray(data)
        sb = self.sb()
        self.isize = u16(sb, 0)  # first block after the inode table
        self.fsize = c32(sb, 2)  # number of blocks in the file system
        self.ninodes = (self.isize - 2) * 8  # eight inodes fit into a block
        if len(self.d) < self.fsize * B:
            raise SystemExit('image shorter than s_fsize')

    # The superblock (block 1), any block n, and the position of inode i. A
    # memoryview is a window onto the image, so writing to it changes the
    # image.
    def sb(self): return memoryview(self.d)[B:2*B]
    def blk(self, n): return memoryview(self.d)[n*B:(n+1)*B]
    def ioff(self, i): return (2 + (i-1)//8)*B + ((i-1) % 8)*64

    # The type and the access rights of inode i; 0 means free.
    def mode(self, i): return u16(self.d, self.ioff(i))
    # The 13 block addresses of inode i. Each has three bytes, in the order
    # high, low, middle. set_addr writes one of them.
    def addrs(self, i):
        o = self.ioff(i) + 12
        return [(self.d[o+3*k] << 16) | self.d[o+3*k+1] | (self.d[o+3*k+2] << 8)
                for k in range(13)]
    def set_addr(self, i, k, v):
        o = self.ioff(i) + 12 + 3*k
        self.d[o] = (v >> 16) & 255; self.d[o+1] = v & 255; self.d[o+2] = (v >> 8) & 255

    # The 128 addresses in an indirect block.
    def ind(self, n):
        b = self.blk(n)
        return [c32(b, 4*k) for k in range(128)]

    def file_blocks(self, i, meta=False):
        """data blocks (and with meta=True also indirect blocks) of inode i"""
        a = self.addrs(i)
        size = c32(self.d, self.ioff(i) + 8)
        n = (size + B - 1) // B
        out, md = list(a[:10]), []  # data blocks, and blocks that hold addresses
        if a[10]:
            md.append(a[10]); out += self.ind(a[10])
        if a[11]:
            md.append(a[11])
            for x in self.ind(a[11]):
                if x:
                    md.append(x); out += self.ind(x)
        out = out[:n]
        return (out, md) if meta else out

    # The contents of a file. A block number 0 is a hole, which reads as
    # zeros.
    def read(self, i):
        size = c32(self.d, self.ioff(i) + 8)
        data = b''.join(bytes(self.blk(x)) if x else bytes(B) for x in self.file_blocks(i))
        return data[:size]

    # The entries of a directory as (name, inode number). An entry has 16
    # bytes; inode 0 marks one that was deleted.
    def listdir(self, i):
        d = self.read(i)
        for k in range(0, len(d), 16):
            n = u16(d, k)
            if n:
                yield d[k+2:k+16].split(b'\0')[0].decode('latin1'), n

    # ---- allocation ----
    # The set of all blocks that are in use: everything before the data
    # area, and the blocks of every directory (type 4) and ordinary file
    # (type 8).
    def used_blocks(self):
        used = set(range(self.isize))
        for i in range(1, self.ninodes + 1):
            m = self.mode(i)
            if m & 0xF000 in (0x4000, 0x8000):
                blocks, md = self.file_blocks(i, meta=True)
                used.update(x for x in blocks if x)
                used.update(md)
        return used

    # Collect the free blocks and inodes. What no file uses is free,
    # whatever the free list on the disk says; it is rebuilt at the end
    # anyway.
    def setup_alloc(self):
        used = self.used_blocks()
        self.free = [b for b in range(self.isize, self.fsize) if b not in used]
        self.free.reverse()                     # pop() gives the lowest
        self.free_inos = [i for i in range(3, self.ninodes + 1) if self.mode(i) == 0]
        self.free_inos.reverse()

    # Take the next free block.
    def balloc(self):
        if not self.free:
            raise SystemExit('filesystem full')
        return self.free.pop()

    # Take the next free inode. Inodes 1 and 2 (the bad-block file and the
    # root) are never given out.
    def ialloc(self):
        if not self.free_inos:
            raise SystemExit('out of inodes')
        return self.free_inos.pop()

    # Create a file: write its contents into free blocks, and fill in the
    # inode.
    def write_inode(self, i, mode, nlink, content):
        o = self.ioff(i)
        self.d[o:o+64] = bytes(64)
        p16(self.d, o, mode); p16(self.d, o+2, nlink)
        pc32(self.d, o+8, len(content))
        now = int(time.time())  # access, change and creation time
        for t in (52, 56, 60):
            pc32(self.d, o+t, now)
        n = (len(content) + B - 1) // B
        blocks = []
        for k in range(n):
            b = self.balloc(); blocks.append(b)
            chunk = content[k*B:(k+1)*B]
            self.d[b*B:(b+1)*B] = chunk + bytes(B - len(chunk))
        # The first ten blocks stand in the inode itself.
        for k in range(min(n, 10)):
            self.set_addr(i, k, blocks[k])
        rest = blocks[10:]
        # The next 128 go through one indirect block.
        if rest:
            ib = self.balloc(); self.set_addr(i, 10, ib)
            first, rest = rest[:128], rest[128:]
            blk = bytearray(B)
            for k, x in enumerate(first): pc32(blk, 4*k, x)
            self.d[ib*B:(ib+1)*B] = blk
        # Everything beyond goes through the double indirect block, which
        # holds the addresses of up to 128 more indirect blocks.
        if rest:
            if len(rest) > 128*128:
                raise SystemExit('file too large (triple indirect not supported)')
            db = self.balloc(); self.set_addr(i, 11, db)
            dblk = bytearray(B)
            for j in range(0, len(rest), 128):
                ib = self.balloc(); pc32(dblk, 4*(j//128), ib)
                blk = bytearray(B)
                for k, x in enumerate(rest[j:j+128]): pc32(blk, 4*k, x)
                self.d[ib*B:(ib+1)*B] = blk
            self.d[db*B:(db+1)*B] = dblk

    # Copy a directory of the host with everything below it.
    def add_tree(self, host, parent_ino):
        """returns inode of the new directory"""
        me = self.ialloc()
        entries = []
        subdirs = 0
        for name in sorted(os.listdir(host)):
            if len(name) > 14:
                raise SystemExit(f'name longer than 14 chars: {host}/{name}')
            p = os.path.join(host, name)
            if os.path.isdir(p):
                ino = self.add_tree(p, me); subdirs += 1
            else:
                ino = self.ialloc()
                data = open(p, 'rb').read()
                mode = 0x81ED if os.access(p, os.X_OK) else 0x81A4  # rwxr-xr-x or rw-r--r--
                self.write_inode(ino, mode, 1, data)
            entries.append((name, ino))
        self.write_dir(me, parent_ino, entries, 2 + subdirs)
        return me

    # Write a directory. Its first two entries are itself and its parent.
    def write_dir(self, ino, parent, entries, nlink):
        raw = bytearray()
        for name, n in [('.', ino), ('..', parent)] + entries:
            e = bytearray(16); p16(e, 0, n)
            e[2:2+len(name)] = name.encode('ascii'); raw += e
        self.write_inode(ino, 0x41ED, nlink, bytes(raw))  # a directory, rwxr-xr-x

    def append_root_entry(self, name, child):
        """rewrite the root directory with one more entry (may grow)"""
        ents = [(n, i) for n, i in self.listdir(2) if n not in ('.', '..')]
        o = self.ioff(2)
        nlink = u16(self.d, o+2) + 1  # the ".." of the new directory points here
        old_blocks, md = self.file_blocks(2, meta=True)
        # free the old blocks back to the allocator, then rewrite
        for b in old_blocks + md:
            if b: self.free.append(b)
        self.free.sort(reverse=True)
        self.write_dir(2, 2, ents + [(name, child)], nlink)

def build_freelist(fs):
    """Lay out the V7 free chain: superblock holds group 0 (nfree entries,
    entry 0 = link to the next chain block or 0). A chain block holds
    nfree (u16) then 64 longs with the same meaning. When the kernel's
    in-core list empties it reads the link block's contents and then
    hands the link block itself out as a free block."""
    free = sorted(fs.free)
    # Kernel pops from the top index down; entry 0 is the link and is
    # consumed last (after which it reloads from that block). Mirror the
    # mkfs layout: lowest blocks first out.
    sb = fs.sb()
    # straightforward construction
    pool = list(free)  # blocks still to be placed, lowest first
    link_blocks = []  # blocks that hold parts 1, 2, ... of the list
    data_groups = []  # the free blocks named in each part
    while pool:
        g = pool[:NICFREE-1]; pool = pool[NICFREE-1:]
        data_groups.append(g)
        if pool:
            link_blocks.append(pool.pop())   # highest remaining block
    # group j (j>=1) is stored in link_blocks[j-1]; group j-1 names it.
    for j in range(len(data_groups)):
        link = link_blocks[j] if j < len(link_blocks) else 0
        entries = [link] + data_groups[j][::-1]   # top-of-stack = lowest
        if j == 0:
            p16(sb, 6, len(entries))
            for k in range(NICFREE): pc32(sb, 8 + 4*k, 0)
            for k, x in enumerate(entries): pc32(sb, 8 + 4*k, x)
        else:
            blk = bytearray(B)
            p16(blk, 0, len(entries))
            for k, x in enumerate(entries): pc32(blk, 2 + 4*k, x)
            lb = link_blocks[j-1]
            fs.d[lb*B:(lb+1)*B] = blk
    pc32(sb, 474, len(free))  # s_tfree, the total

# Bring the remaining fields of the superblock up to date: the list of free
# inodes, the flags (not locked, not modified, writable) and the time.
def finish_super(fs):
    sb = fs.sb()
    free_inos = sorted(fs.free_inos)
    cache = free_inos[:NICINO]
    p16(sb, 264, len(cache))
    for k in range(NICINO): p16(sb, 266 + 2*k, 0)
    for k, x in enumerate(reversed(cache)): p16(sb, 266 + 2*k, x)
    p16(sb, 478, len(free_inos))
    sb[466] = sb[467] = sb[468] = sb[469] = 0
    pc32(sb, 470, int(time.time()))

# Read the finished image again from the file and compare every file with
# the original. Then check the free list: no block in it may be in use, and
# used and free blocks together must give the size of the file system.
# Return the number of files and of free blocks.
def verify(path, host, name):
    fs = Fs(open(path, 'rb').read())
    root = dict(fs.listdir(2))
    if name not in root:
        raise SystemExit(f'VERIFY: /{name} missing from root')
    n = 0
    def walk(h, ino):
        nonlocal n
        ents = dict(fs.listdir(ino))
        for nm in sorted(os.listdir(h)):
            p = os.path.join(h, nm)
            if nm not in ents:
                raise SystemExit(f'VERIFY: {p} missing')
            if os.path.isdir(p):
                walk(p, ents[nm])
            else:
                if fs.read(ents[nm]) != open(p, 'rb').read():
                    raise SystemExit(f'VERIFY: {p} content differs')
                n += 1
    walk(host, root[name])
    # free chain sanity: walk it and make sure no free block is in use
    used = fs.used_blocks()
    sb = fs.sb(); nf = u16(sb, 6)
    ents = [c32(sb, 8 + 4*k) for k in range(nf)]
    seen = 0
    while True:
        for x in ents[1:]:  # entry 0 is the link to the next part
            if x in used: raise SystemExit(f'VERIFY: free block {x} is in use')
            seen += 1
        link = ents[0] if ents else 0
        if not link: break
        if link in used: raise SystemExit(f'VERIFY: link block {link} in use')
        seen += 1
        blk = fs.blk(link); nf = u16(blk, 0)
        ents = [c32(blk, 2 + 4*k) for k in range(nf)]
    if seen != c32(sb, 474):
        raise SystemExit(f'VERIFY: chain has {seen} blocks, s_tfree {c32(sb, 474)}')
    if seen + len(used) != fs.fsize:
        raise SystemExit(f'VERIFY: {seen} free + {len(used)} used != {fs.fsize}')
    return n, seen

def main():
    if len(sys.argv) < 4:
        raise SystemExit(__doc__)
    base, out, host = sys.argv[1:4]
    name = sys.argv[4] if len(sys.argv) > 4 else os.path.basename(host.rstrip('/'))
    fs = Fs(open(base, 'rb').read())
    if name in dict(fs.listdir(2)):
        raise SystemExit(f'/{name} already exists in {base}')
    fs.setup_alloc()
    top = fs.add_tree(host, 2)
    fs.append_root_entry(name, top)
    build_freelist(fs)
    finish_super(fs)
    open(out, 'wb').write(bytes(fs.d))
    n, free = verify(out, host, name)
    print(f'{out}: /{name} with {n} files verified; {free} blocks '
          f'({free*B//1024} KB) and {len(fs.free_inos)} inodes left')

if __name__ == '__main__':
    main()
