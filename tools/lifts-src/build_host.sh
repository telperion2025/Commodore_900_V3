#!/bin/sh
# Host test build of Lifts and Robots (gcc, gnu89 like the BSD ports gate).
set -e
here=$(cd "$(dirname "$0")" && pwd)
out=${1:-/tmp/lifts-host}
mkdir -p "$out"
python3 "$here/gen_art.py" "$out/art.c"
python3 "$here/gen_world.py" "$out/world.c"
cp "$out/art.c" "$out/world.c" "$here/"
gcc -std=gnu89 -DHOST -Wall -Wno-unused-function -O1 -g -o "$out/lifts" \
  -I"$here" "$here"/game.c "$here"/play.c "$here"/puzzle.c "$here"/room.c \
  "$here"/gfx.c "$here"/plat.c "$here"/art.c "$here"/world.c
echo "built $out/lifts"
