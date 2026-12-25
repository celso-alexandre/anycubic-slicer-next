#!/usr/bin/env bash
set -euo pipefail

APP=com.anycubic.AnycubicSlicer
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MANIFEST="$ROOT/flatpak/$APP.yml"

MANIFEST_ARGS='--device=dri
--filesystem=xdg-download
--filesystem=~/Downloads
--persist=.
--share=ipc
--share=network
--socket=x11'

INSTALLED='Context: devices=dri
Context: filesystems=xdg-download;~/Downloads
Context: persistent=.
Context: shared=ipc;network
Context: sockets=x11'

compare() {
  local differences
  differences=$(diff <(echo "$2") <(echo "$3")) && { echo "permissions of $1: as expected"; return; }
  echo "permissions of $1 changed (< expected, > found):" >&2
  echo "$differences" >&2
  exit 1
}

if [ "${1-}" != --installed ]; then
  FOUND=$(tr -d '\r' <"$MANIFEST" |
    awk '/^finish-args:/ {on = 1; next} /^[^ #]/ {on = 0} on && !/^ *(#|$)/ {sub(/^ *- */, ""); print}' | LC_ALL=C sort)
  compare "the manifest" "$MANIFEST_ARGS" "$FOUND"
  exit
fi

FOUND=$(flatpak info --show-metadata "$APP" | python3 -c '
import configparser, sys
metadata = configparser.RawConfigParser(strict=False)
metadata.optionxform = str
metadata.read_file(sys.stdin)
for section in metadata.sections():
    if section in ("Application", "Build") or section.startswith("Extension "):
        continue
    for key, value in sorted(metadata.items(section)):
        print(f"{section}: {key}=" + ";".join(sorted(part for part in value.split(";") if part)))')
compare "the installed app" "$INSTALLED" "$FOUND"

flatpak run --command=sh "$APP" -c '
  test -e /usr/lib/x86_64-linux-gnu/gstreamer-1.0/libgstpipewire.so &&
  grep -q no_capture/libgstpipewire.so /app/bin/anycubic-slicer-wrapper' ||
  { echo "the wrapper no longer hides GStreamer's PipeWire plugin: the cloud pages would ask for the webcam" >&2; exit 1; }
echo "camera plugin: hidden"
