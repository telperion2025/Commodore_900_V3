#!/usr/bin/env bash
# make_app.sh [--disks DIR] [--out DIR] [--no-dmg]
#
# Build "Commodore 900.app" (and a .dmg) on macOS: a double-clickable
# emulator that needs nothing installed on the Mac it runs on.
#
#   --disks DIR  bundle the disks in DIR (DIR/disks.txt lists
#                HD|FD|MENU LABEL|START COMMAND, files gzipped, "-" for
#                none; tools/macapp/fetch_disks.sh makes it).
#                Without it the app has only the Coherent floppies, and
#                users add disks from its menu.
#   --out DIR    where the .app and .dmg go (default: dist/)
#   --no-dmg     stop after the .app
#
# Needs, on the build Mac only: Free Pascal >= 3.2.2, SDL2 (brew install
# fpc sdl2), python3 and git (the clean-room ROM is assembled from
# telperion2025/Commodore_900_synthrom; SYNTHROM_DIR / Z8ASM_ORACLE reuse
# existing checkouts, as in tools/fetch_roms.sh).
#
# The app boots the clean-room synthetic ROM only.  The Commodore EPROM
# dumps are third-party copyright and are never put in the bundle.
#
# The app is ad-hoc signed, which is enough on the Mac that built it.  A
# copy downloaded from elsewhere (for example the macapp workflow's
# artifact) is quarantined by Gatekeeper: right-click > Open the first
# time, or `xattr -dr com.apple.quarantine "Commodore 900.app"`.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HERE="$ROOT/tools/macapp"
DISKS=""
OUT="$ROOT/dist"
DMG=1
while [ $# -gt 0 ]; do
  case "$1" in
    --disks) DISKS="$(cd "$2" && pwd)"; shift 2 ;;
    --out)   mkdir -p "$2"; OUT="$(cd "$2" && pwd)"; shift 2 ;;
    --no-dmg) DMG=0; shift ;;
    -h|--help) sed -n '2,26p' "$0"; exit 0 ;;
    *) echo "make_app: unknown option $1" >&2; exit 2 ;;
  esac
done

if [ "$(uname -s)" != "Darwin" ]; then
  echo "make_app: this builds a macOS app; run it on a Mac" >&2
  exit 1
fi

NAME="Commodore 900"
APP="$OUT/$NAME.app"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ARCH="$(uname -m)"
VERSION="$(date -u +%Y.%m.%d)"
REV="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"

echo "== 1/6 emulator (USE_SDL=1 release build)"
(cd "$ROOT" && USE_SDL=1 ./build.sh release)

echo "== 2/6 clean-room boot ROM"
SRC="${SYNTHROM_DIR:-}"
if [ -z "$SRC" ]; then
  SRC="$WORK/Commodore_900_synthrom"
  git clone -q --depth 1 ${SYNTHROM_REF:+--branch "$SYNTHROM_REF"} \
    https://github.com/telperion2025/Commodore_900_synthrom "$SRC"
fi
if [ -z "${Z8ASM_ORACLE:-}" ]; then
  Z8ASM_ORACLE="$WORK/Commodore_900"
  git clone -q --depth 1 https://github.com/telperion2025/Commodore_900 "$Z8ASM_ORACLE"
fi
export Z8ASM_ORACLE
python3 -I "$SRC/tools/assemble.py" "$SRC/src/rom/boot.asm" -o "$WORK/synth.img"
[ "$(( $(wc -c < "$WORK/synth.img") ))" = 32768 ] || {
  echo "make_app: synth.img is not 32768 bytes" >&2; exit 1; }
ROMREV="$(git -C "$SRC" rev-parse --short HEAD 2>/dev/null || echo unknown)"

echo "== 3/6 bundle"
rm -rf "$APP"
C="$APP/Contents"
mkdir -p "$C/MacOS" "$C/Frameworks" "$C/Resources/rom" \
  "$C/Resources/coherent" "$C/Resources/disks"
cp "$ROOT/bin/c900p" "$C/MacOS/c900p"
cp "$HERE/launcher.sh" "$C/MacOS/Commodore900"
chmod 755 "$C/MacOS/c900p" "$C/MacOS/Commodore900"
cp "$WORK/synth.img" "$C/Resources/rom/synth.img"
cp "$ROOT"/assets/Coherent.0.7.3.*.bin "$C/Resources/coherent/"
# the licence and the third-party notices (SDL2, FPC RTL, MAME Z8000,
# Spleen, Coherent, the GPL programs on the game disks)
for f in LICENSE THIRD_PARTY_NOTICES.md; do
  [ -f "$ROOT/$f" ] && cp "$ROOT/$f" "$C/Resources/"
done
if [ -n "$DISKS" ] && [ -f "$DISKS/disks.txt" ]; then
  : > "$C/Resources/disks/disks.txt"
  while IFS='|' read -r hd fd label start; do
    [ -n "$hd" ] || continue
    case "$hd" in \#*) continue ;; esac
    ok=1
    for f in "$hd" "$fd"; do
      [ "$f" = "-" ] && continue
      if [ ! -f "$DISKS/$f" ]; then
        echo "make_app: $DISKS/$f is listed in disks.txt but missing" >&2
        ok=0
        continue
      fi
      case "$f" in
        *.gz) cp "$DISKS/$f" "$C/Resources/disks/$f" ;;
        *)    echo "make_app: $f must be gzipped (.gz)" >&2; ok=0 ;;
      esac
    done
    if [ $ok = 1 ]; then
      printf '%s|%s|%s|%s\n' "$hd" "$fd" "$label" "$start" >> "$C/Resources/disks/disks.txt"
      echo "   menu: $label"
    else
      echo "make_app: skipping '$label'" >&2
    fi
  done < "$DISKS/disks.txt"
fi
cat > "$C/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>io.github.telperion2025.commodore900</string>
  <key>CFBundleExecutable</key><string>Commodore900</string>
  <key>CFBundleIconFile</key><string>c900</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION.$REV</string>
  <key>CFBundleGetInfoString</key><string>Commodore 900 emulator $REV, clean-room ROM $ROMREV</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Copyright © 2026 Andrew Christison and Dead Silicon. MIT licence.</string>
</dict>
</plist>
PLIST
printf 'APPL????' > "$C/PkgInfo"

# icon: tools/macapp/icon-1024.png (made by mkicon.py) -> c900.icns
ICONSET="$WORK/c900.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$HERE/icon-1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d "$HERE/icon-1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$C/Resources/c900.icns"

echo "== 4/6 SDL into Contents/Frameworks"
# Copy every non-system dylib c900p needs (recursively) into Frameworks
# and point the load commands at @executable_path/../Frameworks.
FW="$C/Frameworks"
is_system() {
  case "$1" in /usr/lib/*|/System/*) return 0 ;; esac
  return 1
}
# libraries named by a binary's load commands (not its own id)
deps_of() {
  otool -L "$1" | tail -n +2 | awk '{print $1}' \
    | grep -v "^@executable_path\|^@loader_path" || true
}
fix_binary() {   # fix_binary FILE: copy and rewrite its non-system deps
  local bin="$1" dep base real
  for dep in $(deps_of "$bin"); do
    is_system "$dep" && continue
    base="$(basename "$dep")"
    if [ ! -f "$FW/$base" ]; then
      real="$dep"
      case "$dep" in
        @rpath/*)   # look in the SDL install's lib directory
          real=""
          for d in "$(sdl2-config --prefix 2>/dev/null)/lib" /opt/homebrew/lib /usr/local/lib /opt/local/lib; do
            [ -e "$d/$base" ] && { real="$d/$base"; break; }
          done ;;
      esac
      [ -e "$real" ] || { echo "make_app: missing $dep (needed by $bin)" >&2; exit 1; }
      cp -L "$real" "$FW/$base"
      chmod 644 "$FW/$base"
      install_name_tool -id "@executable_path/../Frameworks/$base" "$FW/$base"
      fix_binary "$FW/$base"
    fi
    install_name_tool -change "$dep" "@executable_path/../Frameworks/$base" "$bin"
  done
}
fix_binary "$C/MacOS/c900p"
# Homebrew's sdl2 is now sdl2-compat: libSDL2 is a shim that dlopens SDL3
# at run time (invisible to otool).  It looks for @loader_path/libSDL3.dylib
# first, so put SDL3 beside it.
if ls "$FW"/libSDL2* >/dev/null 2>&1 &&
   strings "$FW"/libSDL2* 2>/dev/null | grep -q 'libSDL3'; then
  SDL3=""
  for d in "$(brew --prefix sdl3 2>/dev/null || true)/lib" /opt/homebrew/lib /usr/local/lib /opt/local/lib; do
    if [ -f "$d/libSDL3.0.dylib" ]; then SDL3="$d/libSDL3.0.dylib"; break; fi
  done
  if [ -z "$SDL3" ]; then
    echo "make_app: libSDL2 is sdl2-compat but libSDL3.0.dylib was not found" >&2
    exit 1
  fi
  cp -L "$SDL3" "$FW/libSDL3.dylib"
  chmod 644 "$FW/libSDL3.dylib"
  install_name_tool -id "@loader_path/libSDL3.dylib" "$FW/libSDL3.dylib"
  fix_binary "$FW/libSDL3.dylib"
  echo "   sdl2-compat: SDL3 bundled beside it"
fi
ls -1 "$FW"

echo "== 5/6 sign (ad-hoc) and smoke-test"
for f in "$FW"/*.dylib; do codesign --force -s - "$f"; done
codesign --force -s - "$C/MacOS/c900p"
codesign --force -s - "$APP"
codesign --verify --deep --strict "$APP"
# the bundled binary, ROM and dylibs boot hi-res Coherent to its idle park
FD="$C/Resources/coherent/Coherent.0.7.3.Vol1.Hi.Res.bin"
SMOKE="$(cd "$WORK" && "$C/MacOS/c900p" --config hires --rom "$C/Resources/rom/synth.img" \
  --hd "$FD" --fd "$FD" --steps 40000000 --screen)"
echo "$SMOKE" | grep "final PC"
echo "$SMOKE" | grep -q 'final PC \$300FC2' || {
  echo "make_app: smoke test failed (hi-res boot did not reach the idle park)" >&2
  echo "$SMOKE" | tail -n 20 >&2
  exit 1
}

echo "== 6/6 disk image"
if [ "$DMG" = 1 ]; then
  STAGE="$WORK/dmg"
  mkdir -p "$STAGE"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  DMGF="$OUT/Commodore-900-$VERSION-$ARCH.dmg"
  rm -f "$DMGF"
  hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMGF"
  echo "make_app: $DMGF"
fi
echo "make_app: $APP ($ARCH, emulator $REV, ROM $ROMREV)"
