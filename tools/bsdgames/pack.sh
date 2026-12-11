#!/usr/bin/env bash
# pack.sh SESSION SOFTWARE_CHECKOUT - make the floppies a session script uses.
# Each floppy is a blank mkcoherent filesystem (blank-fd.img) with one
# source tree from the Commodore_900_software checkout packed into it.
set -euo pipefail
session="$1"; sw="$2"
here="$(cd "$(dirname "$0")" && pwd)"
pool="$sw/ports/bsdgames-pool/coherent-kit"
case "$session" in
  probe)
    python3 "$here/../cofs_pack.py" blank-fd.img probe-fd.img "$pool/probe" probe
    ;;
  *)
    # one floppy per line of tools/bsdgames/SESSION.disks: IMG DIR NAME
    while read -r img dir name; do
      case "$img" in ''|'#'*) continue;; esac
      python3 "$here/../cofs_pack.py" blank-fd.img "$img" "$sw/$dir" "$name"
    done < "$here/$session.disks"
    ;;
esac
