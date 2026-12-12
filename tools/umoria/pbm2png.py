#!/usr/bin/env python3
"""pbm2png.py FILE.pbm... - convert binary PBM (P4) shots to 1-bit PNG."""
import struct, sys, zlib

def chunk(t, d):
    c = struct.pack('>I', len(d)) + t + d
    return c + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)

for path in sys.argv[1:]:
    data = open(path, 'rb').read()
    parts = data.split(b'\n', 2)
    w, h = map(int, parts[1].split())
    pix = parts[2]
    stride = (w + 7) // 8
    raw = b''.join(b'\0' + bytes(255 - b for b in pix[y*stride:(y+1)*stride]) for y in range(h))
    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 1, 0, 0, 0, 0)) \
        + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')
    out = path[:-4] + '.png'
    open(out, 'wb').write(png)
    print(out)
