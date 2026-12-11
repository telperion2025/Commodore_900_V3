#!/usr/bin/env python3
"""Turn the level checker's shortest route into a hostbot script.

  autoroute.py N > route.txt     (N = cavern number, 1-based)

Down from the lantern to the crew, then back up, as bot steps for
hostbot.c: walking and falls become 'go X' + 'fall', rope climbs become
'go X', 'wait 6', 'fire', 'up Y', 'off l|r', and soft rock in the way
gets the hammer.
"""
import sys, heapq
sys.argv, args = sys.argv[:1], sys.argv[1:]
import levels as L

def route(G, a, b, cave):
    def moves(x, y):
        for dx in (-1, 1):
            nx = x + dx
            if not L.solid(G, nx, y):
                ny = y
                while not L.solid(G, nx, ny + 1):
                    ny += 1
                yield (nx, ny), 0, ('walk', dx)
        c = y - 1
        while c >= 0 and not L.solid(G, x, c):
            c -= 1
        if c >= 0 and (y - 1) - c <= L.RANGE and G[c][x] in '#^':
            for ty in range(y - 1, c + 1, -1):
                if ty < c + 2:
                    break
                for dx in (-1, 1, -2, 2):
                    nx = x + dx
                    if L.stand(G, nx, ty) and all(not L.solid(G, x + s, ty)
                                                  for s in range(0, dx, 1 if dx > 0 else -1)):
                        yield (nx, ty), 1, ('rope', dx, ty)
    dist = {a: 0}; prev = {}
    pq = [(0, a)]
    while pq:
        d, p = heapq.heappop(pq)
        if p == b:
            break
        if d > dist[p]:
            continue
        for q, c, how in moves(*p):
            # prefer fewer steps on ties
            nd = d + c * 1000 + 1
            if nd < dist.get(q, 1 << 30):
                dist[q] = nd; prev[q] = (p, how)
                heapq.heappush(pq, (nd, q))
    out = []
    p = b
    while p != a:
        q, how = prev[p]
        out.append((q, p, how))
        p = q
    return out[::-1]

def steps(G, path):
    S = []
    i = 0
    while i < len(path):
        (x, y), (nx, ny), how = path[i]
        if how[0] == 'walk':
            # merge consecutive walks on the same floor
            j = i
            while j + 1 < len(path) and path[j + 1][2][0] == 'walk' and \
                    path[j][1][1] == path[j][0][1] and path[j + 1][0][1] == y:
                j += 1
            (ex, ey) = path[j][1]
            # soft rock on the way: hammer each one
            for k in range(i, j + 1):
                (ax, ay), (bx, by), h = path[k]
                if G[by][bx] == '%':
                    S.append('go %d' % (ax * 32 + 16 + (8 if bx > ax else -8)))
                    S.append('ham')
                    S.append('ham')
            S.append('go %d' % (ex * 32 + 16))
            if ey != path[j][0][1]:
                fy = path[j][0][1] + 1
                dr = 'drop %s' % ('r' if path[j][2][1] > 0 else 'l')
                if G[fy][ex] != '%':
                    S.append(dr)
                    dr = None
                # soft rock under the drop: dig down through it, then
                # edge into the hole she made
                while fy < ey + 1 and G[fy][ex] in '%.':
                    if G[fy][ex] == '%':
                        S.append('dig')
                        if dr:
                            S.append(dr)
                            dr = None
                        S.append('fall')
                    fy += 1
                S.append('fall')
            i = j + 1
        else:
            dx, ty = how[1], how[2]
            S.append('go %d' % (x * 32 + 16))
            S.append('wait 6')
            S.append('fire')
            S.append('up %d' % ((ty + 1) * 32 - 4))
            S.append('off %s' % ('r' if dx > 0 else 'l'))
            S.append('fall')
            i += 1
    return S

def main():
    n = int(args[0]) - 1
    cave = L.CAVES[n]
    G = L.grid(cave)
    H, W = len(G), len(G[0])
    find = lambda ch: [(x, y) for y in range(H) for x in range(W) if G[y][x] == ch]
    (sx, sy), = find('S')
    (rx, ry), = find('R')
    start = (sx + 1, sy)         # Wren starts 40 px right of the lantern
    down = route(G, start, (rx, ry), cave)
    up = route(G, (rx, ry), (sx, sy), cave)
    out = steps(G, down) + ['expect crew', 'shot crew%d' % (n + 1)] + steps(G, up)
    out.append('wait 8')
    print('\n'.join(out))

main()
