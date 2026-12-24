#!/bin/zsh
# Builds build/Tonal.zip for a GitHub release: Apple silicon and Intel, ad-hoc signed.
# A development certificate would put its owner's email in every download, so releases don't use one.
set -e
cd "$(dirname "$0")"
# Build paths carry the username of whoever builds, so they are left out of the download.
swift build -c release --arch arm64 --arch x86_64 -Xswiftc -file-prefix-map -Xswiftc "$PWD=."
STAGE=$(mktemp -d)
APP=$STAGE/Tonal.app
mkdir -p $APP/Contents/MacOS build
cp "$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Tonal" $APP/Contents/MacOS/
strip -S -x $APP/Contents/MacOS/Tonal
cp Info.plist $APP/Contents/
codesign --force --options runtime --sign - $APP
codesign --verify --strict $APP
ditto -c -k --keepParent $APP build/Tonal.zip
rm -rf "$STAGE"
