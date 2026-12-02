#!/bin/zsh
# Builds Tonal, bundles it, ad-hoc signs it and installs it to /Applications.
set -e
cd "$(dirname "$0")"
swift build -c release -Xswiftc -Osize
APP=build/Tonal.app
mkdir -p $APP/Contents/MacOS
cp .build/release/Tonal $APP/Contents/MacOS/
cp Info.plist $APP/Contents/
# Sign with a stable identity: macOS ties the audio-capture permission to the signature's designated
# requirement. Ad-hoc signing changes it on every build, the grant stops matching, and taps hang ~90 s then stay silent.
SIGN_ID=${TONAL_SIGN_ID:-$(security find-identity -v -p codesigning | grep 'Apple Development' | grep -v REVOKED | head -1 | awk '{print $2}')}
if [ -z "$SIGN_ID" ]; then echo "No valid Apple Development identity; set TONAL_SIGN_ID" >&2; exit 1; fi
codesign --force --options runtime --sign "$SIGN_ID" $APP
pkill -x Tonal && while pgrep -x Tonal >/dev/null; do sleep 0.1; done || true
ditto $APP /Applications/Tonal.app
open /Applications/Tonal.app
