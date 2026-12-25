#!/bin/zsh
# Every check of the Mac app: the tests, the keyboard in the real panel, and pictures of the panel to look at.
# Usage: check.sh <output folder> [name]   With a name, only states that start with it are pictured (see Snapshot.swift).
out=${1:?output folder}; mkdir -p $out; out=${out:A}; cd "$(dirname "$0")"
swift build --build-tests || exit 1
bin=$(swift build --show-bin-path)
./shader.sh $bin || exit 1   # without it the curve is one flat red
swift test --skip-build >$out/tests.log 2>&1 & tests=$!
$bin/Otho --keys >$out/keys.log 2>&1 & keys=$!
$bin/Otho --snapshot $out $2 >$out/pictures.log 2>&1 & pictures=$!
bad=0
wait $tests || bad=1; grep -E "error:|Executed" $out/tests.log | sort -u
wait $keys || bad=1; cat $out/keys.log
wait $pictures || bad=1; pics=($out/*.png(N)); echo "$#pics pictures in $out"; (( $#pics > 1 )) || { echo "No state is called $2" >&2; bad=1; }
exit $bad
