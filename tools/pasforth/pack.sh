#!/usr/bin/env bash
# pack.sh SOFTWARE_CHECKOUT - make pf-fd.img, the floppy the pasforth
# session reads: forth900 and pas900 (Commodore_900_software own/), their
# in-Coherent check scripts and tests, and the build script below.
set -euo pipefail
sw="$1"
here="$(cd "$(dirname "$0")" && pwd)"  # the directory of this script
fo="$sw/own/forth900"  # the Forth system
pa="$sw/own/pas900"  # the Pascal compiler
# Arrange the files as they will be on the C900: one directory for each
# language, with the build script beside them.
rm -rf stage-pf && mkdir -p stage-pf/pf/forth stage-pf/pf/pas
cp "$fo"/src/* "$fo"/coherent/check "$fo"/tests/* "$fo"/examples/* stage-pf/pf/forth/
cp "$pa"/src/*.c "$pa"/src/pc.h "$pa"/src/Makefile "$pa"/rt/* \
   "$pa"/coherent/check "$pa"/tests/* stage-pf/pf/pas/
cp "$here/build" stage-pf/pf/build
# V7 names are at most 14 characters
long=$(cd stage-pf && find . -name '???????????????*')
[ -z "$long" ] || { echo "names too long for Coherent: $long"; exit 1; }
python3 "$here/../cofs_pack.py" blank-fd.img pf-fd.img stage-pf/pf pf
