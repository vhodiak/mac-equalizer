#!/usr/bin/env bash
# Builds Equalizer.app from the Swift package and signs it ad hoc.
# Usage: scripts/build-app.sh [debug|release]   (default: release)
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Equalizer.app"

cd "$ROOT"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MacEqualizer" "$APP/Contents/MacOS/MacEqualizer"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

# App icon: rendered from scripts/make-icon.swift, cached until the script changes.
ICNS="$ROOT/build/AppIcon.icns"
if [[ ! -f "$ICNS" || "$ROOT/scripts/make-icon.swift" -nt "$ICNS" ]]; then
    ICONSET="$ROOT/build/AppIcon.iconset"
    rm -rf "$ICONSET"
    swift "$ROOT/scripts/make-icon.swift" "$ICONSET" >/dev/null
    iconutil -c icns "$ICONSET" -o "$ICNS"
fi
cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signature ("-") is enough to run locally. Set SIGN_IDENTITY to a
# "Developer ID Application: …" identity for distribution (hardened runtime is
# required for notarization). The system audio permission is tied to the
# signature, so switching identities asks for permission once more.
IDENTITY="${SIGN_IDENTITY:--}"
OPTIONS=()
[[ "$IDENTITY" != "-" ]] && OPTIONS=(--options runtime --timestamp)
codesign --force --sign "$IDENTITY" ${OPTIONS[@]+"${OPTIONS[@]}"} \
    --entitlements "$ROOT/Resources/MacEqualizer.entitlements" "$APP"

echo "Built $APP"
echo "Run with: open \"$APP\""
