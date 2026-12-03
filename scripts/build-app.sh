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

# Ad-hoc signature is enough to run locally. The system audio permission is
# tied to the signature, so re-signing with a real Developer ID later will
# ask for permission once more.
codesign --force --sign - --entitlements "$ROOT/Resources/MacEqualizer.entitlements" "$APP"

echo "Built $APP"
echo "Run with: open \"$APP\""
