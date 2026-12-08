#!/usr/bin/env bash
set -euo pipefail

# Official Apple Developer ID Signing & Notarization Script
# Prerequisites:
#   1. Paid Apple Developer Program account ($99/year)
#   2. "Developer ID Application" certificate installed in Keychain
#   3. Keychain notarytool profile created once:
#      xcrun notarytool store-credentials "AC_NOTARY" \
#        --apple-id "you@example.com" --team-id "YOURTEAMID" --password "app-specific-password"
#
# Usage:
#   SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#   NOTARY_PROFILE="AC_NOTARY" \
#   ./scripts/notarize.sh

if [[ -z "${SIGNING_IDENTITY:-}" || -z "${NOTARY_PROFILE:-}" ]]; then
  echo "Set SIGNING_IDENTITY and NOTARY_PROFILE before running this script."
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT_DIR/scripts/build_app.sh"

APP_BUNDLE="$ROOT_DIR/dist/MacAutoClicker.app"
ZIP_PATH="$ROOT_DIR/dist/MacAutoClicker-Prototype-macOS.zip"

echo "Submitting to Apple Notary Service..."
xcrun notarytool submit "$ZIP_PATH" --keychain-profile "$NOTARY_PROFILE" --wait

echo "Stapling notarization ticket to $APP_BUNDLE..."
xcrun stapler staple "$APP_BUNDLE"
xcrun stapler validate "$APP_BUNDLE"

# Re-zip the stapled app
rm -f "$ZIP_PATH"
(cd "$ROOT_DIR/dist" && ditto -c -k --sequesterRsrc --keepParent "MacAutoClicker.app" "$(basename "$ZIP_PATH")")
(cd "$ROOT_DIR/dist" && shasum -a 256 "$(basename "$ZIP_PATH")" > SHA256SUMS.txt)

echo "Done! App is Developer ID signed, Apple-notarized, and stapled."
