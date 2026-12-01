#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

APP_NAME="MaskNinja"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"

if [ "$(uname -m)" != "arm64" ]; then
    echo "MaskNinja requires Apple Silicon (arm64)."
    exit 1
fi

"$ROOT/Scripts/fetch_pdfium.sh"

if [ ! -f "$ROOT/Resources/AppIcon.icns" ]; then
    echo "==> Generating AppIcon.icns..."
    TMP_ICONSET="$(mktemp -d)/AppIcon.iconset"
    swift "$ROOT/Scripts/make_appicon.swift" "$TMP_ICONSET"
    iconutil -c icns "$TMP_ICONSET" -o "$ROOT/Resources/AppIcon.icns"
    rm -rf "$(dirname "$TMP_ICONSET")"
fi

echo "==> Building ($APP_NAME, release)..."
swift build -c release
BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"

echo "==> Assembling $APP_NAME.app..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
touch "$DIST/.metadata_never_index"
cp "$BIN_PATH" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Vendor/PDFium/lib/libpdfium.dylib" "$APP/Contents/Frameworks/libpdfium.dylib"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/THIRD_PARTY_LICENSES.md" "$APP/Contents/Resources/THIRD_PARTY_LICENSES.md"

install_name_tool -id "@rpath/libpdfium.dylib" "$APP/Contents/Frameworks/libpdfium.dylib"

echo "==> Code signing (ad-hoc)..."
codesign --force --sign - "$APP/Contents/Frameworks/libpdfium.dylib"
codesign --force --sign - "$APP"

echo "==> Verifying signature..."
codesign --verify --strict "$APP" && echo "    signature OK"

# Prevent local build artifact from appearing as a duplicate in Launchpad / App Launcher.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" >/dev/null 2>&1 || true

echo ""
echo "Built $APP"
