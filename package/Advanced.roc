import Distributions
import Math
import Pcg
import Philox
import Xoshiro

## Direct access to PRNG algorithms, generic/low-level distributions, and math helpers.
##
## Most callers should start with `Random`, which defaults to xoshiro256++ and
## exposes the everyday distributions directly. Use `Advanced` when you need
## algorithm-specific PRNG operations, zero dispatch overhead on `State`,
## specialized distributions (`pert`, `neg_bin`, `quantiles`), custom uniform
## sources, compiled `CountTable`s, direct CDF/quantile evaluators, or the
## deterministic binary64 special functions:
##
## - `Advanced.Xoshiro`: 256-bit xoshiro256++ with `jump` (2^128 steps),
##   `long_jump` (2^192 steps), and bit-exact parity with Rust's `rand_xoshiro`.
## - `Advanced.Pcg`: 32-bit PCG RXS-M-XS 32/32 with `seed_variant`,
##   `fast_forward`, `rewind`, and bit-exact parity with `pcg-c`.
## - `Advanced.Philox`: counter-based Philox-4x64-10 (128-bit key, 256-bit
##   counter) with O(1) `seek`, raw `block` evaluation, and bit-exact parity
##   with Random123 / NumPy `Philox`.
## - `Advanced.Distributions`: generic distributions over any open-interval
##   uniform generator (`unit_open_f64`), specialized distributions (`pert`,
##   `neg_bin`, `quantiles`), compiled `CountTable`s, and direct `*_quantile` /
##   `*_cdf` evaluators.
## - `Advanced.Math`: deterministic binary64 `ln`, `exp`, `expm1`, `log1p`,
##   `norm_cdf`, `phi_diff`, `norm_inv_cdf`, `lgamma`, and `inc_beta`.
##
## Import the whole facade or individual submodules:
##
## ```roc
## import rand.Advanced.Distributions
## import rand.Advanced.Math
## import rand.Advanced.Xoshiro
##
## state = Xoshiro.seed(42).jump()
## est = Distributions.pert(Xoshiro.unit_open_f64, { lo: 2.0, mode: 4.0, hi: 12.0 })?
## { value, .. } = Xoshiro.step(state, est)
## p = Math.norm_cdf(1.96)
## ```
Advanced :: [].{

	## xoshiro256++ generator (`Advanced.Xoshiro`).
	Xoshiro : Xoshiro

	## PCG RXS-M-XS 32/32 generator (`Advanced.Pcg`).
	Pcg : Pcg

	## Counter-based Philox-4x64-10 generator (`Advanced.Philox`).
	Philox : Philox

	## Generic distributions, compiled count tables, and CDF/quantile evaluators (`Advanced.Distributions`).
	Distributions : Distributions

	## Deterministic binary64 elementary and special functions (`Advanced.Math`).
	Math : Math
}
