#!/usr/bin/env python3
"""cychot.py LOUT LOG: map mkgamekit CYCHOT lines (user pc offsets) to
functions using the Coherent l.out symbol table, and sum per function."""
import sys, re
b = open(sys.argv[1], 'rb').read()
c32 = lambda o: ((b[o] | b[o+1] << 8) << 16) | b[o+2] | b[o+3] << 8
u16 = lambda o: b[o] | b[o+1] << 8
hl = u16(6)
sz = [c32(8 + 4*k) for k in range(9)]
o = hl + sz[0] + sz[1] + sz[2] + sz[3] + sz[4]
funcs = []
for k in range(sz[7] // 22):
    e = o + 22*k
    if u16(e+16) & 0x10 and not u16(e+16) & 1:
        funcs.append((c32(e+18) & 0xFFFF, b[e:e+16].split(b'\0')[0].decode()))
funcs.sort()
def fn(off):
    r = '?'
    for a, n in funcs:
        if a <= off: r = n
        else: break
    return r
tot = {}
log = open(sys.argv[2], errors='replace').read()
blocks = log.split('CYCTOTAL')
for line in blocks[-2].splitlines() if len(blocks) > 2 else []:
    pass
cur = None
for line in log.splitlines():
    m = re.match(r'CYCHOT (\w+) (\d+)', line)
    if m:
        f = fn(int(m.group(1), 16))
        tot[f] = tot.get(f, 0) + int(m.group(2))
    elif line.startswith('CYCTOTAL'):
        print(line)
        if tot:
            s = sum(tot.values())
            for f, c in sorted(tot.items(), key=lambda x: -x[1]):
                print('  %-16s %12d %5.1f%%' % (f, c, 100.0 * c / s))
        tot = {}
