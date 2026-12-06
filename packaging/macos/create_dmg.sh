#!/usr/bin/env bash
# Create a drag-and-drop DMG for the macOS Flutter release app.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
VERSION="${1:-}"
OUTPUT_NAME="${2:-XiaomiRouterFirewall-macos-arm64.dmg}"

if [[ -z "$VERSION" ]]; then
  VERSION="$(grep -E '^version:' "$ROOT_DIR/pubspec.yaml" | head -n1 | sed -E 's/^version:[[:space:]]*//; s/\+.*//')"
fi

RELEASE_DIR="$ROOT_DIR/build/macos/Build/Products/Release"
APP_PATH="$RELEASE_DIR/Xiaomi Firewall Manager.app"
if [[ ! -d "$APP_PATH" ]]; then
  APP_PATH="$(find "$RELEASE_DIR" -maxdepth 1 -name '*.app' | head -n 1 || true)"
fi
if [[ -z "$APP_PATH" || ! -d "$APP_PATH" ]]; then
  echo "macOS .app not found under $RELEASE_DIR" >&2
  ls -la "$RELEASE_DIR" || true
  exit 1
fi

DIST_DIR="$ROOT_DIR/dist"
STAGE_DIR="$DIST_DIR/dmg-stage"
VOL_NAME="Xiaomi Firewall Manager"
DMG_PATH="$DIST_DIR/$OUTPUT_NAME"

rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR" "$DIST_DIR"

APP_BASENAME="$(basename "$APP_PATH")"
ditto "$APP_PATH" "$STAGE_DIR/$APP_BASENAME"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/README.txt" <<EOF
Xiaomi Firewall Manager ${VERSION}

Drag "${APP_BASENAME}" into Applications to install.

If macOS blocks opening an unsigned build:
  Right-click the app → Open → Open
EOF

rm -f "$DMG_PATH"
hdiutil create \
  -volname "$VOL_NAME" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

rm -rf "$STAGE_DIR"
ls -lh "$DMG_PATH"
echo "Created: $DMG_PATH"
