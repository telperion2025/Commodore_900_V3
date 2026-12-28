#!/usr/bin/env python3
"""Print files from the flushed hard disk as base64, for offline study.

usage: dumpobj.py HD_IMG PATTERN...   (fnmatch patterns on full paths)
Each file is printed between '<<<FILE path size' and '>>>' lines.
"""
import base64, fnmatch, os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
from cofs_pack import Fs, B
from games_report import find_filesystems, walk

# Go through all files of all file systems on the disk and print those
# whose path matches.
def main():
    img, pats = sys.argv[1], sys.argv[2:]
    data = open(img, 'rb').read()
    for k, (start, n) in enumerate(find_filesystems(data)):
        fs = Fs(data[start*B:(start+n)*B])
        for p, ino, isdir in walk(fs):
            if not isdir and any(fnmatch.fnmatch(p, q) for q in pats):
                raw = bytes(fs.read(ino))
                print(f'<<<FILE {p} {len(raw)}')
                b = base64.b64encode(raw).decode()
                for i in range(0, len(b), 76):
                    print(b[i:i+76])
                print('>>>')

if __name__ == '__main__':
    main()
