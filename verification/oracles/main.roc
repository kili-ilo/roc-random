app [target] {
	rand: "../../package/main.roc",
	star: platform "https://github.com/lukewilliamboswell/roc-star/releases/download/0.10.0/HvZo5etN2kJru2755g1baLos2sRtLGWk4YAsX8k6Lokp.tar.zst",
}

import star.Star
import Correctness
import Distributions
import Math
import MathProofs
import Pcg
import Performance
import Philox
import Xoshiro

## Unified correctness and performance oracle suite for `roc-random`.
##
## Organized around shared cross-algorithm invariants, per-algorithm modules,
## non-uniform distributions, and deterministic special functions:
## - `Correctness`: cross-algorithm fuzz properties, front-door vs `Advanced`
##   parity, and zero-allocation / zero-leak assertions
## - `Distributions`: `unit_open_f64`, continuous/discrete distributions,
##   monotonicity, validation errors, zero-alloc draws, parity, and CLT moments
## - `Math`: differential and algebraic fuzz oracles for `Advanced.Math`
## - `Xoshiro`: xoshiro256++ state-machine commutativity models & bitvector proofs
## - `Pcg`: PCG32 seek/rewind state-machine models & bitvector proofs
## - `Philox`: Philox-4x64-10 schoolbook differential oracle, seek/stream models & proofs
## - `MathProofs`: shared arithmetic bitvector proofs (`Solve`)
## - `Performance`: complexity-checked `Bench` workloads (`max_growth: Linear`)
##   and hot-path throughput scenarios
target = Star.suite(
	Correctness.all
		.concat(Distributions.all)
		.concat(Math.all)
		.concat(Xoshiro.all)
		.concat(Pcg.all)
		.concat(Philox.all)
		.concat(MathProofs.all)
		.concat(Performance.all),
)
