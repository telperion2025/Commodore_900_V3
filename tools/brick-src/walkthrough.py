#!/usr/bin/env python3
"""Emit the key stream for a complete play-through of Brick.

  walkthrough.py [--dumps DIR]   > keys

Lines are typed commands (Enter after each); W<digit><n> walks by
pressing the digit n times on an empty command line; !dump/!status
lines are host-build hooks (brick -DHOST). The same command list
drives the in-emulator play-test (mkbrick.pas), minus the hooks.
"""
import sys

# walk counts are exact: a step that leaves a room carries Brick into
# the next one, and any left-over steps keep walking there
STEPS = [
    'look', '!dump 01-bridge', 'look in mirror', 'take spray', 'take medals',
    'talk to prim', 'W2 10', 'W6 110', '!dump 02-lot', 'talk to unit',
    'W6 108', '!dump 03-office', 'flirt with margo', 'flirt with margo',
    'kick machine', 'W6 100', 'take coffee', 'give coffee to margo',
    'W4 30', 'take form', 'stamp form', 'search bin', '!dump 04-office-done',
    'W4 75', 'give form to unit', '!dump 05-unclamped', 'W4 117', 'fly',
    'W6 16', '!dump 06-concourse', 'talk to kiosk', 'W6 30', 'W8 11',
    '!dump 07-tailor', 'give medals to tailor', 'wear tux', 'W2 6',
    'W2 16', 'W6 88', '!dump 08-promenade', 'show invitation to doorbot',
    'say hammerstone', 'W6 92', '!dump 09-ballroom', 'talk to ink',
    'spray punch', '!dump 10-punch', 'throw toupee at baron', '!dump 11-end',
    '!status',
]


def keys(host=True, dumpdir=''):
    out = []
    for s in STEPS:
        if s.startswith('!dump '):
            if host:
                out.append('!dump ' + dumpdir + s[6:] + '.pbm\n')
        elif s.startswith('!'):
            if host:
                out.append(s + '\n')
        elif s.startswith('W'):
            d, n = s[1], int(s.split()[1])
            out.append(d * n)
        else:
            out.append(s + '\n')
    return ''.join(out)


def pascal():
    """the play-test script for mkbrick.pas: T line / K key count / D dump"""
    out = []
    for s in STEPS:
        if s.startswith('!dump '):
            out.append('D brick-' + s[6:] + '.pbm')
        elif s.startswith('!'):
            continue
        elif s.startswith('W'):
            out.append('K ' + s[1:])
        else:
            out.append('T ' + s)
    return '\n'.join(out) + '\n'


if __name__ == '__main__':
    if '--pascal' in sys.argv:
        sys.stdout.write(pascal())
        sys.exit(0)
    d = ''
    if '--dumps' in sys.argv:
        d = sys.argv[sys.argv.index('--dumps') + 1] + '/'
    sys.stdout.write(keys(True, d))
