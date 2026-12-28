#!/usr/bin/env python3
"""Pack files into Bourne-shell archives for a Coherent floppy.

usage: mkshar.py OUTPREFIX MAXBYTES FILE [FILE ...]

Writes OUTPREFIX1.sh, OUTPREFIX2.sh, ... each at most about MAXBYTES,
each recreating its files with `cat >NAME <<\\SHAR_EOF` here-documents
(quoted delimiter: no $ or ` expansion). Why: tools/inject_wump.py can
put at most ~29 files in the floppy root and ~70 KB in one file (single
indirect block), while the AES has 50+ files and ~600 KB.
"""
import os
import sys

DELIM = 'SHAR_EOF'


# Join the files into archives, one after the other, and start a new
# archive when the next file would make the present one too long.
def main():
    prefix, maxb, files = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
    parts, cur, size = [], [], 0
    for f in files:
        body = open(f, 'rb').read().decode('latin-1')
        if not body.endswith('\n'):
            raise SystemExit(f'{f}: no final newline (here-documents need one)')
        # A line equal to the delimiter would end the file too early on the
        # C900.
        if ('\n' + DELIM + '\n') in ('\n' + body):
            raise SystemExit(f'{f}: contains the delimiter line')
        chunk = f'echo x - {os.path.basename(f)}\ncat >{os.path.basename(f)} <<\\{DELIM}\n{body}{DELIM}\n'  # print the name, then write the file
        if cur and size + len(chunk) > maxb:
            parts.append(cur)
            cur, size = [], 0
        cur.append(chunk)
        size += len(chunk)
    if cur:
        parts.append(cur)
    for i, p in enumerate(parts, 1):
        name = f'{prefix}{i}.sh'
        with open(name, 'w', encoding='latin-1', newline='\n') as fh:
            fh.write(': shell archive part %d of %d\n' % (i, len(parts)))  # ":" because the shell of Coherent does not know "#" comments
            fh.write(''.join(p))
        print(name, sum(len(c) for c in p), 'bytes')


main()
