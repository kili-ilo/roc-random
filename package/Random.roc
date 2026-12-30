import Core
import Distributions
import Math
import Pcg
import Philox
import Xoshiro

## Generate repeatable values from a seed. Use `step` for the first draw and
## `next` to continue from the resulting state.
##
## ```roc
## import rand.Random
##
## die = Random.bounded_u8(1, 6)
## first = Random.step(Random.init({ seed: 1234 }), die)
## second = Random.next(first, die)
## expect [first.value, second.value] == [5, 3]
## ```
##
## `init` defaults to xoshiro256++ on stream 0. See [Config](#Random.Config)
## to choose a generator or split work across streams.
##
## Examples below assume `import rand.Random`. A trailing `?` propagates
## a constructor error to the enclosing function.
##
## Do not use these generators for cryptographic keys, tokens or secrets.
Random :: [].{

	## Use a specific generator for operations such as jumping or seeking.
	## Import the module directly to keep its name short.
	##
	## ```roc
	## import rand.Random.Advanced.Philox
	##
	## state = Philox.seed(42).seek(1000)
	## word = Philox.step(state, Philox.u64).value
	## ```
	##
	## [Distributions](#Random.Advanced.Distributions) accepts a uniform source
	## of your choice. [Math](#Random.Advanced.Math) evaluates probabilities
	## without consuming random draws.
	Advanced :: [].{

		## Use xoshiro256++ for 64-bit draws. Call `jump` to space workers
		## 2^128 steps apart or `long_jump` to space groups 2^192 steps apart.
		##
		## ```roc
		## import rand.Random.Advanced.Xoshiro
		##
		## worker = Xoshiro.seed(42).jump()
		## word = Xoshiro.step(worker, Xoshiro.u64).value
		## ```
		Xoshiro : Xoshiro

		## Use PCG RXS-M-XS 32/32 to replay a 32-bit sequence. Count positions
		## in 32-bit steps. A single `u64` draw consumes two steps.
		##
		## ```roc
		## import rand.Random.Advanced.Pcg
		##
		## first = Pcg.step(Pcg.seed(42), Pcg.u32)
		## replay = Pcg.step(first.state.rewind(1), Pcg.u32)
		## expect replay == first
		## ```
		Pcg : Pcg

		## Use Philox-4x64-10 for numbered streams or constant-time access
		## to a position in a stream.
		##
		## ```roc
		## import rand.Random.Advanced.Philox
		##
		## worker = Philox.seed_stream(42, 3)
		## position = worker.seek(500)
		## ```
		Philox : Philox

		## Pass `Random.unit_open_f64` or a custom uniform source to a sampler.
		## The source must return values in `[2^-53, 1 - 2^-53]` and the next state.
		##
		## ```roc
		## import rand.Random
		## import rand.Random.Advanced.Distributions
		##
		## hours = Distributions.pert(
		##     Random.unit_open_f64,
		##     { lo: 2.0, mode: 4.0, hi: 12.0 },
		## )?
		## sample = Random.step(Random.init({ seed: 42 }), hours)
		## ```
		##
		## Call a `*_cdf` function to find the probability at or below a value.
		## Use `*_quantile` for the reverse calculation. Both return functions
		## you can reuse without a random source.
		Distributions : Distributions

		## Evaluate elementary and probability functions in binary64 arithmetic.
		## These functions use the same Roc implementations as the samplers.
		##
		## ```roc
		## import rand.Random.Advanced.Math
		##
		## cutoff = Math.norm_inv_cdf(0.975)?
		## coverage = Math.phi_diff(0.0 - cutoff, cutoff)
		## ```
		Math : Math
	}

	## Draw values with less ceremony. `Simple` wraps a `State` and
	## returns each value with the next `Simple` as a tuple. Pair it with
	## `var` to keep threading the state.
	##
	## ```roc
	## import rand.Random.Simple
	##
	## var $rng = Simple.seed(42)
	## (attack, $rng) = $rng.int(6, 12)
	## (pick, $rng) = $rng.choice(["Ada", "Bo", "Cy"])?
	## ```
	##
	## `Simple.seed` uses xoshiro256++ on stream 0, the same as
	## `Random.init({ seed })`. Methods that take arguments which can be
	## invalid return `Try`. To draw from any other generator, call `draw`.
	## To choose an algorithm or stream, build a `State` and wrap it with
	## `Simple.from_state`.
	Simple : Simple

	## Describe a draw. Combine fields with Roc's record-builder syntax,
	## then run the resulting generator with `Random.step`.
	##
	## ```roc
	## rgb = { red: Random.u8, green: Random.u8, blue: Random.u8 }.Random
	## color = Random.step(Random.init({ seed: 42 }), rgb).value
	## ```
	Generator(value) : State -> Generation(value)

	## A pseudorandom value paired with the updated `State`.
	Generation(value) : { value : value, state : State }

	## Choose the algorithm for `Random.init`.
	##
	## - `Xoshiro` (default) produces 64-bit words with a period of 2^256 - 1.
	## - `Pcg` produces 32-bit words with a period of 2^32 per variant.
	## - `Philox` produces four 64-bit words per counter value.
	Algorithm := [
		Xoshiro,
		Pcg,
		Philox,
	]

	## Only `seed` is required. The defaults are `algorithm: Xoshiro` and
	## `stream: 0`. At a fixed seed, each algorithm handles stream IDs differently.
	##
	## - Xoshiro assigns a distinct initial state to each ID. To fix the
	##   distance between workers, use successive `next_stream()` jumps.
	## - PCG uses the low 32 seed bits. IDs below 2^31 select distinct
	##   variants and adjust the starting position to separate aligned
	##   32-bit draws. Variants can still share output bits. IDs below
	##   2^63 select distinct starting states. Higher IDs can collide.
	## - Philox assigns a counter range to each ID. `next_stream()` moves
	##   to the next numbered ID, so assign that ID only once.
	##
	## ```roc
	## worker = Random.init({ seed: 42, algorithm: Philox, stream: 3 })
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

		## Compare two states with `==`. Equal states replay the same draws.
		##
		## ```roc
		## first = Random.init({ seed: 42 })
		## expect first == Random.init({ seed: 42, stream: 0 })
		## ```
		is_eq : _

		## Use states as keys in a `Dict` or members of a `Set`.
		##
		## ```roc
		## first = Random.init({ seed: 42 })
		## seen = Set.from_list([first, Random.step(first, Random.u32).state])
		## expect seen.len() == 2
		## ```
		to_hash : _

		## Derive another stream from this state.
		##
		## For `Xoshiro`, jumps 2^128 steps ahead (`Random.Advanced.Xoshiro.State.jump`).
		## For `Pcg`, derives a different state from the next two words.
		## For `Philox`, resets to the start of stream `k + 1` modulo 2^64.
		## This is the same coordinate used by `Random.init` with `stream: k + 1`.
		##
		## ```roc
		## first = Random.init({ seed: 42 })
		## second = first.next_stream()
		## ```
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

	## Start a sequence from a seed. The default is Xoshiro on stream 0.
	## Stream 0 matches the corresponding `Random.Advanced` seed constructor.
	##
	## ```roc
	## state = Random.init({ seed: 42 })
	## worker = Random.init({ seed: 42, algorithm: Philox, stream: 3 })
	## ```
	init : Config -> State
	init = |{ seed, algorithm, stream }|
		match algorithm {
			Xoshiro =>
				if stream == 0 {
					State.(Xoshiro(Xoshiro.seed(seed)))
				} else {
					State.(Xoshiro(Xoshiro.seed(mix_seed_and_stream(seed, stream))))
				}
			Pcg => State.(Pcg(pcg_stream(seed.to_u32_wrap(), stream)))
			Philox => State.(Philox(Philox.seed_stream(seed, stream)))
		}

	## Wrap a `Random.Advanced.Xoshiro.State` into a `Random.State`.
	##
	## ```roc
	## state = Random.from_xoshiro(Random.Advanced.Xoshiro.seed(42).jump())
	## ```
	from_xoshiro : Xoshiro.State -> State
	from_xoshiro = |state| State.(Xoshiro(state))

	## Wrap a `Random.Advanced.Pcg.State` into a `Random.State`.
	##
	## ```roc
	## state = Random.from_pcg(Random.Advanced.Pcg.seed(42).rewind(5))
	## ```
	from_pcg : Pcg.State -> State
	from_pcg = |state| State.(Pcg(state))

	## Wrap a `Random.Advanced.Philox.State` into a `Random.State`.
	##
	## ```roc
	## state = Random.from_philox(Random.Advanced.Philox.seed(42).seek(1000))
	## ```
	from_philox : Philox.State -> State
	from_philox = |state| State.(Philox(state))

	## Draw a value and return it with the updated state. Reusing the
	## original state repeats the draw.
	##
	## ```roc
	## die = Random.bounded_u8(1, 6)
	## { value: roll, state: after_roll } = Random.step(Random.init({ seed: 42 }), die)
	## ```
	step : State, Generator(value) -> Generation(value)
	step = Core.step

	## Use the state returned by the previous draw. The new generator
	## can produce a different type of value.
	##
	## ```roc
	## first = Random.step(Random.init({ seed: 42 }), Random.bool)
	## second = Random.next(first, Random.bounded_u8(1, 6))
	## ```
	next : Generation(_), Generator(value) -> Generation(value)
	next = Core.next

	## Return the same value on every draw and leave the state unchanged.
	##
	## ```roc
	## no_rain = Random.static(0.0)
	## ```
	static : value -> Generator(value)
	static = Core.static

	## Transform each draw without consuming any extra random values.
	##
	## ```roc
	## percent = Random.map(Random.bounded_u8(0, 100), |n| "${n.to_str()}%")
	## ```
	map : Generator(a), (a -> b) -> Generator(b)
	map = Core.map

	## Draw from the first generator, then the second, and combine their values.
	## Roc uses this operation for record builders such as `{ x, y }.Random`.
	##
	## ```roc
	## die = Random.bounded_u8(1, 6)
	## total = Random.map2(die, die, |a, b| a + b)
	## ```
	map2 : Generator(a), Generator(b), (a, b -> c) -> Generator(c)
	map2 = Core.map2

	## Use the first draw to choose the next generator.
	##
	## ```roc
	## length = Random.bounded_u64(1, 10)
	## bytes = Random.chain(length, |n| Random.list(Random.u8, n))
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
	## order = Random.shuffle(["Ada", "Bo", "Cy"])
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
	##
	## ```roc
	## heads = Random.step(Random.init({ seed: 42 }), Random.bool).value
	## ```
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
	##
	## ```roc
	## red = Random.step(Random.init({ seed: 42 }), Random.u8).value
	## ```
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
	##
	## ```roc
	## die = Random.bounded_u8(1, 6)
	## ```
	bounded_u8 : U8, U8 -> Generator(U8)
	bounded_u8 = |x, y| dispatch(Xoshiro.bounded_u8(x, y), Pcg.bounded_u8(x, y), Philox.bounded_u8(x, y))

	## A `Generator` for the full range of 8-bit signed integers.
	##
	## ```roc
	## offset = Random.step(Random.init({ seed: 42 }), Random.i8).value
	## ```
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
	##
	## ```roc
	## shift = Random.bounded_i8(-5, 5)
	## ```
	bounded_i8 : I8, I8 -> Generator(I8)
	bounded_i8 = |x, y| dispatch(Xoshiro.bounded_i8(x, y), Pcg.bounded_i8(x, y), Philox.bounded_i8(x, y))

	## A `Generator` for the full range of 16-bit unsigned integers.
	##
	## ```roc
	## word = Random.step(Random.init({ seed: 42 }), Random.u16).value
	## ```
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
	##
	## ```roc
	## port = Random.bounded_u16(8000, 9000)
	## ```
	bounded_u16 : U16, U16 -> Generator(U16)
	bounded_u16 = |x, y| dispatch(Xoshiro.bounded_u16(x, y), Pcg.bounded_u16(x, y), Philox.bounded_u16(x, y))

	## A `Generator` for the full range of 16-bit signed integers.
	##
	## ```roc
	## amplitude = Random.step(Random.init({ seed: 42 }), Random.i16).value
	## ```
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
	##
	## ```roc
	## sample = Random.bounded_i16(-1000, 1000)
	## ```
	bounded_i16 : I16, I16 -> Generator(I16)
	bounded_i16 = |x, y| dispatch(Xoshiro.bounded_i16(x, y), Pcg.bounded_i16(x, y), Philox.bounded_i16(x, y))

	## A `Generator` for the full range of 32-bit unsigned integers.
	##
	## ```roc
	## pixel = Random.step(Random.init({ seed: 42 }), Random.u32).value
	## ```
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
	##
	## ```roc
	## score = Random.bounded_u32(25, 75)
	## ```
	bounded_u32 : U32, U32 -> Generator(U32)
	bounded_u32 = |x, y| dispatch(Xoshiro.bounded_u32(x, y), Pcg.bounded_u32(x, y), Philox.bounded_u32(x, y))

	## A `Generator` for the full range of 32-bit signed integers.
	##
	## ```roc
	## position = Random.step(Random.init({ seed: 42 }), Random.i32).value
	## ```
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
	##
	## ```roc
	## coordinate = Random.bounded_i32(-100, 100)
	## ```
	bounded_i32 : I32, I32 -> Generator(I32)
	bounded_i32 = |x, y| dispatch(Xoshiro.bounded_i32(x, y), Pcg.bounded_i32(x, y), Philox.bounded_i32(x, y))

	## A `Generator` for the full range of 64-bit unsigned integers.
	##
	## ```roc
	## seed = Random.step(Random.init({ seed: 42 }), Random.u64).value
	## ```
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
	##
	## ```roc
	## index = Random.bounded_u64(0, 9999)
	## ```
	bounded_u64 : U64, U64 -> Generator(U64)
	bounded_u64 = |x, y| dispatch(Xoshiro.bounded_u64(x, y), Pcg.bounded_u64(x, y), Philox.bounded_u64(x, y))

	## A `Generator` for the full range of 64-bit signed integers.
	##
	## ```roc
	## delta = Random.step(Random.init({ seed: 42 }), Random.i64).value
	## ```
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
	##
	## ```roc
	## time_offset = Random.bounded_i64(-5000, 5000)
	## ```
	bounded_i64 : I64, I64 -> Generator(I64)
	bounded_i64 = |x, y| dispatch(Xoshiro.bounded_i64(x, y), Pcg.bounded_i64(x, y), Philox.bounded_i64(x, y))

	## Draw a float in `[lo, hi)`. NaN and infinite bounds give
	## `Err(NonFiniteBounds)`. Equal or reversed bounds give `Err(EmptyRange)`.
	##
	## ```roc
	## opacity = Random.f32(0.0, 1.0)?
	## ```
	f32 : F32, F32 -> Try(Generator(F32), [NonFiniteBounds, EmptyRange])
	f32 = |lo, hi| Core.f32_with(lo, hi, half_open_f32)

	## Draw a float in `[lo, hi)`. NaN and infinite bounds give
	## `Err(NonFiniteBounds)`. Equal or reversed bounds give `Err(EmptyRange)`.
	##
	## ```roc
	## angle = Random.f64(0.0, 360.0)?
	## ```
	f64 : F64, F64 -> Try(Generator(F64), [NonFiniteBounds, EmptyRange])
	f64 = |lo, hi| Core.f64_with(lo, hi, half_open_f64)

	## Draw a midpoint in `[2^-53, 1 - 2^-53]`. Both 0 and 1 are excluded,
	## so you can pass the result to a logarithm or an inverse CDF.
	##
	## ```roc
	## probability = Random.step(Random.init({ seed: 42 }), Random.unit_open_f64).value
	## ```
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
	##
	## ```roc
	## noise = Random.list(Random.standard_normal, 100)
	## ```
	standard_normal : Generator(F64)
	standard_normal = Distributions.standard_normal(unit_open_f64)

	## Standard exponential distribution Exp(1) using one open-interval uniform draw.
	##
	## ```roc
	## waits = Random.list(Random.standard_exponential, 10)
	## ```
	standard_exponential : Generator(F64)
	standard_exponential = Distributions.standard_exponential(unit_open_f64)

	## Return `True` with probability `p`. A NaN or a value outside
	## `[0, 1]` gives `Err(InvalidProbability)`.
	##
	## ```roc
	## heads = Random.bernoulli(0.5)?
	## ```
	bernoulli : F64 -> Try(Generator(Bool), [InvalidProbability])
	bernoulli = |p| Distributions.bernoulli(unit_open_f64, p)

	## Count failures before the first success. For `p = 1`, the count
	## is always zero. Returns `Err(InvalidProbability)` unless `0 < p <= 1`.
	##
	## ```roc
	## retries = Random.geometric(0.8)?
	## ```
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

	## Draw a positive value whose natural logarithm is normal.
	## `mu` and `sigma` describe the logarithm and default to 0 and 1.
	## Bounds apply to the output in its original units.
	##
	## Returns `Err(InvalidParams)` for non-finite parameters, non-positive
	## `sigma` or invalid bounds. Truncation must retain at least `1e-12`
	## of the probability mass.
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

	## Draw a proportion with mean `alpha / (alpha + beta)`. Both shapes
	## must be finite and positive. Extreme shapes can round to 0 or 1.
	##
	## ```roc
	## click_rate = Random.beta({ alpha: 2.0, beta: 8.0 })?
	## ```
	beta : BetaConfig -> Try(Generator(F64), [InvalidParams])
	beta = |config| Distributions.beta(unit_open_f64, config)

	## Draw an event count for a finite rate `lambda >= 0`. Both optional
	## bounds, `min` and `max`, are inclusive.
	##
	## Reversed bounds or excluding the only possible count at rate 0
	## give `Err(EmptySupport)`. A table that needs more than 1,048,576
	## entries gives `Err(SupportTooWide)`. Build it once for repeated draws.
	##
	## ```roc
	## arrivals = Random.poisson({ lambda: 3.5, min: 1 })?
	## ```
	poisson : PoissonConfig -> Try(Generator(U64), [InvalidParams, EmptySupport, SupportTooWide])
	poisson = |config| Distributions.poisson(unit_open_f64, config)

	## Count successes in `trials` attempts with the same `probability`
	## in `[0, 1]`. Optional `min` and `max` bounds include both ends.
	## If they exclude all possible counts, construction returns `Err(EmptySupport)`.
	##
	## ```roc
	## heads = Random.binomial({ trials: 10, probability: 0.5 })?
	## ```
	binomial : BinomialConfig -> Try(Generator(U64), [InvalidParams, EmptySupport, SupportTooWide])
	binomial = |config| Distributions.binomial(unit_open_f64, config)

	## Select a generator by relative weight in `O(log K)` time, then run it.
	## Weights must be finite and non-negative with a positive finite sum.
	## Zero-weight generators are skipped.
	##
	## ```roc
	## rain_mm = Random.weighted(
	##     { weight: 3.0, generator: Random.static(0.0) },
	##     [{ weight: 1.0, generator: Random.f64(1.0, 10.0)? }],
	## )?
	## ```
	weighted : { weight : F64, generator : Generator(a) }, List({ weight : F64, generator : Generator(a) }) -> Try(Generator(a), [InvalidWeights])
	weighted = |first, rest| Distributions.weighted(unit_open_f64, first, rest)

	## Select and run a generator from a list. An empty list gives
	## `Err(ListWasEmpty)`. Invalid weights or a sum that is zero or
	## non-finite give `Err(InvalidWeights)`.
	##
	## ```roc
	## reward = Random.weighted_try([
	##     { weight: 9.0, generator: Random.static(0.U8) },
	##     { weight: 1.0, generator: Random.bounded_u8(1, 6) },
	## ])?
	## ```
	weighted_try : List({ weight : F64, generator : Generator(a) }) -> Try(Generator(a), [ListWasEmpty, InvalidWeights])
	weighted_try = |entries| Distributions.weighted_try(unit_open_f64, entries)

	## Choose uniformly from `first` and `rest` (always non-empty).
	## Choosing from a single item consumes one `u64` draw.
	##
	## ```roc
	## suit = Random.choice("Hearts", ["Diamonds", "Clubs", "Spades"])
	## ```
	choice : a, List(a) -> Generator(a)
	choice = |first, rest| Core.choice_with(first, rest, below_u64)

	## Choose uniformly from `items`, returning `Err(ListWasEmpty)` if empty.
	##
	## ```roc
	## player = Random.choice_try(["Ada", "Bo", "Cy"])?
	## ```
	choice_try : List(a) -> Try(Generator(a), [ListWasEmpty])
	choice_try = |items|
		match items {
			[] => Err(ListWasEmpty)
			[first, .. as rest] => Ok(choice(first, rest))
		}

	## Select a value by relative weight in `O(log K)` time per draw.
	## All-zero weights use the same uniform draw as `choice`. A single
	## item consumes one `u64` draw, even when its weight is zero.
	## Positive infinite weights split the draw equally and exclude finite weights.
	## The first invalid weight gives
	## `Err(NegativeWeight(index))` or `Err(NaNWeight(index))`. Indices start at zero.
	##
	## ```roc
	## rarity = Random.choice_weighted(("Common", 7.0), [("Rare", 1.0)])?
	## ```
	choice_weighted : (a, F64), List((a, F64)) -> Try(Generator(a), [NegativeWeight(U64), NaNWeight(U64)])
	choice_weighted = |first, rest| Core.choice_weighted_with(first, rest, half_open_f64, below_u64)

	## Choose from a list of weighted items, returning `Err(ListWasEmpty)` if empty.
	## The same weight and state advancement rules as `choice_weighted` apply.
	##
	## ```roc
	## terrain = Random.choice_weighted_try([("Water", 7.0), ("Land", 3.0)])?
	## ```
	choice_weighted_try : List((a, F64)) -> Try(Generator(a), [ListWasEmpty, NegativeWeight(U64), NaNWeight(U64)])
	choice_weighted_try = |items| Core.choice_weighted_try_with(items, half_open_f64, below_u64)
}

# The `Random.Simple` type. It is defined here, outside `Random`, so its
# method names do not shadow the `Random` functions they call.
Simple :: { state : Random.State }.{

	## Compare two values with `==`. Equal values replay the same draws.
	##
	## ```roc
	## expect Simple.seed(42) == Simple.from_state(Random.init({ seed: 42 }))
	## ```
	is_eq : _

	## Seed xoshiro256++ on stream 0.
	##
	## ```roc
	## rng = Simple.seed(42)
	## expect rng.to_state() == Random.init({ seed: 42 })
	## ```
	seed : U64 -> Simple
	seed = |seed_num| { state: Random.init({ seed: seed_num }) }

	## Wrap any `State`, for example one from `Random.init` with a
	## different algorithm or stream.
	##
	## ```roc
	## rng = Simple.from_state(Random.init({ seed: 42, algorithm: Philox }))
	## ```
	from_state : Random.State -> Simple
	from_state = |state| { state: state }

	## Return the wrapped `State` to continue with the full `Random` API.
	##
	## ```roc
	## state = Simple.seed(42).to_state()
	## ```
	to_state : Simple -> Random.State
	to_state = |Simple.({ state })| state

	## Run any `Random` generator once.
	##
	## ```roc
	## (byte, _) = Simple.seed(42).draw(Random.u8)
	## ```
	draw : Simple, Random.Generator(a) -> (a, Simple)
	draw = |Simple.({ state }), generator| {
		{ value, state: after } = generator(state)
		(value, { state: after })
	}

	## Draw an integer between two bounds, including both ends. The
	## order of the bounds does not matter.
	##
	## ```roc
	## (roll, _) = Simple.seed(42).int(1, 6)
	## ```
	int : Simple, I64, I64 -> (I64, Simple)
	int = |rng, lo, hi| rng.draw(Random.bounded_i64(lo, hi))

	## Draw a float in `[0, 1)`.
	##
	## ```roc
	## (x, _) = Simple.seed(42).float()
	## ```
	float : Simple -> (F64, Simple)
	float = |rng| rng.draw(half_open_f64)

	## Draw a float between two bounds. The result can equal the lower
	## bound but not the upper one. The order of the bounds does not
	## matter. NaN or infinite bounds give `Err(NonFiniteBounds)`, and
	## equal bounds give `Err(EmptyRange)`.
	##
	## ```roc
	## (x, _) = Simple.seed(42).uniform(0.0, 10.0)?
	## ```
	uniform : Simple, F64, F64 -> Try((F64, Simple), [NonFiniteBounds, EmptyRange])
	uniform = |rng, a, b| {
		(lo, hi) = if (b < a) (b, a) else (a, b)
		generator = Random.f64(lo, hi)?
		Ok(rng.draw(generator))
	}

	## Draw `True` or `False` with equal probability.
	##
	## ```roc
	## (heads, _) = Simple.seed(42).bool()
	## ```
	bool : Simple -> (Bool, Simple)
	bool = |rng| rng.draw(Random.bool)

	## Draw from a normal distribution. Non-finite parameters or
	## `std_dev <= 0.0` give `Err(InvalidParams)`. For truncation, pass
	## `Random.normal` to `draw`.
	##
	## ```roc
	## (height, _) = Simple.seed(42).normal(170.0, 8.0)?
	## ```
	normal : Simple, F64, F64 -> Try((F64, Simple), [InvalidParams])
	normal = |rng, mean, std_dev|
		match Random.normal({ mean, std_dev }) {
			Ok(generator) => Ok(rng.draw(generator))
			Err(_) => Err(InvalidParams)
		}

	## Pick one item uniformly. An empty list gives `Err(ListWasEmpty)`.
	##
	## ```roc
	## (name, _) = Simple.seed(42).choice(["Ada", "Bo", "Cy"])?
	## ```
	choice : Simple, List(a) -> Try((a, Simple), [ListWasEmpty])
	choice = |rng, items| {
		generator = Random.choice_try(items)?
		Ok(rng.draw(generator))
	}

	## Pick `count` distinct positions from `items` without replacement,
	## in random order. Asking for more items than the list holds gives
	## `Err(NotEnoughItems)`.
	##
	## ```roc
	## (hand, _) = Simple.seed(42).sample(["A", "K", "Q", "J", "10"], 2)?
	## ```
	sample : Simple, List(a), U64 -> Try((List(a), Simple), [NotEnoughItems])
	sample = |rng, items, count| {
		len = items.len()
		if count > len {
			return Err(NotEnoughItems)
		}

		# Partial Fisher-Yates: only the first `count` positions are drawn.
		var $items = items
		var $rng = rng
		for i in 0.U64..<count {
			(j, $rng) = $rng.draw(Random.bounded_u64(i, len - 1))

			$items = match $items.swap(i, j) {
                Ok(swapped) => swapped
                # Unreachable: both indices are below `len`.
                Err(OutOfBounds) => return Err(NotEnoughItems)
            }
		}
		Ok(($items.take_first(count), $rng))
	}

	## Return a uniformly shuffled copy of `items`.
	##
	## ```roc
	## (deck, _) = Simple.seed(42).shuffle([1, 2, 3, 4, 5])
	## ```
	shuffle : Simple, List(a) -> (List(a), Simple)
	shuffle = |rng, items| rng.draw(Random.shuffle(items))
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

half_open_f32 : Random.Generator(F32)
half_open_f32 = dispatch(Core.map(Xoshiro.u64, Core.high_f32), Core.map(Pcg.u32, Core.pcg_f32), Core.map(Philox.u64, Core.high_f32))

half_open_f64 : Random.Generator(F64)
half_open_f64 = dispatch(Core.map(Xoshiro.u64, Core.high_f64), Core.map(Pcg.u64, Core.pcg_f64), Core.map(Philox.u64, Core.high_f64))

# Core.choice_with always supplies 1 + rest.len(), including the all-zero fallback.
below_u64 : U64 -> Random.Generator(U64)
below_u64 = |range| Random.bounded_u64(0, range - 1)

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

# For a fixed seed, the mixer is a permutation: both multipliers are odd,
# xor-shifts are invertible and XOR with seed_mixed is its own inverse.
# Stream zero uses the original seed. Swap the displaced mixer output into
# the one non-zero stream (if any) that would otherwise reuse that seed.
mix_seed_and_stream : U64, U64 -> U64
mix_seed_and_stream = |seed, stream| {
	seed_mixed = splitmix64_mix(seed.plus_wrap(splitmix64_gamma))
	stream_mixed = splitmix64_mix(stream.times_wrap(0xbf58_476d_1ce4_e5b9).plus_wrap(splitmix64_gamma))
	mixed = seed_mixed.bitwise_xor(stream_mixed)
	if (mixed == seed) seed_mixed.bitwise_xor(splitmix64_mix(splitmix64_gamma)) else mixed
}

# Each group permutes the 31-bit variant offsets. At a fixed offset, XOR
# with a distinct 32-bit group gives a distinct seed for every ID below 2^63.
# Mask the offset first so the discarded variant bit cannot cancel a group bit.
pcg_stream : U32, U64 -> Pcg.State
pcg_stream = |seed, stream| {
	group = stream.shr_zf_wrap(31)
	mixed = splitmix64_mix(group)
	offset = stream.to_u32_wrap().bitwise_xor(mixed.to_u32_wrap()).bitwise_and(0x7fff_ffff)
	phase = if (group <= 0xffff_ffff) group.to_u32_wrap() else mixed.shr_zf_wrap(32).to_u32_wrap()

	# Within a group, let k be the lowest bit where two offsets differ.
	# Odd multiplication preserves that difference in the seeds, while
	# increments (2 * sequence_id + 1) agree through bit k. PCG's odd
	# multiplier then keeps bit k different at every aligned 32-bit step.
	position = phase.bitwise_xor(offset.times_wrap(0x9e37_79b9))
	Pcg.seed_variant(seed.bitwise_xor(position), default_pcg_sequence_id.plus_wrap(offset))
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

## Non-zero preimages of the seed under the old Xoshiro stream permutation.
## Each must now use the value displaced by the stream-zero compatibility rule.
expect {
	cases = [
		(1.U64, 0xb957_7946_2005_0a15.U64, 0x732a_85d5_f21f_916e.U64),
		(42, 0xa811_4697_81e0_95f8, 0x5ff7_9a1f_54f6_a33a),
		(1234, 0x4ceb_87a6_ad20_32f2, 0x592c_5e22_5405_d174),
		(U64.highest, 0xf120_9009_7fea_9147, 0x06f9_d94e_6078_e18f),
	]
	cases.all(
		|(seed, stream, displaced)| {
			zero = Random.init({ seed: seed })
			other = Random.init({ seed, stream })
			zero == Random.from_xoshiro(Xoshiro.seed(seed))
				and other == Random.from_xoshiro(Xoshiro.seed(displaced))
				and other != zero
				and Random.list(Random.u64, 4)(other).value != Random.list(Random.u64, 4)(zero).value
		},
	)
}

## A single-bit difference in an ID must reach the initial state, including
## bits 31, 32, and 63. Compare states rather than individual output words.
expect {
	var $ok = True
	for algorithm in [Xoshiro, Pcg, Philox] {
		for stream in [0.U64, 0x1357_9bdf_2468_ace0, U64.highest] {
			base = Random.init({ seed: 42, algorithm, stream })
			for bit in 0.U8..<64 {
				changed = stream.bitwise_xor((1.U64).shl_wrap(bit))
				$ok = $ok and base != Random.init({ seed: 42, algorithm, stream: changed })
			}
		}
	}
	$ok
}

## Pin the PCG variant and phase, including IDs in other groups that select
## the default variant. The last three must each use a different seed.
expect {
	[
		(0.U64, 0.U32, 0.U32),
		(1, 1, 0x9e37_79b9),
		(0x3fff_ffff, 0x3fff_ffff, 0xa1c8_8647),
		(0x4000_0000, 0x4000_0000, 0x4000_0000),
		(0x7fff_ffff, 0x7fff_ffff, 0xe1c8_8647),
		(0x900b_05e5, 0, 1),
		(0x1_3a2b_148a, 0, 2),
		(0x7fff_ffff_e8c2_c97c, 0, 0xffff_ffff),
	].all(
		|(stream, offset, position)| {
			expected = Pcg.seed_variant((42.U32).bitwise_xor(position), default_pcg_sequence_id.plus_wrap(offset))
			Random.init({ seed: 42, algorithm: Pcg, stream }) == Random.from_pcg(expected)
		},
	)
}

## Stream 0 and 2^30 used to agree on every other word, including the high
## half of every u64. Check both halves for each possible differing bit.
expect {
	var $ok = True
	for stream in [0.U64, 0x7fff_ffff, 0x1234_5678_9abc_def0] {
		base = Random.init({ seed: 42, algorithm: Pcg, stream })
		for bit in 0.U8..<31 {
			other = stream.bitwise_xor((1.U64).shl_wrap(bit))
			var $left = base
			var $right = Random.init({ seed: 42, algorithm: Pcg, stream: other })
			for _ in 0..<8 {
				a = Random.u32($left)
				b = Random.u32($right)
				$ok = $ok and a.value != b.value
				$left = a.state
				$right = b.state
			}
		}
	}
	$ok
}

## Philox resets the output position and increments the same stream ID modulo 2^64.
expect {
	[0.U64, 17, 0x8000_0000_0000_0000, U64.highest].all(
		|stream| {
			base = Random.init({ seed: 42, algorithm: Philox, stream })
			next = Random.init({ seed: 42, algorithm: Philox, stream: stream.plus_wrap(1) })
			base != next and base.next_stream() == next
				and Random.list(Random.u64, 7)(base).state.next_stream() == next
		},
	)
}

## Check short prefixes as well as the state identities above.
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

## Reject invalid ranges when building a float generator, before consuming state.
expect {
	nonfinite32 = match Random.f32(F32.nan, 1.0) {
		Err(NonFiniteBounds) => True
		_ => False
	}
	nonfinite64 = match Random.f64(0.0, F64.infinity) {
		Err(NonFiniteBounds) => True
		_ => False
	}
	empty32 = match Random.f32(0.0, -0.0) {
		Err(EmptyRange) => True
		_ => False
	}
	empty64 = match Random.f64(2.0, 1.0) {
		Err(EmptyRange) => True
		_ => False
	}
	nonfinite32 and nonfinite64 and empty32 and empty64
}

## Float generators stay within [lo, hi) for all algorithms.
expect {
	gen32 = Random.f32(-0.1, 0.2)?
	gen64 = Random.f64(-1000.0, 5000.0)?
	check_floats = |algorithm|
		test_many_seeds(
			|s| {
				st = Random.init({ seed: s, algorithm })
				x32 = Random.step(st, gen32).value
				x64 = Random.step(st, gen64).value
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

## Both constructors report the first invalid weight at its zero-based index.
expect {
	first = match Random.choice_weighted((A, -1.0), [(B, F64.nan)]) {
		Err(NegativeWeight(0)) => True
		_ => False
	}
	later = match Random.choice_weighted_try([(A, F64.infinity), (B, 0.0), (C, F64.nan)]) {
		Err(NaNWeight(2)) => True
		_ => False
	}
	x = match Xoshiro.choice_weighted_try([(A, F64.nan)]) {
		Err(NaNWeight(0)) => True
		_ => False
	}
	p = match Pcg.choice_weighted((A, 0.0), [(B, -(F64.infinity))]) {
		Err(NegativeWeight(1)) => True
		_ => False
	}
	ph = match Philox.choice_weighted_try([(A, 0.0), (B, -1.0)]) {
		Err(NegativeWeight(1)) => True
		_ => False
	}
	first and later and x and p and ph
}

## choice, choice_try, choice_weighted, and choice_weighted_try handle empty lists, zero weights, and all-zero fallback.
expect {
	empty_try : Try(Random.Generator(U8), [ListWasEmpty])
	empty_try = Random.choice_try([])
	empty_weighted : Try(Random.Generator(U8), [ListWasEmpty, NegativeWeight(U64), NaNWeight(U64)])
	empty_weighted = Random.choice_weighted_try([])

	picked = Random.list(Random.choice(A, [B, C]), 100)(Random.init({ seed: 0 })).value |> Set.from_list
	weighted = Random.list(Random.choice_weighted((A, 0.0), [(B, 1.0), (C, 1.0)])?, 100)(Random.init({ seed: 0 })).value |> Set.from_list
	all_zero = Random.list(Random.choice_weighted((A, 0.0), [(B, 0.0)])?, 20)(Random.init({ seed: 0 })).value |> Set.from_list

	empty_try.is_err()
		and (
			match empty_weighted {
				Err(ListWasEmpty) => True
				_ => False
			}
		)
		and [A, B, C].all(|x| picked.contains(x))
		and !(weighted.contains(A))
		and weighted.contains(B)
		and weighted.contains(C)
		and all_zero.contains(A)
		and all_zero.contains(B)
}

## A singleton consumes one u64 even when every weight is zero.
expect {
	var $ok = True
	for algorithm in [Xoshiro, Pcg, Philox] {
		initial = Random.init({ seed: 42, algorithm })
		expected = { value: 99.U64, state: Random.u64(initial).state }
		$ok = $ok and Random.step(initial, Random.choice(99.U64, [])) == expected
		for w in [0.0, -0.0, 1.0, F64.infinity] {
			item = (99.U64, w)
			$ok = $ok and Random.step(initial, Random.choice_weighted(item, [])?) == expected
				and Random.step(initial, Random.choice_weighted_try([item])?) == expected
		}
	}
	$ok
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
	singleton = (99.U64, 0.0)
	zero_weight = Random.choice_weighted(singleton, [])?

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
			and Random.step(rx, zero_weight).state == Random.from_xoshiro(Xoshiro.step(ax, Xoshiro.choice_weighted(singleton, [])?).state)
			and Random.list(Random.choice_weighted((0.U64, 0.5), weights)?, 16)(rx).value == Xoshiro.list(Xoshiro.choice_weighted((0.U64, 0.5), weights)?, 16)(ax).value
			and Random.list(Random.choice_weighted((0.U64, 1.0), all_pos_weights)?, 16)(rx).value == Xoshiro.list(Xoshiro.choice_weighted((0.U64, 1.0), all_pos_weights)?, 16)(ax).value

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
			and Random.step(rp, zero_weight).state == Random.from_pcg(Pcg.step(ap, Pcg.choice_weighted(singleton, [])?).state)
			and Random.list(Random.choice_weighted((0.U64, 0.5), weights)?, 16)(rp).value == Pcg.list(Pcg.choice_weighted((0.U64, 0.5), weights)?, 16)(ap).value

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
			and Random.step(rph, zero_weight).state == Random.from_philox(Philox.step(aph, Philox.choice_weighted(singleton, [])?).state)
			and Random.list(Random.choice_weighted((0.U64, 0.5), weights)?, 16)(rph).value == Philox.list(Philox.choice_weighted((0.U64, 0.5), weights)?, 16)(aph).value

	x_ok and p_ok and ph_ok
}

## Simple.seed matches Random.init, and each Simple method matches the Random generator it wraps.
expect {
	test_many_seeds(
		|s| {
			state = Random.init({ seed: s })
			rng = Random.Simple.seed(s)
			items = [10.U64, 20, 30, 40, 50]

			(roll, after_roll) = rng.int(-3, 9)
			(x, after_x) = rng.float()
			(heads, after_heads) = rng.bool()
			(deck, after_deck) = rng.shuffle(items)
			(byte, after_byte) = rng.draw(Random.u8)

			rng.to_state() == state
				and Random.Simple.from_state(state).to_state() == state
				and Random.step(state, Random.bounded_i64(-3, 9)) == { value: roll, state: after_roll.to_state() }
				and Random.step(state, Random.bool) == { value: heads, state: after_heads.to_state() }
				and Random.step(state, Random.shuffle(items)) == { value: deck, state: after_deck.to_state() }
				and Random.step(state, Random.u8) == { value: byte, state: after_byte.to_state() }
				and x >= 0.0
				and x < 1.0
				and after_x.to_state() == Random.u64(state).state
		},
	)
}

## Simple.int and Simple.uniform accept bounds in either order.
expect {
	test_many_seeds(
		|s| {
			rng = Random.Simple.seed(s)
			forward = rng.uniform(-2.0, 5.0)
			reversed = rng.uniform(5.0, -2.0)
			in_range = match forward {
				Ok((x, _)) => x >= -2.0 and x < 5.0
				Err(_) => False
			}

			rng.int(1, 6) == rng.int(6, 1) and forward == reversed and in_range
		},
	)
}

## Simple methods return errors for invalid arguments instead of crashing.
expect {
	rng = Random.Simple.seed(42)
	empty : List(U8)
	empty = []

	non_finite = match rng.uniform(0.0, F64.nan) {
		Err(NonFiniteBounds) => True
		_ => False
	}
	infinite = match rng.uniform(F64.infinity, 0.0) {
		Err(NonFiniteBounds) => True
		_ => False
	}
	equal = match rng.uniform(1.0, 1.0) {
		Err(EmptyRange) => True
		_ => False
	}
	bad_std_dev = match rng.normal(0.0, -1.0) {
		Err(InvalidParams) => True
		_ => False
	}
	nan_mean = match rng.normal(F64.nan, 1.0) {
		Err(InvalidParams) => True
		_ => False
	}
	no_items = match rng.choice(empty) {
		Err(ListWasEmpty) => True
		_ => False
	}
	too_many = match rng.sample([1, 2, 3], 4) {
		Err(NotEnoughItems) => True
		_ => False
	}

	non_finite and infinite and equal and bad_std_dev and nan_mean and no_items and too_many
}

## Simple.normal and Simple.choice match the Random generators they wrap.
expect {
	state = Random.init({ seed: 7 })
	rng = Random.Simple.seed(7)
	names = ["Ada", "Bo", "Cy"]

	normal_ok = match (rng.normal(170.0, 8.0), Random.normal({ mean: 170.0, std_dev: 8.0 })) {
		(Ok((h, after)), Ok(gen)) => Random.step(state, gen) == { value: h, state: after.to_state() }
		_ => False
	}
	choice_ok = match (rng.choice(names), Random.choice_try(names)) {
		(Ok((name, after)), Ok(gen)) => Random.step(state, gen) == { value: name, state: after.to_state() }
		_ => False
	}

	normal_ok and choice_ok
}

## Simple.sample draws distinct items, and every item can appear.
expect {
	items = (0.U64..<10).iter().collect()

	var $ok = True
	var $seen = Set.empty()
	for s in 0.U64..<100 {
		match Random.Simple.seed(s).sample(items, 3) {
			Ok((picked, _)) => {
				$ok = $ok and picked.len() == 3 and Set.from_list(picked).len() == 3 and picked.all(|x| x < 10)
				$seen = $seen.union(Set.from_list(picked))
			}
			Err(_) => {
				$ok = False
			}
		}
	}

	whole = match Random.Simple.seed(1).sample(items, 10) {
		Ok((picked, _)) => picked.sum() == items.sum()
		Err(_) => False
	}
	nothing = match Random.Simple.seed(1).sample(items, 0) {
		Ok((picked, after)) => picked == [] and after == Random.Simple.seed(1)
		Err(_) => False
	}

	$ok and $seen.len() == 10 and whole and nothing
}
