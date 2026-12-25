#!/bin/zsh
# Builds build/Otho.zip for a GitHub release: Apple silicon and Intel, ad-hoc signed.
# A development certificate would put its owner's email in every download, so releases don't use one.
set -e
cd "$(dirname "$0")"
# Build paths carry the username of whoever builds, so they are left out of the download.
swift build -c release --arch arm64 --arch x86_64 -Xswiftc -file-prefix-map -Xswiftc "$PWD=."
STAGE=$(mktemp -d)
APP=$STAGE/Otho.app
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources build
cp "$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Otho" $APP/Contents/MacOS/
strip -S -x $APP/Contents/MacOS/Otho
cp Info.plist $APP/Contents/
cp art/logo/Otho.icns $APP/Contents/Resources/
./shader.sh $APP/Contents/Resources
codesign --force --options runtime --sign - $APP
codesign --verify --strict $APP
ditto -c -k --keepParent $APP build/Otho.zip
rm -rf "$STAGE"
