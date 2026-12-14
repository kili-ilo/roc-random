import Core
import Distributions
import Math
import Pcg
import Philox
import Xoshiro

## Deterministic pseudorandom value generation.
##
## `Random` is the package's main entry point. Initialize a `State` with
## `Random.init({ seed: ... })`. By default this selects xoshiro256++ (256-bit
## state, period 2^256 - 1, 64-bit output per step, SplitMix64 seeding) on
## stream `0`.
##
## ```
## state = Random.init({ seed: 1234 })
## dice = Random.list(Random.bounded_u8(1, 6), 5)
## { value: rolls, state: _ } = Random.step(state, dice)
## ```
##
## Pass `stream` in `Random.init` or call `state.next_stream()` to derive
## independent streams from one seed:
##
## ```
## worker_a = Random.init({ seed: 1234, stream: 0 })
## worker_b = Random.init({ seed: 1234, stream: 1 })
## ```
##
## Set `algorithm` to `Pcg` or `Philox` in `Random.init` to switch backing
## PRNGs through this API. Use `Random.Advanced` for direct PRNG engines
## (`Random.Advanced.Xoshiro`, `Random.Advanced.Pcg`, `Random.Advanced.Philox`),
## specialized and generic distributions or CDF/quantile evaluators
## (`Random.Advanced.Distributions`), and deterministic binary64 math helpers
## (`Random.Advanced.Math`).
##
## Not cryptographically secure. Do not use for keys, tokens, or secrets.
Random :: [].{

	## Direct access to PRNG algorithms, generic/low-level distributions, and math helpers.
	##
	## Most callers only need `Random`, which defaults to xoshiro256++ and exposes
	## the everyday distributions directly. Use `Random.Advanced` when you need
	## algorithm-specific PRNG operations, zero dispatch overhead on `State`,
	## specialized distributions (`pert`, `neg_bin`, `quantiles`), custom uniform
	## sources, compiled `CountTable`s, direct CDF/quantile evaluators, or the
	## deterministic binary64 special functions:
	##
	## - `Random.Advanced.Xoshiro`: 256-bit xoshiro256++ with `jump` (2^128 steps),
	##   `long_jump` (2^192 steps), and bit-exact parity with Rust's `rand_xoshiro`.
	## - `Random.Advanced.Pcg`: 32-bit PCG RXS-M-XS 32/32 with `seed_variant`,
	##   `fast_forward`, `rewind`, and bit-exact parity with `pcg-c`.
	## - `Random.Advanced.Philox`: counter-based Philox-4x64-10 (128-bit key,
	##   256-bit counter) with O(1) `seek`, raw `block` evaluation, and bit-exact
	##   parity with Random123 / NumPy `Philox`.
	## - `Random.Advanced.Distributions`: generic distributions over any
	##   open-interval uniform generator (`unit_open_f64`), specialized
	##   distributions (`pert`, `neg_bin`, `quantiles`), compiled `CountTable`s,
	##   and direct `*_quantile` / `*_cdf` evaluators.
	## - `Random.Advanced.Math`: deterministic binary64 `ln`, `exp`, `expm1`,
	##   `log1p`, `norm_cdf`, `phi_diff`, `norm_inv_cdf`, `lgamma`, and `inc_beta`.
	##
	## ```roc
	## import rand.Random
	##
	## state = Random.Advanced.Xoshiro.seed(42).jump()
	## est = Random.Advanced.Distributions.pert(
	##     Random.Advanced.Xoshiro.unit_open_f64,
	##     { lo: 2.0, mode: 4.0, hi: 12.0 },
	## )?
	## { value, .. } = Random.Advanced.Xoshiro.step(state, est)
	## p = Random.Advanced.Math.norm_cdf(1.96)
	## ```
	Advanced :: [].{

		## xoshiro256++ generator (`Random.Advanced.Xoshiro`).
		Xoshiro : Xoshiro

		## PCG RXS-M-XS 32/32 generator (`Random.Advanced.Pcg`).
		Pcg : Pcg

		## Counter-based Philox-4x64-10 generator (`Random.Advanced.Philox`).
		Philox : Philox

		## Generic distributions, compiled count tables, and CDF/quantile evaluators (`Random.Advanced.Distributions`).
		Distributions : Distributions

		## Deterministic binary64 elementary and special functions (`Random.Advanced.Math`).
		Math : Math
	}

	## A generator that produces pseudorandom `value`s from a `Random.State`.
	##
	## Supports Roc's record-builder syntax via `map2`:
	##
	## ```
	## rgb_generator : Random.Generator({ red : U8, green : U8, blue : U8 })
	## rgb_generator = {
	##     red: Random.u8,
	##     green: Random.u8,
	##     blue: Random.u8,
	## }.Random
	## ```
	Generator(value) : State -> Generation(value)

	## A pseudorandom value paired with the updated `State`.
	Generation(value) : { value : value, state : State }

	## Backing PRNG algorithm selectable via `Random.Config`.
	##
	## - `Xoshiro` (default): xoshiro256++ (256-bit state, period 2^256 - 1,
	##   64-bit output per step, SplitMix64 seeding).
	## - `Pcg`: PCG RXS-M-XS 32/32 (32-bit state, period 2^32, 32-bit output
	##   per step). Matches legacy `roc-random` and `pcg-c`.
	## - `Philox`: counter-based Philox-4x64-10 (128-bit key, 256-bit counter,
	##   O(1) random access). Matches Random123 / NumPy `Philox`.
	Algorithm := [
		Xoshiro,
		Pcg,
		Philox,
	]

	## Configuration record for `Random.init`.
	##
	## Only `seed` is required; `algorithm` defaults to `Xoshiro` (xoshiro256++)
	## and `stream` defaults to `0`.
	##
	## ```
	## default_state = Random.init({ seed: 42 })
	## worker_state = Random.init({ seed: 42, stream: 1 })
	## pcg_state = Random.init({ seed: 42, algorithm: Pcg })
	## philox_state = Random.init({ seed: 42, algorithm: Philox })
	## ```
	Config := {
		seed : U64,
		algorithm : Algorithm ?? Xoshiro,
		stream : U64 ?? 0,
	}

	## Truncation bounds for continuous distributions.
	Bounds : Distributions.Bounds

	## Options for `Random.normal`.
	NormalConfig : Distributions.NormalConfig

	## Options for `Random.log_normal`.
	LogNormalConfig : Distributions.LogNormalConfig

	## Options for `Random.exponential`.
	ExponentialConfig : Distributions.ExponentialConfig

	## Options for `Random.triangular`.
	TriangularConfig : Distributions.TriangularConfig

	## Options for `Random.gamma`.
	GammaConfig : Distributions.GammaConfig

	## Options for `Random.beta`.
	BetaConfig : Distributions.BetaConfig

	## Options for `Random.poisson`.
	PoissonConfig : Distributions.PoissonConfig

	## Options for `Random.binomial`.
	BinomialConfig : Distributions.BinomialConfig

	## Opaque generator state produced by `Random.init`.
	State :: [
		Xoshiro(Xoshiro.State),
		Pcg(Pcg.State),
		Philox(Philox.State),
	].{
		is_eq : _
		to_hash : _

		## Advance to an independent stream derived from this state.
		##
		## For `Xoshiro`, jumps 2^128 steps ahead (`Random.Advanced.Xoshiro.State.jump`).
		## For `Pcg`, derives a distinct PCG stream variant.
		## For `Philox`, increments the stream counter lane (`Random.Advanced.Philox.State.next_stream`).
		next_stream : State -> State
		next_stream = |State.(inner)|
			match inner {
				Xoshiro(x) => State.(Xoshiro(x.jump()))
				Pcg(p) => {
					{ value: v1, state: p1 } = Pcg.u32(p)
					{ value: v2, state: _ } = Pcg.u32(p1)
					candidate = Pcg.seed_variant(v1, v2)
					next_pcg =
						if candidate == p {
							Pcg.seed_variant(v1.plus_wrap(1), v2.plus_wrap(1))
						} else {
							candidate
						}
					State.(Pcg(next_pcg))
				}
				Philox(ph) => State.(Philox(ph.next_stream()))
			}
	}

	## Initialize a `Random.State` from a `Config` record.
	##
	## With `stream: 0` (the default), each algorithm matches its direct
	## `Random.Advanced.*` constructor bit for bit.
	init : Config -> State
	init = |{ seed, algorithm, stream }|
		match algorithm {
			Xoshiro =>
				if stream == 0 {
					State.(Xoshiro(Xoshiro.seed(seed)))
				} else {
					State.(Xoshiro(Xoshiro.seed(mix_seed_and_stream(seed, stream))))
				}
			Pcg =>
				if stream == 0 {
					State.(Pcg(Pcg.seed(seed.to_u32_wrap())))
				} else {
					sequence_id = default_pcg_sequence_id.plus_wrap(stream.to_u32_wrap())
					State.(Pcg(Pcg.seed_variant(seed.to_u32_wrap(), sequence_id)))
				}
			Philox => State.(Philox(Philox.seed_stream(seed, stream)))
		}

	## Wrap a `Random.Advanced.Xoshiro.State` into a `Random.State`.
	from_xoshiro : Xoshiro.State -> State
	from_xoshiro = |state| State.(Xoshiro(state))

	## Wrap a `Random.Advanced.Pcg.State` into a `Random.State`.
	from_pcg : Pcg.State -> State
	from_pcg = |state| State.(Pcg(state))

	## Wrap a `Random.Advanced.Philox.State` into a `Random.State`.
	from_philox : Philox.State -> State
	from_philox = |state| State.(Philox(state))

	## Run a `Generator` against `state`, returning the produced value and next `State`.
	##
	## ```roc
	## { value: roll, state: next_state } = Random.step(Random.init({ seed: 42 }), Random.bounded_u8(1, 6))
	## ```
	step : State, Generator(value) -> Generation(value)
	step = Core.step

	## Continue drawing from the `State` left inside a previous `Generation`.
	##
	## ```roc
	## first = Random.step(Random.init({ seed: 42 }), Random.bounded_u8(1, 6))
	## second = Random.next(first, Random.bounded_u8(1, 6))
	## ```
	next : Generation(_), Generator(value) -> Generation(value)
	next = Core.next

	## Create a `Generator` that always returns `value` without advancing `State`.
	static : value -> Generator(value)
	static = Core.static

	## Transform the output of a `Generator`.
	##
	## ```roc
	## percent = Random.map(Random.bounded_u8(0, 100), |n| "${n.to_str()}%")
	## ```
	map : Generator(a), (a -> b) -> Generator(b)
	map = Core.map

	## Combine two `Generator`s in sequence.
	##
	## Enables Roc's record-builder syntax for building records from independent
	## generators:
	##
	## ```roc
	## point = { x: Random.f64(-1.0, 1.0), y: Random.f64(-1.0, 1.0) }.Random
	## ```
	map2 : Generator(a), Generator(b), (a, b -> c) -> Generator(c)
	map2 = Core.map2

	## Feed the output of one `Generator` into a function returning the next `Generator`.
	##
	## ```roc
	## random_bytes = Random.chain(Random.bounded_u64(1, 10), |n| Random.list(Random.u8, n))
	## ```
	chain : Generator(a), (a -> Generator(b)) -> Generator(b)
	chain = Core.chain

	## Draw `length` values from `generator` in order.
	##
	## ```roc
	## five_dice = Random.list(Random.bounded_u8(1, 6), 5)
	## ```
	list : Generator(a), U64 -> Generator(List(a))
	list = Core.list

	## Return a uniformly shuffled copy of `items` using Fisher-Yates.
	##
	## ```roc
	## deck = Random.shuffle(["A", "K", "Q", "J"])
	## ```
	shuffle : List(a) -> Generator(List(a))
	shuffle = |items|
		|State.(inner)|
			match inner {
				Xoshiro(x) => {
					{ value, state } = Xoshiro.shuffle(items)(x)
					{ value, state: State.(Xoshiro(state)) }
				}
				Pcg(p) => {
					{ value, state } = Pcg.shuffle(items)(p)
					{ value, state: State.(Pcg(state)) }
				}
				Philox(ph) => {
					{ value, state } = Philox.shuffle(items)(ph)
					{ value, state: State.(Philox(state)) }
				}
			}

	## A `Generator` that produces `True` or `False` with equal probability.
	bool : Generator(Bool)
	bool = |State.(inner)|
		match inner {
			Xoshiro(x) => {
				{ value, state } = Xoshiro.bool(x)
				{ value, state: State.(Xoshiro(state)) }
			}
			Pcg(p) => {
				{ value, state } = Pcg.bool(p)
				{ value, state: State.(Pcg(state)) }
			}
			Philox(ph) => {
				{ value, state } = Philox.bool(ph)
				{ value, state: State.(Philox(state)) }
			}
		}

	## A `Generator` for the full range of 8-bit unsigned integers.
	u8 : Generator(U8)
	u8 = |State.(inner)|
		match inner {
			Xoshiro(x) => {
				{ value, state } = Xoshiro.u8(x)
				{ value, state: State.(Xoshiro(state)) }
			}
			Pcg(p) => {
				{ value, state } = Pcg.u8(p)
				{ value, state: State.(Pcg(state)) }
			}
			Philox(ph) => {
				{ value, state } = Philox.u8(ph)
				{ value, state: State.(Philox(state)) }
			}
		}

	## Construct a `Generator` for 8-bit unsigned integers between two bounds (inclusive).
	bounded_u8 : U8, U8 -> Generator(U8)
	bounded_u8 = |x, y| dispatch(Xoshiro.bounded_u8(x, y), Pcg.bounded_u8(x, y), Philox.bounded_u8(x, y))

	## A `Generator` for the full range of 8-bit signed integers.
	i8 : Generator(I8)
	i8 = |State.(inner)|
		match inner {
			Xoshiro(x) => {
				{ value, state } = Xoshiro.i8(x)
				{ value, state: State.(Xoshiro(state)) }
			}
			Pcg(p) => {
				{ value, state } = Pcg.i8(p)
				{ value, state: State.(Pcg(state)) }
			}
			Philox(ph) => {
				{ value, state } = Philox.i8(ph)
				{ value, state: State.(Philox(state)) }
			}
		}

	## Construct a `Generator` for 8-bit signed integers between two bounds (inclusive).
	bounded_i8 : I8, I8 -> Generator(I8)
	bounded_i8 = |x, y| dispatch(Xoshiro.bounded_i8(x, y), Pcg.bounded_i8(x, y), Philox.bounded_i8(x, y))

	## A `Generator` for the full range of 16-bit unsigned integers.
	u16 : Generator(U16)
	u16 = |State.(inner)|
		match inner {
			Xoshiro(x) => {
				{ value, state } = Xoshiro.u16(x)
				{ value, state: State.(Xoshiro(state)) }
			}
			Pcg(p) => {
				{ value, state } = Pcg.u16(p)
				{ value, state: State.(Pcg(state)) }
			}
			Philox(ph) => {
				{ value, state } = Philox.u16(ph)
				{ value, state: State.(Philox(state)) }
			}
		}

	## Construct a `Generator` for 16-bit unsigned integers between two bounds (inclusive).
	bounded_u16 : U16, U16 -> Generator(U16)
	bounded_u16 = |x, y| dispatch(Xoshiro.bounded_u16(x, y), Pcg.bounded_u16(x, y), Philox.bounded_u16(x, y))

	## A `Generator` for the full range of 16-bit signed integers.
	i16 : Generator(I16)
	i16 = |State.(inner)|
		match inner {
			Xoshiro(x) => {
				{ value, state } = Xoshiro.i16(x)
				{ value, state: State.(Xoshiro(state)) }
			}
			Pcg(p) => {
				{ value, state } = Pcg.i16(p)
				{ value, state: State.(Pcg(state)) }
			}
			Philox(ph) => {
				{ value, state } = Philox.i16(ph)
				{ value, state: State.(Philox(state)) }
			}
		}

	## Construct a `Generator` for 16-bit signed integers between two bounds (inclusive).
	bounded_i16 : I16, I16 -> Generator(I16)
	bounded_i16 = |x, y| dispatch(Xoshiro.bounded_i16(x, y), Pcg.bounded_i16(x, y), Philox.bounded_i16(x, y))

	## A `Generator` for the full range of 32-bit unsigned integers.
	u32 : Generator(U32)
	u32 = |State.(inner)|
		match inner {
			Xoshiro(x) => {
				{ value, state } = Xoshiro.u32(x)
				{ value, state: State.(Xoshiro(state)) }
			}
			Pcg(p) => {
				{ value, state } = Pcg.u32(p)
				{ value, state: State.(Pcg(state)) }
			}
			Philox(ph) => {
				{ value, state } = Philox.u32(ph)
				{ value, state: State.(Philox(state)) }
			}
		}

	## Construct a `Generator` for 32-bit unsigned integers between two bounds (inclusive).
	bounded_u32 : U32, U32 -> Generator(U32)
	bounded_u32 = |x, y| dispatch(Xoshiro.bounded_u32(x, y), Pcg.bounded_u32(x, y), Philox.bounded_u32(x, y))

	## A `Generator` for the full range of 32-bit signed integers.
	i32 : Generator(I32)
	i32 = |State.(inner)|
		match inner {
			Xoshiro(x) => {
				{ value, state } = Xoshiro.i32(x)
				{ value, state: State.(Xoshiro(state)) }
			}
			Pcg(p) => {
				{ value, state } = Pcg.i32(p)
				{ value, state: State.(Pcg(state)) }
			}
			Philox(ph) => {
				{ value, state } = Philox.i32(ph)
				{ value, state: State.(Philox(state)) }
			}
		}

	## Construct a `Generator` for 32-bit signed integers between two bounds (inclusive).
	bounded_i32 : I32, I32 -> Generator(I32)
	bounded_i32 = |x, y| dispatch(Xoshiro.bounded_i32(x, y), Pcg.bounded_i32(x, y), Philox.bounded_i32(x, y))

	## A `Generator` for the full range of 64-bit unsigned integers.
	u64 : Generator(U64)
	u64 = |State.(inner)|
		match inner {
			Xoshiro(x) => {
				{ value, state } = Xoshiro.u64(x)
				{ value, state: State.(Xoshiro(state)) }
			}
			Pcg(p) => {
				{ value, state } = Pcg.u64(p)
				{ value, state: State.(Pcg(state)) }
			}
			Philox(ph) => {
				{ value, state } = Philox.u64(ph)
				{ value, state: State.(Philox(state)) }
			}
		}

	## Construct a `Generator` for 64-bit unsigned integers between two bounds (inclusive).
	bounded_u64 : U64, U64 -> Generator(U64)
	bounded_u64 = |x, y| dispatch(Xoshiro.bounded_u64(x, y), Pcg.bounded_u64(x, y), Philox.bounded_u64(x, y))

	## A `Generator` for the full range of 64-bit signed integers.
	i64 : Generator(I64)
	i64 = |State.(inner)|
		match inner {
			Xoshiro(x) => {
				{ value, state } = Xoshiro.i64(x)
				{ value, state: State.(Xoshiro(state)) }
			}
			Pcg(p) => {
				{ value, state } = Pcg.i64(p)
				{ value, state: State.(Pcg(state)) }
			}
			Philox(ph) => {
				{ value, state } = Philox.i64(ph)
				{ value, state: State.(Philox(state)) }
			}
		}

	## Construct a `Generator` for 64-bit signed integers between two bounds (inclusive).
	bounded_i64 : I64, I64 -> Generator(I64)
	bounded_i64 = |x, y| dispatch(Xoshiro.bounded_i64(x, y), Pcg.bounded_i64(x, y), Philox.bounded_i64(x, y))

	## `Generator` for an `F32` in `[lo, hi)` (excluding `hi`).
	##
	## Prefer `bounded_*` integer generators if you intend to convert to an integer.
	f32 : F32, F32 -> Generator(F32)
	f32 = |lo, hi| dispatch(Xoshiro.f32(lo, hi), Pcg.f32(lo, hi), Philox.f32(lo, hi))

	## `Generator` for an `F64` in `[lo, hi)` (excluding `hi`).
	##
	## Prefer `bounded_*` integer generators if you intend to convert to an integer.
	f64 : F64, F64 -> Generator(F64)
	f64 = |lo, hi| dispatch(Xoshiro.f64(lo, hi), Pcg.f64(lo, hi), Philox.f64(lo, hi))

	## `Generator` for an `F64` strictly inside `(0.0, 1.0)` on `[2^-53, 1 - 2^-53]`.
	##
	## Never returns `0.0` or `1.0`, making it safe for logarithms and inverse CDFs.
	unit_open_f64 : Generator(F64)
	unit_open_f64 = |State.(inner)|
		match inner {
			Xoshiro(x) => {
				{ value, state } = Xoshiro.unit_open_f64(x)
				{ value, state: State.(Xoshiro(state)) }
			}
			Pcg(p) => {
				{ value, state } = Pcg.unit_open_f64(p)
				{ value, state: State.(Pcg(state)) }
			}
			Philox(ph) => {
				{ value, state } = Philox.unit_open_f64(ph)
				{ value, state: State.(Philox(state)) }
			}
		}

	## Standard normal distribution N(0, 1) using one open-interval uniform draw.
	standard_normal : Generator(F64)
	standard_normal = Distributions.standard_normal(unit_open_f64)

	## Standard exponential distribution Exp(1) using one open-interval uniform draw.
	standard_exponential : Generator(F64)
	standard_exponential = Distributions.standard_exponential(unit_open_f64)

	## Bernoulli trial returning `True` with probability `p` in `[0.0, 1.0]`.
	bernoulli : F64 -> Try(Generator(Bool), [InvalidProbability])
	bernoulli = |p| Distributions.bernoulli(unit_open_f64, p)

	## Geometric distribution counting failures before the first success (`p` in `(0.0, 1.0]`).
	geometric : F64 -> Try(Generator(U64), [InvalidProbability])
	geometric = |p| Distributions.geometric(unit_open_f64, p)

	## Normal (Gaussian) distribution with optional truncation.
	##
	## Defaults to `mean: 0.0`, `std_dev: 1.0`, `bounds: Unbounded`. Returns
	## `Err(InvalidParams)` for non-finite parameters, `std_dev <= 0.0`, or
	## invalid bounds, and `Err(TruncationMassTooSmall)` if the truncated
	## interval retains less than `1e-12` probability mass.
	##
	## ```roc
	## latency = Random.normal({ mean: 50.0, std_dev: 8.0, bounds: Above(0.0) })?
	## ```
	normal : NormalConfig -> Try(Generator(F64), [InvalidParams, TruncationMassTooSmall])
	normal = |config| Distributions.normal(unit_open_f64, config)

	## Log-normal distribution (`exp(N(mu, sigma^2))`) with optional truncation.
	##
	## Defaults to `mu: 0.0`, `sigma: 1.0`, `bounds: Unbounded`. Truncation
	## bounds must satisfy `0.0 <= lo < hi`.
	##
	## ```roc
	## size = Random.log_normal({ mu: 2.0, sigma: 0.5 })?
	## ```
	log_normal : LogNormalConfig -> Try(Generator(F64), [InvalidParams, TruncationMassTooSmall])
	log_normal = |config| Distributions.log_normal(unit_open_f64, config)

	## Exponential distribution with `rate > 0.0` (mean `1.0 / rate`).
	##
	## Defaults to `rate: 1.0`. Returns `Err(InvalidRate)` if `rate <= 0.0` or
	## non-finite.
	##
	## ```roc
	## wait_secs = Random.exponential({ rate: 0.25 })?
	## ```
	exponential : ExponentialConfig -> Try(Generator(F64), [InvalidRate])
	exponential = |config| Distributions.exponential(unit_open_f64, config)

	## Triangular distribution on `[lo, hi]` with peak `mode` and optional truncation.
	##
	## Defaults to `lo: 0.0`, `hi: 1.0`, `mode: 0.5`, `bounds: Unbounded`.
	## Requires finite `lo <= mode <= hi` with `lo < hi`.
	##
	## ```roc
	## duration = Random.triangular({ lo: 1.0, mode: 3.0, hi: 8.0 })?
	## ```
	triangular : TriangularConfig -> Try(Generator(F64), [InvalidParams, TruncationMassTooSmall])
	triangular = |config| Distributions.triangular(unit_open_f64, config)

	## Gamma distribution with `shape > 0.0` and `scale > 0.0` (default `1.0`).
	##
	## Uses Marsaglia-Tsang with a `shape < 1.0` boost. Mean is `shape * scale`.
	##
	## ```roc
	## amount = Random.gamma({ shape: 2.5, scale: 4.0 })?
	## ```
	gamma : GammaConfig -> Try(Generator(F64), [InvalidParams])
	gamma = |config| Distributions.gamma(unit_open_f64, config)

	## Beta distribution on `(0.0, 1.0)` with `alpha > 0.0` and `beta > 0.0`.
	##
	## Mean is `alpha / (alpha + beta)`.
	##
	## ```roc
	## click_rate = Random.beta({ alpha: 2.0, beta: 8.0 })?
	## ```
	beta : BetaConfig -> Try(Generator(F64), [InvalidParams])
	beta = |config| Distributions.beta(unit_open_f64, config)

	## Poisson count distribution with optional `[min, max]` truncation.
	##
	## Uses a mode-centred ratio-recurrence CDF table (`O(log K)` per draw, zero
	## per-draw allocations, no `e^-lambda` underflow). Returns `Err(EmptySupport)`
	## if `min > max` or `lambda == 0.0` with `min > 0`, and `Err(SupportTooWide)`
	## if the active support exceeds 1,048,576 entries.
	##
	## ```roc
	## arrivals = Random.poisson({ lambda: 3.5, min: 1 })?
	## ```
	poisson : PoissonConfig -> Try(Generator(U64), [InvalidParams, EmptySupport, SupportTooWide])
	poisson = |config| Distributions.poisson(unit_open_f64, config)

	## Binomial count distribution over `trials` with success `probability` in `[0.0, 1.0]`.
	##
	## Supports optional `[min, max]` truncation.
	##
	## ```roc
	## heads = Random.binomial({ trials: 10, probability: 0.5 })?
	## ```
	binomial : BinomialConfig -> Try(Generator(U64), [InvalidParams, EmptySupport, SupportTooWide])
	binomial = |config| Distributions.binomial(unit_open_f64, config)

	## Mixture combinator selecting one `Generator` in `O(log K)` by relative weight.
	##
	## Weights must be finite and non-negative with a positive finite sum;
	## zero-weight components are never selected.
	##
	## ```roc
	## mixed = Random.weighted(
	##     { weight: 3.0, generator: Random.bounded_u32(1, 10) },
	##     [{ weight: 1.0, generator: Random.bounded_u32(100, 200) }],
	## )?
	## ```
	weighted : { weight : F64, generator : Generator(a) }, List({ weight : F64, generator : Generator(a) }) -> Try(Generator(a), [InvalidWeights])
	weighted = |first, rest| Distributions.weighted(unit_open_f64, first, rest)

	## Mixture combinator over a list of weighted generators.
	##
	## Returns `Err(ListWasEmpty)` if `entries` is empty or `Err(InvalidWeights)`
	## if any weight is negative/non-finite or the total weight is not positive.
	weighted_try : List({ weight : F64, generator : Generator(a) }) -> Try(Generator(a), [ListWasEmpty, InvalidWeights])
	weighted_try = |entries| Distributions.weighted_try(unit_open_f64, entries)

	## Choose uniformly from `first` and `rest` (always non-empty).
	##
	## ```roc
	## suit = Random.choice("Hearts", ["Diamonds", "Clubs", "Spades"])
	## ```
	choice : a, List(a) -> Generator(a)
	choice = |first, rest| {
		index_gen = bounded_u64(0, rest.len())

		|state| {
			{ value: choice_index, state: next_state } = index_gen(state)
			value =
				if choice_index == 0 {
					first
				} else {
					match rest.get(choice_index - 1) {
						Ok(item) => item
						Err(OutOfBounds) => crash "Random.choice: index out of bounds"
					}
				}
			{ value, state: next_state }
		}
	}

	## Choose uniformly from `items`, returning `Err(ListWasEmpty)` if empty.
	choice_try : List(a) -> Try(Generator(a), [ListWasEmpty])
	choice_try = |items|
		match items {
			[] => Err(ListWasEmpty)
			[first, .. as rest] => Ok(choice(first, rest))
		}

	## Choose from weighted items in `O(log K)` per draw using a precomputed table.
	##
	## Weights are relative and do not need to sum to `1.0`. Zero-weight items
	## are never selected when any positive weight exists; if all weights are
	## zero, falls back to uniform choice.
	##
	## ```roc
	## rarity = Random.choice_weighted(("Common", 70.0), [("Rare", 25.0), ("Epic", 5.0)])
	## ```
	choice_weighted : (a, F64), List((a, F64)) -> Generator(a)
	choice_weighted = |first, rest| Core.choice_weighted_with(first, rest, f64, below_u64)

	## Choose from a list of weighted items, returning `Err(ListWasEmpty)` if empty.
	choice_weighted_try : List((a, F64)) -> Try(Generator(a), [ListWasEmpty])
	choice_weighted_try = |items|
		match items {
			[] => Err(ListWasEmpty)
			[first, .. as rest] => Ok(choice_weighted(first, rest))
		}
}

# Internal helpers -------------------------------------------------------------

dispatch : Xoshiro.Generator(a), Pcg.Generator(a), Philox.Generator(a) -> Random.Generator(a)
dispatch = |xoshiro_gen, pcg_gen, philox_gen|
	|Random.State.(inner)|
		match inner {
			Xoshiro(x) => {
				{ value, state } = xoshiro_gen(x)
				{ value, state: Random.State.(Xoshiro(state)) }
			}
			Pcg(p) => {
				{ value, state } = pcg_gen(p)
				{ value, state: Random.State.(Pcg(state)) }
			}
			Philox(ph) => {
				{ value, state } = philox_gen(ph)
				{ value, state: Random.State.(Philox(state)) }
			}
		}

below_u64 : U64 -> Random.Generator(U64)
below_u64 = |range|
	if range <= 1 {
		Random.static(0)
	} else {
		Random.bounded_u64(0, range - 1)
	}

default_pcg_sequence_id : U32
default_pcg_sequence_id = U32.shr_zf_wrap(2_891_336_453, 1)

splitmix64_gamma : U64
splitmix64_gamma = 0x9e37_79b9_7f4a_7c15

splitmix64_mix : U64 -> U64
splitmix64_mix = |x| {
	z1 = x.bitwise_xor(x.shr_zf_wrap(30)).times_wrap(0xbf58_476d_1ce4_e5b9)
	z2 = z1.bitwise_xor(z1.shr_zf_wrap(27)).times_wrap(0x94d0_49bb_1331_11eb)
	z2.bitwise_xor(z2.shr_zf_wrap(31))
}

# Mix `seed` and non-zero `stream` into an independent 64-bit seed in O(1) time.
mix_seed_and_stream : U64, U64 -> U64
mix_seed_and_stream = |seed, stream| {
	seed_mixed = splitmix64_mix(seed.plus_wrap(splitmix64_gamma))
	stream_mixed = splitmix64_mix(stream.times_wrap(0xbf58_476d_1ce4_e5b9).plus_wrap(splitmix64_gamma))
	seed_mixed.bitwise_xor(stream_mixed)
}

# Tests ------------------------------------------------------------------------

test_many_seeds : (U64 -> Bool) -> Bool
test_many_seeds = |predicate| {
	var $ok = True
	for seed_num in 0.U64..<100 {
		$ok = $ok and predicate(seed_num)
	}
	$ok
}

## Default Random.init matches Advanced.Xoshiro bit for bit.
expect {
	default_vals = Random.list(Random.u64, 5)(Random.init({ seed: 42 })).value
	xoshiro_vals = Xoshiro.list(Xoshiro.u64, 5)(Xoshiro.seed(42)).value
	default_vals == xoshiro_vals
}

## Random.init with algorithm: Pcg matches Advanced.Pcg bit for bit.
expect {
	pcg_via_front_door = Random.list(Random.u32, 6)(Random.init({ seed: 42, algorithm: Pcg })).value
	pcg_direct = Pcg.list(Pcg.u32, 6)(Pcg.seed(42)).value
	pcg_via_front_door == pcg_direct
}

## Random.init with algorithm: Philox matches Advanced.Philox bit for bit.
expect {
	philox_via_front_door = Random.list(Random.u64, 6)(Random.init({ seed: 42, algorithm: Philox })).value
	philox_direct = Philox.list(Philox.u64, 6)(Philox.seed(42)).value
	philox_via_front_door == philox_direct
}

## Distinct streams and next_stream produce independent sequences for all algorithms.
expect {
	s0 = Random.init({ seed: 42 })
	s1 = Random.init({ seed: 42, stream: 1 })
	s2 = s0.next_stream()
	p0 = Random.init({ seed: 42, algorithm: Pcg })
	p1 = Random.init({ seed: 42, algorithm: Pcg, stream: 1 })
	p2 = p0.next_stream()
	ph0 = Random.init({ seed: 42, algorithm: Philox })
	ph1 = Random.init({ seed: 42, algorithm: Philox, stream: 1 })
	ph2 = ph0.next_stream()

	v0 = Random.list(Random.u64, 4)(s0).value
	v1 = Random.list(Random.u64, 4)(s1).value
	v2 = Random.list(Random.u64, 4)(s2).value
	pv0 = Random.list(Random.u32, 4)(p0).value
	pv1 = Random.list(Random.u32, 4)(p1).value
	pv2 = Random.list(Random.u32, 4)(p2).value
	phv0 = Random.list(Random.u64, 4)(ph0).value
	phv1 = Random.list(Random.u64, 4)(ph1).value
	phv2 = Random.list(Random.u64, 4)(ph2).value

	v0 != v1 and v0 != v2 and v1 != v2
		and pv0 != pv1 and pv0 != pv2
		and phv0 != phv1 and phv1 == phv2
}

## Record builder and Random.list agree in values and resulting state.
expect {
	initial = Random.init({ seed: 33 })
	record_gen = {
		n1: Random.u32,
		n2: Random.u32,
		n3: Random.u32,
		n4: Random.u32,
	}.Random

	record = record_gen(initial)
	{ n1, n2, n3, n4 } = record.value
	listed = Random.list(Random.u32, 4)(initial)

	[n1, n2, n3, n4] == listed.value and record.state == listed.state
}

## Bounded integer generators respect bounds for all algorithms across many seeds.
expect {
	check_bounds = |algorithm|
		test_many_seeds(
			|s| {
				st = Random.init({ seed: s, algorithm })
				a = Random.step(st, Random.bounded_u8(1, 6)).value
				b = Random.step(st, Random.bounded_i16(-300, 300)).value
				c = Random.step(st, Random.bounded_u32(10, 20)).value
				d = Random.step(st, Random.bounded_i64(-1000, 1000)).value
				a >= 1 and a <= 6
					and b >= -300 and b <= 300
					and c >= 10 and c <= 20
					and d >= -1000 and d <= 1000
			},
		)

	check_bounds(Xoshiro) and check_bounds(Pcg) and check_bounds(Philox)
}

## Reversed integer bounds produce identical outputs and states.
expect test_many_seeds(
	|s| {
		st = Random.init({ seed: s })
		Random.step(st, Random.bounded_i32(-50, 50)) == Random.step(st, Random.bounded_i32(50, -50))
	},
)

## Full-range integer bounds never overflow for any algorithm.
expect {
	for algorithm in [Xoshiro, Pcg, Philox] {
		st = Random.init({ seed: 6, algorithm })
		_ = Random.bounded_u32(U32.lowest, U32.highest)(st)
		_ = Random.bounded_i32(I32.lowest, I32.highest)(st)
		_ = Random.bounded_u64(U64.lowest, U64.highest)(st)
		_ = Random.bounded_i64(I64.lowest, I64.highest)(st)
	}
	True
}

## Float generators stay within [lo, hi) for all algorithms.
expect {
	check_floats = |algorithm|
		test_many_seeds(
			|s| {
				st = Random.init({ seed: s, algorithm })
				x32 = Random.step(st, Random.f32(-0.1, 0.2)).value
				x64 = Random.step(st, Random.f64(-1000.0, 5000.0)).value
				u = Random.step(st, Random.unit_open_f64).value
				x32 >= -0.1 and x32 < 0.2 and x64 >= -1000.0 and x64 < 5000.0 and u > 0.0 and u < 1.0
			},
		)

	check_floats(Xoshiro) and check_floats(Pcg) and check_floats(Philox)
}

## Shuffle preserves elements and permutes a 100-item list.
expect {
	items = (0..<100).iter().collect()
	expected_sum = items.sum()

	test_many_seeds(
		|s| {
			{ value: shuffled, .. } = Random.shuffle(items)(Random.init({ seed: s }))
			shuffled.sum() == expected_sum and shuffled != items
		},
	)
}

## choice, choice_try, choice_weighted, and choice_weighted_try handle empty lists, zero weights, and all-zero fallback.
expect {
	empty_try : Try(Random.Generator(U8), [ListWasEmpty])
	empty_try = Random.choice_try([])
	empty_weighted : Try(Random.Generator(U8), [ListWasEmpty])
	empty_weighted = Random.choice_weighted_try([])

	picked = Random.list(Random.choice(A, [B, C]), 100)(Random.init({ seed: 0 })).value |> Set.from_list
	weighted = Random.list(Random.choice_weighted((A, 0.0), [(B, 1.0), (C, 1.0)]), 100)(Random.init({ seed: 0 })).value |> Set.from_list
	all_zero = Random.list(Random.choice_weighted((A, 0.0), [(B, 0.0)]), 20)(Random.init({ seed: 0 })).value |> Set.from_list

	empty_try.is_err()
		and empty_weighted.is_err()
		and [A, B, C].all(|x| picked.contains(x))
		and !(weighted.contains(A))
		and weighted.contains(B)
		and weighted.contains(C)
		and all_zero.contains(A)
		and all_zero.contains(B)
}

## chain feeds the first generator's output into the next generator.
expect {
	gen = Random.chain(Random.static(3), |count| Random.list(Random.static(4), count))
	gen(Random.init({ seed: 0 })).value == [4, 4, 4]
}

## from_xoshiro, from_pcg, and from_philox match direct Advanced state outputs.
expect {
	x = Xoshiro.seed(7).jump()
	p = Pcg.seed(7).fast_forward(5)
	ph = Philox.seed(7).seek(9)
	Random.step(Random.from_xoshiro(x), Random.u64).value == Xoshiro.step(x, Xoshiro.u64).value
		and Random.step(Random.from_pcg(p), Random.u32).value == Pcg.step(p, Pcg.u32).value
		and Random.step(Random.from_philox(ph), Random.u64).value == Philox.step(ph, Philox.u64).value
}

## Baseline non-uniform distribution constructors work through Random with defaulted props.
expect {
	state = Random.init({ seed: 42 })
	norm_gen = Random.normal({ mean: 10.0, std_dev: 2.0 })?
	trunc_norm = Random.normal({ bounds: Between({ lo: -1.0, hi: 1.0 }) })?
	exp_gen = Random.exponential({})?
	tri_gen = Random.triangular({})?
	gam_gen = Random.gamma({ shape: 2.0 })?
	bet_gen = Random.beta({ alpha: 2.0, beta: 5.0 })?
	pois_gen = Random.poisson({ lambda: 4.5, min: 1 })?
	bin_gen = Random.binomial({ trials: 10, probability: 0.3 })?
	bern_gen = Random.bernoulli(0.5)?
	geom_gen = Random.geometric(0.25)?
	mix_gen = Random.weighted({ weight: 1.0, generator: Random.static(1.U64) }, [{ weight: 3.0, generator: Random.static(2.U64) }])?

	nv = Random.step(state, norm_gen).value
	tv = Random.step(state, trunc_norm).value
	ev = Random.step(state, exp_gen).value
	trv = Random.step(state, tri_gen).value
	gv = Random.step(state, gam_gen).value
	bv = Random.step(state, bet_gen).value
	poiv = Random.step(state, pois_gen).value
	binv = Random.step(state, bin_gen).value
	_ = Random.step(state, bern_gen).value
	_ = Random.step(state, geom_gen).value
	mv = Random.step(state, mix_gen).value

	nv.is_finite()
		and tv >= -1.0 and tv <= 1.0
		and ev >= 0.0 and ev.is_finite()
		and trv >= 0.0 and trv <= 1.0
		and gv >= 0.0 and gv.is_finite()
		and bv >= 0.0 and bv <= 1.0
		and poiv >= 1
		and binv <= 10
		and (mv == 1 or mv == 2)
}

## Front-door generators match Advanced.{Xoshiro, Pcg, Philox} bit for bit.
expect {
	rx = Random.init({ seed: 42 })
	ax = Xoshiro.seed(42)
	rp = Random.init({ seed: 42, algorithm: Pcg })
	ap = Pcg.seed(42)
	rph = Random.init({ seed: 42, algorithm: Philox })
	aph = Philox.seed(42)

	items = [10.U64, 20, 30, 40, 50]
	weights = [(1.U64, 0.0), (2, 1.5), (3, 0.0), (4, 3.25), (5, 0.25)]
	all_pos_weights = [(1.U64, 2.0), (2, 1.5), (3, 4.0), (4, 3.25)]

	x_ok =
		Random.list(Random.u8, 8)(rx).value == Xoshiro.list(Xoshiro.u8, 8)(ax).value
			and Random.list(Random.i8, 8)(rx).value == Xoshiro.list(Xoshiro.i8, 8)(ax).value
			and Random.list(Random.u16, 8)(rx).value == Xoshiro.list(Xoshiro.u16, 8)(ax).value
			and Random.list(Random.i16, 8)(rx).value == Xoshiro.list(Xoshiro.i16, 8)(ax).value
			and Random.list(Random.i32, 8)(rx).value == Xoshiro.list(Xoshiro.i32, 8)(ax).value
			and Random.list(Random.i64, 8)(rx).value == Xoshiro.list(Xoshiro.i64, 8)(ax).value
			and Random.list(Random.bounded_u8(1, 6), 16)(rx).value == Xoshiro.list(Xoshiro.bounded_u8(1, 6), 16)(ax).value
			and Random.list(Random.bounded_i8(-10, 10), 16)(rx).value == Xoshiro.list(Xoshiro.bounded_i8(-10, 10), 16)(ax).value
			and Random.list(Random.bounded_u16(10, 1000), 16)(rx).value == Xoshiro.list(Xoshiro.bounded_u16(10, 1000), 16)(ax).value
			and Random.list(Random.bounded_i16(-500, 500), 16)(rx).value == Xoshiro.list(Xoshiro.bounded_i16(-500, 500), 16)(ax).value
			and Random.list(Random.bounded_u32(1, 100_000), 16)(rx).value == Xoshiro.list(Xoshiro.bounded_u32(1, 100_000), 16)(ax).value
			and Random.list(Random.bounded_i32(-50_000, 50_000), 16)(rx).value == Xoshiro.list(Xoshiro.bounded_i32(-50_000, 50_000), 16)(ax).value
			and Random.list(Random.bounded_u64(1, 1000), 16)(rx).value == Xoshiro.list(Xoshiro.bounded_u64(1, 1000), 16)(ax).value
			and Random.list(Random.bounded_i64(-1000, 1000), 16)(rx).value == Xoshiro.list(Xoshiro.bounded_i64(-1000, 1000), 16)(ax).value
			and Random.list(Random.unit_open_f64, 8)(rx).value == Xoshiro.list(Xoshiro.unit_open_f64, 8)(ax).value
			and Random.shuffle(items)(rx).value == Xoshiro.shuffle(items)(ax).value
			and Random.list(Random.choice(0.U64, items), 16)(rx).value == Xoshiro.list(Xoshiro.choice(0.U64, items), 16)(ax).value
			and Random.step(rx, Random.choice(99.U64, [])).state == Random.from_xoshiro(Xoshiro.step(ax, Xoshiro.choice(99.U64, [])).state)
			and Random.list(Random.choice_weighted((0.U64, 0.5), weights), 16)(rx).value == Xoshiro.list(Xoshiro.choice_weighted((0.U64, 0.5), weights), 16)(ax).value
			and Random.list(Random.choice_weighted((0.U64, 1.0), all_pos_weights), 16)(rx).value == Xoshiro.list(Xoshiro.choice_weighted((0.U64, 1.0), all_pos_weights), 16)(ax).value

	p_ok =
		Random.list(Random.bounded_u8(1, 6), 16)(rp).value == Pcg.list(Pcg.bounded_u8(1, 6), 16)(ap).value
			and Random.list(Random.bounded_i8(-10, 10), 16)(rp).value == Pcg.list(Pcg.bounded_i8(-10, 10), 16)(ap).value
			and Random.list(Random.bounded_u16(10, 1000), 16)(rp).value == Pcg.list(Pcg.bounded_u16(10, 1000), 16)(ap).value
			and Random.list(Random.bounded_i16(-500, 500), 16)(rp).value == Pcg.list(Pcg.bounded_i16(-500, 500), 16)(ap).value
			and Random.list(Random.bounded_u32(1, 100_000), 16)(rp).value == Pcg.list(Pcg.bounded_u32(1, 100_000), 16)(ap).value
			and Random.list(Random.bounded_i32(-50_000, 50_000), 16)(rp).value == Pcg.list(Pcg.bounded_i32(-50_000, 50_000), 16)(ap).value
			and Random.list(Random.bounded_u64(1, 1000), 16)(rp).value == Pcg.list(Pcg.bounded_u64(1, 1000), 16)(ap).value
			and Random.list(Random.bounded_i64(-1000, 1000), 16)(rp).value == Pcg.list(Pcg.bounded_i64(-1000, 1000), 16)(ap).value
			and Random.list(Random.unit_open_f64, 8)(rp).value == Pcg.list(Pcg.unit_open_f64, 8)(ap).value
			and Random.shuffle(items)(rp).value == Pcg.shuffle(items)(ap).value
			and Random.list(Random.choice(0.U64, items), 16)(rp).value == Pcg.list(Pcg.choice(0.U64, items), 16)(ap).value
			and Random.step(rp, Random.choice(99.U64, [])).state == Random.from_pcg(Pcg.step(ap, Pcg.choice(99.U64, [])).state)
			and Random.list(Random.choice_weighted((0.U64, 0.5), weights), 16)(rp).value == Pcg.list(Pcg.choice_weighted((0.U64, 0.5), weights), 16)(ap).value

	ph_ok =
		Random.list(Random.bounded_u8(1, 6), 16)(rph).value == Philox.list(Philox.bounded_u8(1, 6), 16)(aph).value
			and Random.list(Random.bounded_i8(-10, 10), 16)(rph).value == Philox.list(Philox.bounded_i8(-10, 10), 16)(aph).value
			and Random.list(Random.bounded_u16(10, 1000), 16)(rph).value == Philox.list(Philox.bounded_u16(10, 1000), 16)(aph).value
			and Random.list(Random.bounded_i16(-500, 500), 16)(rph).value == Philox.list(Philox.bounded_i16(-500, 500), 16)(aph).value
			and Random.list(Random.bounded_u32(1, 100_000), 16)(rph).value == Philox.list(Philox.bounded_u32(1, 100_000), 16)(aph).value
			and Random.list(Random.bounded_i32(-50_000, 50_000), 16)(rph).value == Philox.list(Philox.bounded_i32(-50_000, 50_000), 16)(aph).value
			and Random.list(Random.bounded_u64(1, 1000), 16)(rph).value == Philox.list(Philox.bounded_u64(1, 1000), 16)(aph).value
			and Random.list(Random.bounded_i64(-1000, 1000), 16)(rph).value == Philox.list(Philox.bounded_i64(-1000, 1000), 16)(aph).value
			and Random.list(Random.unit_open_f64, 8)(rph).value == Philox.list(Philox.unit_open_f64, 8)(aph).value
			and Random.shuffle(items)(rph).value == Philox.shuffle(items)(aph).value
			and Random.list(Random.choice(0.U64, items), 16)(rph).value == Philox.list(Philox.choice(0.U64, items), 16)(aph).value
			and Random.step(rph, Random.choice(99.U64, [])).state == Random.from_philox(Philox.step(aph, Philox.choice(99.U64, [])).state)
			and Random.list(Random.choice_weighted((0.U64, 0.5), weights), 16)(rph).value == Philox.list(Philox.choice_weighted((0.U64, 0.5), weights), 16)(aph).value

	x_ok and p_ok and ph_ok
}
