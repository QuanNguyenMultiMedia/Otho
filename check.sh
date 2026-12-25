#!/bin/zsh
# Every check of the Mac app: the tests, the microphone driver, the keyboard in the real panel, and pictures of the panel to look at.
# Usage: check.sh <output folder> [name]   With a name, only states that start with it are pictured (see Snapshot.swift).
out=${1:?output folder}; mkdir -p $out; out=${out:A}; cd "$(dirname "$0")"
swift build --build-tests || exit 1
bin=$(swift build --show-bin-path)
./shader.sh $bin || exit 1   # without it the curve is one flat red
swift test --skip-build --parallel >$out/tests.log 2>&1 & tests=$!
$bin/Otho --keys >$out/keys.log 2>&1 & keys=$!
$bin/Otho --snapshot $out $2 >$out/pictures.log 2>&1 & pictures=$!
(d=$(mktemp -d) && trap "rm -rf $d" EXIT && ./driver.sh $d - && xcrun clang -Wno-everything Tests/Driver/host.c -framework CoreAudio -framework CoreFoundation -o $d/host && $d/host $d/OthoMicrophone.driver) >$out/driver.log 2>&1 & driver=$!
bad=0
wait $tests || bad=1; grep -E "error:|Executed|failed" $out/tests.log | sort -u; echo "$(grep -cE "^\[[0-9]+/" $out/tests.log) tests run"
wait $driver || { bad=1; echo "The driver failed:"; }; cat $out/driver.log
wait $keys || bad=1; cat $out/keys.log
wait $pictures || bad=1; pics=($out/*.png(N)); echo "$#pics pictures in $out"; (( $#pics > 1 )) || { echo "No state is called $2" >&2; bad=1; }
exit $bad
