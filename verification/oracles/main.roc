app [target] {
	rand: "../../package/main.roc",
	star: platform "https://github.com/lukewilliamboswell/roc-star/releases/download/0.10.0/HvZo5etN2kJru2755g1baLos2sRtLGWk4YAsX8k6Lokp.tar.zst",
}

import star.Star
import Correctness
import MathProofs
import Pcg
import Performance
import Xoshiro

## Unified correctness and performance oracle suite for `roc-random`.
##
## Organized around shared cross-algorithm invariants and per-algorithm modules:
## - `Correctness`: cross-algorithm fuzz properties, front-door vs `Advanced`
##   parity, and zero-allocation / zero-leak assertions
## - `Xoshiro`: xoshiro256++ state-machine commutativity models & bitvector proofs
## - `Pcg`: PCG32 seek/rewind state-machine models & bitvector proofs
## - `MathProofs`: shared arithmetic bitvector proofs (`Solve`)
## - `Performance`: complexity-checked `Bench` workloads (`max_growth: Linear`)
##   and hot-path throughput scenarios
target = Star.suite(
	Correctness.all
		.concat(Xoshiro.all)
		.concat(Pcg.all)
		.concat(MathProofs.all)
		.concat(Performance.all),
)
