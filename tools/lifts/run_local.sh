#!/usr/bin/env bash
# run_local.sh BINARY [SCRIPT] - run a Lifts and Robots binary (built by
# Coherent cc in CI) on the Vol1 hi-res system locally, without Vol3:
# packs it onto a blank Coherent filesystem used as the hard disk and
# drives a session script (default tools/lifts/local.script).
# Needs bin/mkcoherent, bin/mklifts and the boot ROMs; run from the repo root.
set -euo pipefail
bin="$1"; script="${2:-tools/lifts/local.script}"
# Make the empty disk only once, because that takes a minute or two.
[ -f blank-fd.img ] || ./bin/mkcoherent blank-fd.img --verify
# Pack the program onto the disk, with the permission to execute it.
tmp="$(mktemp -d)"
cp "$bin" "$tmp/lifts"; chmod 755 "$tmp/lifts"
python3 -B tools/cofs_pack.py blank-fd.img lifts-bin-hd.img "$tmp" lifts
rm -rf "$tmp"
./bin/mklifts "$script" lifts-out-hd.img --vol1-hd lifts-bin-hd.img --verbose 2>&1 | grep -a -v '\[trace\]'
