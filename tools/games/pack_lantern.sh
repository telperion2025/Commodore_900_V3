#!/usr/bin/env bash
# pack_lantern.sh BLANK_FD OUT_FD SRC - put the Lantern Line sources
# (Commodore_900_software own/lantern, checked out at SRC) on a Coherent
# floppy as /lantern.
set -euo pipefail
blank="$1"; out="$2"; src="$3"
here="$(cd "$(dirname "$0")" && pwd)"
stage="$(mktemp -d)"
mkdir "$stage/lantern"
python3 "$src/mkgfx.py" "$src"
python3 "$src/levels.py" "$src" --check
cp "$src"/lantern.c "$src"/levels.c "$src"/levels.h "$src"/gfx.c \
   "$src"/gfx.h "$src"/build.sh "$src"/mb.c "$src"/gk.c "$src"/gk.h \
   "$src"/*.s \
   "$stage/lantern/"
ls -l "$stage/lantern"
python3 "$here/../cofs_pack.py" "$blank" "$out" "$stage/lantern" lantern
