#!/usr/bin/env python3
"""Report of a GEM AES run (tools/mkgemaes.pas) for the CI log.

usage: gemaes_report.py HD_IMAGE [PBM ...]

Prints /aes/build.log and /aes/run.log from the flushed hard disk, then
for each screen dump a coarse text picture (one character per 8x16
cell, '#' where the cell is mostly black) and the PNG as base64 between
PNG-BEGIN/PNG-END lines, so the pictures can be read from the log alone.
"""
import base64, io, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from coherentfs import CoherentFs


# Follow a path from the root directory and return the inode number, or
# None when it does not exist.
def lookup(fs, path):
    ino = 2
    for part in [p for p in path.split('/') if p]:
        ents = dict(fs.listdir(ino))
        if part not in ents:
            return None
        ino = ents[part]
    return ino


# Print a text file from the disk.
def show(fs, path):
    ino = lookup(fs, path)
    print('==== %s' % path)
    if ino is None:
        print('(missing)')
        return
    print(fs.read_file(ino).decode('latin-1').rstrip())


# Print a screen dump, once as a rough picture made of characters and once
# as PNG in base64.
def picture(path):
    d = open(path, 'rb').read()
    body = d[d.index(b'1024 800\n') + 9:]  # the pixels after the header
    # the C900 stores black as 0: ink = bit clear
    print('==== %s' % os.path.basename(path))
    for cy in range(50):
        row = []
        for cx in range(128):
            black = 0
            for y in range(cy * 16, cy * 16 + 16, 2):  # every second line is enough
                b = body[y * 128 + cx]
                black += 8 - bin(b).count('1')  # count the bits that are 0
            row.append('#' if black > 32 else ('+' if black > 6 else ' '))  # of at most 64 pixels
        print(''.join(row).rstrip())
    try:
        from PIL import Image
        # raw mode '1': a set bit is white, as on the C900 screen
        im = Image.frombytes('1', (1024, 800), body)
        buf = io.BytesIO()
        im.save(buf, 'PNG', optimize=True)
        b = base64.b64encode(buf.getvalue()).decode()
        print('PNG-BEGIN %s' % os.path.basename(path))
        for i in range(0, len(b), 120):
            print(b[i:i + 120])
        print('PNG-END')
    except ImportError:
        print('(no Pillow: no PNG)')


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    if os.path.exists(sys.argv[1]):
        fs = CoherentFs(bytearray(open(sys.argv[1], 'rb').read()))
        show(fs, '/aes/build.log')
        show(fs, '/aes/run.log')
        show(fs, '/gem/aes.lst')
    for p in sys.argv[2:]:
        if os.path.exists(p):
            picture(p)


main()
