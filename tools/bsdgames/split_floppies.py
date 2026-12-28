#!/usr/bin/env python3
"""split_floppies.py STAGE TEMPLATE OUT_SCRIPT

Spread the top-level entries of a staged source tree (kit, mkall, games,
one directory per game) over as many floppies as needed, into
stage-split/games-fdN/, and write OUT_SCRIPT: TEMPLATE with its
'@COPY@' line replaced by the floppy swaps and copy commands, each
floppy followed by 'mkall -c' for its games.

A Coherent floppy from mkcoherent has 2300 512-byte blocks; the budget
below leaves room for inodes, directories and indirect blocks.
"""
import os, shutil, sys

BUDGET = 1900          # data blocks per floppy
INODES = 270           # of about 300 inodes per floppy

# How many inodes a file or directory tree needs: one for each entry.
def inodes(path):
    if os.path.isfile(path):
        return 1
    return 1 + sum(inodes(os.path.join(path, n)) for n in os.listdir(path))

# How many blocks a file or directory tree needs, counted generously: the
# data, one indirect block for a file over ten blocks, and one more for
# each entry.
def blocks(path):
    if os.path.isfile(path):
        n = (os.path.getsize(path) + 511) // 512
        return n + (1 if n > 10 else 0) + 1
    total = 1
    for name in os.listdir(path):
        total += blocks(os.path.join(path, name))
    return total

GAME_BUDGET = 4000000000   # steps; about 40 minutes of runner time

def main():
    stage, template, out = sys.argv[1:4]
    entries = sorted(os.listdir(stage))  # everything that must be copied
    # kit and the driver first, then the games in build order
    order = ['kit', 'mkall', 'games']
    games = [g.strip() for g in open(os.path.join(stage, 'games')) if g.strip()]
    order += [g for g in games if g in entries]
    order += [e for e in entries if e not in order]
    # Fill one floppy after the other in this order, and start a new one
    # when the next entry does not fit.
    disks, cur, used, nodes = [], [], 0, 1
    for e in order:
        b = blocks(os.path.join(stage, e))
        n = inodes(os.path.join(stage, e))
        if b > BUDGET or n > INODES:
            sys.exit(f'split: {e} needs {b} blocks and {n} inodes, more than one floppy holds')
        if (used + b > BUDGET or nodes + n > INODES) and cur:
            disks.append(cur); cur, used, nodes = [], 0, 1
        cur.append(e); used += b; nodes += n
    if cur:
        disks.append(cur)
    shutil.rmtree('stage-split', ignore_errors=True)  # the result of an earlier run
    lines = []
    # For each floppy, copy its files into a directory of its own and write
    # the script commands that insert it and copy it to the hard disk.
    for k, ents in enumerate(disks, 1):
        d = os.path.join('stage-split', f'games-fd{k}')
        os.makedirs(d)
        for e in ents:
            src = os.path.join(stage, e)
            if os.path.isdir(src):
                shutil.copytree(src, os.path.join(d, e))
            else:
                shutil.copy2(src, os.path.join(d, e))
        lines += [f'mark games: floppy {k} of {len(disks)} ({" ".join(ents)})',
                  f'floppy games-fd{k}.img',
                  'type /etc/mount /dev/fd1 /f0',
                  'prompt 100000000']
        for e in ents:
            if os.path.isdir(os.path.join(stage, e)):
                lines += [f'type cpdir /f0/bsdgames/{e} /usr/src/bsdgames/{e}',
                          'prompt 4000000000']
            else:
                lines += [f'type cp /f0/bsdgames/{e} /usr/src/bsdgames/{e}',
                          'prompt 400000000']
        lines += ['type /etc/umount /dev/fd1', 'prompt 100000000']
        # Coherent's root filesystem (10149 blocks) cannot hold every
        # source tree at once: build this floppy's games now, keeping
        # only their logs (mkall -c)
        built = [e for e in ents if e in games]
        # one mkall per game, each with a finite budget: mkall's own tmo
        # limits (make 900 s, install 600 s, smoke 400 s) fit inside it,
        # so a game that still hangs ends the session here - mkgames
        # flushes the hard disk on the way out and the report step reads
        # results.log and the logs of every game before it
        if built:
            lines += ['type cd /usr/src/bsdgames', 'prompt']
            for g in built:
                lines += [f'mark games: mkall {g}',
                          f'type sh mkall -c {g}',
                          f'prompt {GAME_BUDGET}']
            lines += ['type df', 'prompt',
                      'type cd /', 'prompt']
        print(f'games-fd{k}: {" ".join(ents)}')
    text = open(template).read()
    assert '\n@COPY@\n' in text
    open(out, 'w').write(text.replace('\n@COPY@\n', '\n' + '\n'.join(lines) + '\n'))

if __name__ == '__main__':
    main()
