#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
: "${SIGN_IDENTITY:?Set SIGN_IDENTITY to a Developer ID Application identity}"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
root=$(mktemp -d .build-release.XXXXXX)
trap 'rm -rf "$root"' EXIT
stage="$root/volume"
app="$stage/Memory Pressure.app"
mkdir -p "$app/Contents/MacOS" .build
for arch in arm64 x86_64; do
    swiftc -module-cache-path .build/module-cache -target "$arch-apple-macos13.0" \
        -O Sources/*.swift -o "$root/$arch"
done
lipo -create "$root/arm64" "$root/x86_64" -output "$app/Contents/MacOS/MemoryPressure"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$app"
codesign --verify --strict "$app"
ln -s /Applications "$stage/Applications"
dmg=".build/Memory-Pressure-$version.dmg"
hdiutil create -quiet -ov -format UDZO -volname "Memory Pressure" -srcfolder "$stage" "$dmg"
codesign --timestamp --sign "$SIGN_IDENTITY" "$dmg"
codesign --verify --strict "$dmg"
echo "$dmg"
