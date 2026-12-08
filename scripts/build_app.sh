#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_NAME="MacAutoClicker"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ZIP_PATH="$DIST_DIR/MacAutoClicker-Prototype-macOS.zip"
ICON_PATH="$ROOT_DIR/Assets/AppIcon.icns"

# Optional: set SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" for official Apple notarization
SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"

MODULE_CACHE_DIR="/tmp/macautoclicker-module-cache"
mkdir -p "$MODULE_CACHE_DIR"
export CLANG_MODULE_CACHE_PATH="$MODULE_CACHE_DIR"
export TMPDIR="/tmp"

echo "Building optimized $APP_NAME (v0.3.1)..."
rm -rf "$APP_BUNDLE" "$ZIP_PATH" "$DIST_DIR/SHA256SUMS.txt"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

SWIFT_FLAGS=(
  -O
  -whole-module-optimization
  -parse-as-library
  -module-cache-path "$MODULE_CACHE_DIR"
  -framework SwiftUI
  -framework AppKit
  -framework CoreGraphics
  -framework ApplicationServices
  -framework Carbon
)

ARM_BIN="/tmp/${APP_NAME}_arm64"
X86_BIN="/tmp/${APP_NAME}_x86_64"
rm -f "$ARM_BIN" "$X86_BIN"

echo "  -> Compiling arm64 (Apple Silicon)..."
swiftc "${SWIFT_FLAGS[@]}" -target arm64-apple-macosx13.0 "$ROOT_DIR"/Sources/MacAutoClicker/*.swift -o "$ARM_BIN"

if swiftc "${SWIFT_FLAGS[@]}" -target x86_64-apple-macosx13.0 "$ROOT_DIR"/Sources/MacAutoClicker/*.swift -o "$X86_BIN" 2>/dev/null; then
  echo "  -> Compiled x86_64 (Intel) — creating Universal Binary..."
  lipo -create "$ARM_BIN" "$X86_BIN" -output "$MACOS_DIR/$APP_NAME"
else
  echo "  -> x86_64 SDK unavailable — packaging arm64 binary."
  cp "$ARM_BIN" "$MACOS_DIR/$APP_NAME"
fi
rm -f "$ARM_BIN" "$X86_BIN"

# Strip local debug symbols for a leaner, faster-loading binary
strip -x "$MACOS_DIR/$APP_NAME"

# Embed custom macOS squircle AppIcon
if [[ -f "$ICON_PATH" ]]; then
  cp "$ICON_PATH" "$RESOURCES_DIR/AppIcon.icns"
  echo "  -> Embedded AppIcon.icns"
fi

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>MacAutoClicker</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.prototype.macautoclicker</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MacAutoClicker</string>
    <key>CFBundleDisplayName</key>
    <string>MacAutoClicker</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.3.1</string>
    <key>CFBundleVersion</key>
    <string>4</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSAccessibilityUsageDescription</key>
    <string>MacAutoClicker uses macOS Accessibility to synthesize mouse clicks and record your click sequence.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

# Sign the bundle (Hardened Runtime when using a Developer ID certificate)
if [[ "$SIGNING_IDENTITY" == "-" ]]; then
  codesign --force --deep --sign - "$APP_BUNDLE"
else
  codesign --force --deep --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$APP_BUNDLE"
fi

codesign --verify --deep --strict "$APP_BUNDLE"

# Create distributable zip preserving bundle structure
(cd "$DIST_DIR" && ditto -c -k --sequesterRsrc --keepParent "$APP_NAME.app" "$(basename "$ZIP_PATH")")

# Write SHA-256 integrity checksum
(cd "$DIST_DIR" && shasum -a 256 "$(basename "$ZIP_PATH")" > SHA256SUMS.txt)

echo "Built app bundle: $APP_BUNDLE"
echo "Packaged zip:     $ZIP_PATH"
cat "$DIST_DIR/SHA256SUMS.txt"
