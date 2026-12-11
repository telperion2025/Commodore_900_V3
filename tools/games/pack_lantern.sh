#!/usr/bin/env bash
# pack_lantern.sh BLANK_FD OUT_FD - put the Lantern Line sources on a
# Coherent floppy as /lantern (generated gfx.c/levels.c included).
set -euo pipefail
blank="$1"; out="$2"
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../games-src"
stage="$(mktemp -d)"
mkdir "$stage/lantern"
python3 "$src/lantern/mkgfx.py" "$src/lantern"
python3 "$src/lantern/levels.py" "$src/lantern" --check
cp "$src/lantern/lantern.c" "$src/lantern/levels.c" "$src/lantern/levels.h" \
   "$src/lantern/gfx.c" "$src/lantern/gfx.h" "$src/lantern/build.sh" \
   "$src/lantern/mb.c" \
   "$src/gamekit/gk.c" "$src/gamekit/gk.h" "$stage/lantern/"
ls -l "$stage/lantern"
python3 "$here/../cofs_pack.py" "$blank" "$out" "$stage/lantern" lantern
