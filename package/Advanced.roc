import Math
import Pcg
import Philox
import Xoshiro

## Direct access to concrete PRNG algorithms and deterministic math helpers.
##
## Most callers should start with `Random`, which defaults to xoshiro256++ and
## configures streams and algorithms through `Random.init`. Use `Advanced` when
## you need algorithm-specific operations, zero dispatch overhead on `State`,
## or the deterministic binary64 special functions directly:
##
## - `Advanced.Xoshiro`: 256-bit xoshiro256++ with `jump` (2^128 steps),
##   `long_jump` (2^192 steps), and bit-exact parity with Rust's `rand_xoshiro`.
## - `Advanced.Pcg`: 32-bit PCG RXS-M-XS 32/32 with `seed_variant`,
##   `fast_forward`, `rewind`, and bit-exact parity with `pcg-c`.
## - `Advanced.Philox`: counter-based Philox-4x64-10 (128-bit key, 256-bit
##   counter) with O(1) `seek`, raw `block` evaluation, and bit-exact parity
##   with Random123 / NumPy `Philox`.
## - `Advanced.Math`: deterministic binary64 `ln`, `exp`, `expm1`, `log1p`,
##   `norm_cdf`, `phi_diff`, `norm_inv_cdf`, `lgamma`, and `inc_beta`.
##
## Import the whole facade or an individual submodule:
##
## ```roc
## import rand.Advanced
## import rand.Advanced.Math
##
## state = Advanced.Xoshiro.seed(42).jump()
## { value, .. } = Advanced.Xoshiro.step(state, Advanced.Xoshiro.u64)
## p = Math.norm_cdf(1.96)
## ```
Advanced :: [].{

	## xoshiro256++ generator (`Advanced.Xoshiro`).
	Xoshiro : Xoshiro

	## PCG RXS-M-XS 32/32 generator (`Advanced.Pcg`).
	Pcg : Pcg

	## Counter-based Philox-4x64-10 generator (`Advanced.Philox`).
	Philox : Philox

	## Deterministic binary64 elementary and special functions (`Advanced.Math`).
	Math : Math
}
