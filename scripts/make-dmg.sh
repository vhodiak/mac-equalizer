#!/usr/bin/env bash
# Builds Equalizer.app and packs it into build/Equalizer-<version>.dmg
# with a shortcut to /Applications for drag-and-drop install.
#
# Optional, for public distribution:
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)"  sign app and DMG
#   NOTARY_PROFILE="profile-name"   notarize + staple (create the profile once with
#                                   `xcrun notarytool store-credentials`)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

scripts/build-app.sh release

APP="$ROOT/build/Equalizer.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="$ROOT/build/Equalizer-$VERSION.dmg"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT

cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
rm -f "$DMG"
hdiutil create -volname "Equalizer $VERSION" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"
fi
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
fi

echo "Built $DMG"
