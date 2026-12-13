import Pcg
import Xoshiro

## Direct access to concrete PRNG algorithms.
##
## Most callers should import `Random`, which defaults to xoshiro256++ and
## configures streams and algorithms through `Random.init`. Use `Advanced` when
## you need algorithm-specific operations or zero dispatch overhead:
##
## - `Advanced.Xoshiro`: 256-bit xoshiro256++ state with `jump` (2^128 steps),
##   `long_jump` (2^192 steps), and bit-exact parity with Rust's `rand_xoshiro`.
## - `Advanced.Pcg`: 32-bit PCG RXS-M-XS 32/32 state with `seed_variant`,
##   `fast_forward`, `rewind`, and bit-exact parity with `pcg-c`.
##
## Import either the facade (`import rand.Advanced`) or an individual algorithm
## (`import rand.Advanced.Xoshiro`, `import rand.Advanced.Pcg`).
Advanced :: [].{

	## Direct access to the xoshiro256++ generator (`Advanced.Xoshiro`).
	Xoshiro : Xoshiro

	## Direct access to the PCG RXS-M-XS 32/32 generator (`Advanced.Pcg`).
	Pcg : Pcg
}
