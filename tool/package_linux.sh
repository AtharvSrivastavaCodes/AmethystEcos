#!/usr/bin/env bash
# Builds the Linux release packages from the Flutter release bundle.
#
# Usage:
#   tool/package_linux.sh          # build RPM and DEB
#   tool/package_linux.sh rpm      # build RPM only (needs rpmbuild)
#   tool/package_linux.sh deb      # build DEB only (needs dpkg-deb)
#
# Run `flutter build linux --release` first. Output goes to dist/<version>/linux/.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

VERSION="$(sed -n 's/^version:[[:space:]]*\([0-9][^+]*\).*/\1/p' pubspec.yaml | head -1)"
if [[ -z "$VERSION" ]]; then
  echo "Could not read version from pubspec.yaml" >&2
  exit 1
fi

BUNDLE="$ROOT/build/linux/x64/release/bundle"
if [[ ! -x "$BUNDLE/amethystecos" ]]; then
  echo "Missing $BUNDLE/amethystecos. Run: flutter build linux --release" >&2
  exit 1
fi

OUT="$ROOT/dist/$VERSION/linux"
mkdir -p "$OUT"

TARGET="${1:-all}"

build_rpm() {
  command -v rpmbuild >/dev/null 2>&1 || {
    echo "rpmbuild is required for the RPM package." >&2
    return 1
  }
  local top
  top="$(mktemp -d)"
  trap 'rm -rf "$top"' RETURN
  mkdir -p "$top/BUILD" "$top/RPMS" "$top/SOURCES" "$top/SPECS" "$top/SRPMS"

  rpmbuild -bb \
    --define "_topdir $top" \
    --define "bundle_dir $BUNDLE" \
    --define "desktop_file $ROOT/packaging/linux/amethystecos.desktop" \
    --define "icon_file $ROOT/packaging/linux/amethystecos.png" \
    --define "service_file $ROOT/packaging/linux/amethystecos.xml" \
    "$ROOT/packaging/linux/AmethystEcos.spec" >/dev/null

  local built
  built="$(find "$top/RPMS" -name '*.rpm' | head -1)"
  if [[ -z "$built" ]]; then
    echo "rpmbuild did not produce an RPM." >&2
    return 1
  fi
  cp "$built" "$OUT/AmethystEcos-$VERSION-1.fc45.x86_64.rpm"
  echo "RPM: $OUT/AmethystEcos-$VERSION-1.fc45.x86_64.rpm"
}

build_deb() {
  command -v dpkg-deb >/dev/null 2>&1 || {
    echo "dpkg-deb is required for the DEB package." >&2
    return 1
  }
  local stage
  stage="$(mktemp -d)"
  trap 'rm -rf "$stage"' RETURN

  install -d "$stage/opt/amethystecos"
  cp -a "$BUNDLE/." "$stage/opt/amethystecos/"
  install -d "$stage/usr/bin"
  ln -s ../opt/amethystecos/amethystecos "$stage/usr/bin/amethystecos"
  install -d "$stage/usr/share/applications"
  install -m 0644 "$ROOT/packaging/linux/amethystecos.desktop" \
    "$stage/usr/share/applications/amethystecos.desktop"
  install -d "$stage/usr/share/icons/hicolor/512x512/apps"
  install -m 0644 "$ROOT/packaging/linux/amethystecos.png" \
    "$stage/usr/share/icons/hicolor/512x512/apps/amethystecos.png"
  install -d "$stage/usr/lib/firewalld/services"
  install -m 0644 "$ROOT/packaging/linux/amethystecos.xml" \
    "$stage/usr/lib/firewalld/services/amethystecos.xml"
  install -d "$stage/DEBIAN"

  local size_kb
  size_kb="$(du -sk "$stage" | cut -f1)"

  cat > "$stage/DEBIAN/control" <<EOF
Package: amethystecos
Version: $VERSION
Section: net
Priority: optional
Architecture: amd64
Maintainer: Amethyst Ecos <hello@amethystecos.local>
Installed-Size: $size_kb
Depends: libgtk-3-0, libsecret-1-0, libglib2.0-0, libc6 (>= 2.34), libstdc++6
Recommends: network-manager, gnome-keyring
Description: Local-first device ecosystem for your Wi-Fi network
 Amethyst Ecos lets devices on the same local network discover each other,
 form independent ecosystems and chat in a private Amethyst Table per
 ecosystem. It needs no account, no cloud service and no internet
 connection. Device identities are Ed25519 keys; the private seed is kept
 in the desktop Secret Service keyring when available, or in an encrypted
 per-user local store otherwise.
EOF
  chmod 0644 "$stage/DEBIAN/control"

  cat > "$stage/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q /usr/share/icons/hicolor || true
fi
exit 0
EOF
  cat > "$stage/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q /usr/share/icons/hicolor || true
fi
exit 0
EOF
  chmod 0755 "$stage/DEBIAN/postinst" "$stage/DEBIAN/postrm"

  # --root-owner-group avoids needing fakeroot.
  dpkg-deb --root-owner-group --build "$stage" \
    "$OUT/AmethystEcos-$VERSION-amd64.deb" >/dev/null
  echo "DEB: $OUT/AmethystEcos-$VERSION-amd64.deb"
}

case "$TARGET" in
  rpm) build_rpm ;;
  deb) build_deb ;;
  all)
    build_rpm
    build_deb
    ;;
  *)
    echo "Usage: $0 [all|rpm|deb]" >&2
    exit 2
    ;;
esac
