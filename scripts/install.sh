#!/usr/bin/env bash
# Installs or updates Equalizer from source: pulls the latest main, builds a
# release, replaces /Applications/Equalizer.app and relaunches it.
# Usage: scripts/install.sh [--no-pull]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if [[ "${1:-}" != "--no-pull" ]]; then
    if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
        echo "Local changes found; commit or stash them, or run with --no-pull." >&2
        exit 1
    fi
    git checkout main
    git pull --ff-only
fi

scripts/build-app.sh release

TARGET="/Applications/Equalizer.app"
osascript -e 'quit app id "com.macequalizer.app"' 2>/dev/null || true
sleep 1
rm -rf "$TARGET"
cp -R "$ROOT/build/Equalizer.app" "$TARGET"
open "$TARGET"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$TARGET/Contents/Info.plist")"
echo "Equalizer $VERSION installed in /Applications and running."
