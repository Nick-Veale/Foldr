#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/swift-module-cache"
swift build -c release --disable-sandbox --cache-path .build/cache --config-path .build/config --security-path .build/security
mkdir -p "$PWD/build"
PACKAGE_STAGE="$(mktemp -d "$PWD/build/.package.XXXXXX")"
trap 'rm -rf "$PACKAGE_STAGE"' EXIT
APP="$PACKAGE_STAGE/Foldr.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Foldr "$APP/Contents/MacOS/Foldr"
# SwiftTerm supports the standard signed-app resource location.
cp -R .build/release/SwiftTerm_SwiftTerm.bundle "$APP/Contents/Resources/SwiftTerm_SwiftTerm.bundle"
cp .build/checkouts/SwiftTerm/LICENSE "$APP/Contents/Resources/SwiftTerm-LICENSE.txt"
cp LICENSE "$APP/Contents/Resources/Foldr-LICENSE.txt"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP"
ICONSET="$PWD/build/Foldr.iconset"
mkdir -p "$ICONSET"
"$APP/Contents/MacOS/Foldr" --icon-output "$PWD/build/icon.png"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$PWD/build/icon.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$PWD/build/icon.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Foldr.icns"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
if [ -d "$PWD/build/Foldr.app" ]; then
    mv "$PWD/build/Foldr.app" "$PACKAGE_STAGE/previous.app"
fi
if ! mv "$APP" "$PWD/build/Foldr.app"; then
    if [ -d "$PACKAGE_STAGE/previous.app" ]; then mv "$PACKAGE_STAGE/previous.app" "$PWD/build/Foldr.app"; fi
    exit 1
fi
printf 'Built %s\n' "$PWD/build/Foldr.app"
