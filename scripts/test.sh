#!/bin/bash
# Runs the unit tests (Swift Testing).
#
# With full Xcode selected, plain `swift test` works. With only the Command Line
# Tools installed, SwiftPM passes the CLT frameworks directory as -I instead of
# -F, so `import Testing` fails (and XCTest is not shipped at all). Pass the
# framework search path and rpaths explicitly in that case.
set -euo pipefail
cd "$(dirname "$0")/.."

DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
CLT_FRAMEWORKS="$DEV_DIR/Library/Developer/Frameworks"

if [[ "$DEV_DIR" == *CommandLineTools* && -d "$CLT_FRAMEWORKS/Testing.framework" ]]; then
    exec swift test \
        -Xswiftc -F -Xswiftc "$CLT_FRAMEWORKS" \
        -Xlinker -rpath -Xlinker "$CLT_FRAMEWORKS" \
        -Xlinker -rpath -Xlinker "$DEV_DIR/Library/Developer/usr/lib" \
        "$@"
else
    exec swift test "$@"
fi
