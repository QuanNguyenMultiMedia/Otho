#!/bin/zsh
# Builds the curve's shader into a folder, as SwiftPM doesn't. Usage: shader.sh <folder>
cd "$(dirname "$0")/Sources/Tonal/Face" && xcrun metal -mmacosx-version-min=15.0 -o "$1/default.metallib" Form.metal
