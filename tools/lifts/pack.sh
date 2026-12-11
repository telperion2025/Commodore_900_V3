#!/usr/bin/env bash
# pack.sh SRC - put the Lifts and Robots sources (own/lifts_and_robots in
# telperion2025/Commodore_900_Software) on a blank Coherent floppy
# (blank-fd.img, made by mkcoherent) as /lifts, giving lifts-fd.img.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
src="$1"
tmp="$(mktemp -d)"
cp "$src"/*.c "$src"/*.h "$src"/mk "$tmp"/
python3 "$here/../cofs_pack.py" blank-fd.img lifts-fd.img "$tmp" lifts
rm -rf "$tmp"
