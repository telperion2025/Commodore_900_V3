#!/usr/bin/env bash
# build.sh [release|debug|test] - build c900p and the test runner.
#
# Requires FPC >= 3.2.2. Release: -O3 -Xs with range/overflow checks off
# (spec 01 section 11; checks are proven on in the debug build and CI
# runs both). Output: bin/ (binaries), lib/ (units).
set -euo pipefail

MODE="${1:-release}"

if ! command -v fpc >/dev/null 2>&1; then
  echo "build.sh: fpc not found - install Free Pascal >= 3.2.2" >&2
  echo "  (CI installs fp-compiler-3.2.2; see .github/workflows/ci.yml)" >&2
  exit 1
fi

FPCVER="$(fpc -iV)"
REQ="3.2.2"
if [ "$(printf '%s\n%s\n' "$REQ" "$FPCVER" | sort -V | head -1)" != "$REQ" ]; then
  echo "build.sh: fpc $FPCVER is older than required $REQ" >&2
  exit 1
fi

mkdir -p bin lib

case "$MODE" in
  release)
    FLAGS="-O3 -Xs -FEbin -FUlib -Fusrc -Futests"
    ;;
  debug)
    FLAGS="-O- -g -gl -dC900P_DEBUG -FEbin -FUlib -Fusrc -Futests"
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
  SDLFLAGS="-dHAS_SDL"
  for d in /opt/homebrew/lib /opt/local/lib /usr/local/lib; do
    if [ -d "$d" ]; then
      SDLFLAGS="$SDLFLAGS -Fl$d"
    fi
  done
fi

fpc $FLAGS $SDLFLAGS src/c900p.dpr
fpc $FLAGS tests/run_all.pas
echo "build.sh: $MODE build OK (fpc $FPCVER) -> bin/c900p, bin/run_all"
