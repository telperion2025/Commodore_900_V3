#!/usr/bin/env bash
# fetch_disks.sh OUTDIR - gather the disks listed in disks.catalog (from
# this repo's workflow artifacts and tools/macapp/disks/) into OUTDIR,
# gzipped, and write OUTDIR/disks.txt (HD|FD|menu label|start command)
# for make_app.sh --disks.
#
# Needs the GitHub CLI signed in with read access to the repo (`gh auth
# login`; in Actions, GH_TOKEN=${{ github.token }}).  Artifacts expire
# after 14 days, so a disk with no artifact left comes from the repo's
# "disks" release, which .github/workflows/storedisks.yml keeps.  A disk
# found in neither is skipped with a warning, so the app still builds
# with whatever is available.
set -euo pipefail

OUT="${1:?usage: fetch_disks.sh OUTDIR}"
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="${C900_REPO:-telperion2025/Commodore_900_V3}"
RELEASE="${C900_DISKS_RELEASE:-disks}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
: > "$OUT/disks.txt"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# every unexpired artifact: name, id, branch
for page in 1 2 3 4 5 6 7 8 9 10; do
  gh api "repos/$REPO/actions/artifacts?per_page=100&page=$page" \
    --jq '.artifacts[] | select(.expired == false)
          | "\(.name)\t\(.id)\t\(.workflow_run.head_branch)"' > "$TMP/page"
  [ -s "$TMP/page" ] || break
  cat "$TMP/page" >> "$TMP/all"
done
touch "$TMP/all"

# artifact ids for NAME to try, best first: the newest from main, then
# the newest from other branches (3 of each at most)
artifact_ids() {
  { awk -F'\t' -v a="$1" '{ n = $1; sub(/-[0-9]+$/, "", n) }
      n == a && $3 == "main" { print $2 }' "$TMP/all" | sort -nr | head -3
    awk -F'\t' -v a="$1" '{ n = $1; sub(/-[0-9]+$/, "", n) }
      n == a && $3 != "main" { print $2 }' "$TMP/all" | sort -nr | head -3
  } || true
}

# fetch FILE (or FILE without .gz) from the artifacts in SOURCES into OUT
fetch_file() {   # fetch_file SOURCES FILE
  local sources="$1" file="$2" art id got
  [ "$file" = "-" ] && return 0
  [ -f "$OUT/${file%.gz}.gz" ] && return 0
  if [ "$sources" = "repo" ] || [ "$sources" = "-" ]; then
    if [ -f "$HERE/disks/${file%.gz}.gz" ]; then
      cp "$HERE/disks/${file%.gz}.gz" "$OUT/"
      return 0
    fi
    echo "fetch_disks: $file is neither fetched nor in tools/macapp/disks" >&2
    return 1
  fi
  for art in ${sources//,/ }; do
   for id in $(artifact_ids "$art"); do
    rm -rf "$TMP/z" && mkdir -p "$TMP/z"
    if ! gh api "repos/$REPO/actions/artifacts/$id/zip" > "$TMP/a.zip" ||
       ! unzip -q -o "$TMP/a.zip" -d "$TMP/z"; then
      echo "fetch_disks: could not download artifact $art ($id)" >&2
      continue
    fi
    got="$(find "$TMP/z" -type f \( -name "${file%.gz}.gz" -o -name "${file%.gz}" \) | head -1)"
    if [ -z "$got" ]; then
      echo "fetch_disks: $file is not in artifact $art ($id)" >&2
      continue
    fi
    case "$got" in
      *.gz) cp "$got" "$OUT/${file%.gz}.gz" ;;
      *)    gzip -9c "$got" > "$OUT/${file%.gz}.gz" ;;
    esac
    echo "fetch_disks: $file <- $art ($id)"
    return 0
   done
  done
  # the permanent copy
  id="$(gh api "repos/$REPO/releases/tags/$RELEASE" \
    --jq ".assets[] | select(.name == \"${file%.gz}.gz\") | .id" 2>/dev/null)" || id=""
  if [ -n "$id" ] &&
     gh api -H "Accept: application/octet-stream" \
       "repos/$REPO/releases/assets/$id" > "$OUT/${file%.gz}.gz" &&
     gzip -t "$OUT/${file%.gz}.gz"; then
    echo "fetch_disks: $file <- release $RELEASE"
    return 0
  fi
  rm -f "$OUT/${file%.gz}.gz"
  echo "fetch_disks: no unexpired artifact ($sources) and no release $RELEASE has $file" >&2
  return 1
}

while IFS='|' read -r src hd fd label start; do
  case "$src" in ''|\#*) continue ;; esac
  if fetch_file "$src" "$hd" && fetch_file "$src" "$fd"; then
    h="-"; f="-"
    [ "$hd" != "-" ] && h="${hd%.gz}.gz"
    [ "$fd" != "-" ] && f="${fd%.gz}.gz"
    printf '%s|%s|%s|%s\n' "$h" "$f" "$label" "$start" >> "$OUT/disks.txt"
  else
    echo "fetch_disks: skipping '$label'" >&2
  fi
done < "$HERE/disks.catalog"

echo "fetch_disks: $(grep -c . "$OUT/disks.txt" || true) menu entries in $OUT"
