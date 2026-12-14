#!/usr/bin/env bash
# Checks `Random.Advanced.Xoshiro` (package/Xoshiro.roc) against two independent implementations:
#   1. reference.c: Vigna's reference xoshiro256++ and SplitMix64 C code, plus
#      the derived generators (bounded ints, floats, bool).
#   2. rust-reference/: Rust's `rand_xoshiro` crate (seeding, raw output,
#      jump, long_jump). Skipped when cargo is not installed.
# The Roc side is kat.roc, run with the compiler in $ROC (default `roc`).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROC_BIN="${ROC:-roc}"
CC_BIN="${CC:-cc}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "Building C reference..."
# No FMA contraction: Roc rounds `lo + width * ratio` twice, and so must C.
"$CC_BIN" -O2 -ffp-contract=off -Wall -Werror -o "$tmp/reference" "$here/reference.c"
"$tmp/reference" > "$tmp/c.txt"

echo "Running Roc known-answer app..."
(cd "$here" && "$ROC_BIN" kat.roc --no-cache) > "$tmp/roc.txt"

echo "Comparing Roc with C reference..."
# The raw-state line can't be built outside the module; the module's own
# tests cover it.
grep -v 'state=' "$tmp/c.txt" | diff -u - "$tmp/roc.txt"
echo "OK: $(wc -l < "$tmp/roc.txt") lines match."

if command -v cargo >/dev/null 2>&1; then
    echo "Comparing C reference with Rust rand_xoshiro..."
    cargo run --quiet --release --manifest-path "$here/rust-reference/Cargo.toml" \
        --target-dir "$tmp/target" > "$tmp/rust.txt"
    head -n "$(wc -l < "$tmp/rust.txt")" "$tmp/c.txt" | diff -u - "$tmp/rust.txt"
    echo "OK: $(wc -l < "$tmp/rust.txt") lines match."
else
    echo "cargo not found; skipping the Rust rand_xoshiro comparison."
fi
