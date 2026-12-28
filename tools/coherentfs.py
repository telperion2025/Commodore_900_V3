#!/usr/bin/env python3
"""Coherent 0.7.3 filesystem reader/writer (offline image surgery).

Format pins from the mkcoherent campaign (validated reader recipe,
mkcoherent-campaign.md section 6.3, plus the built-image oracle):
  - 512-byte blocks; superblock at lba 1
  - inode table at block 2; 64-byte inodes, 1-BASED numbering, root = 2
  - inode: mode u16@0, size u16@10, direct block numbers 16-bit LE in
    3-byte-stride slots starting at byte 13 (slot 10 = indirect pointer),
    indirect entries u32 LE at offset 2 stride 4
  - directory entries: 16 bytes (u16 inode LE + 14-byte name)

Validated against the factory-built image (md5 9d24fdb8...): root
directory lists '. .. success'; success = inode 3, mode 0x81a4, size 232,
content identical to Coherent /etc/passwd.
"""
BLK = 512
SB_FSIZE = 2   # superblock offset of s_fsize (canonical long)
SB_NFREE = 6   # superblock offset of s_nfree (u16 LE)

# A Coherent file system in memory. Reading works on any image; the writing
# part is deliberately small and covers only what the tests and
# inject_wump.py need.
#
# Numbers with 16 bits are stored with the low byte first, those with 32
# bits as on the PDP-11: high word first, each word with its low byte
# first.
class CoherentFs:
    def __init__(self, data: bytearray):
        self.data = bytearray(data)
        if len(self.data) % BLK:
            # Stock C900 images can carry a non-aligned tail (Vol1.Low.Res:
            # 1184656 bytes = 2313 blocks + 400 leftover bytes). Read-side
            # tools (dissection) truncate the tail; writers only ever see
            # factory-built aligned images.
            self.data = self.data[:len(self.data) - (len(self.data) % BLK)]
        self.nblocks = len(self.data) // BLK
        # superblock at lba 1
        self.sb = self.read_block(1)
        # inode table geometry: first free block after the inode table.
        # Coherent keeps the inode count in the superblock; dissect to be safe.
        # superblock layout [C: Vol1.Low.Res bytes 00 02..: 19 00 | 00 00 fc 08
        # | 2a 00 | 00 00 3b 06 ...]:
        #   u16 LE @0  s_isize  (first data block; inodes in blocks 2..isize-1)
        #   long  @2   s_fsize  (total blocks), PDP-11 canonical order:
        #              high word first, each word little-endian (0x000008fc
        #              = 2300 on Vol1, matching mkfs's 2300-block recipe)
        #   u16 LE @6  s_nfree  (entries in the in-core free list)
        #   long  @8.. s_free[] (canonical longs)
        # The pre-2026-12-11 reader took fsize as u32 LE @4, which mixes
        # fsize's low word with s_nfree (Vol1 read as 2754812), and the
        # injector's write there zeroed s_nfree.
        self.isize = self._u16(self.sb, 0)
        self.fsize = self._canon32(self.sb, SB_FSIZE)
        self.nfree = self._u16(self.sb, SB_NFREE)
        # scan inode table for used inodes to derive the real extent

    # ---- primitives ----
    # A copy of block n.
    def read_block(self, n):
        return self.data[n*BLK:(n+1)*BLK]

    @staticmethod
    def _u16(b, off):
        return b[off] | (b[off+1] << 8)

    @staticmethod
    def _put16(b, off, v):
        b[off] = v & 0xFF
        b[off+1] = (v >> 8) & 0xFF

    @staticmethod
    def _u32(b, off):
        return b[off] | (b[off+1] << 8) | (b[off+2] << 16) | (b[off+3] << 24)

    @staticmethod
    def _canon32(b, off):
        """PDP-11 canonical long: high word first, words little-endian."""
        return ((b[off] | (b[off+1] << 8)) << 16) | b[off+2] | (b[off+3] << 8)

    @staticmethod
    def _put_canon32(b, off, v):
        b[off] = (v >> 16) & 0xFF
        b[off+1] = (v >> 24) & 0xFF
        b[off+2] = v & 0xFF
        b[off+3] = (v >> 8) & 0xFF

    @staticmethod
    def _put32(b, off, v):
        b[off] = v & 0xFF
        b[off+1] = (v >> 8) & 0xFF
        b[off+2] = (v >> 16) & 0xFF
        b[off+3] = (v >> 24) & 0xFF

    # ---- inodes ----
    # Inode i (1-based) lives at block 2 + (i-1)//8, offset ((i-1) % 8) * 64.
    INO_PER_BLK = 8

    # Where inode ino is stored: its block, and its offset in that block.
    def inode_block(self, ino):
        return 2 + (ino - 1) // self.INO_PER_BLK

    def inode_off(self, ino):
        return ((ino - 1) % self.INO_PER_BLK) * 64

    # All 64 bytes of an inode.
    def inode_raw(self, ino):
        blk = self.read_block(self.inode_block(ino))
        return memoryview(blk)[self.inode_off(ino):self.inode_off(ino)+64]

    # The type of the file and its access rights; 0 means that the inode is
    # free.
    def inode_mode(self, ino):
        return self._u16(self.data, (self.inode_block(ino)*BLK) + self.inode_off(ino))

    # The length in bytes. Only the low 16 bits of the 32-bit field are
    # read, so files of 64 KB and more are not supported here (cofs_pack.py
    # can read them).
    def inode_size(self, ino):
        return self._u16(self.data, (self.inode_block(ino)*BLK) + self.inode_off(ino) + 10)

    # direct block slots: 16-bit LE, 3-byte stride, starting byte 13 of inode
    def inode_direct(self, ino):
        base = self.inode_block(ino)*BLK + self.inode_off(ino) + 13
        return [self._u16(self.data, base + k*3) for k in range(10)]

    # The number of the block that holds the further addresses, or 0.
    def inode_indirect_ptr(self, ino):
        base = self.inode_block(ino)*BLK + self.inode_off(ino) + 13
        return self._u16(self.data, base + 10*3)

    def inode_blocks(self, ino):
        """Yield all data block numbers (direct then indirect)."""
        n = (self.inode_size(ino) + BLK - 1) // BLK
        for b in self.inode_direct(ino):
            if n <= 0:
                return
            if b == 0:
                # sparse hole -> zero block
                yield None
            else:
                yield b
            n -= 1
        ip = self.inode_indirect_ptr(ino)
        if ip and n > 0:
            ib = self.read_block(ip)
            # Each address is a long in PDP-11 order. Reading four bytes
            # from offset 2 on takes the low word of one entry and the high
            # word of the next, which is 0 on disks of this size.
            off = 2
            while n > 0 and off + 4 <= BLK:
                v = self._u32(ib, off)
                yield v if v else None
                off += 4
                n -= 1

    # The contents of a file.
    def read_file(self, ino):
        out = bytearray()
        for b in self.inode_blocks(ino):
            if b is None:
                out += bytes(BLK)
            else:
                out += self.read_block(b)
        return out[:self.inode_size(ino)]

    # ---- directories ----
    # The entries of a directory as (name, inode number).
    def listdir(self, ino):
        entries = []
        raw = self.read_file(ino)
        for off in range(0, len(raw), 16):
            e = raw[off:off+16]
            if len(e) < 16:
                break
            i = self._u16(e, 0)
            if i == 0:  # a deleted entry
                continue
            name = bytes(e[2:16]).split(b'\0')[0]
            entries.append((name.decode('latin1'), i))
        return entries

    # The real system disks carry tens of thousands of blocks and the
    # geometry pins come from the FACTORY-BUILT image, not from these:
    # a hostile or unusual dirent graph must not wedge the dissect step
    # (a hung dissect burned a full 120-min CI job, run for 06ac7a8).
    MAX_DEPTH = 12
    MAX_FILES = 4096

    # Print all files and directories below a directory, indented by depth.
    def dump_tree(self, path='/', ino=2, depth=0, seen=None):
        if seen is None:
            seen = set()
        print('  '*depth + f'{path} (ino {ino}, mode {self.inode_mode(ino):04x}, size {self.inode_size(ino)})')
        if self.inode_mode(ino) & 0xF000 != 0x4000:  # not a dir
            return
        if ino in seen or depth >= self.MAX_DEPTH:
            print('  '*(depth+1) + f'[cycle/depth guard: not descending further]')
            return
        seen.add(ino)
        for name, i in self.listdir(ino):
            if name in ('.', '..'):
                continue
            if len(seen) >= self.MAX_FILES:
                print('  '*(depth+1) + '[entry cap reached: truncating tree]')
                return
            self.dump_tree(path + name + '/', i, depth+1, seen)

    # ---- allocation (writer) ----
    def free_blocks(self):
        """Blocks not referenced by the inode table or metadata.
        Conservative: walk every inode's blocks."""
        used = set([0, 1])  # boot block and superblock
        for ino in range(1, (self.isize - 2) * self.INO_PER_BLK + 1):
            mode = self.inode_mode(ino)
            if mode:
                used.add(self.inode_block(ino))
                for b in self.inode_blocks(ino):
                    if b:
                        used.add(b)
                ip = self.inode_indirect_ptr(ino)
                if ip:
                    used.add(ip)
        return sorted(b for b in range(2, self.nblocks) if b not in used)

    # The numbers of the first free inodes, at most "limit" of them.
    def free_inodes(self, limit=64):
        out = []
        for ino in range(1, (self.isize - 2) * self.INO_PER_BLK + 1):
            if self.inode_mode(ino) == 0:
                out.append(ino)
                if len(out) >= limit:
                    break
        return out

    # The first n free blocks. They are not marked as used; the caller must
    # enter them in an inode before asking again.
    def alloc_blocks(self, n):
        free = self.free_blocks()
        if len(free) < n:
            raise ValueError(f"need {n} blocks, only {len(free)} free")
        return free[:n]

    # The first free inode.
    def alloc_inode(self):
        fi = self.free_inodes(1)
        if not fi:
            raise ValueError("no free inodes")
        return fi[0]

    def write_file(self, ino, content: bytes):
        """Write content into an inode: alloc direct blocks, set size."""
        # free any existing blocks first? Only support fresh inodes.
        if self.inode_mode(ino) != 0:
            raise ValueError(f"inode {ino} not free (mode != 0)")
        n = (len(content) + BLK - 1) // BLK
        if n > 10:
            raise ValueError("writer supports <= 10 direct blocks (5120 bytes)")
        blocks = self.alloc_blocks(n)
        base = self.inode_block(ino)*BLK + self.inode_off(ino)
        self._put16(self.data, base + 0, 0x81A4)   # regular file mode (as /etc/passwd copy)
        self._put16(self.data, base + 10, len(content))
        for k, b in enumerate(blocks):
            self._put16(self.data, base + 13 + k*3, b)
        self._put16(self.data, base + 13 + 10*3, 0)  # no indirect
        for k, b in enumerate(blocks):
            chunk = content[k*BLK:(k+1)*BLK]
            chunk = chunk + bytes(BLK - len(chunk))
            self.data[b*BLK:(b+1)*BLK] = chunk

    def add_dirent(self, dir_ino, name, child_ino):
        """Append a 16-byte entry to a directory (extends within capacity)."""
        if len(name) > 14:
            raise ValueError("name too long (max 14)")
        raw = bytearray(self.read_file(dir_ino))
        # find a free slot (inode 0) or append
        slot = None
        for off in range(0, len(raw), 16):
            if self._u16(raw, off) == 0:
                slot = off
                break
        if slot is None:
            if len(raw) % BLK == 0:
                raise ValueError("directory full (extend not implemented)")
            raw += bytes(16)
            slot = len(raw) - 16
        self._put16(raw, slot, child_ino)
        raw[slot+2:slot+2+len(name)] = name.encode('ascii')
        raw[slot+2+len(name):slot+16] = bytes(14 - len(name))
        self._write_back_file(dir_ino, bytes(raw))  # the directory grows by one entry

    def _write_back_file(self, ino, content):
        """Rewrite content of a file whose block count doesn't change."""
        old = list(self.inode_blocks(ino))
        if (len(content) + BLK - 1)//BLK > len(old):
            raise ValueError("directory grew past allocated blocks")
        for k, b in enumerate(old):
            if b is None:
                continue
            chunk = content[k*BLK:(k+1)*BLK]
            chunk = chunk + bytes(BLK - len(chunk))
            self.data[b*BLK:(b+1)*BLK] = chunk
        base = self.inode_block(ino)*BLK + self.inode_off(ino)
        self._put16(self.data, base + 10, len(content))

if __name__ == '__main__':
    import sys, hashlib
    path = sys.argv[1]
    data = open(path, 'rb').read()
    print('md5', hashlib.md5(data).hexdigest(), 'blocks', len(data)//512)
    fs = CoherentFs(bytearray(data))
    print('superblock isize u16@0 =', fs.isize, ' fsize canon@2 =', fs.fsize,
          ' nfree u16@6 =', fs.nfree)

    # Follow a path and return the inode number.
    def lookup(p):
        cur = 2
        for part in [x for x in p.strip('/').split('/') if x]:
            for name, i in fs.listdir(cur):
                if name == part:
                    cur = i
                    break
            else:
                raise SystemExit(f'no such path: {p}')
        return cur

    if len(sys.argv) > 3 and sys.argv[2] == '--cat':
        # dump a file's raw content (printable with escapes)
        raw = fs.read_file(lookup(sys.argv[3]))
        print(f'--- {sys.argv[3]} ({len(raw)} bytes) ---')
        print(repr(raw))
        sys.exit(0)
    if len(sys.argv) > 3 and sys.argv[2] == '--strings':
        # printable strings of a binary, filtered to path-like tokens
        raw = fs.read_file(lookup(sys.argv[3]))
        print(f'--- strings {sys.argv[3]} ({len(raw)} bytes) ---')
        cur = b''
        for b in raw:
            if 32 <= b < 127:
                cur += bytes([b])
            else:
                if len(cur) >= 4:
                    s = cur.decode('latin1')
                    if ('/' in s or 'lib' in s or 'include' in s
                            or s.endswith(('.a', '.h', '.o', '.out', '.s', '.i'))):
                        print(s)
                cur = b''
        sys.exit(0)

    fs.dump_tree()
    print('free blocks:', len(fs.free_blocks()))
    print('free inodes:', fs.free_inodes()[:10])
