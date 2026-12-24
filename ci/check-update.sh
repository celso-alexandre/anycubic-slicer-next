#!/usr/bin/env bash
# Bring the manifest up to date with
#   - the newest .deb in Anycubic's APT repo (URL, checksum, version in the metainfo),
#   - and, only together with a new .deb, the newest stable GNOME runtime on Flathub
#     (numbered branches only, no beta), so a runtime move is always tested with a release.
# Prints a one-line summary of what changed and exits 0, or exits 3 if nothing did.
# Needs flatpak with a --user flathub remote for the runtime check.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
MANIFEST="$ROOT/flatpak/com.anycubic.AnycubicSlicer.yml"
METAINFO="$ROOT/flatpak/com.anycubic.AnycubicSlicer.metainfo.xml"
REPO=https://cdn-universe-slicer.anycubic.com/prod
CHANGES=()
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# The CDN sometimes answers CI with a 403 or a bad certificate chain, so retry over about
# 3 minutes and log what it said. Still fails in the end: a missed check must not look green.
fetch() {
  local url=$1 out=$2 delay code rc
  for delay in 15 45 120 0; do
    rc=0
    : >"$TMP/headers"; : >"$out"
    code=$(curl -sSL --connect-timeout 20 -D "$TMP/headers" -o "$out" -w '%{http_code}' "$url") || rc=$?
    if [ "$rc" = 0 ] && [ "$code" = 200 ]; then return 0; fi
    { echo "fetch failed: $url (HTTP $code, curl exit $rc)"
      cat "$TMP/headers"; head -c 500 "$out" | tr -d '\0'; echo; } >&2
    if [ "$delay" != 0 ]; then echo "retrying in ${delay}s" >&2; sleep "$delay"; fi
  done
  return 1
}

# --- .deb ---
fetch "$REPO/dists/noble/main/binary-amd64/Packages" "$TMP/Packages"
FILENAME=$(awk '/^Filename:/ {print $2; exit}' "$TMP/Packages")
[ -n "$FILENAME" ] || { echo "no Filename in the Packages index" >&2; exit 1; }
URL="$REPO/$FILENAME"
if grep -qF "url: $URL" "$MANIFEST"; then
  echo "up to date: $(basename "$URL")" >&2; exit 3
fi
# The deb Version field is mangled (2.0.0.5 ships as 2.0.06); the filename carries the real one
VERSION=$(sed -nE 's/.*[_-]v?([0-9]+(\.[0-9]+){2,3})[-_].*/\1/p' <<<"$(basename "$FILENAME")")
[ -n "$VERSION" ] || { echo "cannot parse version from $FILENAME" >&2; exit 1; }
STAMP=$(grep -oE '20[0-9]{6}' <<<"$FILENAME" | head -1 || true)
DATE=${STAMP:+${STAMP:0:4}-${STAMP:4:2}-${STAMP:6:2}}
DATE=${DATE:-$(date -u +%F)}
fetch "$URL" "$TMP/slicer.deb"
SHA=$(sha256sum "$TMP/slicer.deb" | cut -d' ' -f1)

sed -i -E "s|(^\s*url: ).*\.deb|\1$URL|; s|(^\s*sha256: )[0-9a-f]{64}|\1$SHA|" "$MANIFEST"
sed -i -E "s|<release version=\"[^\"]*\" date=\"[^\"]*\"/>|<release version=\"$VERSION\" date=\"$DATE\"/>|" "$METAINFO"
CHANGES+=("Anycubic Slicer Next $VERSION")

# --- GNOME runtime, riding along with the new release ---
CURRENT=$(grep -oP "^runtime-version:\s*'?\K[0-9]+" "$MANIFEST")
LATEST=$(flatpak remote-ls --user flathub --runtime --columns=application,branch |
  awk '$1 == "org.gnome.Platform" && $2 ~ /^[0-9]+$/ {print $2}' | sort -n | tail -1)
[ -n "$LATEST" ] || { echo "cannot list GNOME runtimes on flathub" >&2; exit 1; }
if [ "$LATEST" -gt "$CURRENT" ]; then
  sed -i -E "s|^(runtime-version:\s*)'?[0-9]+'?|\1'$LATEST'|" "$MANIFEST"
  CHANGES+=("GNOME $LATEST runtime")
fi

(IFS=,; echo "${CHANGES[*]}" | sed 's/,/, /g')
