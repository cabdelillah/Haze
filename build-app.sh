#!/bin/zsh
# Builds Haze.app (universal, ad-hoc signed) next to this script.
#
#   ./build-app.sh            build Haze.app
#   ./build-app.sh --install  build, copy into /Applications and relaunch from there
#                             ("Open at Login" remembers the app's path, so use a permanent copy)
#   ./build-app.sh --dmg      build, then package dist/Haze-<version>.dmg
set -euo pipefail
cd "$(dirname "$0")"

VERSION="0.1.0"
BUILD_NUMBER="1"

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Haze"

APP=Haze.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Haze"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # regenerate with: swift Scripts/make-icon.swift

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.haze</string>
  <key>CFBundleName</key><string>Haze</string>
  <key>CFBundleDisplayName</key><string>Haze</string>
  <key>CFBundleExecutable</key><string>Haze</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $(pwd)/$APP ($VERSION)"

case "${1:-}" in
  --install)
    pkill -x Haze || true
    rm -rf /Applications/Haze.app
    cp -R "$APP" /Applications/Haze.app
    open /Applications/Haze.app
    echo "Installed /Applications/Haze.app"
    ;;
  --dmg)
    DMG="dist/Haze-${VERSION}.dmg"
    STAGING="$(mktemp -d)"
    trap 'rm -rf "$STAGING"' EXIT
    cp -R "$APP" "$STAGING/Haze.app"
    ln -s /Applications "$STAGING/Applications"   # drag-to-install target
    mkdir -p dist
    rm -f "$DMG"
    hdiutil create -volname "Haze ${VERSION}" -srcfolder "$STAGING" \
      -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
    echo "Packaged $(pwd)/$DMG"
    ;;
esac
