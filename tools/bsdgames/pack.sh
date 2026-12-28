#!/usr/bin/env bash
# pack.sh SESSION SOFTWARE_CHECKOUT - make the floppies a session script uses.
# Each floppy is a blank mkcoherent filesystem (blank-fd.img) with one
# source tree from the Commodore_900_software checkout packed into it.
set -euo pipefail
session="$1"; sw="$2"  # which session, and where the software repository is
here="$(cd "$(dirname "$0")" && pwd)"  # the directory of this script
pool="$sw/ports/bsdgames-pool/coherent-kit"  # the shared kit of the ported games
case "$session" in
  # The session "probe": test programs for the C compiler, on one floppy.
  probe)
    rm -rf stage-probe && mkdir -p stage-probe
    cp -R "$pool/lib" "$pool/probe" stage-probe/
    python3 "$here/../cofs_pack.py" blank-fd.img probe-fd.img stage-probe kit
    ;;
  games)
    # the sources outgrow one floppy: split the staged tree into as many
    # floppies as it takes and write the session script that feeds them
    bash "$pool/tools/stage.sh" stage-games $(grep -v '^#' "$here/games.list")
    python3 "$here/split_floppies.py" stage-games "$here/games.script" games.gen.script
    for d in stage-split/*; do
      python3 "$here/../cofs_pack.py" blank-fd.img "$(basename "$d").img" "$d" bsdgames
    done
    ;;
  *)
    # one floppy per line of tools/bsdgames/SESSION.disks: IMG DIR NAME
    while read -r img dir name; do
      case "$img" in ''|'#'*) continue;; esac
      python3 "$here/../cofs_pack.py" blank-fd.img "$img" "$sw/$dir" "$name"
    done < "$here/$session.disks"
    ;;
esac
