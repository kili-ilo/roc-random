import Core
import Distributions

## xoshiro256++ algorithms, seeding, and generators.
##
## Exposed as `Advanced.Xoshiro`. Most code should start with `Random` (which
## defaults to xoshiro256++). Use `Advanced.Xoshiro` directly for zero-dispatch
## access to the 256-bit state, explicit `jump` / `long_jump`, or bit-exact
## parity with Rust's `rand_xoshiro::Xoshiro256PlusPlus`.
##
## ```roc
## import rand.Advanced.Xoshiro
##
## worker_a = Xoshiro.seed(42)
## worker_b = worker_a.jump()
## { value, .. } = Xoshiro.step(worker_b, Xoshiro.u64)
## ```
##
## Algorithm by David Blackman and Sebastiano Vigna (2018), see
## [Scrambled Linear Pseudorandom Number Generators](https://arxiv.org/abs/1805.01407).
##
## Not cryptographically secure. Do not use for keys, tokens, or secrets.
Xoshiro :: [].{

	## A generator that produces pseudorandom `value`s using xoshiro256++.
	Generator(value) : State -> Generation(value)

	## A pseudorandom value paired with the updated `State`.
	Generation(value) : { value : value, state : State }

	## Internal 256-bit state for xoshiro256++ generators.
	State :: { s0 : U64, s1 : U64, s2 : U64, s3 : U64 }.{
		is_eq : _
		to_hash : _

		## Jump the state forward by 2^128 steps.
		##
		## Produces up to 2^128 non-overlapping streams from one seed, each
		## 2^128 outputs long. Matches `Xoshiro256PlusPlus::jump` in Rust's
		## `rand_xoshiro`.
		jump : State -> State
		jump = |state| jump_with(state, jump_polynomial)

		## Jump the state forward by 2^192 steps.
		##
		## Gives a second level of splitting: up to 2^64 starting points, each
		## of which can be split with `jump`. Matches
		## `Xoshiro256PlusPlus::long_jump` in Rust's `rand_xoshiro`.
		long_jump : State -> State
		long_jump = |state| jump_with(state, long_jump_polynomial)
	}

	## Construct an initial `State` from a `U64` seed using SplitMix64.
	##
	## Any `U64` is a good seed, including `0`. Matches
	## `Xoshiro256PlusPlus::seed_from_u64` in Rust's `rand_xoshiro` bit for bit.
	seed : U64 -> State
	seed = |initial_seed| {
		x0 = initial_seed.plus_wrap(splitmix64_gamma)
		x1 = x0.plus_wrap(splitmix64_gamma)
		x2 = x1.plus_wrap(splitmix64_gamma)
		x3 = x2.plus_wrap(splitmix64_gamma)

		State.(
			{
				s0: splitmix64_mix(x0),
				s1: splitmix64_mix(x1),
				s2: splitmix64_mix(x2),
				s3: splitmix64_mix(x3),
			},
		)
	}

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
		# Use the most significant bit, as the high bits of xoshiro256++ are strongest.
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
	## Uses the upper 32 bits of `u64`, matching `next_u32` in Rust's `rand_xoshiro`.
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
	## This is the raw xoshiro256++ step that every other generator builds on.
	u64 : Generator(U64)
	u64 = |state| {
		{ s0, s3, .. } = state
		value = rotl(s0.plus_wrap(s3), 23).plus_wrap(s0)

		{ value, state: xoshiro256_update(state) }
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

# xoshiro256++ and SplitMix64 internals ----------------------------------------
#
# Ported from the reference C implementations by David Blackman and Sebastiano
# Vigna (public domain, CC0):
# - https://prng.di.unimi.it/xoshiro256plusplus.c
# - https://prng.di.unimi.it/splitmix64.c
# A copy of both, plus derived generators, lives in `verification/xoshiro/`.

xoshiro256_update : Xoshiro.State -> Xoshiro.State
xoshiro256_update = |state| {
	{ s0, s1, s2, s3 } = state
	t = s1.shl_wrap(17)

	n2 = s2.bitwise_xor(s0)
	n3 = s3.bitwise_xor(s1)
	n1 = s1.bitwise_xor(n2)
	n0 = s0.bitwise_xor(n3)

	Xoshiro.State.({ s0: n0, s1: n1, s2: n2.bitwise_xor(t), s3: rotl(n3, 45) })
}

jump_with : Xoshiro.State, List(U64) -> Xoshiro.State
jump_with = |state, polynomial| {
	var $state = state
	var $acc = { s0: 0, s1: 0, s2: 0, s3: 0 }

	for word in polynomial {
		for bit in 0.U8..<64 {
			if word.shr_zf_wrap(bit).bitwise_and(1) == 1 {
				{ s0, s1, s2, s3 } = $state
				$acc = {
					s0: $acc.s0.bitwise_xor(s0),
					s1: $acc.s1.bitwise_xor(s1),
					s2: $acc.s2.bitwise_xor(s2),
					s3: $acc.s3.bitwise_xor(s3),
				}
			}
			$state = xoshiro256_update($state)
		}
	}

	Xoshiro.State.($acc)
}

jump_polynomial : List(U64)
jump_polynomial = [0x180e_c6d3_3cfd_0aba, 0xd5a6_1266_f0c9_392c, 0xa958_2618_e03f_c9aa, 0x39ab_dc45_29b1_661c]

long_jump_polynomial : List(U64)
long_jump_polynomial = [0x76e1_5d3e_fefd_cbbf, 0xc500_4e44_1c52_2fb3, 0x7771_0069_854e_e241, 0x3910_9bb0_2acb_e635]

splitmix64_gamma : U64
splitmix64_gamma = 0x9e37_79b9_7f4a_7c15

splitmix64_mix : U64 -> U64
splitmix64_mix = |x| {
	z1 = x.bitwise_xor(x.shr_zf_wrap(30)).times_wrap(0xbf58_476d_1ce4_e5b9)
	z2 = z1.bitwise_xor(z1.shr_zf_wrap(27)).times_wrap(0x94d0_49bb_1331_11eb)
	z2.bitwise_xor(z2.shr_zf_wrap(31))
}

rotl : U64, U8 -> U64
rotl = |x, k| x.shl_wrap(k).bitwise_or(x.shr_zf_wrap(64 - k))

# Lemire's nearly-divisionless unbiased range reduction in `[0, range)`.
below : U64 -> Xoshiro.Generator(U64)
below = |range|
	|var $state| {
		{ value: x, state: $state } = Xoshiro.u64($state)
		var $m = x.to_u128() * range.to_u128()

		if $m.to_u64_wrap() < range {
			threshold = Core.negate_wrap_u64(range) % range

			while $m.to_u64_wrap() < threshold {
				{ value: retry, state: $state } = Xoshiro.u64($state)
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

take : Xoshiro.Generator(a), Xoshiro.State, U64 -> List(a)
take = |generator, state, count| Xoshiro.list(generator, count)(state).value

## Known-answer test matching Rust's `rand_xoshiro` state `[1, 2, 3, 4]`.
expect {
	state = Xoshiro.State.({ s0: 1, s1: 2, s2: 3, s3: 4 })

	take(Xoshiro.u64, state, 10)
		== [
			41943041,
			58720359,
			3588806011781223,
			3591011842654386,
			9228616714210784205,
			9973669472204895162,
			14011001112246962877,
			12406186145184390807,
			15849039046786891736,
			10450023813501588000,
		]
}

## SplitMix64 seeding matches `Xoshiro256PlusPlus::seed_from_u64` for 0, 42, and U64.highest.
expect {
	actual =
		\\seed 0: ${Str.inspect(take(Xoshiro.u64, Xoshiro.seed(0), 4))}
		\\seed 42: ${Str.inspect(take(Xoshiro.u64, Xoshiro.seed(42), 4))}
		\\seed highest: ${Str.inspect(take(Xoshiro.u64, Xoshiro.seed(U64.highest), 4))}

	expected =
		\\seed 0: [5987356902031041503, 7051070477665621255, 6633766593972829180, 211316841551650330]
		\\seed 42: [15021278609987233951, 5881210131331364753, 18149643915985481100, 12933668939759105464]
		\\seed highest: [6254647548650071986, 16610832622747802512, 16422857234328439435, 5048281510058307187]

	actual == expected
}

## Known-answer tests for u32, jump, long_jump, bounded integers, and bool.
expect {
	actual =
		\\u32: ${Str.inspect(take(Xoshiro.u32, Xoshiro.seed(42), 4))}
		\\jump: ${Str.inspect(take(Xoshiro.u64, Xoshiro.seed(7).jump(), 3))}
		\\long_jump: ${Str.inspect(take(Xoshiro.u64, Xoshiro.seed(7).long_jump(), 3))}
		\\bounded_u64: ${Str.inspect(take(Xoshiro.bounded_u64(1, 6), Xoshiro.seed(42), 10))}
		\\bounded_u64_retry: ${Str.inspect(take(Xoshiro.bounded_u64(0, 0x8000_0000_0000_0000), Xoshiro.seed(1), 5))}
		\\bounded_i64: ${Str.inspect(take(Xoshiro.bounded_i64(-1000, 1000), Xoshiro.seed(3), 5))}
		\\bool: ${Str.inspect(take(Xoshiro.bool, Xoshiro.seed(42), 8))}

	expected =
		\\u32: [3497413967, 1369325940, 4225793275, 3011354464]
		\\jump: [17670575670617547464, 7642216521307084040, 17269999975335588492]
		\\long_jump: [215316657740975168, 2213038965468257198, 4576962700033062999]
		\\bounded_u64: [5, 2, 6, 5, 5, 4, 1, 4, 2, 6]
		\\bounded_u64_retry: [6882635817876368235, 3168237733809651673, 3639362766720477220, 1442046146537346141, 5138646255534214865]
		\\bounded_i64: [-898, 296, 734, 690, 254]
		\\bool: [True, False, True, True, True, True, False, True]

	actual == expected
}

## Known-answer tests for f64 and f32 match the C reference bit for bit.
expect {
	take(Xoshiro.f64(0.0, 1.0), Xoshiro.seed(42), 3)
		== [0.8143051451229099, 0.3188210400616611, 0.9838941681774888]
		and take(Xoshiro.f32(0.0, 1.0), Xoshiro.seed(42), 3)
			== [0.814305127, 0.318821013, 0.98389411]
}

## Narrow float ranges where rounding can land on `hi` still exclude `hi`.
expect {
	lo = 1.0
	hi = F64.from_bits(F64.to_bits(1.0) + 1)
	take(Xoshiro.f64(lo, hi), Xoshiro.seed(0), 100).all(|x| x == lo)
}

## jump and long_jump commute because both are linear polynomials in the transition matrix.
expect {
	state = Xoshiro.seed(9)
	state.jump().long_jump() == state.long_jump().jump()
}
