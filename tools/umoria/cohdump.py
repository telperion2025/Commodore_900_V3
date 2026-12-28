#!/usr/bin/env python3
"""Print files from a Coherent 0.7.3 filesystem image (diagnostics).

usage: cohdump.py IMG [--strings] PATH...
  Text files print as-is; with --strings, every printable run of 3+
  characters is printed instead (for binaries such as /bin/ccx).
"""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
from cofs_pack import Fs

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

def main():
    args = sys.argv[1:]
    if not args:
        raise SystemExit(__doc__)
    fs = Fs(open(args.pop(0), 'rb').read())
    strings = '--strings' in args
    for p in [a for a in args if a != '--strings']:
        ino = lookup(fs, p)
        if ino is None:
            print(f'===== {p}: not found'); continue
        raw = bytes(fs.read(ino))
        print(f'===== {p} ({len(raw)} bytes)')
        if not strings:
            print(raw.decode('latin1')); continue
        cur = b''
        for b in raw + b'\0':  # the added 0 ends a run at the end of the file
            if 32 <= b < 127:
                cur += bytes([b])
            else:
                if len(cur) >= 3:
                    print(cur.decode('latin1'))
                cur = b''

if __name__ == '__main__':
    main()
