#!/usr/bin/env bash
# Runs PractRand on this package's Roc output, on your own machine.
#
# Usage: verification/xoshiro/run_practrand.sh [MODE] [SEED] [LENGTH]
#   MODE    xoshiro (default), interleaved (seeds SEED..SEED+7), or pcg
#   SEED    default 42
#   LENGTH  bytes to test, as PractRand's -tlmax (default 64GB)
#
# Downloads and builds PractRand into .roc-random-tmp/practrand the first time
# (needs curl, unzip, and a C++ compiler), builds verification/xoshiro/practrand.roc with
# the `roc` on your PATH (or $ROC), and prints PractRand's report. Results go to
# .roc-random-tmp/practrand/MODE-SEED-LENGTH.txt as well.
set -euo pipefail

mode="${1:-xoshiro}"
seed="${2:-42}"
length="${3:-64GB}"

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
work="$root/.roc-random-tmp/practrand"
ROC_BIN="${ROC:-roc}"

case "$mode" in
    xoshiro | interleaved) word=stdin64 ;;
    pcg) word=stdin32 ;;
    *)
        echo "unknown mode: $mode (expected xoshiro, interleaved, or pcg)" >&2
        exit 1
        ;;
esac

if [ ! -x "$work/RNG_test" ]; then
    "$root/verification/xoshiro/build_practrand.sh" "$work"
fi

"$ROC_BIN" build "$root/verification/xoshiro/practrand.roc" --output="$work/practrand-stream"

log="$work/$mode-$seed-$length.txt"
echo "Testing $mode (seed $seed) up to $length; writing $log"
# The stream app reports a broken pipe when PractRand stops reading; that's expected.
"$work/practrand-stream" "$mode" "$seed" 2>/dev/null \
    | "$work/RNG_test" "$word" -tlmax "$length" -multithreaded \
    | tee "$log" || true
