#!/usr/bin/env bash
# pack.sh SRC - put the Lifts and Robots sources (own/lifts_and_robots in
# telperion2025/Commodore_900_Software) on a blank Coherent floppy
# (blank-fd.img, made by mkcoherent) as /lifts, giving lifts-fd.img.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"  # the directory of this script
src="$1"
# Collect only the files that the build needs, then pack them.
tmp="$(mktemp -d)"
cp "$src"/*.c "$src"/*.h "$src"/mk "$tmp"/
python3 "$here/../cofs_pack.py" blank-fd.img lifts-fd.img "$tmp" lifts
rm -rf "$tmp"
