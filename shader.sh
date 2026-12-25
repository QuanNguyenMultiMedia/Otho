#!/bin/zsh
# Builds the curve's shader into a folder, as SwiftPM doesn't. Usage: shader.sh <folder>
out=${1:A}   # before the folder changes
cd "$(dirname "$0")/Sources/Tonal/Face" && xcrun metal -mmacosx-version-min=15.0 -o "$out/default.metallib" Form.metal
