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

# Find the file systems on a hard disk without knowing its partitions. Try
# each block as a beginning: the block after it must look like a superblock
# with sensible sizes, and inode 2 must be a directory. After a hit,
# continue behind that file system.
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

# Visit all files and directories from the root on. "seen" protects against
# a damaged directory that contains itself.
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

# A message for GitHub must be a single line, so the line ends are coded.
def esc(s):
    return s.replace('%', '%25').replace('\r', '%0D').replace('\n', '%0A')

def main():
    args = sys.argv[1:]
    if not args:
        raise SystemExit(__doc__)
    img = args.pop(0)
    annotate = '--annotate' in args
    items = []       # (priority, title, text)  # annotations: (priority, title, text)
    groups = {}  # directory -> its logs, joined later by emit
    skip = 0  # annotations that an earlier step has already shown
    if '--skip' in args:
        k = args.index('--skip'); skip = int(args[k+1]); del args[k:k+2]
    extract = None
    if '--extract' in args:
        k = args.index('--extract'); extract = args[k+1]; del args[k:k+2]
    # Also report the screen dumps that mkgames collected in one file,
    # where a line of five dashes and a name begins each screen.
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
                    items.append((2, f'screen {tag}', body))
    pats = [a for a in args if a != '--annotate']
    if not os.path.exists(img):
        print(f'{img}: not found')
        if annotate:
            emit(items, groups, skip)
        return
    data = open(img, 'rb').read()
    fss = find_filesystems(data)
    print(f'{img}: {len(fss)} filesystem(s): ' +
          ', '.join(f'@{b} ({n} blocks)' for b, n in fss))
    # Go through all files of all file systems.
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
                    pri = 0 if p.endswith('/results.log') or p.endswith('/probe.log') else 1  # the summaries come first
                    # one annotation per directory (a game's build + smoke logs)
                    key = f'fs{k}' + os.path.dirname(p)
                    groups.setdefault(key, []).append((pri, f'--- {os.path.basename(p)}', txt))
    if annotate:
        emit(items, groups, skip)

def emit(items, groups, skip):
    """GitHub keeps 10 annotations of each level per step: spend the
    notices, then warnings, then errors, most important first; --skip N
    lets a second step carry on where this one stopped."""
    for key, parts in groups.items():
        pri = min(pp for pp, _, _ in parts)
        body = ''
        for _, head, txt in sorted(parts, key=lambda x: x[1]):
            budget = 3700 // len(parts)  # an annotation holds about 4 KB
            # Too long: keep the first third and the last two thirds of the
            # budget, because the end of a log usually says what went
            # wrong.
            if len(txt) > budget:
                txt = txt[:budget // 3] + '\n[... %d bytes cut ...]\n' % (len(txt) - budget) + txt[-(2 * budget) // 3:]
            body += head + '\n' + txt + '\n'
        items.append((pri, key, body))
    items.sort(key=lambda x: (x[0], x[1]))
    levels = ['notice'] * 9 + ['warning'] * 10 + ['error'] * 10
    for i, (_, title, body) in enumerate(items[skip:skip + len(levels)]):
        print(f'::{levels[i]} title={title}::{esc(body)}')
    if len(items) > skip + len(levels):
        print(f'::notice title=more logs::{len(items) - skip - len(levels)} more; next --skip {skip + len(levels)}')

if __name__ == '__main__':
    main()
