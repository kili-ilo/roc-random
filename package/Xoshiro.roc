import Core

## xoshiro256++ algorithms, seeding, and generators.
##
## Exposed as `Random.Advanced.Xoshiro`. Most code should start with `Random` (which
## defaults to xoshiro256++). Use `Random.Advanced.Xoshiro` directly for zero-dispatch
## access to the 256-bit state, explicit `jump` / `long_jump`, or bit-exact
## parity with Rust's `rand_xoshiro::Xoshiro256PlusPlus`.
##
## ```roc
## import rand.Random.Advanced.Xoshiro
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

		## Compare two states with `==`. Equal states replay the same draws.
		##
		## ```roc
		## first = Xoshiro.seed(42)
		## expect first != first.jump()
		## ```
		is_eq : _

		## Use states as keys in a `Dict` or members of a `Set`.
		##
		## ```roc
		## first = Xoshiro.seed(42)
		## seen = Set.from_list([first, Xoshiro.step(first, Xoshiro.u32).state])
		## expect seen.len() == 2
		## ```
		to_hash : _

		## Advance by 2^128 steps. Give each worker a starting state from
		## successive jumps, then keep its draws within that interval.
		## Matches `jump` in Rust's `rand_xoshiro`.
		##
		## ```roc
		## first = Xoshiro.seed(42)
		## second = first.jump()
		## ```
		jump : State -> State
		jump = |state| jump_with(state, 0x180e_c6d3_3cfd_0aba, 0xd5a6_1266_f0c9_392c, 0xa958_2618_e03f_c9aa, 0x39ab_dc45_29b1_661c)

		## Advance by 2^192 steps. Use this for groups of workers, then
		## call `jump` within each group. Matches `long_jump` in Rust's
		## `rand_xoshiro`.
		##
		## ```roc
		## group = Xoshiro.seed(42).long_jump()
		## worker = group.jump()
		## ```
		long_jump : State -> State
		long_jump = |state| jump_with(state, 0x76e1_5d3e_fefd_cbbf, 0xc500_4e44_1c52_2fb3, 0x7771_0069_854e_e241, 0x3910_9bb0_2acb_e635)
	}

	## Construct an initial `State` from a `U64` seed using SplitMix64.
	##
	## Any `U64` is a good seed, including `0`. Matches
	## `Xoshiro256PlusPlus::seed_from_u64` in Rust's `rand_xoshiro` bit for bit.
	##
	## ```roc
	## initial = Xoshiro.seed(42)
	## ```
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

	## Draw a value and return it with the updated state.
	##
	## ```roc
	## die = Xoshiro.bounded_u8(1, 6)
	## { value: roll, state: after_roll } = Xoshiro.step(Xoshiro.seed(42), die)
	## ```
	step : State, Generator(value) -> Generation(value)
	step = Core.step

	## Continue from the state returned by the previous draw.
	##
	## ```roc
	## first = Xoshiro.step(Xoshiro.seed(42), Xoshiro.bool)
	## second = Xoshiro.next(first, Xoshiro.bounded_u8(1, 6))
	## ```
	next : Generation(_), Generator(value) -> Generation(value)
	next = Core.next

	## Return a fixed value and leave the state unchanged.
	##
	## ```roc
	## no_rain = Xoshiro.static(0.0)
	## ```
	static : value -> Generator(value)
	static = Core.static

	## Transform a draw without consuming extra random values.
	##
	## ```roc
	## percent = Xoshiro.map(Xoshiro.bounded_u8(0, 100), |n| "${n.to_str()}%")
	## ```
	map : Generator(a), (a -> b) -> Generator(b)
	map = Core.map

	## Draw twice in order, then combine the results.
	##
	## ```roc
	## die = Xoshiro.bounded_u8(1, 6)
	## total = Xoshiro.map2(die, die, |a, b| a + b)
	## ```
	map2 : Generator(a), Generator(b), (a, b -> c) -> Generator(c)
	map2 = Core.map2

	## Use the first draw to choose the next generator.
	##
	## ```roc
	## length = Xoshiro.bounded_u64(1, 10)
	## bytes = Xoshiro.chain(length, |n| Xoshiro.list(Xoshiro.u8, n))
	## ```
	chain : Generator(a), (a -> Generator(b)) -> Generator(b)
	chain = Core.chain

	## Generate a list of `length` random values.
	##
	## ```roc
	## five_dice = Xoshiro.list(Xoshiro.bounded_u8(1, 6), 5)
	## ```
	list : Generator(a), U64 -> Generator(List(a))
	list = Core.list

	## Generate a uniformly shuffled copy of a `List` using Fisher-Yates.
	##
	## ```roc
	## order = Xoshiro.shuffle(["Ada", "Bo", "Cy"])
	## ```
	shuffle : List(a) -> Generator(List(a))
	shuffle = |items| Core.shuffle_with(items, below_step)

	## A `Generator` that produces `True` or `False` with equal probability.
	##
	## ```roc
	## heads = Xoshiro.step(Xoshiro.seed(42), Xoshiro.bool).value
	## ```
	bool : Generator(Bool)
	bool = |state| {
		{ value, state: next_state } = u64(state)
		# Use the most significant bit, as the high bits of xoshiro256++ are strongest.
		{ value: value >= 0x8000_0000_0000_0000, state: next_state }
	}

	## A `Generator` for the full range of 8-bit unsigned integers.
	##
	## ```roc
	## red = Xoshiro.step(Xoshiro.seed(42), Xoshiro.u8).value
	## ```
	u8 : Generator(U8)
	u8 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.shr_zf_wrap(32).to_u8_wrap(), state: next_state }
	}

	## Construct a `Generator` for 8-bit unsigned integers between two bounds (inclusive).
	##
	## ```roc
	## die = Xoshiro.bounded_u8(1, 6)
	## ```
	bounded_u8 : U8, U8 -> Generator(U8)
	bounded_u8 = |x, y| {
		(minimum, maximum) = Core.sort(x.to_u64(), y.to_u64())
		range = (maximum - minimum) + 1

		|state| {
			{ value: offset, state: next_state } = below_step(state, range)
			{ value: (minimum + offset).to_u8_wrap(), state: next_state }
		}
	}

	## A `Generator` for the full range of 8-bit signed integers.
	##
	## ```roc
	## offset = Xoshiro.step(Xoshiro.seed(42), Xoshiro.i8).value
	## ```
	i8 : Generator(I8)
	i8 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.shr_zf_wrap(32).to_i8_wrap(), state: next_state }
	}

	## Construct a `Generator` for 8-bit signed integers between two bounds (inclusive).
	##
	## ```roc
	## shift = Xoshiro.bounded_i8(-5, 5)
	## ```
	bounded_i8 : I8, I8 -> Generator(I8)
	bounded_i8 = |x, y| {
		(minimum, maximum) = Core.sort(x.to_i64(), y.to_i64())
		range = I64.abs_diff(maximum, minimum) + 1
		min_bits = minimum.to_u64_wrap()

		|state| {
			{ value: offset, state: next_state } = below_step(state, range)
			{ value: min_bits.plus_wrap(offset).to_i64_wrap().to_i8_wrap(), state: next_state }
		}
	}

	## A `Generator` for the full range of 16-bit unsigned integers.
	##
	## ```roc
	## word = Xoshiro.step(Xoshiro.seed(42), Xoshiro.u16).value
	## ```
	u16 : Generator(U16)
	u16 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.shr_zf_wrap(32).to_u16_wrap(), state: next_state }
	}

	## Construct a `Generator` for 16-bit unsigned integers between two bounds (inclusive).
	##
	## ```roc
	## port = Xoshiro.bounded_u16(8000, 9000)
	## ```
	bounded_u16 : U16, U16 -> Generator(U16)
	bounded_u16 = |x, y| {
		(minimum, maximum) = Core.sort(x.to_u64(), y.to_u64())
		range = (maximum - minimum) + 1

		|state| {
			{ value: offset, state: next_state } = below_step(state, range)
			{ value: (minimum + offset).to_u16_wrap(), state: next_state }
		}
	}

	## A `Generator` for the full range of 16-bit signed integers.
	##
	## ```roc
	## amplitude = Xoshiro.step(Xoshiro.seed(42), Xoshiro.i16).value
	## ```
	i16 : Generator(I16)
	i16 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.shr_zf_wrap(32).to_i16_wrap(), state: next_state }
	}

	## Construct a `Generator` for 16-bit signed integers between two bounds (inclusive).
	##
	## ```roc
	## sample = Xoshiro.bounded_i16(-1000, 1000)
	## ```
	bounded_i16 : I16, I16 -> Generator(I16)
	bounded_i16 = |x, y| {
		(minimum, maximum) = Core.sort(x.to_i64(), y.to_i64())
		range = I64.abs_diff(maximum, minimum) + 1
		min_bits = minimum.to_u64_wrap()

		|state| {
			{ value: offset, state: next_state } = below_step(state, range)
			{ value: min_bits.plus_wrap(offset).to_i64_wrap().to_i16_wrap(), state: next_state }
		}
	}

	## A `Generator` for the full range of 32-bit unsigned integers.
	##
	## Uses the upper 32 bits of `u64`, matching `next_u32` in Rust's `rand_xoshiro`.
	##
	## ```roc
	## pixel = Xoshiro.step(Xoshiro.seed(42), Xoshiro.u32).value
	## ```
	u32 : Generator(U32)
	u32 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.shr_zf_wrap(32).to_u32_wrap(), state: next_state }
	}

	## Construct a `Generator` for 32-bit unsigned integers between two bounds (inclusive).
	##
	## ```roc
	## score = Xoshiro.bounded_u32(25, 75)
	## ```
	bounded_u32 : U32, U32 -> Generator(U32)
	bounded_u32 = |x, y| {
		(minimum, maximum) = Core.sort(x.to_u64(), y.to_u64())
		range = (maximum - minimum) + 1

		|state| {
			{ value: offset, state: next_state } = below_step(state, range)
			{ value: (minimum + offset).to_u32_wrap(), state: next_state }
		}
	}

	## A `Generator` for the full range of 32-bit signed integers.
	##
	## ```roc
	## position = Xoshiro.step(Xoshiro.seed(42), Xoshiro.i32).value
	## ```
	i32 : Generator(I32)
	i32 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.shr_zf_wrap(32).to_i32_wrap(), state: next_state }
	}

	## Construct a `Generator` for 32-bit signed integers between two bounds (inclusive).
	##
	## ```roc
	## coordinate = Xoshiro.bounded_i32(-100, 100)
	## ```
	bounded_i32 : I32, I32 -> Generator(I32)
	bounded_i32 = |x, y| {
		(minimum, maximum) = Core.sort(x.to_i64(), y.to_i64())
		range = I64.abs_diff(maximum, minimum) + 1
		min_bits = minimum.to_u64_wrap()

		|state| {
			{ value: offset, state: next_state } = below_step(state, range)
			{ value: min_bits.plus_wrap(offset).to_i64_wrap().to_i32_wrap(), state: next_state }
		}
	}

	## A `Generator` for the full range of 64-bit unsigned integers.
	##
	## This is the raw xoshiro256++ step that every other generator builds on.
	##
	## ```roc
	## seed = Xoshiro.step(Xoshiro.seed(42), Xoshiro.u64).value
	## ```
	u64 : Generator(U64)
	u64 = |state| {
		{ s0, s1, s2, s3 } = state
		value = rotl(s0.plus_wrap(s3), 23).plus_wrap(s0)

		t = s1.shl_wrap(17)
		n2 = s2.bitwise_xor(s0)
		n3 = s3.bitwise_xor(s1)
		n1 = s1.bitwise_xor(n2)
		n0 = s0.bitwise_xor(n3)

		{ value, state: State.({ s0: n0, s1: n1, s2: n2.bitwise_xor(t), s3: rotl(n3, 45) }) }
	}

	## Construct a `Generator` for 64-bit unsigned integers between two bounds (inclusive).
	##
	## ```roc
	## index = Xoshiro.bounded_u64(0, 9999)
	## ```
	bounded_u64 : U64, U64 -> Generator(U64)
	bounded_u64 = |x, y| {
		(minimum, maximum) = Core.sort(x, y)

		range = match (maximum - minimum).plus_try(1) {
			Err(Overflow) => return u64
			Ok(r) => r
		}

		|state| {
			{ value: offset, state: next_state } = below_step(state, range)
			{ value: minimum + offset, state: next_state }
		}
	}

	## A `Generator` for the full range of 64-bit signed integers.
	##
	## ```roc
	## delta = Xoshiro.step(Xoshiro.seed(42), Xoshiro.i64).value
	## ```
	i64 : Generator(I64)
	i64 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.to_i64_wrap(), state: next_state }
	}

	## Construct a `Generator` for 64-bit signed integers between two bounds (inclusive).
	##
	## ```roc
	## time_offset = Xoshiro.bounded_i64(-5000, 5000)
	## ```
	bounded_i64 : I64, I64 -> Generator(I64)
	bounded_i64 = |x, y| {
		(minimum, maximum) = Core.sort(x, y)

		range = match I64.abs_diff(maximum, minimum).plus_try(1) {
			Err(Overflow) => return i64
			Ok(r) => r
		}

		min_bits = minimum.to_u64_wrap()

		|state| {
			{ value: offset, state: next_state } = below_step(state, range)
			{ value: min_bits.plus_wrap(offset).to_i64_wrap(), state: next_state }
		}
	}

	## `Generator` for an `F32` in `[lo, hi)` (excluding `hi`).
	##
	## Uses the upper 24 bits of one step, scaled by 2^-24.
	##
	## ```roc
	## opacity = Xoshiro.f32(0.0, 1.0)
	## ```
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
	##
	## ```roc
	## angle = Xoshiro.f64(0.0, 360.0)
	## ```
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
	## Pass this to `Random.Advanced.Distributions.*` to sample non-uniform
	## distributions directly on `Xoshiro.State`.
	##
	## ```roc
	## probability = Xoshiro.step(Xoshiro.seed(42), Xoshiro.unit_open_f64).value
	## ```
	unit_open_f64 : Generator(F64)
	unit_open_f64 = |state| {
		{ value: raw, state: next_state } = u64(state)
		{ value: Core.unit_open_from_u64(raw), state: next_state }
	}

	## Randomly choose from a non-empty collection of items.
	##
	## ```roc
	## suit = Xoshiro.choice("Hearts", ["Diamonds", "Clubs", "Spades"])
	## ```
	choice : a, List(a) -> Generator(a)
	choice = |first, rest| Core.choice_with(first, rest, below)

	## Randomly choose an item from a `List`, returning `Err(ListWasEmpty)` if empty.
	##
	## ```roc
	## player = Xoshiro.choice_try(["Ada", "Bo", "Cy"])?
	## ```
	choice_try : List(a) -> Try(Generator(a), [ListWasEmpty])
	choice_try = |items| Core.choice_try_with(items, below)

	## Randomly choose from a non-empty collection of weighted items.
	## All-zero weights give uniform choice. Positive infinities give uniform
	## choice among those entries. Negative and NaN weights crash.
	##
	## ```roc
	## rarity = Xoshiro.choice_weighted(("Common", 7.0), [("Rare", 1.0)])
	## ```
	choice_weighted : (a, F64), List((a, F64)) -> Generator(a)
	choice_weighted = |first, rest| Core.choice_weighted_with(first, rest, f64, below)

	## Randomly choose from a list of weighted items, returning `Err(ListWasEmpty)` if empty.
	## The same weight rules as `choice_weighted` apply.
	##
	## ```roc
	## terrain = Xoshiro.choice_weighted_try([("Water", 7.0), ("Land", 3.0)])?
	## ```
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

jump_with : Xoshiro.State, U64, U64, U64, U64 -> Xoshiro.State
jump_with = |state, w0, w1, w2, w3| {
	var $s0 = state.s0
	var $s1 = state.s1
	var $s2 = state.s2
	var $s3 = state.s3
	var $a0 = 0.U64
	var $a1 = 0.U64
	var $a2 = 0.U64
	var $a3 = 0.U64

	var $word_idx = 0.U8
	while $word_idx < 4 {
		var $word =
			match $word_idx {
				0 => w0
				1 => w1
				2 => w2
				_ => w3
			}
		var $bit = 0.U8
		while $bit < 64 {
			if $word.bitwise_and(1) == 1 {
				$a0 = $a0.bitwise_xor($s0)
				$a1 = $a1.bitwise_xor($s1)
				$a2 = $a2.bitwise_xor($s2)
				$a3 = $a3.bitwise_xor($s3)
			}
			t = $s1.shl_wrap(17)
			n2 = $s2.bitwise_xor($s0)
			n3 = $s3.bitwise_xor($s1)
			$s1 = $s1.bitwise_xor(n2)
			$s0 = $s0.bitwise_xor(n3)
			$s2 = n2.bitwise_xor(t)
			$s3 = rotl(n3, 45)

			$word = $word.shr_zf_wrap(1)
			$bit = $bit + 1
		}
		$word_idx = $word_idx + 1
	}

	Xoshiro.State.({ s0: $a0, s1: $a1, s2: $a2, s3: $a3 })
}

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
below_step : Xoshiro.State, U64 -> Xoshiro.Generation(U64)
below_step = |var $state, range| {
	range_128 = range.to_u128()
	{ value: x, state: $state } = Xoshiro.u64($state)
	var $m = x.to_u128() * range_128

	if $m.to_u64_wrap() < range {
		threshold = Core.negate_wrap_u64(range) % range

		while $m.to_u64_wrap() < threshold {
			{ value: retry, state: $state } = Xoshiro.u64($state)
			$m = retry.to_u128() * range_128
		}
	}

	{ value: $m.shr_zf_wrap(64).to_u64_wrap(), state: $state }
}

below : U64 -> Xoshiro.Generator(U64)
below = |range| |state| below_step(state, range)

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
