#!/usr/bin/env python3
"""Print the AES compile census from the flushed Coherent hard disk (/aes).

usage: census_report.py aes-census.img [HOST_SRC_DIR]

For every NAME.c on the image: the cc exit status (NAME.c.rc), the
object size if NAME.o exists, and the compiler's messages (NAME.c.log).
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from coherentfs import CoherentFs


# Read the results of the compile census from the disk image and print
# them: a table of all files, then a check that the sources arrived
# unchanged, then the messages of the compiler.
def main():
    fs = CoherentFs(bytearray(open(sys.argv[1], 'rb').read()))
    root = dict(fs.listdir(2))
    if 'aes' not in root:
        raise SystemExit('no /aes directory on the image')
    ents = dict((name, ino) for name, ino in fs.listdir(root['aes']))  # file name -> inode number, in /aes
    srcs = sorted(n for n in ents if n.endswith('.c'))
    ok = total = 0
    rows = []
    for c in srcs:
        rc = fs.read_file(ents[c + '.rc']).decode('latin-1').strip() if c + '.rc' in ents else '?'  # the exit status, written there by census.sh
        o = c[:-2] + '.o'
        size = len(fs.read_file(ents[o])) if o in ents else None  # no object file means that cc failed
        if size is not None:
            ok += 1
            total += size
        rows.append((c, rc, size))
    print('%-14s %4s %8s' % ('file', 'rc', 'obj'))
    for c, rc, size in rows:
        print('%-14s %4s %8s' % (c, rc, size if size is not None else '-'))
    print('compiled %d of %d, objects total %d bytes' % (ok, len(srcs), total))
    # Compare each source with the copy on the host. A difference would
    # mean that the way through the shell archives damaged it, and then the
    # results say nothing.
    if len(sys.argv) > 2:
        bad = 0
        for n in sorted(os.listdir(sys.argv[2])):
            if not (n.endswith('.c') or n.endswith('.h')):
                continue
            want = open(os.path.join(sys.argv[2], n), 'rb').read()
            got = fs.read_file(ents[n]) if n in ents else None
            if got != want:
                bad += 1
                print('UNPACK MISMATCH: %s (%s of %d bytes)' % (
                    n, 'missing' if got is None else len(got), len(want)))
        print('unpacked sources: %s' % ('all match the host copies' if bad == 0
                                         else '%d mismatches' % bad))
    for c, rc, size in rows:
        log = c + '.log'
        if log in ents:
            txt = fs.read_file(ents[log]).decode('latin-1').strip()
            if txt:
                print('==== %s (rc %s)' % (c, rc))
                print('\n'.join(txt.splitlines()[:40]))  # the first 40 lines are enough
    for n in sorted(ents):
        if n.endswith('.txt'):
            print('==== %s' % n)
            print(fs.read_file(ents[n]).decode('latin-1').rstrip())


main()
