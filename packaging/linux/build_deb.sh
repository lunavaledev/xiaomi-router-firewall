#!/usr/bin/env bash
# Build an amd64 .deb from the Flutter Linux release bundle.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
VERSION="${1:-}"
OUTPUT_NAME="${2:-}"

if [[ -z "$VERSION" ]]; then
  VERSION="$(grep -E '^version:' "$ROOT_DIR/pubspec.yaml" | head -n1 | sed -E 's/^version:[[:space:]]*//; s/\+.*//')"
fi
if [[ -z "$OUTPUT_NAME" ]]; then
  OUTPUT_NAME="XiaomiRouterFirewall_${VERSION}_amd64.deb"
fi

BUNDLE_DIR="$ROOT_DIR/build/linux/x64/release/bundle"
if [[ ! -x "$BUNDLE_DIR/xiaomi_router_firewall" ]]; then
  echo "Linux release bundle not found: $BUNDLE_DIR" >&2
  ls -la "$BUNDLE_DIR" || true
  exit 1
fi

PKG_NAME="xiaomi-router-firewall"
DIST_DIR="$ROOT_DIR/dist"
STAGE_ROOT="$DIST_DIR/deb-root"
STAGE="$STAGE_ROOT/$PKG_NAME"
OPT_DIR="$STAGE/opt/$PKG_NAME"

rm -rf "$STAGE_ROOT"
mkdir -p \
  "$STAGE/DEBIAN" \
  "$OPT_DIR" \
  "$STAGE/usr/share/applications" \
  "$STAGE/usr/share/icons/hicolor/256x256/apps" \
  "$STAGE/usr/bin" \
  "$DIST_DIR"

cp -a "$BUNDLE_DIR"/. "$OPT_DIR/"
chmod 755 "$OPT_DIR/xiaomi_router_firewall"

cat > "$STAGE/usr/bin/$PKG_NAME" <<EOF
#!/bin/sh
exec /opt/$PKG_NAME/xiaomi_router_firewall "\$@"
EOF
chmod 755 "$STAGE/usr/bin/$PKG_NAME"

ICON_SRC="$ROOT_DIR/macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_256.png"
if [[ -f "$ICON_SRC" ]]; then
  cp "$ICON_SRC" "$STAGE/usr/share/icons/hicolor/256x256/apps/$PKG_NAME.png"
fi

cat > "$STAGE/usr/share/applications/$PKG_NAME.desktop" <<EOF
[Desktop Entry]
Type=Application
Version=1.0
Name=Xiaomi Firewall Manager
Name[zh_CN]=Xiaomi Firewall Manager
Comment=Manage Xiaomi/OpenWrt router firewall rules
Comment[zh_CN]=管理小米/OpenWrt 路由器防火墙规则
Exec=$PKG_NAME
Icon=$PKG_NAME
Terminal=false
Categories=Network;System;Utility;
StartupNotify=true
EOF

INSTALLED_SIZE="$(du -sk "$STAGE" | awk '{print $1}')"

cat > "$STAGE/DEBIAN/control" <<EOF
Package: $PKG_NAME
Version: $VERSION
Section: net
Priority: optional
Architecture: amd64
Maintainer: com.luna <hi.luna2026@outlook.com>
Installed-Size: $INSTALLED_SIZE
Depends: libgtk-3-0, libblkid1, liblzma5
Homepage: https://github.com/lunavaledev/xiaomi-router-firewall
Description: Xiaomi / OpenWrt router firewall manager
 Desktop client for inspecting and managing firewall block rules
 on Xiaomi OpenWrt routers over SSH.
EOF

DEB_PATH="$DIST_DIR/$OUTPUT_NAME"
rm -f "$DEB_PATH"
dpkg-deb --root-owner-group --build "$STAGE" "$DEB_PATH"
rm -rf "$STAGE_ROOT"
ls -lh "$DEB_PATH"
echo "Created: $DEB_PATH"
