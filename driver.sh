#!/bin/zsh
# Builds the microphone driver, for both chips, into a folder.
# Usage: driver.sh <folder> <signing identity, - for none> [more options for codesign]
set -e
out=${1:?folder}/OthoMicrophone.driver; id=${2:--}; src=${0:A:h}/Sources/Driver
mkdir -p $out/Contents/MacOS
xcrun clang -bundle -O2 -Wall -Werror -fvisibility=hidden -arch arm64 -arch x86_64 -mmacosx-version-min=15.0 -ffile-prefix-map=${0:A:h}=. \
  -framework CoreAudio -framework CoreFoundation -o $out/Contents/MacOS/OthoMicrophone $src/OthoMicrophone.c
strip -S -x $out/Contents/MacOS/OthoMicrophone
cp $src/Info.plist $out/Contents/
codesign --force --options runtime --sign "$id" "${@:3}" $out
