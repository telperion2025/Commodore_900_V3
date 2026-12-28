#!/usr/bin/env bash
# fetch_roms.sh - put a C900 boot ROM pair into assets/roms/
# (spec 01 section 2; docs/07 section 1 of the Python repo).
#
# C900_ROM selects the ROM (default: real):
#   real       the Commodore EPROM dumps, fetched at runtime from
#              github.com/bsdphk/PyReveng3 examples/CBM900/. Sizes and MD5s
#              are pinned; a mismatch aborts without writing. They are
#              third-party copyright: never committed (assets/roms/ is
#              gitignored) and never published from CI.
#   synthetic  the clean-room ROM, assembled here from source
#              (telperion2025/Commodore_900_synthrom, SYNTHROM_REF or its
#              default branch; SYNTHROM_DIR reuses an existing checkout)
#              with the Commodore_900 assembler kit (Z8ASM_ORACLE or a
#              fresh clone) and split into the same lo/hi file names, so every ROM-gated
#              test, tool and game factory picks it up unchanged.
# Switching overwrites whatever pair is already in assets/roms/.
# Stop at the first command that fails, at a variable that is not set, and
# when a command inside a pipe fails.
set -euo pipefail

HERE="$(cd "$(dirname "$0")/.." && pwd)"  # the root of the repository, wherever the script is called from
DEST="$HERE/assets/roms"
ROM="${C900_ROM:-real}"
BASE="https://raw.githubusercontent.com/bsdphk/PyReveng3/master/examples/CBM900"

# The names, checksums and size of the two chips. L holds the low byte of
# every word, H the high byte.
LO="EPROM_C_900_boot-L_V_1.0.bin"
HI="EPROM_C_900_boot-H_V_1.0.bin"
LO_MD5="3b012295da0f72be7b6eb4c2a28c80e4"
HI_MD5="372820dbc2e5dca437599febae482807"
SIZE=16384

mkdir -p "$DEST"

if [ "$ROM" = "synthetic" ]; then
  SRC="${SYNTHROM_DIR:-}"
  if [ -z "$SRC" ]; then
    SRC="$(mktemp -d)/Commodore_900_synthrom"
    git clone -q --depth 1 ${SYNTHROM_REF:+--branch "$SYNTHROM_REF"} \
      https://github.com/telperion2025/Commodore_900_synthrom "$SRC"
  fi
  # the assembler borrows the encoder tables of the Python reference
  # emulator (telperion2025/Commodore_900): Z8ASM_ORACLE, or a fresh clone
  if [ -z "${Z8ASM_ORACLE:-}" ]; then
    Z8ASM_ORACLE="$(mktemp -d)/Commodore_900"
    git clone -q --depth 1 https://github.com/telperion2025/Commodore_900 "$Z8ASM_ORACLE"
  fi
  export Z8ASM_ORACLE
  echo "synthetic ROM from $(git -C "$SRC" rev-parse --short HEAD 2>/dev/null || echo "$SRC")"
  TMP="$(mktemp -d)"
  # Assemble the ROM and split the image into the two halves.
  python3 -I "$SRC/tools/assemble.py" "$SRC/src/rom/boot.asm" -o "$TMP/synth.img" --split "$TMP/synth"
  for half in L H; do
    f="$TMP/synth-$half.bin"
    [ "$(( $(wc -c < "$f") ))" = 16384 ] || { echo "fetch_roms: synth-$half.bin is not 16384 bytes" >&2; exit 1; }
    cp "$f" "$DEST/EPROM_C_900_boot-${half}_V_1.0.bin"
  done
  echo "synthetic boot ROMs ready in $DEST (untracked; see .gitignore)"
  exit 0
elif [ "$ROM" != "real" ]; then
  echo "fetch_roms: C900_ROM must be real or synthetic (got '$ROM')" >&2
  exit 2
fi

md5_of() {   # md5sum on Linux, md5 -q on macOS
  if command -v md5sum >/dev/null 2>&1; then
    md5sum "$1" | cut -d' ' -f1
  else
    md5 -q "$1"
  fi
}
# Make sure that one chip image is present and right: download it when it
# is missing or different, then check size and checksum. The file gets its
# final name only after the check, so an interrupted download never looks
# like a good one.
fetch() {
  local name="$1" md5="$2" out="$DEST/$1"
  if [ -f "$out" ] && [ "$(md5_of "$out")" = "$md5" ]; then
    echo "$name: already present"
  else
    [ -f "$out" ] && echo "$name: present but not the real dump (synthetic?), replacing"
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
