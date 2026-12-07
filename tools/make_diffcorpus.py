#!/usr/bin/env python3
"""Emit the golden differential corpus for the Pascal Z8001 core.

Tools-side only (strategy docs/02 R3): run once in a sandbox that has
the Python oracle repo checked out; the generated corpus is committed
as tests/data/diffcorpus.txt and replayed by tools/diffcheck.pas in CI.

The corpus is a seeded fuzz program set over the same candidate handler
set as the oracle's tools/difftest.py (all implemented one-word-form
families except control flow, FCW/system-state changers and I/O, which
cannot be lock-stepped). Each case records the initial register file /
FCW / program words and the per-step (pc, fcw, rw[0..15], halt,
FNV-1a-64 of mem[0..0xFFFF]) trace of the native oracle core.

Usage: make_diffcorpus.py [oracle_repo_root] [output_path]
"""

import os
import random
import sys

_HERE = os.path.dirname(os.path.abspath(__file__))
ORACLE = (sys.argv[1] if len(sys.argv) > 1
          else os.path.abspath(os.path.join(_HERE, '..', '..',
                                             'Commodore_900')))
OUT = (sys.argv[2] if len(sys.argv) > 2
       else os.path.join(_HERE, '..', 'tests', 'data', 'diffcorpus.txt'))

sys.path.insert(0, os.path.join(ORACLE, 'tools'))
sys.path.insert(0, os.path.join(ORACLE, 'tests'))
sys.path.insert(0, os.path.join(ORACLE, 'c900', 'cpu'))

import difftest                                  # noqa: E402
import _z8001_kit as K                           # noqa: E402
from z8001_native import Z8001Native             # noqa: E402

LOAD_ADDR = 0x1000
HASH_HI = 0x10000
SEED = 20261129
NCASES = 150


def fnv64(data):
    h = 0xcbf29ce484222325
    for b in data:
        h = ((h ^ b) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return h


def random_setup(rng):
    regs = [0] * 16
    for i in range(16):
        regs[i] = (rng.randrange(0, 0x100) << 8) | rng.randrange(0, 0x100)
    fcw = rng.choice([0x0000, 0x00FC, 0x00F0, 0x000C,
                      rng.randrange(0, 0x100)])
    return regs, fcw


def fields(rng):
    return {'d': rng.randrange(16), 's': rng.randrange(16),
            'a': rng.randrange(16), 'b': rng.randrange(16),
            'r': rng.randrange(16), 'c': rng.randrange(16),
            'i': rng.randrange(16), 'x': rng.randrange(2)}


def main():
    rng = random.Random(SEED)
    cands = difftest.candidate_handlers()
    lines = ['C900P-DIFFCORPUS 1']
    ncase = 0
    for _prog in range(NCASES):
        k = rng.randrange(1, 17)
        words = []
        for _ in range(k):
            _base, handler, iw = rng.choice(cands)
            try:
                w1 = K.asm(handler, **fields(rng))
            except (AssertionError, KeyError):
                continue
            got = K.OPMAP.get(w1)
            if not got or got[0] != handler:
                continue
            words.append(w1)
            words.extend(rng.randrange(0x10000) for _ in range(iw))
        if not words:
            continue
        regs, fcw = random_setup(rng)
        cpu = Z8001Native(bytearray(8 << 20))
        cpu.regs = list(regs)
        cpu.fcw = fcw
        cpu.pc = LOAD_ADDR
        K.load(cpu, words, LOAD_ADDR)
        end = LOAD_ADDR + 2 * len(words)
        trace = []
        for _ in range(len(words) + 8):
            if cpu.halt or not (LOAD_ADDR <= cpu.pc < end):
                break
            cpu.step()
            trace.append((cpu.pc, cpu.fcw, list(cpu.regs), cpu.halt,
                          fnv64(cpu.mem[:HASH_HI])))
        ncase += 1
        lines.append('CASE %d' % ncase)
        lines.append('REGS ' + ' '.join('%04x' % r for r in regs))
        lines.append('FCW %04x' % fcw)
        lines.append('PROG %d %s' % (len(words),
                                     ' '.join('%04x' % w for w in words)))
        lines.append('STEPS %d' % len(trace))
        for pc, f2, rs, halt, h in trace:
            lines.append('T %06x %04x %s %d %016x' % (
                pc, f2, ' '.join('%04x' % r for r in rs),
                1 if halt else 0, h))
        lines.append('ENDCASE')
    os.makedirs(os.path.dirname(os.path.abspath(OUT)), exist_ok=True)
    with open(OUT, 'w') as f:
        f.write('\n'.join(lines) + '\n')
    print('wrote %s: %d cases' % (OUT, ncase))


if __name__ == '__main__':
    main()
