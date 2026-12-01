#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR_DIR="$ROOT/Vendor/PDFium"
VERSION="${1:-latest}"

if [ -f "$VENDOR_DIR/lib/libpdfium.dylib" ] && [ -f "$VENDOR_DIR/include/fpdfview.h" ]; then
    echo "PDFium already present at $VENDOR_DIR"
    exit 0
fi

mkdir -p "$VENDOR_DIR"
TMP_TGZ="$(mktemp -t pdfium-mac-arm64).tgz"
trap 'rm -f "$TMP_TGZ"' EXIT

if [ "$VERSION" = "latest" ]; then
    URL="https://github.com/bblanchon/pdfium-binaries/releases/latest/download/pdfium-mac-arm64.tgz"
else
    URL="https://github.com/bblanchon/pdfium-binaries/releases/download/$VERSION/pdfium-mac-arm64.tgz"
fi

echo "==> Downloading PDFium (mac-arm64) from $URL..."
curl -fL "$URL" -o "$TMP_TGZ"

echo "==> Extracting to $VENDOR_DIR..."
tar -xzf "$TMP_TGZ" -C "$VENDOR_DIR"

# Ensure dylib has an rpath-friendly install name
install_name_tool -id "@rpath/libpdfium.dylib" "$VENDOR_DIR/lib/libpdfium.dylib" 2>/dev/null || true

echo "==> PDFium ready at $VENDOR_DIR"
