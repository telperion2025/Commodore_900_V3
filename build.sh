#!/usr/bin/env bash
# build.sh [release|debug|test] - build c900p and the test runner.
#
# Requires FPC >= 3.2.2. Release: -O3 -Xs with range/overflow checks off
# (spec 01 section 11; checks are proven on in the debug build and CI
# runs both). Output: bin/ (binaries), lib/ (units).
# Stop at the first command that fails, at a variable that is not set, and
# when a command inside a pipe fails.
set -euo pipefail

MODE="${1:-release}"

if ! command -v fpc >/dev/null 2>&1; then
  echo "build.sh: fpc not found - install Free Pascal >= 3.2.2" >&2
  echo "  (CI installs fp-compiler-3.2.2; see .github/workflows/ci.yml)" >&2
  exit 1
fi

# Compare the versions: sorted by version number, the required one must
# come first.
FPCVER="$(fpc -iV)"
REQ="3.2.2"
if [ "$(printf '%s\n%s\n' "$REQ" "$FPCVER" | sort -V | head -1)" != "$REQ" ]; then
  echo "build.sh: fpc $FPCVER is older than required $REQ" >&2
  exit 1
fi

mkdir -p bin lib

case "$MODE" in
  # The four kinds of build. -FE and -FU say where the programs and the
  # compiled units go, -Fu where the sources are searched.
  release)
    FLAGS="-O3 -Xs -FEbin -FUlib -Fusrc -Futests"  # -O3 optimise, -Xs leave out the symbols
    ;;
  debug)
    FLAGS="-O- -g -gl -dC900P_DEBUG -FEbin -FUlib -Fusrc -Futests"  # no optimising, with debug information and checks
    ;;
  test)
    "$0" release
    fpc -O3 -Xs -FEbin -FUlib -Fusrc -Futests tests/run_all.pas
    ./bin/run_all
    exit $?
    ;;
  difftest)
    "$0" release
    fpc -O3 -Xs -FEbin -FUlib -Fusrc tools/diffcheck.pas
    ./bin/diffcheck tests/data/diffcorpus.txt
    exit $?
    ;;
  *)
    echo "usage: $0 [release|debug|test|difftest]" >&2
    exit 2
    ;;
esac

# Optional SDL2 window for the hi-res monitor display in --interactive
# (hires config).  Off by default - no hard SDL dependency; without it only
# the terminal display is used.  macOS: brew install sdl2 (or MacPorts
# libsdl2); Linux: libsdl2-dev.  Only c900p links SDL, not the tests.
SDLFLAGS=""
if [ "${USE_SDL:-0}" = "1" ]; then
  # Find libSDL2's directory: sdl2-config, then pkg-config, then the usual
  # Homebrew (Apple silicon / Intel), MacPorts and Linux locations.
  SDLLIB=""
  if command -v sdl2-config >/dev/null 2>&1; then
    SDLLIB="$(sdl2-config --prefix)/lib"
  elif command -v pkg-config >/dev/null 2>&1 && pkg-config --exists sdl2; then
    SDLLIB="$(pkg-config --variable=libdir sdl2)"
  fi
  if [ -z "$SDLLIB" ] || ! ls "$SDLLIB"/libSDL2* >/dev/null 2>&1; then
    SDLLIB=""
    for d in /opt/homebrew/lib /usr/local/lib /opt/local/lib \
             /usr/lib/x86_64-linux-gnu /usr/lib64 /usr/lib; do
      if ls "$d"/libSDL2* >/dev/null 2>&1; then
        SDLLIB="$d"
        break
      fi
    done
  fi
  if [ -z "$SDLLIB" ]; then
    echo "build.sh: USE_SDL=1 but libSDL2 was not found." >&2
    echo "  macOS: brew install sdl2   (or: sudo port install libsdl2)" >&2
    echo "  Linux: sudo apt-get install libsdl2-dev" >&2
    exit 1
  fi
  echo "build.sh: SDL2 from $SDLLIB"
  # C900P.Sdl links SDL2 itself ({$linklib SDL2}); this is the search path
  SDLFLAGS="-dHAS_SDL -Fl$SDLLIB -k-L$SDLLIB"
fi

# Compile the emulator and the test program. The compiler finds the units
# they use by itself.
fpc $FLAGS $SDLFLAGS src/c900p.dpr
fpc $FLAGS tests/run_all.pas
echo "build.sh: $MODE build OK (fpc $FPCVER) -> bin/c900p, bin/run_all"
