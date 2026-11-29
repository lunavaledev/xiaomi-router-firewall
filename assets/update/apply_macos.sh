#!/bin/bash
set -euo pipefail
DMG="$1"
DEST="$2"
sleep 1
MNT="$(mktemp -d /tmp/xrf-upd.XXXXXX)"
cleanup() { hdiutil detach "$MNT" -quiet >/dev/null 2>&1 || true; rm -rf "$MNT"; }
trap cleanup EXIT
if ! hdiutil attach -nobrowse -quiet -mountpoint "$MNT" "$DMG"; then
  open "$DMG"
  exit 0
fi
APP="$(find "$MNT" -maxdepth 2 -name '*.app' -type d | head -n 1 || true)"
if [[ -z "$APP" ]]; then
  open "$DMG"
  exit 0
fi
rm -rf "$DEST"
ditto "$APP" "$DEST"
trap - EXIT
cleanup
open "$DEST"
