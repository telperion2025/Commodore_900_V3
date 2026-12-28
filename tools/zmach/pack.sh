#!/usr/bin/env bash
# pack.sh SOFTWARE_CHECKOUT - make zm-fd.img, the floppy the zmach session
# reads: the zm900 sources (Commodore_900_software own/zmach900), its
# in-Coherent check script and zplay launcher, and the free test stories
# (fetched at a pinned commit with pinned MD5s, never committed).
set -euo pipefail
sw="$1"
here="$(cd "$(dirname "$0")" && pwd)"  # the directory of this script
zm="$sw/own/zmach900"  # the Z-machine interpreter
# Everything goes into one directory, because Coherent's make looks there.
rm -rf stage-zm && mkdir -p stage-zm/zm
cp "$zm"/src/*.c "$zm"/src/*.h "$zm"/src/Makefile stage-zm/zm/
cp "$zm"/coherent/check "$zm"/coherent/zplay stage-zm/zm/
sh "$zm/tests/fetch_stories.sh" stage-zm/zm
python3 "$here/../cofs_pack.py" blank-fd.img zm-fd.img stage-zm/zm zm
