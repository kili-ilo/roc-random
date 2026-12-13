import Core
import Distributions

## Philox-4x64-10 counter-based PRNG, seeding, and generators.
##
## Exposed as `Advanced.Philox`. Philox-4x64-10 uses a 128-bit key and 256-bit
## counter (period 2^258 64-bit outputs), evaluating 10 Feistel-like rounds per
## 4-word block.
##
## Because every block is a pure bijection of `(key, counter)`, `State.seek`
## jumps to any 64-bit step offset in O(1) time and `seed_stream` /
## `State.next_stream` partition the counter space into 2^64 disjoint streams
## of 2^194 outputs each.
##
## ```roc
## import rand.Advanced.Philox
##
## state = Philox.seed(42).seek(1_000_000)
## { value, .. } = Philox.step(state, Philox.u64)
## ```
##
## Algorithm by John K. Salmon, Mark A. Moraes, Ron O. Dror, and David E. Shaw
## (SC11, 2011), "Parallel Random Numbers: As Easy as 1, 2, 3". Matches
## Random123 and NumPy's `Philox` bit for bit.
##
## Not cryptographically secure. Do not use for keys, tokens, or secrets.
Philox :: [].{

	## A generator that produces pseudorandom `value`s using Philox-4x64-10.
	Generator(value) : State -> Generation(value)

	## A pseudorandom value paired with the updated `State`.
	Generation(value) : { value : value, state : State }

	## Key and counter coordinates for `Philox.from_key_counter`.
	##
	## Only `k0` and `k1` are required; counter words `c0` through `c3` default
	## to `0`.
	KeyCounter := {
		k0 : U64,
		k1 : U64,
		c0 : U64 ?? 0,
		c1 : U64 ?? 0,
		c2 : U64 ?? 0,
		c3 : U64 ?? 0,
	}

	## Internal state for Philox-4x64-10 generators.
	##
	## Caches the 4-word output block for the current counter `(c0, c1, c2, c3)`
	## so four consecutive `u64` draws amortize one block evaluation while
	## keeping a canonical representation for `==` and hashing.
	State :: {
		k0 : U64,
		k1 : U64,
		c0 : U64,
		c1 : U64,
		c2 : U64,
		c3 : U64,
		lane : U8,
		w0 : U64,
		w1 : U64,
		w2 : U64,
		w3 : U64,
	}.{
		is_eq : _
		to_hash : _

		## Advance the state forward by `steps` 64-bit outputs in O(1) time.
		##
		## Satisfies `state.seek(n) == Philox.list(Philox.u64, n)(state).state`
		## and `state.seek(a).seek(b) == state.seek(a + b)` without iterating.
		seek : State, U64 -> State
		seek = |state, steps| {
			if steps == 0 {
				return state
			}

			total = state.lane.to_u128() + steps.to_u128()
			block_delta = total.shr_zf_wrap(2).to_u64_wrap()
			next_lane = total.bitwise_and(3).to_u8_wrap()

			if block_delta == 0 {
				{ ..state, lane: next_lane }
			} else {
				(c0, c1, c2, c3) = add_counter(state.c0, state.c1, state.c2, state.c3, block_delta)
				make_state(state.k0, state.k1, c0, c1, c2, c3, next_lane)
			}
		}

		## Advance to the next independent stream in O(1) time.
		##
		## Increments the stream coordinate `c3` and resets `(c0, c1, c2)` and
		## the lane index to `0`. Each stream holds 2^194 64-bit outputs, and
		## `seed(s).next_stream() == seed_stream(s, 1)`.
		next_stream : State -> State
		next_stream = |state|
			make_state(state.k0, state.k1, 0, 0, 0, state.c3.plus_wrap(1), 0)
	}

	## Construct an initial `State` from a `U64` seed using SplitMix64.
	##
	## Derives the 128-bit key `(k0, k1)` from `initial_seed` with counter
	## `(0, 0, 0, 0)`. Equivalent to `seed_stream(initial_seed, 0)`.
	seed : U64 -> State
	seed = |initial_seed| seed_stream(initial_seed, 0)

	## Construct a `State` for a specific stream coordinate from a `U64` seed.
	##
	## Places `stream` in the high counter word `c3`, leaving `(c0, c1, c2)`
	## for up to 2^194 sequential 64-bit outputs per stream. With `stream == 0`,
	## matches `seed(initial_seed)` bit for bit.
	seed_stream : U64, U64 -> State
	seed_stream = |initial_seed, stream| {
		x0 = initial_seed.plus_wrap(splitmix64_gamma)
		x1 = x0.plus_wrap(splitmix64_gamma)
		make_state(splitmix64_mix(x0), splitmix64_mix(x1), 0, 0, 0, stream, 0)
	}

	## Construct a `State` directly from a 128-bit key and 256-bit counter.
	from_key_counter : KeyCounter -> State
	from_key_counter = |{ k0, k1, c0, c1, c2, c3 }|
		make_state(k0, k1, c0, c1, c2, c3, 0)

	## Evaluate one raw Philox-4x64-10 block from a key `(k0, k1)` and counter
	## `(c0, c1, c2, c3)`, returning the four 64-bit output words.
	##
	## Matches Random123 and NumPy's `Philox` bit for bit.
	block : (U64, U64), (U64, U64, U64, U64) -> (U64, U64, U64, U64)
	block = |(k0, k1), (c0, c1, c2, c3)| philox_rounds(k0, k1, c0, c1, c2, c3)

	## Generate a `Generation` from a state.
	step : State, Generator(value) -> Generation(value)
	step = Core.step

	## Generate a new `Generation` from a previous `Generation`'s state.
	next : Generation(_), Generator(value) -> Generation(value)
	next = Core.next

	## Create a `Generator` that always returns the same value.
	static : value -> Generator(value)
	static = Core.static

	## Map over the value of a `Generator`.
	map : Generator(a), (a -> b) -> Generator(b)
	map = Core.map

	## Compose two `Generator`s into a single `Generator` (supports record builders).
	map2 : Generator(a), Generator(b), (a, b -> c) -> Generator(c)
	map2 = Core.map2

	## Chain one `Generator` into another that depends on the first value.
	chain : Generator(a), (a -> Generator(b)) -> Generator(b)
	chain = Core.chain

	## Generate a list of `length` random values.
	list : Generator(a), U64 -> Generator(List(a))
	list = Core.list

	## Generate a uniformly shuffled copy of a `List` using Fisher-Yates.
	shuffle : List(a) -> Generator(List(a))
	shuffle = |items| Core.shuffle_with(items, below)

	## A `Generator` that produces `True` or `False` with equal probability.
	bool : Generator(Bool)
	bool = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value >= 0x8000_0000_0000_0000, state: next_state }
	}

	## A `Generator` for the full range of 8-bit unsigned integers.
	u8 : Generator(U8)
	u8 = |state| {
		{ value, state: next_state } = u32(state)
		{ value: value.to_u8_wrap(), state: next_state }
	}

	## Construct a `Generator` for 8-bit unsigned integers between two bounds (inclusive).
	bounded_u8 : U8, U8 -> Generator(U8)
	bounded_u8 = |x, y| bounded_u64(x.to_u64(), y.to_u64()) |> map(U64.to_u8_wrap)

	## A `Generator` for the full range of 8-bit signed integers.
	i8 : Generator(I8)
	i8 = |state| {
		{ value, state: next_state } = u32(state)
		{ value: value.to_i8_wrap(), state: next_state }
	}

	## Construct a `Generator` for 8-bit signed integers between two bounds (inclusive).
	bounded_i8 : I8, I8 -> Generator(I8)
	bounded_i8 = |x, y| bounded_i64(x.to_i64(), y.to_i64()) |> map(I64.to_i8_wrap)

	## A `Generator` for the full range of 16-bit unsigned integers.
	u16 : Generator(U16)
	u16 = |state| {
		{ value, state: next_state } = u32(state)
		{ value: value.to_u16_wrap(), state: next_state }
	}

	## Construct a `Generator` for 16-bit unsigned integers between two bounds (inclusive).
	bounded_u16 : U16, U16 -> Generator(U16)
	bounded_u16 = |x, y| bounded_u64(x.to_u64(), y.to_u64()) |> map(U64.to_u16_wrap)

	## A `Generator` for the full range of 16-bit signed integers.
	i16 : Generator(I16)
	i16 = |state| {
		{ value, state: next_state } = u32(state)
		{ value: value.to_i16_wrap(), state: next_state }
	}

	## Construct a `Generator` for 16-bit signed integers between two bounds (inclusive).
	bounded_i16 : I16, I16 -> Generator(I16)
	bounded_i16 = |x, y| bounded_i64(x.to_i64(), y.to_i64()) |> map(I64.to_i16_wrap)

	## A `Generator` for the full range of 32-bit unsigned integers.
	##
	## Uses the upper 32 bits of `u64`.
	u32 : Generator(U32)
	u32 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.shr_zf_wrap(32).to_u32_wrap(), state: next_state }
	}

	## Construct a `Generator` for 32-bit unsigned integers between two bounds (inclusive).
	bounded_u32 : U32, U32 -> Generator(U32)
	bounded_u32 = |x, y| bounded_u64(x.to_u64(), y.to_u64()) |> map(U64.to_u32_wrap)

	## A `Generator` for the full range of 32-bit signed integers.
	i32 : Generator(I32)
	i32 = |state| {
		{ value, state: next_state } = u32(state)
		{ value: value.to_i32_wrap(), state: next_state }
	}

	## Construct a `Generator` for 32-bit signed integers between two bounds (inclusive).
	bounded_i32 : I32, I32 -> Generator(I32)
	bounded_i32 = |x, y| bounded_i64(x.to_i64(), y.to_i64()) |> map(I64.to_i32_wrap)

	## A `Generator` for the full range of 64-bit unsigned integers.
	##
	## Draws each of the four words from the cached Philox-4x64-10 block before
	## incrementing the 256-bit counter and evaluating the next block.
	u64 : Generator(U64)
	u64 = |state|
		match state.lane {
			0 => { value: state.w0, state: { ..state, lane: 1 } }
			1 => { value: state.w1, state: { ..state, lane: 2 } }
			2 => { value: state.w2, state: { ..state, lane: 3 } }
			_ => {
				(c0, c1, c2, c3) = add_counter(state.c0, state.c1, state.c2, state.c3, 1)
				{ value: state.w3, state: make_state(state.k0, state.k1, c0, c1, c2, c3, 0) }
			}
		}

	## Construct a `Generator` for 64-bit unsigned integers between two bounds (inclusive).
	bounded_u64 : U64, U64 -> Generator(U64)
	bounded_u64 = |x, y| {
		(minimum, maximum) = Core.sort(x, y)

		range = match (maximum - minimum).plus_try(1) {
			Err(Overflow) => return u64
			Ok(r) => r
		}

		|var $state| {
			{ value: offset, state: $state } = below(range)($state)
			{ value: minimum + offset, state: $state }
		}
	}

	## A `Generator` for the full range of 64-bit signed integers.
	i64 : Generator(I64)
	i64 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.to_i64_wrap(), state: next_state }
	}

	## Construct a `Generator` for 64-bit signed integers between two bounds (inclusive).
	bounded_i64 : I64, I64 -> Generator(I64)
	bounded_i64 = |x, y| {
		(minimum, maximum) = Core.sort(x, y)

		range = match I64.abs_diff(maximum, minimum).plus_try(1) {
			Err(Overflow) => return i64
			Ok(r) => r
		}

		|var $state| {
			{ value: offset, state: $state } = below(range)($state)
			value = minimum.to_u64_wrap().plus_wrap(offset).to_i64_wrap()
			{ value, state: $state }
		}
	}

	## `Generator` for an `F32` in `[lo, hi)` (excluding `hi`).
	##
	## Uses the upper 24 bits of one step, scaled by 2^-24.
	f32 : F32, F32 -> Generator(F32)
	f32 = |lo, hi| {
		input_is_valid = Core.is_valid_f32_bounds(lo, hi)
		expect input_is_valid

		|state| {
			{ value: rand, state: next_state } = u64(state)
			if (!input_is_valid) return { value: lo, state: next_state }

			ratio = rand.shr_zf_wrap(40).to_f32() * two_pow_neg_24
			{ value: Core.scale_ratio_f32(lo, hi, ratio), state: next_state }
		}
	}

	## `Generator` for an `F64` in `[lo, hi)` (excluding `hi`).
	##
	## Uses the upper 53 bits of one step, scaled by 2^-53.
	f64 : F64, F64 -> Generator(F64)
	f64 = |lo, hi| {
		input_is_valid = Core.is_valid_f64_bounds(lo, hi)
		expect input_is_valid

		|state| {
			{ value: rand, state: next_state } = u64(state)
			if (!input_is_valid) return { value: lo, state: next_state }

			ratio = rand.shr_zf_wrap(11).to_f64() * two_pow_neg_53
			{ value: Core.scale_ratio_f64(lo, hi, ratio), state: next_state }
		}
	}

	## `Generator` for an `F64` strictly inside `(0.0, 1.0)` on the exact
	## midpoints `[2^-53, 1 - 2^-53]`.
	##
	## Never returns `0.0` or `1.0`, making it safe to pass directly to inverse
	## CDFs and logarithms.
	unit_open_f64 : Generator(F64)
	unit_open_f64 = |state| {
		{ value: raw, state: next_state } = u64(state)
		{ value: Core.unit_open_from_u64(raw), state: next_state }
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
	normal : Distributions.NormalConfig -> Try(Generator(F64), [InvalidParams, TruncationMassTooSmall])
	normal = |config| Distributions.normal(unit_open_f64, config)

	## Log-normal distribution with optional truncation.
	log_normal : Distributions.LogNormalConfig -> Try(Generator(F64), [InvalidParams, TruncationMassTooSmall])
	log_normal = |config| Distributions.log_normal(unit_open_f64, config)

	## Exponential distribution with rate `lambda > 0`.
	exponential : Distributions.ExponentialConfig -> Try(Generator(F64), [InvalidRate])
	exponential = |config| Distributions.exponential(unit_open_f64, config)

	## Triangular distribution on `[lo, hi]` with peak `mode` and optional truncation.
	triangular : Distributions.TriangularConfig -> Try(Generator(F64), [InvalidParams, TruncationMassTooSmall])
	triangular = |config| Distributions.triangular(unit_open_f64, config)

	## PERT (scaled Beta) distribution on `[lo, hi]` with optional truncation.
	pert : Distributions.PertConfig -> Try(Generator(F64), [InvalidParams, TruncationMassTooSmall])
	pert = |config| Distributions.pert(unit_open_f64, config)

	## Gamma distribution with `shape > 0` and `scale > 0`.
	gamma : Distributions.GammaConfig -> Try(Generator(F64), [InvalidParams])
	gamma = |config| Distributions.gamma(unit_open_f64, config)

	## Beta distribution on `(0, 1)` with `alpha > 0` and `beta > 0`.
	beta : Distributions.BetaConfig -> Try(Generator(F64), [InvalidParams])
	beta = |config| Distributions.beta(unit_open_f64, config)

	## Poisson count distribution with optional `[min, max]` truncation.
	poisson : Distributions.PoissonConfig -> Try(Generator(U64), [InvalidParams, EmptySupport, SupportTooWide])
	poisson = |config| Distributions.poisson(unit_open_f64, config)

	## Negative binomial (NB2) count distribution with optional `[min, max]` truncation.
	neg_bin : Distributions.NegBinConfig -> Try(Generator(U64), [InvalidParams, EmptySupport, SupportTooWide])
	neg_bin = |config| Distributions.neg_bin(unit_open_f64, config)

	## Binomial count distribution with optional `[min, max]` truncation.
	binomial : Distributions.BinomialConfig -> Try(Generator(U64), [InvalidParams, EmptySupport, SupportTooWide])
	binomial = |config| Distributions.binomial(unit_open_f64, config)

	## Piecewise quantile distribution defined by strictly increasing `(p, value)` knots.
	quantiles : Distributions.QuantilesConfig -> Try(Generator(F64), [InvalidKnots, InvalidParams, InfiniteTailVariance, TruncationMassTooSmall])
	quantiles = |config| Distributions.quantiles(unit_open_f64, config)

	## Mixture combinator selecting a generator in O(log K) by relative weight.
	weighted : { weight : F64, generator : Generator(a) }, List({ weight : F64, generator : Generator(a) }) -> Try(Generator(a), [InvalidWeights])
	weighted = |first, rest| Distributions.weighted(unit_open_f64, first, rest)

	## Mixture combinator over a list of weighted generators, returning `Err(ListWasEmpty)` if empty.
	weighted_try : List({ weight : F64, generator : Generator(a) }) -> Try(Generator(a), [ListWasEmpty, InvalidWeights])
	weighted_try = |entries| Distributions.weighted_try(unit_open_f64, entries)

	## Randomly choose from a non-empty collection of items.
	choice : a, List(a) -> Generator(a)
	choice = |first, rest| Core.choice_with(first, rest, below)

	## Randomly choose an item from a `List`, returning `Err(ListWasEmpty)` if empty.
	choice_try : List(a) -> Try(Generator(a), [ListWasEmpty])
	choice_try = |items| Core.choice_try_with(items, below)

	## Randomly choose from a non-empty collection of weighted items.
	choice_weighted : (a, F64), List((a, F64)) -> Generator(a)
	choice_weighted = |first, rest| Core.choice_weighted_with(first, rest, f64, below)

	## Randomly choose from a list of weighted items, returning `Err(ListWasEmpty)` if empty.
	choice_weighted_try : List((a, F64)) -> Try(Generator(a), [ListWasEmpty])
	choice_weighted_try = |items| Core.choice_weighted_try_with(items, f64, below)
}

# Philox-4x64-10 and SplitMix64 internals --------------------------------------

philox_m0 : U64
philox_m0 = 0xD2E7_470E_E14C_6C93

philox_m1 : U64
philox_m1 = 0xCA5A_8263_9512_1157

philox_w0 : U64
philox_w0 = 0x9E37_79B9_7F4A_7C15

philox_w1 : U64
philox_w1 = 0xBB67_AE85_84CA_A73B

# Ten Philox-4x64 rounds; the key advances by the Weyl constants before rounds 2..10.
philox_rounds : U64, U64, U64, U64, U64, U64 -> (U64, U64, U64, U64)
philox_rounds = |k0_in, k1_in, c0_in, c1_in, c2_in, c3_in| {
	var $k0 = k0_in
	var $k1 = k1_in
	var $c0 = c0_in
	var $c1 = c1_in
	var $c2 = c2_in
	var $c3 = c3_in
	var $round = 0.U8

	while $round < 10 {
		if $round > 0 {
			$k0 = $k0.plus_wrap(philox_w0)
			$k1 = $k1.plus_wrap(philox_w1)
		}
		p0 = philox_m0.to_u128() * $c0.to_u128()
		p1 = philox_m1.to_u128() * $c2.to_u128()
		hi0 = p0.shr_zf_wrap(64).to_u64_wrap()
		lo0 = p0.to_u64_wrap()
		hi1 = p1.shr_zf_wrap(64).to_u64_wrap()
		lo1 = p1.to_u64_wrap()
		n0 = hi1.bitwise_xor($c1).bitwise_xor($k0)
		n2 = hi0.bitwise_xor($c3).bitwise_xor($k1)
		$c0 = n0
		$c1 = lo1
		$c2 = n2
		$c3 = lo0
		$round = $round + 1
	}

	($c0, $c1, $c2, $c3)
}

make_state : U64, U64, U64, U64, U64, U64, U8 -> Philox.State
make_state = |k0, k1, c0, c1, c2, c3, lane| {
	(w0, w1, w2, w3) = philox_rounds(k0, k1, c0, c1, c2, c3)
	Philox.State.({ k0, k1, c0, c1, c2, c3, lane, w0, w1, w2, w3 })
}

# Add `delta` to the 256-bit little-endian counter `(c0, c1, c2, c3)` modulo 2^256.
add_counter : U64, U64, U64, U64, U64 -> (U64, U64, U64, U64)
add_counter = |c0, c1, c2, c3, delta| {
	n0 = c0.plus_wrap(delta)
	if n0 >= c0 {
		(n0, c1, c2, c3)
	} else {
		n1 = c1.plus_wrap(1)
		if n1 != 0 {
			(n0, n1, c2, c3)
		} else {
			n2 = c2.plus_wrap(1)
			if n2 != 0 {
				(n0, n1, n2, c3)
			} else {
				(n0, n1, n2, c3.plus_wrap(1))
			}
		}
	}
}

splitmix64_gamma : U64
splitmix64_gamma = 0x9e37_79b9_7f4a_7c15

splitmix64_mix : U64 -> U64
splitmix64_mix = |x| {
	z1 = x.bitwise_xor(x.shr_zf_wrap(30)).times_wrap(0xbf58_476d_1ce4_e5b9)
	z2 = z1.bitwise_xor(z1.shr_zf_wrap(27)).times_wrap(0x94d0_49bb_1331_11eb)
	z2.bitwise_xor(z2.shr_zf_wrap(31))
}

# Lemire's nearly-divisionless unbiased range reduction in `[0, range)`.
below : U64 -> Philox.Generator(U64)
below = |range|
	|var $state| {
		{ value: x, state: $state } = Philox.u64($state)
		var $m = x.to_u128() * range.to_u128()

		if $m.to_u64_wrap() < range {
			threshold = Core.negate_wrap_u64(range) % range

			while $m.to_u64_wrap() < threshold {
				{ value: retry, state: $state } = Philox.u64($state)
				$m = retry.to_u128() * range.to_u128()
			}
		}

		{ value: $m.shr_zf_wrap(64).to_u64_wrap(), state: $state }
	}

two_pow_neg_53 : F64
two_pow_neg_53 = F64.from_bits(0x3ca0_0000_0000_0000)

two_pow_neg_24 : F32
two_pow_neg_24 = F32.from_bits(0x3380_0000)

# Tests ------------------------------------------------------------------------

take : Philox.Generator(a), Philox.State, U64 -> List(a)
take = |generator, state, count| Philox.list(generator, count)(state).value

## Known-answer tests for Philox-4x64-10 matching Random123 and NumPy's Philox.
expect {
	all_zero = Philox.block((0, 0), (0, 0, 0, 0))
	all_ones = Philox.block(
		(0xFFFF_FFFF_FFFF_FFFF, 0xFFFF_FFFF_FFFF_FFFF),
		(0xFFFF_FFFF_FFFF_FFFF, 0xFFFF_FFFF_FFFF_FFFF, 0xFFFF_FFFF_FFFF_FFFF, 0xFFFF_FFFF_FFFF_FFFF),
	)
	pi_vec = Philox.block(
		(0x4528_21e6_38d0_1377, 0xbe54_66cf_34e9_0c6c),
		(0x243f_6a88_85a3_08d3, 0x1319_8a2e_0370_7344, 0xa409_3822_299f_31d0, 0x082e_fa98_ec4e_6c89),
	)

	all_zero == (0x1655_4d9e_ca36_314c, 0xdb20_fe9d_672d_0fdc, 0xd7e7_72ce_e186_176b, 0x7e68_b68a_ec7b_a23b)
		and all_ones == (0x87b0_92c3_013f_e90b, 0x438c_3c67_be8d_0224, 0x9cc7_d7c6_9cd7_77b6, 0xa09c_aebf_594f_0ba0)
		and pi_vec == (0xa528_f454_03e6_1d95, 0x38c7_2dbd_566e_9788, 0xa5a1_610e_72fd_18b5, 0x57bd_43b5_e52b_7fe6)
}

## Sequential u64 draws emit all four block words in order before advancing c0.
expect {
	state = Philox.from_key_counter({ k0: 0, k1: 0 })
	first_eight = take(Philox.u64, state, 8)
	(b0, b1, b2, b3) = Philox.block((0, 0), (0, 0, 0, 0))
	(c0, c1, c2, c3) = Philox.block((0, 0), (1, 0, 0, 0))

	first_eight == [b0, b1, b2, b3, c0, c1, c2, c3]
}

## seek matches stepping u64 directly, composes additively, and carries across counter words.
expect {
	base = Philox.seed(42)
	s1 = Philox.u64(base).state
	s3 = Philox.list(Philox.u64, 3)(base).state
	s4 = Philox.list(Philox.u64, 4)(base).state
	s11 = Philox.list(Philox.u64, 11)(base).state

	carry_start = Philox.from_key_counter({ k0: 7, k1: 9, c0: U64.highest, c1: U64.highest })
	carry_expected = Philox.from_key_counter({ k0: 7, k1: 9, c0: 0, c1: 0, c2: 1 })
	max_seek_start = Philox.from_key_counter({ k0: 1, k1: 2 }).seek(3)
	max_seek_expected = Philox.from_key_counter({ k0: 1, k1: 2, c0: 0x4000_0000_0000_0000 }).seek(3)

	base.seek(0) == base
		and base.seek(1) == s1
		and base.seek(3) == s3
		and base.seek(4) == s4
		and base.seek(11) == s11
		and base.seek(3).seek(8) == s11
		and carry_start.seek(4) == carry_expected
		and max_seek_start.seek(U64.highest).seek(1) == max_seek_expected
}

## seed_stream(s, 0) matches seed(s) bit for bit, and next_stream advances stream coordinate c3.
expect {
	s0 = Philox.seed(1234)
	s0_explicit = Philox.seed_stream(1234, 0)
	s1 = Philox.seed_stream(1234, 1)
	s2 = Philox.seed_stream(1234, 2)

	s0 == s0_explicit
		and s0.next_stream() == s1
		and s1.next_stream() == s2
		and Philox.u64(s0).state.next_stream() == s1
		and take(Philox.u64, s0, 4) != take(Philox.u64, s1, 4)
		and take(Philox.u64, s1, 4) != take(Philox.u64, s2, 4)
}

## Bounded integers, floats, unit_open_f64, shuffle, and choices respect invariants.
expect {
	st = Philox.seed(99)
	u8s = take(Philox.bounded_u8(1, 6), st, 32)
	i64s = take(Philox.bounded_i64(-100, 100), st, 32)
	f32s = take(Philox.f32(-1.0, 2.0), st, 32)
	f64s = take(Philox.f64(-10.0, 10.0), st, 32)
	opens = take(Philox.unit_open_f64, st, 32)
	shuffled = Philox.step(st, Philox.shuffle([0.U64, 1, 2, 3, 4, 5, 6, 7])).value
	picked = Philox.step(st, Philox.choice_weighted((A, 0.0), [(B, 1.0)])).value
	empty_try : Try(Philox.Generator(U8), [ListWasEmpty])
	empty_try = Philox.choice_try([])

	u8s.all(|x| x >= 1 and x <= 6)
		and i64s.all(|x| x >= -100 and x <= 100)
		and f32s.all(|x| x >= -1.0 and x < 2.0)
		and f64s.all(|x| x >= -10.0 and x < 10.0)
		and opens.all(|x| x > 0.0 and x < 1.0)
		and shuffled.sum() == 28
		and shuffled != [0, 1, 2, 3, 4, 5, 6, 7]
		and picked == B
		and empty_try.is_err()
}

## Full-range integer bounds, reversed bounds, narrow float ranges, and record builders work properly.
expect {
	st = Philox.seed(7)
	_ = Philox.bounded_u8(U8.lowest, U8.highest)(st)
	_ = Philox.bounded_i8(I8.lowest, I8.highest)(st)
	_ = Philox.bounded_u16(U16.lowest, U16.highest)(st)
	_ = Philox.bounded_i16(I16.lowest, I16.highest)(st)
	_ = Philox.bounded_u32(U32.lowest, U32.highest)(st)
	_ = Philox.bounded_i32(I32.lowest, I32.highest)(st)
	_ = Philox.bounded_u64(U64.lowest, U64.highest)(st)
	_ = Philox.bounded_i64(I64.lowest, I64.highest)(st)

	lo = 1.0
	hi = F64.from_bits(F64.to_bits(1.0) + 1)
	narrow_ok = take(Philox.f64(lo, hi), Philox.seed(0), 64).all(|x| x == lo)

	record_gen = {
		a: Philox.u64,
		b: Philox.u64,
		c: Philox.u64,
	}.Philox
	rec = record_gen(st)
	listed = Philox.list(Philox.u64, 3)(st)

	Philox.step(st, Philox.bounded_i32(-50, 50)) == Philox.step(st, Philox.bounded_i32(50, -50))
		and narrow_ok
		and [rec.value.a, rec.value.b, rec.value.c] == listed.value
		and rec.state == listed.state
}
