#!/bin/zsh
# Builds build/LegionRGB.app with the Command Line Tools (no Xcode needed).
#   ./build.sh           build only
#   ./build.sh install   also copy it to /Applications, link ~/.local/bin/legionrgb and relaunch it
#   ./build.sh release   also make the downloads in dist/: LegionRGB-<version>.zip (the app) and
#                        LegionRGBUSBFix-<version>.zip (the kext, its config entry and a README)
set -euo pipefail
cd "${0:A:h}"

APP=build/LegionRGB.app
SDK=$(xcrun --show-sdk-path)
TARGET=x86_64-apple-macos14.0

mkdir -p build
if [[ ! -f build/AppIcon.icns || tools/make-icon.swift -nt build/AppIcon.icns ]]; then
  swiftc -O -sdk "$SDK" -target $TARGET -o build/make-icon tools/make-icon.swift
  rm -rf build/AppIcon.iconset && mkdir build/AppIcon.iconset
  build/make-icon build/icon-1024.png
  for size in 16 32 128 256 512; do
    sips -z $size $size build/icon-1024.png --out build/AppIcon.iconset/icon_${size}x${size}.png >/dev/null
    sips -z $((size * 2)) $((size * 2)) build/icon-1024.png --out build/AppIcon.iconset/icon_${size}x${size}@2x.png >/dev/null
  done
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
clang -O2 -Wall -isysroot "$SDK" -target $TARGET -c Sources/USBControl.c -o build/USBControl.o
swiftc -swift-version 5 -O -sdk "$SDK" -target $TARGET -import-objc-header Sources/USBControl.h \
  -o "$APP/Contents/MacOS/LegionRGB" Sources/*.swift build/USBControl.o
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ ${1:-} == install ]]; then
  osascript -e 'tell application id "local.LegionRGB" to quit' 2>/dev/null || true
  sleep 1
  ditto "$APP" /Applications/LegionRGB.app.new
  rm -rf /Applications/LegionRGB.app
  mv /Applications/LegionRGB.app.new /Applications/LegionRGB.app
  mkdir -p ~/.local/bin
  ln -sf /Applications/LegionRGB.app/Contents/MacOS/LegionRGB ~/.local/bin/legionrgb
  open /Applications/LegionRGB.app
  echo "Installed /Applications/LegionRGB.app and ~/.local/bin/legionrgb"
fi

if [[ ${1:-} == release ]]; then
  VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
  KEXT_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Kext/LegionRGBUSBFix.kext/Contents/Info.plist)
  rm -rf dist && mkdir -p dist/kext
  ditto -c -k --norsrc --noextattr --noacl --keepParent "$APP" "dist/LegionRGB-$VERSION.zip"
  ditto --norsrc --noextattr --noacl Kext/LegionRGBUSBFix.kext dist/kext/LegionRGBUSBFix.kext
  cp Kext/config-snippet.plist Kext/README.txt dist/kext/
  ditto -c -k --norsrc --noextattr --noacl dist/kext "dist/LegionRGBUSBFix-$KEXT_VERSION.zip"
  rm -rf dist/kext
  (cd dist && shasum -a 256 *.zip > SHA256SUMS.txt)
  echo "Release files:" && ls -1 dist
fi
