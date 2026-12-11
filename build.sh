#!/bin/bash
set -eu
cd "$(dirname "$0")"
if [ -z "${DEVELOPER_DIR:-}" ] && [ -x /Library/Developer/CommandLineTools/usr/bin/swiftc ]; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi
# Sign outside cloud-synced workspaces, which can add FinderInfo during compilation.
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
bundle="$stage/FolderFlick.app"
mkdir -p "$bundle/Contents/MacOS"
cp Info.plist "$bundle/Contents/Info.plist"
binary="$bundle/Contents/MacOS/FolderFlick"
compile() {
    xcrun swiftc -swift-version 5 -O -target "$1-apple-macosx13.0" Sources/*.swift -o "$2"
}
if [ "${FOLDERFLICK_UNIVERSAL:-0}" = "1" ]; then
    compile arm64 "$stage/arm64"
    compile x86_64 "$stage/x86_64"
    xcrun lipo -create "$stage/arm64" "$stage/x86_64" -output "$binary"
else
    compile "$(uname -m)" "$binary"
fi
codesign --force --sign "${FOLDERFLICK_SIGN_IDENTITY:--}" "$bundle"
codesign --verify --strict "$bundle"
mkdir -p .build
ditto -c -k --norsrc --keepParent "$bundle" .build/FolderFlick.zip
echo "Built .build/FolderFlick.zip"
if [ "$#" -eq 1 ]; then
    mkdir -p "$1"
    ditto --norsrc "$bundle" "$1/FolderFlick.app"
    codesign --verify --strict "$1/FolderFlick.app"
    echo "App ready in $1"
fi
