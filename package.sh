#!/bin/zsh
# Builds build/Otho.zip for a GitHub release: Apple silicon and Intel, ad-hoc signed.
# A development certificate would put its owner's email in every download, so releases don't use one.
set -e
cd "$(dirname "$0")"
# Build paths carry the username of whoever builds, so they are left out of the download.
swift build -c release --arch arm64 --arch x86_64 -Xswiftc -file-prefix-map -Xswiftc "$PWD=."
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
APP=$STAGE/Otho.app
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources build
cp "$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Otho" $APP/Contents/MacOS/
strip -S -x $APP/Contents/MacOS/Otho
cp Info.plist $APP/Contents/
cp art/logo/Otho.icns $APP/Contents/Resources/
./shader.sh $APP/Contents/Resources
./driver.sh $APP/Contents/Resources -
codesign --force --options runtime --entitlements Otho.entitlements --sign - $APP
codesign --verify --strict $APP
# Nothing in the download may name whoever built it, and both chips and the shader have to be there.
if grep -rqaE "/Users/|$(id -un)" $APP; then echo "The app contains a path or name from this Mac:" >&2; grep -rlaE "/Users/|$(id -un)" $APP >&2; exit 1; fi
[[ " $(lipo -archs $APP/Contents/MacOS/Otho) " == *" arm64 "* && " $(lipo -archs $APP/Contents/MacOS/Otho) " == *" x86_64 "* ]] || { echo "Not built for both chips" >&2; exit 1; }
[[ " $(lipo -archs $APP/Contents/Resources/OthoMicrophone.driver/Contents/MacOS/OthoMicrophone) " == *" x86_64 "* ]] || { echo "The driver is not built for both chips" >&2; exit 1; }
[ -f $APP/Contents/Resources/default.metallib ] || { echo "The shader is missing" >&2; exit 1; }
ditto -c -k --keepParent $APP build/Otho.zip
