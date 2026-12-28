#!/bin/bash
# Commodore 900.app launcher (Contents/MacOS/Commodore900, the bundle's
# CFBundleExecutable).  Asks which machine to start, then runs c900p in
# its window-only --app mode (c900p sits in Contents/MacOS, so macOS gives
# its window the bundle's name and icon) and reports a failed run.
#
# Bundle layout (made by tools/macapp/make_app.sh):
#   Contents/MacOS/c900p              the emulator (USE_SDL=1 build)
#   Contents/Frameworks/*.dylib       SDL2 (and SDL3 under sdl2-compat)
#   Contents/Resources/rom/synth.img  clean-room boot ROM (32 KB, interleaved)
#   Contents/Resources/coherent/      the Coherent 0.7.3 floppies
#   Contents/Resources/disks/         bundled disks (*.img.gz) and
#                                     disks.txt (HD|FD|menu label|start
#                                     command, typed once it has booted;
#                                     "-" = no such disk)
#
# Hard disks live in ~/Library/Application Support/Commodore 900/Disks:
# a bundled disk is unpacked there the first time it is picked, and
# "Add a hard-disk image..." copies the chosen file there.  c900p runs
# with --persist, so changes go to NAME.work beside each image and the
# image stays the clean copy (F2 twice in the window restores it).
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
RES="$HERE/../Resources"
EMU="$HERE/c900p"
ROM="$RES/rom/synth.img"
SUP="$HOME/Library/Application Support/Commodore 900"
DISKS="$SUP/Disks"
LOGD="$HOME/Library/Logs/Commodore 900"
LOG="$LOGD/c900p.log"
mkdir -p "$DISKS" "$LOGD"

HIRES="System: Coherent 0.7.3, hi-res screen (starts at a root shell)"
LORES="System: Coherent 0.7.3, text screen (log in as root)"
ADD="Add a hard-disk image..."
SHOW="Show the disks folder in Finder"
HELP="Help: keys and tips"

# AppleScript string literal from a shell string
asq() {
  local s=${1//\\/\\\\}
  printf '"%s"' "${s//\"/\\\"}"
}

alert() {   # alert TITLE MESSAGE
  osascript -e "display alert $(asq "$1") message $(asq "$2") as critical" \
    >/dev/null 2>&1
}

# --- the menu: fixed entries, bundled disks, then the user's own disks
LABELS=("$HIRES" "$LORES")
TARGETS=("hires" "lores")
STARTS=("" "")
SEEN=(Coherent-hires-hd.img Coherent-lores-hd.img)
if [ -f "$RES/disks/disks.txt" ]; then
  while IFS='|' read -r hd fd label start; do
    [ -n "$hd" ] || continue
    LABELS+=("$label")
    TARGETS+=("bundled:$hd|$fd")
    STARTS+=("$start")
    [ "$hd" != "-" ] && SEEN+=("${hd%.gz}")
  done < "$RES/disks/disks.txt"
fi
shopt -s nullglob
for f in "$DISKS"/*.img "$DISKS"/*.bin; do
  name="$(basename "$f")"
  skip=0
  for s in "${SEEN[@]+"${SEEN[@]}"}"; do
    [ "$s" = "$name" ] && skip=1
  done
  [ $skip = 1 ] && continue
  LABELS+=("Your disk: ${name%.*}")
  TARGETS+=("user:$name")
  STARTS+=("")
done
LABELS+=("$ADD" "$SHOW" "$HELP")
TARGETS+=("add" "show" "help")
STARTS+=("" "" "")

LIST=""
for l in "${LABELS[@]}"; do
  LIST="${LIST:+$LIST, }$(asq "$l")"
done
# the last machine started is picked already (if it is still listed:
# a default that is not in the list is an AppleScript error)
LAST="$HIRES"
if [ -f "$SUP/last-choice" ]; then
  L="$(cat "$SUP/last-choice")"
  for l in "${LABELS[@]}"; do
    [ "$l" = "$L" ] && LAST="$L"
  done
fi

HELPTEXT="Pick a machine and press Start (or double-click it). It opens in its own window.

In the window:
  F10 or Cmd-E    the emulator menu (speed, full screen, disks, reboot, help); click an entry or press its key
  Cmd-F           full screen on/off
  F1              next floppy of the set
  F2 twice        put the hard disk back to its clean copy, and reboot
  Close the window to quit.

Your changes to a hard disk are kept between runs. The disks live in ~/Library/Application Support/Commodore 900/Disks.

The games start by themselves. For the plain Coherent machines, try ls, cd /usr/games, or ls /bin.

If something goes wrong, the log is in ~/Library/Logs/Commodore 900."

# the list comes back after Help or Show (they start nothing)
while :; do
  CHOICE="$(osascript \
    -e 'tell me to activate' \
    -e "choose from list {$LIST} with title \"Commodore 900\" with prompt \"Choose a machine to start.  In its window, F10 or Cmd-E opens the menu.\" default items {$(asq "$LAST")} OK button name \"Start\" cancel button name \"Quit\"" \
    2>/dev/null)"
  [ -z "$CHOICE" ] || [ "$CHOICE" = "false" ] && exit 0

  TARGET=""
  START=""
  for i in "${!LABELS[@]}"; do
    if [ "${LABELS[$i]}" = "$CHOICE" ]; then
      TARGET="${TARGETS[$i]}"
      START="${STARTS[$i]}"
    fi
  done
  [ -n "$TARGET" ] || exit 0
  case "$TARGET" in
    help)
      osascript -e 'tell me to activate' \
        -e "display dialog $(asq "$HELPTEXT") with title \"Commodore 900 help\" buttons {\"Back to the list\"} default button 1" \
        >/dev/null 2>&1
      LAST="$HELP"
      continue
      ;;
    show)
      open "$DISKS"
      LAST="$SHOW"
      continue
      ;;
  esac
  break
done

# --- turn the choice into a c900p command line
COH="$RES/coherent"
ARGS=()
case "$TARGET" in
  add)
    PICK="$(osascript -e 'tell me to activate' \
      -e 'POSIX path of (choose file with prompt "Choose a Commodore 900 hard-disk image (.img or .img.gz)")' \
      2>/dev/null)"
    [ -n "$PICK" ] || exit 0
    name="$(basename "$PICK")"
    case "$name" in
      *.gz) name="${name%.gz}"; gunzip -c "$PICK" > "$DISKS/$name.tmp" ;;
      *)    cp "$PICK" "$DISKS/$name.tmp" ;;
    esac || { alert "Could not add the disk" "Copying $PICK failed."; exit 1; }
    case "$name" in *.img|*.bin) ;; *) name="$name.img" ;; esac
    mv "$DISKS/$name.tmp" "$DISKS/$name"
    CHOICE="Your disk: ${name%.*}"
    ARGS=(--config hires --hd "$DISKS/$name")
    ;;
  hires)
    # the floppy is the root filesystem; a copy of it is the hard disk
    [ -f "$DISKS/Coherent-hires-hd.img" ] || \
      cp "$COH/Coherent.0.7.3.Vol1.Hi.Res.bin" "$DISKS/Coherent-hires-hd.img"
    ARGS=(--config hires --fd "$COH/Coherent.0.7.3.Vol1.Hi.Res.bin"
          --hd "$DISKS/Coherent-hires-hd.img"
          --swap "$COH/Coherent.0.7.3.Vol2.bin"
          --swap "$COH/Coherent.0.7.3.Vol1.Hi.Res.bin")
    ;;
  lores)
    [ -f "$DISKS/Coherent-lores-hd.img" ] || \
      cp "$COH/Coherent.0.7.3.Vol1.Low.Res.bin" "$DISKS/Coherent-lores-hd.img"
    ARGS=(--config lores --fd "$COH/Coherent.0.7.3.Vol1.Low.Res.bin"
          --hd "$DISKS/Coherent-lores-hd.img"
          --swap "$COH/Coherent.0.7.3.Vol2.bin"
          --swap "$COH/Coherent.0.7.3.Vol1.Low.Res.bin")
    ;;
  bundled:*)
    pair="${TARGET#bundled:}"
    ARGS=(--config hires)
    for f in "${pair%%|*}" "${pair#*|}"; do
      [ "$f" = "-" ] && continue
      name="${f%.gz}"
      if [ ! -f "$DISKS/$name" ]; then
        gunzip -c "$RES/disks/$f" > "$DISKS/$name.tmp" &&
          mv "$DISKS/$name.tmp" "$DISKS/$name" || {
          rm -f "$DISKS/$name.tmp"
          alert "Could not unpack the disk" "Unpacking $f into $DISKS failed (is the disk full?)."
          exit 1
        }
      fi
      if [ "$f" = "${pair%%|*}" ]; then
        ARGS+=(--hd "$DISKS/$name")
      else
        ARGS+=(--fd "$DISKS/$name")
      fi
    done
    ;;
  user:*)
    ARGS=(--config hires --hd "$DISKS/${TARGET#user:}")
    ;;
esac
printf '%s' "$CHOICE" > "$SUP/last-choice"
# text machines (a shell, text games) show white text on black, as a
# terminal does; graphics games keep the screen as they draw it.  The
# F10 menu's I key flips it either way.
case "$TARGET" in
  hires|user:*|add) ARGS+=(--invert) ;;
  "bundled:games-hd.img.gz|-"|"bundled:zm-hd.img.gz|-"|\
  "bundled:umoria-hd.img.gz|-"|"bundled:pf-hd.img.gz|-"|\
  "bundled:bigdisk-80mb.img.gz|-")
    ARGS+=(--invert) ;;
esac
# arrow keys: VT100 cursor sequences (the shell, Brick) unless the game
# steps with W A S D
case "$TARGET" in
  bundled:lifts-hd*|bundled:firebreak-hd*|bundled:coldrelay-hd*)
    ARGS+=(--arrows wsad) ;;
esac
# games: a held key repeats at once and steadily (the Mac's own repeat
# waits about half a second first, which stutters a held move)
case "$TARGET" in
  bundled:farhaul-hd*|bundled:farhauls-hd*|bundled:brick-hd*|bundled:firebreak-hd*|\
  bundled:lifts-hd*|bundled:coldrelay-hd*|bundled:tidewatch-*|\
  "bundled:zm-hd.img.gz|lantern-disk.img.gz"|"bundled:-|undertow-boot.img.gz")
    ARGS+=(--game-keys) ;;
esac
# the memoised MMU translation: about a third faster, and safe for
# Coherent 0.7.3 (which never reads the MMU's referenced/changed bits)
export C900P_FAST_XLATE=1
# a bundled game starts itself: c900p types its command at the prompt
[ -n "$START" ] && ARGS+=(--autotype "$START")

{
  echo "=== $(date '+%Y-%m-%d %H:%M:%S') $CHOICE"
  echo "c900p --app --persist --rom $ROM ${ARGS[*]}"
} >> "$LOG"

cd "$SUP" || exit 1
"$EMU" --app --persist --rom "$ROM" "${ARGS[@]}" </dev/null >>"$LOG" 2>&1
RC=$?
if [ $RC -ne 0 ]; then
  alert "Commodore 900 stopped with an error ($RC)" \
    "$(tail -n 8 "$LOG")

Full log: $LOG"
fi
exit $RC
