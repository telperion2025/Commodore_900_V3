#!/usr/bin/env bash
# fetch_disks.sh OUTDIR - download the playable hard disks listed in
# disks.catalog from this repo's workflow artifacts into OUTDIR, and
# write OUTDIR/disks.txt (file|menu label|start command) for make_app.sh --disks.
#
# Needs the GitHub CLI signed in with read access to the repo (`gh auth
# login`; in Actions, GH_TOKEN=${{ github.token }}).  A disk whose
# artifact has expired or is missing is skipped with a warning, so the
# app still builds with whatever is available.
set -euo pipefail

OUT="${1:?usage: fetch_disks.sh OUTDIR}"
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="${C900_REPO:-telperion2025/Commodore_900_V3}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
: > "$OUT/disks.txt"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# every unexpired artifact: name, id, branch (newest first)
for page in 1 2 3 4 5 6 7 8 9 10; do
  gh api "repos/$REPO/actions/artifacts?per_page=100&page=$page" \
    --jq '.artifacts[] | select(.expired == false)
          | "\(.name)\t\(.id)\t\(.workflow_run.head_branch)"' > "$TMP/page"
  [ -s "$TMP/page" ] || break
  cat "$TMP/page" >> "$TMP/all"
done
touch "$TMP/all"

while IFS='|' read -r art file label start; do
  case "$art" in ''|\#*) continue ;; esac
  id="$(awk -F'\t' -v a="$art" '
        { n = $1; sub(/-[0-9]+$/, "", n) }
        n == a && $3 == "main" { print $2 }' "$TMP/all" | sort -nr | head -1)"
  if [ -z "$id" ]; then
    echo "fetch_disks: no unexpired main-branch artifact '$art', skipping $file" >&2
    continue
  fi
  rm -rf "$TMP/z" && mkdir -p "$TMP/z"
  if ! gh api "repos/$REPO/actions/artifacts/$id/zip" > "$TMP/a.zip" ||
     ! unzip -q -o "$TMP/a.zip" -d "$TMP/z"; then
    echo "fetch_disks: could not download artifact $art ($id), skipping $file" >&2
    continue
  fi
  got="$(find "$TMP/z" -type f \( -name "$file" -o -name "${file%.gz}" \) | head -1)"
  if [ -z "$got" ]; then
    echo "fetch_disks: $file is not in artifact $art ($id), skipping" >&2
    continue
  fi
  case "$got" in
    *.gz) cp "$got" "$OUT/${file%.gz}.gz" ;;
    *)    gzip -9c "$got" > "$OUT/${file%.gz}.gz" ;;
  esac
  printf '%s|%s|%s\n' "${file%.gz}.gz" "$label" "$start" >> "$OUT/disks.txt"
  echo "fetch_disks: $label <- $art ($id)"
done < "$HERE/disks.catalog"

echo "fetch_disks: $(grep -c . "$OUT/disks.txt" || true) disk(s) in $OUT"
