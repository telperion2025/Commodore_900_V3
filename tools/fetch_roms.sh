#!/usr/bin/env bash
# fetch_roms.sh - fetch the C900 boot EPROM dumps into assets/roms/
# (spec 01 section 2; docs/07 section 1 of the Python repo).
#
# The dumps are NOT committed (policy): this script is run locally only,
# never in CI. Source: github.com/bsdphk/PyReveng3 examples/CBM900/.
# Sizes and MD5s are pinned; a mismatch aborts without writing.
set -euo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$HERE/assets/roms"
BASE="https://raw.githubusercontent.com/bsdphk/PyReveng3/master/examples/CBM900"

LO="EPROM_C_900_boot-L_V_1.0.bin"
HI="EPROM_C_900_boot-H_V_1.0.bin"
LO_MD5="3b012295da0f72be7b6eb4c2a28c80e4"
HI_MD5="372820dbc2e5dca437599febae482807"
SIZE=16384

mkdir -p "$DEST"
md5_of() {   # md5sum on Linux, md5 -q on macOS
  if command -v md5sum >/dev/null 2>&1; then
    md5sum "$1" | cut -d' ' -f1
  else
    md5 -q "$1"
  fi
}
fetch() {
  local name="$1" md5="$2" out="$DEST/$1"
  if [ -f "$out" ]; then
    echo "$name: already present"
  else
    echo "fetching $name ..."
    curl -fsSL "$BASE/$name" -o "$out.tmp"
  fi
  local got_size got_md5
  # portable across GNU (Linux) and BSD (macOS): no `stat -c`, and
  # BSD wc pads its count with spaces, so normalise it arithmetically
  local f="$out"
  [ -f "$out.tmp" ] && f="$out.tmp"
  got_size="$(( $(wc -c < "$f") ))"
  got_md5="$(md5_of "$f")"
  if [ "$got_size" != "$SIZE" ] || [ "$got_md5" != "$md5" ]; then
    echo "fetch_roms: $name pin mismatch (size=$got_size md5=$got_md5, want $SIZE/$md5)" >&2
    rm -f "$out.tmp"
    exit 1
  fi
  if [ -f "$out.tmp" ]; then
    mv "$out.tmp" "$out"
  fi
  echo "$name: OK ($got_md5)"
}

fetch "$LO" "$LO_MD5"
fetch "$HI" "$HI_MD5"
echo "boot ROMs ready in $DEST (untracked; see .gitignore)"
