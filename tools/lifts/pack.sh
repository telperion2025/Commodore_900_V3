#!/usr/bin/env bash
# pack.sh - put the Lifts and Robots sources on a blank Coherent floppy
# (blank-fd.img, made by mkcoherent) as /lifts, giving lifts-fd.img.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
src="$here/../lifts-src"
tmp="$(mktemp -d)"
cp "$src"/*.c "$src"/*.h "$src"/mk "$tmp"/
python3 "$here/../cofs_pack.py" blank-fd.img lifts-fd.img "$tmp" lifts
rm -rf "$tmp"
