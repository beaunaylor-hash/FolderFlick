#!/bin/bash
set -eu
cd "$(dirname "$0")"
if [ -z "${DEVELOPER_DIR:-}" ] && [ -x /Library/Developer/CommandLineTools/usr/bin/swiftc ]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
mkdir -p .build
xcrun swiftc -swift-version 5 Sources/Filing.swift Sources/FolderExamples.swift Sources/Palette.swift Tests/main.swift -o .build/checks
.build/checks
if [ "${1:-}" = "--finder" ]; then
    xcrun swiftc -swift-version 5 Sources/{Filing,FolderExamples,Palette,Gesture,FinderHit}.swift Tests/Finder/main.swift -o .build/finder-check
    .build/finder-check
fi
