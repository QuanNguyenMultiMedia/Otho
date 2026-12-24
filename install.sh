#!/bin/zsh
# Builds Otho, bundles it, signs it with a valid Apple Development identity and installs it to /Applications.
set -e
cd "$(dirname "$0")"
swift build -c release
APP=build/Otho.app
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
cp .build/release/Otho $APP/Contents/MacOS/
cp Info.plist $APP/Contents/
cp art/logo/Otho.icns $APP/Contents/Resources/
# Sign with a stable identity: macOS ties the audio-capture permission to the signature's designated
# requirement. Ad-hoc signing changes it on every build, the grant stops matching, and taps hang ~90 s then stay silent.
# `find-identity -v` still lists certificates Apple has revoked, and a revoked signature makes launchd refuse to
# start the app. Test-sign a scratch binary with each candidate and take the first one that verifies.
pick_identity() {
  local probe=$(mktemp -d)/probe
  for id in $(security find-identity -v -p codesigning | grep 'Apple Development' | awk '{print $2}'); do
    cp /usr/bin/true $probe
    codesign --force --sign "$id" $probe 2>/dev/null && codesign --verify --strict $probe 2>/dev/null && { echo $id; break; }
  done
  rm -rf "$(dirname $probe)"
}
SIGN_ID=${TONAL_SIGN_ID:-$(pick_identity)}
if [ -z "$SIGN_ID" ]; then echo "No unrevoked Apple Development identity; set TONAL_SIGN_ID" >&2; exit 1; fi
codesign --force --options runtime --sign "$SIGN_ID" $APP
# Never replace a running copy with a bundle that won't launch.
codesign --verify --strict $APP
# Up to 1.3 the app was called Tonal; both share one identity, so only one may run.
for name in Tonal Otho; do pkill -x $name && while pgrep -x $name >/dev/null; do sleep 0.1; done || true; done
ditto $APP /Applications/Otho.app
if [ -d /Applications/Tonal.app ]; then echo "Tonal.app is still in Applications. Move it to the Trash: Otho replaces it."; fi
open /Applications/Otho.app
