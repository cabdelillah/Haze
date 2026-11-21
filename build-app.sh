#!/bin/zsh
# Builds Haze.app (universal, ad-hoc signed) next to this script.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Haze"

APP=Haze.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Haze"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.haze</string>
  <key>CFBundleName</key><string>Haze</string>
  <key>CFBundleDisplayName</key><string>Haze</string>
  <key>CFBundleExecutable</key><string>Haze</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $(pwd)/$APP"

# ./build-app.sh --install  copies Haze into /Applications and relaunches it from there.
# "Open at Login" remembers the app's path, so it should point at a permanent copy.
if [[ "${1:-}" == "--install" ]]; then
  pkill -x Haze || true
  rm -rf /Applications/Haze.app
  cp -R "$APP" /Applications/Haze.app
  open /Applications/Haze.app
  echo "Installed /Applications/Haze.app"
fi
