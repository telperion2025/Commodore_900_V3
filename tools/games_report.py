#!/usr/bin/env python3
"""Read build logs back out of a flushed Coherent hard-disk image.

The C900 games factory (tools/mkgames.pas) runs builds inside Coherent and
leaves their logs on the hard disk. This finds every Coherent filesystem
on the disk (the build procedure partitions it), and prints the files whose
path matches one of the given patterns. With --annotate it also emits
GitHub Actions ::notice:: annotations, one per file, because the run log
and artifacts are not reachable from every place the results are read.

usage: games_report.py HD_IMG [--annotate] [--extract DIR] PATTERN...
  PATTERN is an fnmatch pattern on the full path, e.g. '*/probe.log'.
  --extract DIR copies every file of every filesystem below DIR/fsN/.
"""
import fnmatch, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cofs_pack import Fs, u16, c32, B

def find_filesystems(data):
    out = []
    nblk = len(data) // B
    b = 0
    while b + 3 < nblk:
        sb = data[(b+1)*B:(b+2)*B]
        isize, fsize = u16(sb, 0), c32(sb, 2)
        ok = 3 <= isize < 6000 and isize < fsize <= nblk - b
        if ok:
            o = (b+2)*B + 64            # inode 2
            mode = u16(data, o)
            ok = (mode & 0xF000) == 0x4000
        if ok:
            out.append((b, fsize))
            b += fsize
        else:
            b += 1
    return out

def walk(fs, ino=2, path='', seen=None):
    seen = seen if seen is not None else set()
    for name, n in fs.listdir(ino):
        if name in ('.', '..') or n in seen or n > fs.ninodes:
            continue
        seen.add(n)
        m = fs.mode(n)
        p = path + '/' + name
        if m & 0xF000 == 0x4000:
            yield p, n, True
            yield from walk(fs, n, p, seen)
        elif m & 0xF000 == 0x8000:
            yield p, n, False

def esc(s):
    return s.replace('%', '%25').replace('\r', '%0D').replace('\n', '%0A')

def main():
    args = sys.argv[1:]
    if not args:
        raise SystemExit(__doc__)
    img = args.pop(0)
    annotate = '--annotate' in args
    extract = None
    if '--extract' in args:
        k = args.index('--extract'); extract = args[k+1]; del args[k:k+2]
    if '--screens' in args:
        k = args.index('--screens'); sfile = args[k+1]; del args[k:k+2]
        if os.path.exists(sfile):
            for chunk in open(sfile, encoding='latin1').read().split('----- ')[1:]:
                tag, _, body = chunk.partition('\n')
                lines = [ln.rstrip() for ln in body.split('\n')]
                while lines and not lines[0]:
                    lines.pop(0)
                body = '\n'.join(lines).strip('\n')
                print(f'===== screen {tag}\n{body}')
                if annotate:
                    print(f'::notice title=screen {tag}::{esc(body)}')
    pats = [a for a in args if a != '--annotate']
    if not os.path.exists(img):
        print(f'{img}: not found'); return
    data = open(img, 'rb').read()
    fss = find_filesystems(data)
    print(f'{img}: {len(fss)} filesystem(s): ' +
          ', '.join(f'@{b} ({n} blocks)' for b, n in fss))
    for k, (start, n) in enumerate(fss):
        fs = Fs(data[start*B:(start+n)*B])
        for p, ino, isdir in walk(fs):
            if isdir:
                continue
            if extract:
                dst = os.path.join(extract, f'fs{k}', p.lstrip('/'))
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                open(dst, 'wb').write(fs.read(ino))
            if any(fnmatch.fnmatch(p, pat) for pat in pats):
                txt = fs.read(ino).decode('latin1')
                print(f'===== fs{k}{p} ({len(txt)} bytes)')
                print(txt)
                if annotate:
                    # annotations are cut at about 4 KB: keep the head and the tail
                    if len(txt) > 3800:
                        txt = txt[:1200] + '\n[... %d bytes cut ...]\n' % (len(txt) - 3600) + txt[-2400:]
                    print(f'::notice title=fs{k}{p}::{esc(txt)}')

if __name__ == '__main__':
    main()
