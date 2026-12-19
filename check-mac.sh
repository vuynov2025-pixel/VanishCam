#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out="$(mktemp -d "${TMPDIR:-/tmp}/VanishCam.XXXXXX")"
echo "Build directory $out"
xcrun swiftc VanishCam/Timeline.swift VanishCam/Gestures.swift Tests/main.swift -o "$out/check"
"$out/check"
xcodebuild -project VanishCam.xcodeproj -scheme VanishCam -configuration Debug \
    -destination 'generic/platform=iOS' -derivedDataPath "$out/DerivedData" \
    CODE_SIGNING_ALLOWED=NO build
