#!/bin/zsh
# Builds build/Otho.zip for a GitHub release: Apple silicon and Intel.
# Usage: package.sh               ad-hoc signed; people have to click Open Anyway
#        package.sh --notarize    signed with the Developer ID and sent to Apple to be notarized
# A development certificate would put its owner's email in every download, so releases don't use one.
set -e
cd "$(dirname "$0")"
TEAM=N455QQ6HP9  # the owner's own; other teams' certificates are on this Mac too
PROFILE=otho     # xcrun notarytool store-credentials otho --team-id N455QQ6HP9
SIGN_ID=-; SIGN_OPTIONS=(); NOTARIZE=
case "$1" in
  "") ;;
  --notarize)
    NOTARIZE=1
    SIGN_ID=$(security find-identity -v -p codesigning | grep -v REVOKED | grep "Developer ID Application: .*($TEAM)" | awk 'NR==1{print $2}')
    [ -n "$SIGN_ID" ] || { echo "No Developer ID Application certificate for team $TEAM. Make one in Xcode, Settings, Accounts, Manage Certificates." >&2; exit 1; }
    xcrun notarytool history --keychain-profile $PROFILE >/dev/null || { echo "Apple didn't accept the saved sign-in. Run: xcrun notarytool store-credentials $PROFILE --team-id $TEAM" >&2; exit 1; }
    SIGN_OPTIONS=(--timestamp) ;;
  *) echo "Usage: package.sh [--notarize]" >&2; exit 1 ;;
esac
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
./driver.sh $APP/Contents/Resources "$SIGN_ID" $SIGN_OPTIONS
codesign --force --options runtime --entitlements Otho.entitlements --sign "$SIGN_ID" $SIGN_OPTIONS $APP
codesign --verify --strict $APP
# Nothing in the download may name whoever built it, and both chips and the shader have to be there.
if grep -rqaE "/Users/|$(id -un)" $APP; then echo "The app contains a path or name from this Mac:" >&2; grep -rlaE "/Users/|$(id -un)" $APP >&2; exit 1; fi
[[ " $(lipo -archs $APP/Contents/MacOS/Otho) " == *" arm64 "* && " $(lipo -archs $APP/Contents/MacOS/Otho) " == *" x86_64 "* ]] || { echo "Not built for both chips" >&2; exit 1; }
[[ " $(lipo -archs $APP/Contents/Resources/OthoMicrophone.driver/Contents/MacOS/OthoMicrophone) " == *" x86_64 "* ]] || { echo "The driver is not built for both chips" >&2; exit 1; }
[ -f $APP/Contents/Resources/default.metallib ] || { echo "The shader is missing" >&2; exit 1; }
if [ -n "$NOTARIZE" ]; then
  # The certificate goes into every download: it may hold the owner's name, never an email address.
  (cd $STAGE && codesign -d --extract-certificates=cert $APP 2>/dev/null)
  if openssl x509 -inform DER -in $STAGE/cert0 -noout -text | grep -q "@"; then echo "The certificate contains an email address" >&2; exit 1; fi
  ditto -c -k --keepParent $APP $STAGE/upload.zip
  xcrun notarytool submit $STAGE/upload.zip --keychain-profile $PROFILE --wait --output-format json >$STAGE/answer.json || { cat $STAGE/answer.json >&2; exit 1; }
  if [ "$(plutil -extract status raw $STAGE/answer.json)" != Accepted ]; then
    echo "Apple refused to notarize it:" >&2
    xcrun notarytool log "$(plutil -extract id raw $STAGE/answer.json)" --keychain-profile $PROFILE >&2
    exit 1
  fi
  # Attached, so it opens without the internet too.
  xcrun stapler staple $APP
  spctl --assess --type execute --verbose $APP
fi
ditto -c -k --keepParent $APP build/Otho.zip
