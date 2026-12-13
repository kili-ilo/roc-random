## xoshiro256++ algorithms, seeding, and wrappers
##
## `Xoshiro` offers the same generator API as `Random`, but is backed by
## [xoshiro256++](https://prng.di.unimi.it/) instead of PCG. The two modules are
## drop-in replacements for each other: swap `Random.` for `Xoshiro.` and the
## rest of your code stays the same (only the seed type differs: `U64` here,
## `U32` in `Random`).
##
## ```
## rgb_generator : Xoshiro.Generator({ red: U8, green: U8, blue: U8 })
## rgb_generator =
##     {
##         red: Xoshiro.u8,
##         green: Xoshiro.u8,
##         blue: Xoshiro.u8,
##     }.Xoshiro
##
## { value: color, state: _ } = Xoshiro.step(Xoshiro.seed(1234), rgb_generator)
## ```
##
## ## When to pick `Xoshiro` over `Random`
##
## - **Period.** xoshiro256++ has 256 bits of state and a period of 2^256 - 1.
##   `Random` (PCG RXS-M-XS 32/32) has 32 bits of state, so a single stream
##   repeats after 2^32 (about 4.3 billion) outputs. Long simulations,
##   Monte Carlo runs, and fuzzers can exhaust that.
## - **Native 64-bit output.** Each step yields 64 random bits, so `u64`, `i64`,
##   `f64`, and 64-bit bounded ranges cost one step instead of two.
## - **Seeding.** Seeds are `U64`, expanded into the 256-bit state with
##   [SplitMix64](https://prng.di.unimi.it/splitmix64.c), so nearby seeds
##   (0, 1, 2, ...) give unrelated streams. This matches
##   `Xoshiro256PlusPlus::seed_from_u64` in Rust's
##   [`rand_xoshiro`](https://docs.rs/rand_xoshiro) crate, bit for bit.
## - **Independent streams.** Use `State.jump` (2^128 steps ahead) or
##   `State.long_jump` (2^192 steps ahead) to split one seed into
##   non-overlapping streams, instead of `Random.seed_variant`.
##
## `Random` remains a fine choice when 32 bits of state are plenty (games,
## small simulations), or when you need to step its sequence backward with
## `rewind`.
##
## Neither generator is cryptographically secure. Do not use them for keys,
## tokens, or anything an attacker must not predict.
##
## Algorithm by David Blackman and Sebastiano Vigna (2018), see
## [Scrambled Linear Pseudorandom Number Generators](https://arxiv.org/abs/1805.01407).
Xoshiro := [].{

	## A generator that produces pseudorandom `value`s using xoshiro256++.
	##
	## ```
	## rgb_generator : Generator({ red: U8, green: U8, blue: U8 })
	## rgb_generator =
	##     {
	##         red: Xoshiro.u8,
	##         green: Xoshiro.u8,
	##         blue: Xoshiro.u8,
	##     }.Xoshiro
	## ```
	Generator(value) : State -> Generation(value)

	## A pseudorandom value, paired with its `Generator`'s output state.
	##
	## This is required to chain multiple calls together passing the updated state.
	Generation(value) : { value : value, state : State }

	## Internal 256-bit state for Generators
	State :: { s0 : U64, s1 : U64, s2 : U64, s3 : U64 }.{
		is_eq : _

		## Jump the state forward by 2^128 steps.
		##
		## Use this to make up to 2^128 non-overlapping streams from one seed,
		## each 2^128 outputs long, for example one per worker:
		##
		## ```
		## stream_a = Xoshiro.seed(42)
		## stream_b = stream_a.jump()
		## stream_c = stream_b.jump()
		## ```
		##
		## Matches `Xoshiro256PlusPlus::jump` in Rust's `rand_xoshiro`.
		jump : State -> State
		jump = |state| jump_with(state, jump_polynomial)

		## Jump the state forward by 2^192 steps.
		##
		## Use this for a second level of splitting: `long_jump` gives up to
		## 2^64 starting points, each of which can then be split with `jump`.
		##
		## Matches `Xoshiro256PlusPlus::long_jump` in Rust's `rand_xoshiro`.
		long_jump : State -> State
		long_jump = |state| jump_with(state, long_jump_polynomial)
	}

	## Construct an initial "seed" `State` for `Generator`s.
	##
	## Any `U64` is a good seed, including 0. The seed is expanded into the
	## 256-bit state with SplitMix64, exactly like
	## `Xoshiro256PlusPlus::seed_from_u64` in Rust's `rand_xoshiro`, so nearby
	## seeds give unrelated streams.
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

	## Generate a `Generation` from a state
	step : State, Generator(value) -> Generation(value)
	step = |state, generate_func| generate_func(state)

	## Generate a new `Generation` from an old `Generation`'s state
	next : Generation(_), Generator(value) -> Generation(value)
	next = |x, g| g(x.state)

	## Create a `Generator` that always returns the same thing.
	static : value -> Generator(value)
	static = |value|
		|state| { value, state }

	## Map over the value of a `Generator`.
	map : Generator(a), (a -> b) -> Generator(b)
	map = |generator, mapper|
		|state| {
			{ value, state: state2 } = generator(state)

			{ value: mapper(value), state: state2 }
		}

	## Compose two `Generator`s into a single `Generator`.
	##
	## This is the applicative operation used by Roc's record-builder syntax:
	##
	## ```
	## date_generator =
	##     {
	##         year: Xoshiro.bounded_i32(1, 2500),
	##         month: Xoshiro.bounded_i32(1, 12),
	##         day: Xoshiro.bounded_i32(1, 31),
	##     }.Xoshiro
	## ```
	map2 : Generator(a), Generator(b), (a, b -> c) -> Generator(c)
	map2 = |first_generator, second_generator, combiner|
		|state| {
			{ value: first, state: state2 } = first_generator(state)
			{ value: second, state: state3 } = second_generator(state2)

			{ value: combiner(first, second), state: state3 }
		}

	## Create a `Generator` by chaining one `Generator` with a function that
	## returns a new `Generator`
	##
	## ```roc
	## generate_random_amount_of_random_u8s =
	##     Xoshiro.chain(Xoshiro.bounded_u64(1, 10), |count| Xoshiro.list(Xoshiro.u8, count))
	## ```
	chain : Generator(a), (a -> Generator(b)) -> Generator(b)
	chain = |first_generator, func| {
		|state| {
			{ value, state: next_state } = first_generator(state)
			func(value)(next_state)
		}
	}

	## Generate a list of random values.
	## ```
	## generate_10_random_u8s : Generator(List(U8))
	## generate_10_random_u8s =
	##     Xoshiro.list(Xoshiro.u8, 10)
	## ```
	list : Generator(a), U64 -> Generator(List(a))
	list = |generator, length| {
		|var $state| {
			var $result = List.with_capacity(length)
			var $remaining = length

			while $remaining > 0 {
				{ value: item, state: $state } = generator($state)
				$result = $result.append(item)
				$remaining = $remaining - 1
			}

			{ value: $result, state: $state }
		}
	}

	## Given a `List` generate a shuffled version of that `List`
	##
	## Uses the Fisher-Yates shuffle, so every permutation is equally likely.
	shuffle : List(a) -> Generator(List(a))
	shuffle = |items| {
		|var $state| {
			if (items.len() < 2) return { value: items, state: $state }

			var $items = items
			for i in (1..<items.len()).iter_rev() {
				{ value: choice_i, state: $state } =
					below(i + 1)($state)
				$items = match $items.swap(i, choice_i) {
					Ok(l) => l
					Err(_) => {
						crash "error in `Xoshiro.shuffle`"
					}
				}
			}

			{ value: $items, state: $state }
		}
	}

	## A `Generator` that generates `Bool.True` or `Bool.False` with equal probabilty
	bool : Generator(Bool)
	# Use the most significant bit, as the high bits of xoshiro256++ are its best.
	bool = u64 |> map(|x| x >= 0x8000_0000_0000_0000)

	## A `Generator` for the full range of 8-bit unsigned integers
	u8 : Generator(U8)
	# Like `u16` and `i32` etc., this truncates `u32`, which is the upper half of
	# the 64-bit output (matching Rust's `rand`).
	u8 = u32 |> map(U32.to_u8_wrap)

	## Construct a `Generator` for 8-bit unsigned integers between two boundaries (inclusive)
	bounded_u8 : U8, U8 -> Generator(U8)
	bounded_u8 = |x, y| bounded_u64(x.to_u64(), y.to_u64()) |> map(U64.to_u8_wrap)

	## A `Generator` for the full range of 8-bit signed integers
	i8 : Generator(I8)
	i8 = u32 |> map(U32.to_i8_wrap)

	## Construct a `Generator` for 8-bit signed integers between two boundaries (inclusive)
	bounded_i8 : I8, I8 -> Generator(I8)
	bounded_i8 = |x, y| bounded_i64(x.to_i64(), y.to_i64()) |> map(I64.to_i8_wrap)

	## A `Generator` for the full range of 16-bit unsigned integers
	u16 : Generator(U16)
	u16 = u32 |> map(U32.to_u16_wrap)

	## Construct a `Generator` for 16-bit unsigned integers between two boundaries (inclusive)
	bounded_u16 : U16, U16 -> Generator(U16)
	bounded_u16 = |x, y| bounded_u64(x.to_u64(), y.to_u64()) |> map(U64.to_u16_wrap)

	## A `Generator` for the full range of 16-bit signed integers
	i16 : Generator(I16)
	i16 = u32 |> map(U32.to_i16_wrap)

	## Construct a `Generator` for 16-bit signed integers between two boundaries (inclusive)
	bounded_i16 : I16, I16 -> Generator(I16)
	bounded_i16 = |x, y| bounded_i64(x.to_i64(), y.to_i64()) |> map(I64.to_i16_wrap)

	## A `Generator` for the full range of 32-bit unsigned integers
	u32 : Generator(U32)
	# The upper 32 bits of `u64`, like `next_u32` in Rust's `rand_xoshiro`.
	u32 = u64 |> map(|x| x.shr_zf_wrap(32).to_u32_wrap())

	## Construct a `Generator` for 32-bit unsigned integers between two boundaries (inclusive)
	bounded_u32 : U32, U32 -> Generator(U32)
	bounded_u32 = |x, y| bounded_u64(x.to_u64(), y.to_u64()) |> map(U64.to_u32_wrap)

	## A `Generator` for the full range of 32-bit signed integers
	i32 : Generator(I32)
	i32 = u32 |> map(U32.to_i32_wrap)

	## Construct a `Generator` for 32-bit signed integers between two boundaries (inclusive)
	bounded_i32 : I32, I32 -> Generator(I32)
	bounded_i32 = |x, y| bounded_i64(x.to_i64(), y.to_i64()) |> map(I64.to_i32_wrap)

	## A `Generator` for the full range of 64-bit unsigned integers
	##
	## This is the raw xoshiro256++ output: one step of the generator. Every
	## other `Generator` in this module is built on it.
	u64 : Generator(U64)
	u64 = |state| {
		{ s0, s3, .. } = state
		value = rotl(s0.plus_wrap(s3), 23).plus_wrap(s0)

		{ value, state: xoshiro256_update(state) }
	}

	## Construct a `Generator` for 64-bit unsigned integers between two boundaries (inclusive)
	bounded_u64 : U64, U64 -> Generator(U64)
	bounded_u64 = |x, y| {
		(minimum, maximum) = sort(x, y)

		range = match (maximum - minimum).plus_try(1) {
			# we need full range `U64` generator
			Err(Overflow) => return Xoshiro.u64
			Ok(r) => r
		}

		|var $state| {
			{ value: offset, state: $state } = below(range)($state)
			{ value: minimum + offset, state: $state }
		}
	}

	## A `Generator` for the full range of 64-bit signed integers
	i64 : Generator(I64)
	i64 = u64 |> map(U64.to_i64_wrap)

	## Construct a `Generator` for 64-bit signed integers between two boundaries (inclusive)
	bounded_i64 : I64, I64 -> Generator(I64)
	bounded_i64 = |x, y| {
		(minimum, maximum) = sort(x, y)

		range = match I64.abs_diff(maximum, minimum).plus_try(1) {
			# we need full range `U64` generator
			Err(Overflow) => return Xoshiro.i64
			Ok(r) => r
		}

		|var $state| {
			{ value: offset, state: $state } = below(range)($state)

			value = minimum.to_u64_wrap().plus_wrap(offset).to_i64_wrap()

			{ value, state: $state }
		}
	}

	## `Generator` for an `F32` between two values excluding the high one
	##
	## Uses the upper 24 bits of one step, so every multiple of 2^-24 in
	## `[0, 1)` is equally likely before scaling to `[lo, hi)`.
	##
	## It is generally recommended NOT to use this when your intention is to convert
	## the floating point number to an integer due to potential rounding errors
	## etc, prefer the `bounded_*` integer generators for those cases
	f32 : F32, F32 -> Generator(F32)
	f32 = |lo, hi| {
		# Keep in sync with `Xoshiro.f64`

		width = hi - lo

		input_is_valid = lo.is_finite()
			and hi.is_finite()
			and width.is_finite()
			and width.is_positive()

		expect input_is_valid

		Xoshiro.u64
			|> map(
				|rand| {
					if (!input_is_valid) return lo

					# top 24 bits, scaled by 2^-24, give a uniform ratio in [0.0 .. 1.0)
					ratio = rand.shr_zf_wrap(40).to_f32() * two_pow_neg_24

					result = lo + (width * ratio)

					# in pathological rounding cases `result` can be too high
					# if this happens, step down to the nearest valid value below `hi`
					if result >= hi {
						step_down_f32(hi)
					} else {
						result
					}
				},
			)
	}

	## `Generator` for an `F64` between two values excluding the high one
	##
	## Uses the upper 53 bits of one step, so every multiple of 2^-53 in
	## `[0, 1)` is equally likely before scaling to `[lo, hi)`.
	##
	## It is generally recommended NOT to use this when your intention is to convert
	## the floating point number to an integer due to potential rounding errors
	## etc, prefer the `bounded_*` integer generators for those cases
	f64 : F64, F64 -> Generator(F64)
	f64 = |lo, hi| {
		# see commentary on `Xoshiro.f32` (these must be kept in sync!)

		width = hi - lo

		input_is_valid = lo.is_finite()
			and hi.is_finite()
			and width.is_finite()
			and width.is_positive()

		expect input_is_valid

		Xoshiro.u64
			|> map(
				|rand| {
					if (!input_is_valid) return lo

					# top 53 bits, scaled by 2^-53, give a uniform ratio in [0.0 .. 1.0)
					ratio = rand.shr_zf_wrap(11).to_f64() * two_pow_neg_53

					result = lo + (width * ratio)

					# in pathological rounding cases `result` can be too high
					# if this happens, step down to the nearest valid value below `hi`
					if result >= hi {
						step_down_f64(hi)
					} else {
						result
					}
				},
			)
	}

	## Creates a `Generator` that randomly chooses from a series of items.
	## The first item is given explicitly as the first argument to ensure that
	## there's always at least one item to choose from. See `Xoshiro.choice_try`
	## for an alternative that checks for an empty `List`.
	choice : a, List(a) -> Generator(a)
	choice = |first, rest| {
		num_choices = 1 + rest.len()

		below(num_choices)
			|> map(
				|choice_index| {
					if choice_index == 0 {
						first
					} else {
						rest_index = choice_index - 1
						match rest.get(rest_index) {
							Ok(item) => item
							Err(OutOfBounds) => {
								crash "Xoshiro.choice: index out of bounds"
							}
						}
					}
				},
			)
	}

	## Creates a `Generator` that randomly chooses an item from a `List`.
	## Returns `Err(ListWasEmpty)` upon construction if given an empty `List`.
	## See `Xoshiro.choice` for a version that cannot return an error.
	choice_try : List(a) -> Try(Generator(a), [ListWasEmpty])
	choice_try = |items| {
		match items {
			[] => Err(ListWasEmpty)
			[first, .. as rest] => Ok(choice(first, rest))
		}
	}

	## Creates a `Generator` that randomly chooses from a series of items with
	## an associated weight. Higher weight indicates a higher probability
	## of selection. The weights don't need to add up to any particular value,
	## probability is relative to the total sum of given weights.
	## The first item is given explicitly as the first argument to ensure that
	## there's always at least one item to choose from.
	## See `Xoshiro.choice_weighted_try` for an alternative that checks for an
	## empty `List`
	choice_weighted : (a, F64), List((a, F64)) -> Generator(a)
	choice_weighted = |first, rest| {
		validate_weight = |weight| {
			expect weight.is_finite() and weight >= 0.0
			if (weight.is_finite()) weight.abs() else 0.0
		}

		# TODO: using noisy concat version due to current compiler bug
		all_choices_iter =
			(Iter.single(first).concat(rest.iter()))
				.map(|(item, weight)| (item, validate_weight(weight)))

		total_weight = all_choices_iter.map(|(_, weight)| weight).sum()

		Xoshiro.f64(0.0, total_weight)
			|> map(
				|rand| {
					var $cumulative_sum = 0.0

					for (item, weight) in all_choices_iter {
						$cumulative_sum = $cumulative_sum + weight
						if (rand < $cumulative_sum) return item
					}

					# we can only get here due to rounding error, just return last item
					last_choice = rest.last().ok_or(first)
					last_choice.0
				},
			)
	}

	## Creates a `Generator` that randomly chooses from a series of items with
	## an associated weight. Higher weight indicates higher a higher probability
	## of selection. The weights don't need to add up to any particular value,
	## probability is relative to the total sum of given weights.
	## Returns `Err(ListWasEmpty)` upon construction if given an empty `List`.
	## See `Xoshiro.choice_weighted` for a version that cannot return an error.
	choice_weighted_try : List((a, F64)) -> Try(Generator(a), [ListWasEmpty])
	choice_weighted_try = |items| {
		match items {
			[] => Err(ListWasEmpty)
			[first, .. as rest] => Ok(choice_weighted(first, rest))
		}
	}
}

# xoshiro256++ and SplitMix64 ---------------------------------------------------
#
# Ported from the reference C implementations by David Blackman and Sebastiano
# Vigna (public domain, CC0):
# - https://prng.di.unimi.it/xoshiro256plusplus.c
# - https://prng.di.unimi.it/splitmix64.c
# A copy of both, plus the derived generators below, lives in
# `ci/xoshiro/reference.c`; CI checks this module against it.

# The state transition of xoshiro256 (`next` in the reference, minus the output).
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

# See `jump` and `long_jump` in the reference: XOR together the states visited
# at the set bits of the jump polynomial.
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

# The SplitMix64 increment, 2^64 / golden ratio.
splitmix64_gamma : U64
splitmix64_gamma = 0x9e37_79b9_7f4a_7c15

# The SplitMix64 output function (`next` in the reference, after the increment).
splitmix64_mix : U64 -> U64
splitmix64_mix = |x| {
	z1 = x.bitwise_xor(x.shr_zf_wrap(30)).times_wrap(0xbf58_476d_1ce4_e5b9)
	z2 = z1.bitwise_xor(z1.shr_zf_wrap(27)).times_wrap(0x94d0_49bb_1331_11eb)
	z2.bitwise_xor(z2.shr_zf_wrap(31))
}

rotl : U64, U8 -> U64
rotl = |x, k| x.shl_wrap(k).bitwise_or(x.shr_zf_wrap(64 - k))

# Helpers for the above constructors -------------------------------------------

# Generate a random U64 in the range `[0, range)`, for `range >= 1`, with no
# bias, using Lemire's "nearly divisionless" method
# (https://arxiv.org/abs/1805.10941). The high 64 bits of `x * range` are the
# result; a draw is rejected only when its low 64 bits fall below
# `2^64 mod range`, which needs a division and happens with probability
# `range / 2^64` at most. So small ranges almost never pay for a division or a
# second draw.
below : U64 -> Generator(U64)
below = |range| {
	|var $state| {
		{ value: x, state: $state } = Xoshiro.u64($state)
		var $m = x.to_u128() * range.to_u128()

		if $m.to_u64_wrap() < range {
			threshold = negate_wrap_u64(range) % range

			while $m.to_u64_wrap() < threshold {
				{ value: retry, state: $state } = Xoshiro.u64($state)
				$m = retry.to_u128() * range.to_u128()
			}
		}

		{ value: $m.shr_zf_wrap(64).to_u64_wrap(), state: $state }
	}
}

sort = |x, y|
	if x <= y {
		(x, y)
	} else {
		(y, x)
	}

negate_wrap_u64 : U64 -> U64
negate_wrap_u64 = |a| a.bitwise_not().plus_wrap(1)

# 2^-53 and 2^-24, built from their bit patterns so they are exact.
two_pow_neg_53 : F64
two_pow_neg_53 = F64.from_bits(0x3ca0_0000_0000_0000)

two_pow_neg_24 : F32
two_pow_neg_24 = F32.from_bits(0x3380_0000)

step_down_f32 : F32 -> F32
step_down_f32 = |a| {
	if a.is_nan() or a == -(F32.infinity) {
		return a
	}

	bits = if a.is_zero() {
		# for positive zero or negative zero, return highest negative subnormal
		0x8000_0000
	} else if a.is_positive() {
		# positive magnitude shrinks towards 0.0
		# also brings F32.infinity down to F32.highest
		F32.to_bits(a) - 1
	} else {
		# negative magnitude grows away from 0.0
		# also brings F32.lowest to negative F32.infinity
		F32.to_bits(a) + 1
	}

	F32.from_bits(bits)
}

step_down_f64 : F64 -> F64
step_down_f64 = |a| {
	if a.is_nan() or a == -(F64.infinity) {
		return a
	}

	bits = if a.is_zero() {
		# for positive zero or negative zero, return highest negative subnormal
		0x8000_0000_0000_0000
	} else if a.is_positive() {
		# positive magnitude shrinks towards 0.0
		# also brings F64.infinity down to F64.highest
		F64.to_bits(a) - 1
	} else {
		# negative magnitude grows away from 0.0
		# also brings F64.lowest to negative F64.infinity
		F64.to_bits(a) + 1
	}

	F64.from_bits(bits)
}

# Tests

test_passes_with_many_seeds : (U64 -> Bool) -> Bool
test_passes_with_many_seeds = |test_predicate| {
	var $all_passed = True

	for seed_num in 0.U64..<100 {
		$all_passed = $all_passed and test_predicate(seed_num)
	}

	$all_passed
}

take : Xoshiro.Generator(a), Xoshiro.State, U64 -> List(a)
take = |generator, state, count| Xoshiro.list(generator, count)(state).value

# Known-answer tests --------------------------------------------------------------
#
# Regenerate with `ci/xoshiro/check_reference.sh`, which also checks them
# against the C reference and Rust's `rand_xoshiro`.

# The reference test in Rust's `rand_xoshiro` (state [1, 2, 3, 4]); those
# values come from the C reference implementation.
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

# `seed` matches `Xoshiro256PlusPlus::seed_from_u64`
expect
	take(Xoshiro.u64, Xoshiro.seed(0), 4)
		== [5987356902031041503, 7051070477665621255, 6633766593972829180, 211316841551650330]

expect
	take(Xoshiro.u64, Xoshiro.seed(42), 4)
		== [15021278609987233951, 5881210131331364753, 18149643915985481100, 12933668939759105464]

expect
	take(Xoshiro.u64, Xoshiro.seed(U64.highest), 4)
		== [6254647548650071986, 16610832622747802512, 16422857234328439435, 5048281510058307187]

# `u32` is the upper half of `u64`, like `rand_xoshiro`'s `next_u32`
expect
	take(Xoshiro.u32, Xoshiro.seed(42), 4)
		== [3497413967, 1369325940, 4225793275, 3011354464]

expect {
	state = Xoshiro.seed(7).jump()
	take(Xoshiro.u64, state, 3) == [17670575670617547464, 7642216521307084040, 17269999975335588492]
}

expect {
	state = Xoshiro.seed(7).long_jump()
	take(Xoshiro.u64, state, 3) == [215316657740975168, 2213038965468257198, 4576962700033062999]
}

expect
	take(Xoshiro.bounded_u64(1, 6), Xoshiro.seed(42), 10)
		== [5, 2, 6, 5, 5, 4, 1, 4, 2, 6]

# A range just over 2^63 rejects about half of all draws, exercising the retry loop.
expect
	take(Xoshiro.bounded_u64(0, 0x8000_0000_0000_0000), Xoshiro.seed(1), 5)
		== [6882635817876368235, 3168237733809651673, 3639362766720477220, 1442046146537346141, 5138646255534214865]

expect
	take(Xoshiro.bounded_i64(-1000, 1000), Xoshiro.seed(3), 5)
		== [-898, 296, 734, 690, 254]

expect
	take(Xoshiro.f64(0.0, 1.0), Xoshiro.seed(42), 3)
		== [0.8143051451229099, 0.3188210400616611, 0.9838941681774888]

expect
	take(Xoshiro.f32(0.0, 1.0), Xoshiro.seed(42), 3)
		== [0.814305127, 0.318821013, 0.98389411]

expect
	take(Xoshiro.bool, Xoshiro.seed(42), 8)
		== [True, False, True, True, True, True, False, True]

# Behavior tests (mirroring the `Random` tests) -----------------------------------

expect {
	always_five = Xoshiro.static(5)

	test_passes_with_many_seeds(
		|seed_num| {
			this_seed = Xoshiro.seed(seed_num)
			rand_generation = Xoshiro.step(this_seed, always_five)

			rand_generation.value == 5
		},
	)
}

expect {
	this_seed = Xoshiro.seed(U64.highest)
	rand_generation = Xoshiro.step(this_seed, Xoshiro.static(5))

	rand_generation.value == 5
}

expect {
	doubled_int = Xoshiro.bounded_i32(-100, 100) |> Xoshiro.map(|i| i * 2)

	test_passes_with_many_seeds(
		|seed_num| {
			this_seed = Xoshiro.seed(seed_num)
			rand_generation = Xoshiro.step(this_seed, Xoshiro.bounded_i32(-100, 100))
			doubled_rand_generation = Xoshiro.step(this_seed, doubled_int)

			rand_generation.value * 2 == doubled_rand_generation.value
		},
	)
}

expect {
	color_component_gen = Xoshiro.bounded_i32(0, 255)
	rgb_generator = { r: color_component_gen, g: color_component_gen, b: color_component_gen }.Xoshiro

	test_passes_with_many_seeds(
		|seed_num| {
			this_seed = Xoshiro.seed(seed_num)
			{ value: color, .. } = Xoshiro.step(this_seed, rgb_generator)
			{ r, g, b } = color

			r >= 0 and r <= 255 and g >= 0 and g <= 255 and b >= 0 and b <= 255
		},
	)
}

# sanity check for non-bounded generators, checking for overflows/crashes etc
expect {
	unbounded_values = {
		bool: Xoshiro.bool,
		u8: Xoshiro.u8,
		i8: Xoshiro.i8,
		u16: Xoshiro.u16,
		i16: Xoshiro.i16,
		u32: Xoshiro.u32,
		i32: Xoshiro.i32,
		u64: Xoshiro.u64,
		i64: Xoshiro.i64,
	}.Xoshiro

	_ = unbounded_values(Xoshiro.seed(123))

	True
}

# bounds tests with random bounds

make_bounded_generator_test = |bound_generator, make_bounded_generator| {
	|seed_num| {
		var $state = Xoshiro.seed(seed_num)

		{ value: bound_a, state: $state } = Xoshiro.step($state, bound_generator)
		{ value: bound_b, state: $state } = Xoshiro.step($state, bound_generator)

		generator = make_bounded_generator(bound_a, bound_b)

		{ value, .. } = Xoshiro.step($state, generator)

		(lo, hi) = sort(bound_a, bound_b)

		value >= lo and value <= hi
	}
}

expect test_passes_with_many_seeds(make_bounded_generator_test(Xoshiro.u8, Xoshiro.bounded_u8))
expect test_passes_with_many_seeds(make_bounded_generator_test(Xoshiro.u16, Xoshiro.bounded_u16))
expect test_passes_with_many_seeds(make_bounded_generator_test(Xoshiro.u32, Xoshiro.bounded_u32))
expect test_passes_with_many_seeds(make_bounded_generator_test(Xoshiro.u64, Xoshiro.bounded_u64))
expect test_passes_with_many_seeds(make_bounded_generator_test(Xoshiro.i8, Xoshiro.bounded_i8))
expect test_passes_with_many_seeds(make_bounded_generator_test(Xoshiro.i16, Xoshiro.bounded_i16))
expect test_passes_with_many_seeds(make_bounded_generator_test(Xoshiro.i32, Xoshiro.bounded_i32))
expect test_passes_with_many_seeds(make_bounded_generator_test(Xoshiro.i64, Xoshiro.bounded_i64))

# bounds tests with single number range

expect test_passes_with_many_seeds(|s| Xoshiro.step(Xoshiro.seed(s), Xoshiro.bounded_u32(42, 42)).value == 42)
expect test_passes_with_many_seeds(|s| Xoshiro.step(Xoshiro.seed(s), Xoshiro.bounded_i32(-7, -7)).value == -7)
expect test_passes_with_many_seeds(|s| Xoshiro.step(Xoshiro.seed(s), Xoshiro.bounded_u32(0, 0)).value == 0)

# reversed bounds give the same value
expect
	test_passes_with_many_seeds(
		|s| {
			state = Xoshiro.seed(s)
			Xoshiro.step(state, Xoshiro.bounded_i16(-300, 300)) == Xoshiro.step(state, Xoshiro.bounded_i16(300, -300))
		},
	)

# full and near-full ranges must not overflow
expect {
	test_seed = Xoshiro.seed(6)
	_ = Xoshiro.bounded_i32(I32.lowest, I32.highest)(test_seed)
	_ = Xoshiro.bounded_i32(I32.highest, I32.lowest + 1)(test_seed)
	_ = Xoshiro.bounded_u32(U32.lowest, U32.highest)(test_seed)
	_ = Xoshiro.bounded_i64(I64.lowest, I64.highest)(test_seed)
	_ = Xoshiro.bounded_i64(I64.lowest, I64.highest - 1)(test_seed)
	_ = Xoshiro.bounded_u64(U64.lowest, U64.highest)(test_seed)
	_ = Xoshiro.bounded_u64(U64.highest, U64.lowest + 1)(test_seed)
	True
}

expect
	test_passes_with_many_seeds(
		|s| {
			value = Xoshiro.step(Xoshiro.seed(s), Xoshiro.bounded_i64(I64.lowest, I64.lowest + 2)).value
			value >= I64.lowest and value <= I64.lowest + 2
		},
	)

# every value of a small range shows up
expect {
	seen = take(Xoshiro.bounded_u8(1, 6), Xoshiro.seed(0), 200) |> Set.from_list
	seen == Set.from_list([1, 2, 3, 4, 5, 6])
}

# test shuffle
expect {
	items = (0..<100).iter().collect()
	expected_sum = items.sum()

	test_passes_with_many_seeds(
		|seed_num| {
			{ value: shuffled_items, .. } = Xoshiro.shuffle(items)(Xoshiro.seed(seed_num))
			shuffled_items.sum() == expected_sum and shuffled_items != items
		},
	)
}

expect Xoshiro.shuffle([1])(Xoshiro.seed(0)).value == [1]

# record builder and `Xoshiro.list` agree
expect {
	initial_state = Xoshiro.seed(33)

	record_generator = {
		n1: Xoshiro.u32,
		n2: Xoshiro.u32,
		n3: Xoshiro.u32,
		n4: Xoshiro.u32,
		n5: Xoshiro.u32,
		n6: Xoshiro.u32,
	}.Xoshiro

	record = record_generator(initial_state)
	{ n1, n2, n3, n4, n5, n6 } = record.value

	list = Xoshiro.list(Xoshiro.u32, 6)(initial_state)

	[n1, n2, n3, n4, n5, n6] == list.value and record.state == list.state
}

# `next` continues from a generation's state
expect {
	first = Xoshiro.step(Xoshiro.seed(5), Xoshiro.u64)
	second = Xoshiro.next(first, Xoshiro.u64)

	[first.value, second.value] == take(Xoshiro.u64, Xoshiro.seed(5), 2)
}

# jumped streams don't start where the original does
expect {
	state = Xoshiro.seed(9)
	a = take(Xoshiro.u64, state, 4)
	b = take(Xoshiro.u64, state.jump(), 4)
	c = take(Xoshiro.u64, state.long_jump(), 4)

	a != b and a != c and b != c
}

expect
	test_passes_with_many_seeds(
		|s| {
			{ value, .. } = Xoshiro.step(Xoshiro.seed(s), Xoshiro.f32(-1000, -999))
			value >= -1000 and value < -999
		},
	)

expect
	test_passes_with_many_seeds(
		|s| {
			{ value, .. } = Xoshiro.step(Xoshiro.seed(s), Xoshiro.f32(-0.1, 0.2))
			value >= -0.1 and value < 0.2
		},
	)

expect
	test_passes_with_many_seeds(
		|s| {
			{ value, .. } = Xoshiro.step(Xoshiro.seed(s), Xoshiro.f64(-1000, 5000))
			value >= -1000 and value < 5000
		},
	)

expect
	test_passes_with_many_seeds(
		|s| {
			{ value, .. } = Xoshiro.step(Xoshiro.seed(s), Xoshiro.f64(1000, 1001))
			value >= 1000 and value < 1001
		},
	)

# a range so narrow that rounding often lands on `hi` still excludes it
expect {
	lo = 1.0
	hi = F64.from_bits(F64.to_bits(1.0) + 1)
	take(Xoshiro.f64(lo, hi), Xoshiro.seed(0), 100).all(|x| x == lo)
}

# Xoshiro.choice all choices eventually encountered
expect {
	choice_generator = Xoshiro.choice(A, [B, C])
	seen = take(choice_generator, Xoshiro.seed(0), 100) |> Set.from_list

	[A, B, C].all(|choice| seen.contains(choice))
}

expect {
	choice_generator = Xoshiro.choice_try([A, B, C])?
	seen = take(choice_generator, Xoshiro.seed(0), 100) |> Set.from_list

	[A, B, C].all(|choice| seen.contains(choice))
}

expect {
	result : Try(Xoshiro.Generator(U8), [ListWasEmpty])
	result = Xoshiro.choice_try([])
	result.is_err()
}

# Not a fool-proof test but if it fails you should probably go buy a lottery ticket
expect {
	choice_generator = Xoshiro.choice_weighted((A, 0.0000000001), [(B, 1000000000), (C, 1000000000)])
	seen = take(choice_generator, Xoshiro.seed(0), 100) |> Set.from_list

	seen.contains(A) == False and seen.contains(B) and seen.contains(C)
}

expect {
	choice_generator = Xoshiro.choice_weighted_try([(A, 1), (B, 1), (C, 1)])?
	seen = take(choice_generator, Xoshiro.seed(0), 100) |> Set.from_list

	[A, B, C].all(|choice| seen.contains(choice))
}

expect {
	generator = Xoshiro.chain(
		Xoshiro.static(3),
		|count| Xoshiro.list(Xoshiro.static(4), count),
	)

	generator(Xoshiro.seed(0)).value == [4, 4, 4]
}

expect step_down_f64(1.0) < 1.0
expect step_down_f32(1.0) < 1.0
