#!/usr/bin/env bash
# Downloads and builds PractRand's RNG_test into the given directory.
# Usage: verification/xoshiro/build_practrand.sh DIR   (then run DIR/RNG_test)
# run_practrand.sh calls this for you.
set -euo pipefail

dir="${1:?usage: build_practrand.sh DIR}"
url="https://sourceforge.net/projects/pracrand/files/PractRand-pre0.95.zip/download"
sha256="5738c322ccb983b63fbe693f305afa2a7c73e64a80b303c9139278c453ce27b4"

mkdir -p "$dir"
cd "$dir"
curl -fsSL -o PractRand.zip "$url"
if command -v sha256sum >/dev/null 2>&1; then
    echo "$sha256  PractRand.zip" | sha256sum -c -
else
    # macOS
    echo "$sha256  PractRand.zip" | shasum -a 256 -c -
fi
unzip -q -o PractRand.zip
${CXX:-g++} -O3 -pthread -I include -c src/*.cpp src/RNGs/*.cpp src/RNGs/other/*.cpp -w
ar rcs libPractRand.a ./*.o
${CXX:-g++} -O3 -pthread -I include -o RNG_test tools/RNG_test.cpp libPractRand.a
echo "Built $dir/RNG_test"
