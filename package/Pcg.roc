import Core

## PCG RXS-M-XS 32/32 algorithms, seeding, and generators.
##
## Exposed as `Random.Advanced.Pcg`. Most code should start with `Random` (which
## defaults to xoshiro256++). Use `Random.Advanced.Pcg` directly when you need 32-bit
## state, `fast_forward` / `rewind`, explicit `seed_variant` sequence IDs, or
## bit-exact parity with `pcg-c`.
##
## ```roc
## import rand.Random.Advanced.Pcg
##
## first = Pcg.list(Pcg.u32, 3)(Pcg.seed(42))
## replay = Pcg.list(Pcg.u32, 3)(first.state.rewind(3))
## expect replay == first
## ```
##
## Based on [PCG: A Family of Simple Fast Space-Efficient Statistically Good
## Algorithms for Random Number Generation](https://www.pcg-random.org/pdf/hmc-cs-2014-0905.pdf)
## and `pcg_variants.h`. Original Roc implementation by JanCVanB (January 2022).
##
## Not cryptographically secure. Do not use for keys, tokens, or secrets.
Pcg :: [].{

	## A generator that produces pseudorandom `value`s using PCG32.
	Generator(value) : State -> Generation(value)

	## A pseudorandom value paired with the updated `State`.
	Generation(value) : { value : value, state : State }

	## Internal 32-bit state and sequence increment for PCG generators.
	State :: { s : U32, update_increment : U32 }.{

		## Compare two states with `==`. Equal states replay the same draws.
		##
		## ```roc
		## first = Pcg.seed(42)
		## expect first == first.fast_forward(5).rewind(5)
		## ```
		is_eq : _

		## Use states as keys in a `Dict` or members of a `Set`.
		##
		## ```roc
		## first = Pcg.seed(42)
		## seen = Set.from_list([first, Pcg.step(first, Pcg.u32).state])
		## expect seen.len() == 2
		## ```
		to_hash : _

		## Advance by `delta` 32-bit words in `O(log delta)` time.
		## Positions wrap after 2^32 steps.
		##
		## ```roc
		## after_ten_words = Pcg.seed(42).fast_forward(10)
		## ```
		fast_forward : State, U32 -> State
		fast_forward = |state, var $delta| {
			var $acc_mult = 1.U32
			var $acc_plus = 0.U32
			var $cur_mult = default_u32_update_multiplier
			var $cur_plus = state.update_increment

			while $delta > 0 {
				if $delta % 2 == 1 {
					$acc_mult = mul_wrap_u32($acc_mult, $cur_mult)
					$acc_plus = mul_wrap_u32($acc_plus, $cur_mult) |> add_wrap_u32($cur_plus)
				}
				$cur_plus = add_wrap_u32($cur_mult, 1) |> mul_wrap_u32($cur_plus)
				$cur_mult = mul_wrap_u32($cur_mult, $cur_mult)
				$delta = $delta // 2
			}

			next_s = mul_wrap_u32(state.s, $acc_mult) |> add_wrap_u32($acc_plus)
			{ ..state, s: next_s }
		}

		## Move back by `delta` 32-bit words in `O(log delta)` time.
		## To replay one `u64` draw, rewind two steps.
		##
		## ```roc
		## draw = Pcg.step(Pcg.seed(42), Pcg.u64)
		## replay = Pcg.step(draw.state.rewind(2), Pcg.u64)
		## expect replay == draw
		## ```
		rewind : State, U32 -> State
		rewind = |state, delta| state.fast_forward(Core.negate_wrap_u32(delta))
	}

	## Construct an initial `State` from a `U32` seed using the default sequence ID.
	##
	## ```roc
	## initial = Pcg.seed(42)
	## ```
	seed : U32 -> State
	seed = |initial_seed| {
		default_sequence_id = U32.shr_zf_wrap(default_u32_update_increment, 1)
		seed_variant(initial_seed, default_sequence_id)
	}

	## Start a PCG sequence from a seed and the low 31 bits of an ID.
	## Distinct variants can still share output bits. For example, with
	## the same seed, IDs 0 and 2^30 match on every other 32-bit draw.
	## For parallel workers, consider numbered Philox streams.
	##
	## ```roc
	## state = Pcg.seed_variant(42, 7)
	## ```
	seed_variant : U32, U32 -> State
	seed_variant = |initial_seed, sequence_id| {
		# Ensure `update_increment` is odd, shifting `sequence_id` and discarding its MSB.
		update_increment = sequence_id.shl_wrap(1).bitwise_or(1)

		var $seed = State.({ s: 0, update_increment })
		$seed = update($seed)
		$seed = { ..$seed, s: add_wrap_u32($seed.s, initial_seed) }
		update($seed)
	}

	## Draw a value and return it with the updated state.
	##
	## ```roc
	## die = Pcg.bounded_u8(1, 6)
	## { value: roll, state: after_roll } = Pcg.step(Pcg.seed(42), die)
	## ```
	step : State, Generator(value) -> Generation(value)
	step = Core.step

	## Continue from the state returned by the previous draw.
	##
	## ```roc
	## first = Pcg.step(Pcg.seed(42), Pcg.bool)
	## second = Pcg.next(first, Pcg.bounded_u8(1, 6))
	## ```
	next : Generation(_), Generator(value) -> Generation(value)
	next = Core.next

	## Return a fixed value and leave the state unchanged.
	##
	## ```roc
	## no_rain = Pcg.static(0.0)
	## ```
	static : value -> Generator(value)
	static = Core.static

	## Transform a draw without consuming extra random values.
	##
	## ```roc
	## percent = Pcg.map(Pcg.bounded_u8(0, 100), |n| "${n.to_str()}%")
	## ```
	map : Generator(a), (a -> b) -> Generator(b)
	map = Core.map

	## Draw twice in order, then combine the results.
	##
	## ```roc
	## die = Pcg.bounded_u8(1, 6)
	## total = Pcg.map2(die, die, |a, b| a + b)
	## ```
	map2 : Generator(a), Generator(b), (a, b -> c) -> Generator(c)
	map2 = Core.map2

	## Use the first draw to choose the next generator.
	##
	## ```roc
	## length = Pcg.bounded_u64(1, 10)
	## bytes = Pcg.chain(length, |n| Pcg.list(Pcg.u8, n))
	## ```
	chain : Generator(a), (a -> Generator(b)) -> Generator(b)
	chain = Core.chain

	## Generate a list of `length` random values.
	##
	## ```roc
	## five_dice = Pcg.list(Pcg.bounded_u8(1, 6), 5)
	## ```
	list : Generator(a), U64 -> Generator(List(a))
	list = Core.list

	## Generate a uniformly shuffled copy of a `List` using Fisher-Yates.
	##
	## ```roc
	## order = Pcg.shuffle(["Ada", "Bo", "Cy"])
	## ```
	shuffle : List(a) -> Generator(List(a))
	shuffle = |items| Core.shuffle_with(items, u64_exclusive_range_step)

	## A `Generator` that produces `True` or `False` with equal probability.
	##
	## ```roc
	## heads = Pcg.step(Pcg.seed(42), Pcg.bool).value
	## ```
	bool : Generator(Bool)
	bool = |state| {
		{ value, state: next_state } = u32(state)
		{ value: value.is_odd(), state: next_state }
	}

	## A `Generator` for the full range of 8-bit unsigned integers.
	##
	## ```roc
	## red = Pcg.step(Pcg.seed(42), Pcg.u8).value
	## ```
	u8 : Generator(U8)
	u8 = |state| {
		{ value, state: next_state } = u32(state)
		{ value: value.to_u8_wrap(), state: next_state }
	}

	## Construct a `Generator` for 8-bit unsigned integers between two bounds (inclusive).
	##
	## ```roc
	## die = Pcg.bounded_u8(1, 6)
	## ```
	bounded_u8 : U8, U8 -> Generator(U8)
	bounded_u8 = |x, y| {
		(minimum, maximum) = Core.sort(x.to_u32(), y.to_u32())
		range = (maximum - minimum) + 1
		threshold = Core.negate_wrap_u32(range) % range

		|state| {
			{ value: offset, state: next_state } = u32_below_with_threshold(state, range, threshold)
			{ value: (minimum + offset).to_u8_wrap(), state: next_state }
		}
	}

	## A `Generator` for the full range of 8-bit signed integers.
	##
	## ```roc
	## offset = Pcg.step(Pcg.seed(42), Pcg.i8).value
	## ```
	i8 : Generator(I8)
	i8 = |state| {
		{ value, state: next_state } = u32(state)
		{ value: value.to_i8_wrap(), state: next_state }
	}

	## Construct a `Generator` for 8-bit signed integers between two bounds (inclusive).
	##
	## ```roc
	## shift = Pcg.bounded_i8(-5, 5)
	## ```
	bounded_i8 : I8, I8 -> Generator(I8)
	bounded_i8 = |x, y| {
		(minimum, maximum) = Core.sort(x.to_i32(), y.to_i32())
		range = I32.abs_diff(maximum, minimum) + 1
		threshold = Core.negate_wrap_u32(range) % range
		min_bits = minimum.to_u32_wrap()

		|state| {
			{ value: offset, state: next_state } = u32_below_with_threshold(state, range, threshold)
			{ value: min_bits.plus_wrap(offset).to_i32_wrap().to_i8_wrap(), state: next_state }
		}
	}

	## A `Generator` for the full range of 16-bit unsigned integers.
	##
	## ```roc
	## word = Pcg.step(Pcg.seed(42), Pcg.u16).value
	## ```
	u16 : Generator(U16)
	u16 = |state| {
		{ value, state: next_state } = u32(state)
		{ value: value.to_u16_wrap(), state: next_state }
	}

	## Construct a `Generator` for 16-bit unsigned integers between two bounds (inclusive).
	##
	## ```roc
	## port = Pcg.bounded_u16(8000, 9000)
	## ```
	bounded_u16 : U16, U16 -> Generator(U16)
	bounded_u16 = |x, y| {
		(minimum, maximum) = Core.sort(x.to_u32(), y.to_u32())
		range = (maximum - minimum) + 1
		threshold = Core.negate_wrap_u32(range) % range

		|state| {
			{ value: offset, state: next_state } = u32_below_with_threshold(state, range, threshold)
			{ value: (minimum + offset).to_u16_wrap(), state: next_state }
		}
	}

	## A `Generator` for the full range of 16-bit signed integers.
	##
	## ```roc
	## amplitude = Pcg.step(Pcg.seed(42), Pcg.i16).value
	## ```
	i16 : Generator(I16)
	i16 = |state| {
		{ value, state: next_state } = u32(state)
		{ value: value.to_i16_wrap(), state: next_state }
	}

	## Construct a `Generator` for 16-bit signed integers between two bounds (inclusive).
	##
	## ```roc
	## sample = Pcg.bounded_i16(-1000, 1000)
	## ```
	bounded_i16 : I16, I16 -> Generator(I16)
	bounded_i16 = |x, y| {
		(minimum, maximum) = Core.sort(x.to_i32(), y.to_i32())
		range = I32.abs_diff(maximum, minimum) + 1
		threshold = Core.negate_wrap_u32(range) % range
		min_bits = minimum.to_u32_wrap()

		|state| {
			{ value: offset, state: next_state } = u32_below_with_threshold(state, range, threshold)
			{ value: min_bits.plus_wrap(offset).to_i32_wrap().to_i16_wrap(), state: next_state }
		}
	}

	## A `Generator` for the full range of 32-bit unsigned integers.
	##
	## ```roc
	## pixel = Pcg.step(Pcg.seed(42), Pcg.u32).value
	## ```
	u32 : Generator(U32)
	u32 = |state| {
		s = state.s
		rxs_shift_op = s.shr_zf_wrap(28).to_u8_wrap()
		word = s.bitwise_xor(s.shr_zf_wrap(rxs_shift_op + 4)).times_wrap(default_u32_permute_multiplier)
		value = word.bitwise_xor(word.shr_zf_wrap(22))
		next_s = s.times_wrap(default_u32_update_multiplier).plus_wrap(state.update_increment)
		{ value, state: State.({ s: next_s, update_increment: state.update_increment }) }
	}

	## Construct a `Generator` for 32-bit unsigned integers between two bounds (inclusive).
	##
	## ```roc
	## score = Pcg.bounded_u32(25, 75)
	## ```
	bounded_u32 : U32, U32 -> Generator(U32)
	bounded_u32 = |x, y| bounded_u32_helper(x, y)

	## A `Generator` for the full range of 32-bit signed integers.
	##
	## ```roc
	## position = Pcg.step(Pcg.seed(42), Pcg.i32).value
	## ```
	i32 : Generator(I32)
	i32 = |state| {
		{ value, state: next_state } = u32(state)
		{ value: value.to_i32_wrap(), state: next_state }
	}

	## Construct a `Generator` for 32-bit signed integers between two bounds (inclusive).
	##
	## ```roc
	## coordinate = Pcg.bounded_i32(-100, 100)
	## ```
	bounded_i32 : I32, I32 -> Generator(I32)
	bounded_i32 = |x, y| bounded_i32_helper(x, y)

	## Join two successive 32-bit words, high word first. A fixed PCG
	## variant has only 2^32 positions, so consecutive `u64` draws
	## repeat after 2^31 draws.
	##
	## ```roc
	## seed = Pcg.step(Pcg.seed(42), Pcg.u64).value
	## ```
	u64 : Generator(U64)
	u64 = |state| {
		inc = state.update_increment
		s0 = state.s
		r0 = s0.shr_zf_wrap(28).to_u8_wrap()
		w0 = s0.bitwise_xor(s0.shr_zf_wrap(r0 + 4)).times_wrap(default_u32_permute_multiplier)
		hi = w0.bitwise_xor(w0.shr_zf_wrap(22))
		s1 = s0.times_wrap(default_u32_update_multiplier).plus_wrap(inc)
		r1 = s1.shr_zf_wrap(28).to_u8_wrap()
		w1 = s1.bitwise_xor(s1.shr_zf_wrap(r1 + 4)).times_wrap(default_u32_permute_multiplier)
		lo = w1.bitwise_xor(w1.shr_zf_wrap(22))
		s2 = s1.times_wrap(default_u32_update_multiplier).plus_wrap(inc)
		value = hi.to_u64().shl_wrap(32).bitwise_or(lo.to_u64())
		{ value, state: State.({ s: s2, update_increment: inc }) }
	}

	## Construct a `Generator` for 64-bit unsigned integers between two bounds (inclusive).
	##
	## ```roc
	## index = Pcg.bounded_u64(0, 9999)
	## ```
	bounded_u64 : U64, U64 -> Generator(U64)
	bounded_u64 = |x, y| {
		(minimum, maximum) = Core.sort(x, y)

		range = match (maximum - minimum).plus_try(1) {
			Err(Overflow) => return u64
			Ok(r) => r
		}

		threshold = Core.negate_wrap_u64(range) % range

		|state| {
			{ value: offset, state: next_state } = u64_below_with_threshold(state, range, threshold)
			{ value: minimum + offset, state: next_state }
		}
	}

	## Interpret the two words from `u64` as one signed integer.
	## Consecutive `i64` draws repeat after 2^31 draws.
	##
	## ```roc
	## delta = Pcg.step(Pcg.seed(42), Pcg.i64).value
	## ```
	i64 : Generator(I64)
	i64 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.to_i64_wrap(), state: next_state }
	}

	## Construct a `Generator` for 64-bit signed integers between two bounds (inclusive).
	##
	## ```roc
	## time_offset = Pcg.bounded_i64(-5000, 5000)
	## ```
	bounded_i64 : I64, I64 -> Generator(I64)
	bounded_i64 = |x, y| {
		(minimum, maximum) = Core.sort(x, y)

		range = match I64.abs_diff(maximum, minimum).plus_try(1) {
			Err(Overflow) => return i64
			Ok(r) => r
		}

		threshold = Core.negate_wrap_u64(range) % range
		min_bits = minimum.to_u64_wrap()

		|state| {
			{ value: offset, state: next_state } = u64_below_with_threshold(state, range, threshold)
			{ value: min_bits.plus_wrap(offset).to_i64_wrap(), state: next_state }
		}
	}

	## `Generator` for an `F32` in `[lo, hi)` (excluding `hi`).
	##
	## ```roc
	## opacity = Pcg.f32(0.0, 1.0)
	## ```
	f32 : F32, F32 -> Generator(F32)
	f32 = |lo, hi| {
		input_is_valid = Core.is_valid_f32_bounds(lo, hi)
		expect input_is_valid

		|state| {
			{ value: rand, state: next_state } = u32(state)
			if (!input_is_valid) return { value: lo, state: next_state }

			float_1_to_2 = F32.from_bits(U32.bitwise_or(one_f32_bits, U32.bitwise_and(rand, 0x007f_ffff)))
			ratio = float_1_to_2 - 1.0

			{ value: Core.scale_ratio_f32(lo, hi, ratio), state: next_state }
		}
	}

	## `Generator` for an `F64` in `[lo, hi)` (excluding `hi`).
	##
	## ```roc
	## angle = Pcg.f64(0.0, 360.0)
	## ```
	f64 : F64, F64 -> Generator(F64)
	f64 = |lo, hi| {
		input_is_valid = Core.is_valid_f64_bounds(lo, hi)
		expect input_is_valid

		|state| {
			{ value: rand, state: next_state } = u64(state)
			if (!input_is_valid) return { value: lo, state: next_state }

			float_1_to_2 = F64.from_bits(U64.bitwise_or(one_f64_bits, U64.bitwise_and(rand, 0x000f_ffff_ffff_ffff)))
			ratio = float_1_to_2 - 1.0

			{ value: Core.scale_ratio_f64(lo, hi, ratio), state: next_state }
		}
	}

	## `Generator` for an `F64` strictly inside `(0.0, 1.0)` on the exact
	## midpoints `[2^-53, 1 - 2^-53]`.
	##
	## Pass this to `Random.Advanced.Distributions.*` to sample non-uniform
	## distributions directly on `Pcg.State`.
	##
	## ```roc
	## probability = Pcg.step(Pcg.seed(42), Pcg.unit_open_f64).value
	## ```
	unit_open_f64 : Generator(F64)
	unit_open_f64 = |state| {
		{ value: raw, state: next_state } = u64(state)
		{ value: Core.unit_open_from_u64(raw), state: next_state }
	}

	## Randomly choose from a non-empty collection of items.
	##
	## ```roc
	## suit = Pcg.choice("Hearts", ["Diamonds", "Clubs", "Spades"])
	## ```
	choice : a, List(a) -> Generator(a)
	choice = |first, rest| Core.choice_with(first, rest, u64_exclusive_range_unbiased)

	## Randomly choose an item from a `List`, returning `Err(ListWasEmpty)` if empty.
	##
	## ```roc
	## player = Pcg.choice_try(["Ada", "Bo", "Cy"])?
	## ```
	choice_try : List(a) -> Try(Generator(a), [ListWasEmpty])
	choice_try = |items| Core.choice_try_with(items, u64_exclusive_range_unbiased)

	## Randomly choose from a non-empty collection of weighted items.
	## All-zero weights give uniform choice. Positive infinities give uniform
	## choice among those entries. Negative and NaN weights crash.
	##
	## ```roc
	## rarity = Pcg.choice_weighted(("Common", 7.0), [("Rare", 1.0)])
	## ```
	choice_weighted : (a, F64), List((a, F64)) -> Generator(a)
	choice_weighted = |first, rest| Core.choice_weighted_with(first, rest, f64, u64_exclusive_range_unbiased)

	## Randomly choose from a list of weighted items, returning `Err(ListWasEmpty)` if empty.
	## The same weight rules as `choice_weighted` apply.
	##
	## ```roc
	## terrain = Pcg.choice_weighted_try([("Water", 7.0), ("Land", 3.0)])?
	## ```
	choice_weighted_try : List((a, F64)) -> Try(Generator(a), [ListWasEmpty])
	choice_weighted_try = |items| Core.choice_weighted_try_with(items, f64, u64_exclusive_range_unbiased)
}

# PCG internals ----------------------------------------------------------------

u32_below_with_threshold : Pcg.State, U32, U32 -> Pcg.Generation(U32)
u32_below_with_threshold = |var $state, range, threshold| {
	while True {
		{ value: x, state: $state } = Pcg.u32($state)
		if x >= threshold {
			return { value: x % range, state: $state }
		}
	}
}

u64_below_with_threshold : Pcg.State, U64, U64 -> Pcg.Generation(U64)
u64_below_with_threshold = |var $state, range, threshold| {
	while True {
		{ value: x, state: $state } = Pcg.u64($state)
		if x >= threshold {
			return { value: x % range, state: $state }
		}
	}
}

u64_exclusive_range_step : Pcg.State, U64 -> Pcg.Generation(U64)
u64_exclusive_range_step = |state, range| {
	threshold = Core.negate_wrap_u64(range) % range
	u64_below_with_threshold(state, range, threshold)
}

u64_exclusive_range_unbiased : U64 -> Pcg.Generator(U64)
u64_exclusive_range_unbiased = |range| {
	threshold = Core.negate_wrap_u64(range) % range
	|state| u64_below_with_threshold(state, range, threshold)
}

bounded_u32_helper : int, int -> Pcg.Generator(U32) where [int.to_u32 : int -> U32]
bounded_u32_helper = |x, y| {
	(minimum, maximum) = Core.sort(x.to_u32(), y.to_u32())

	range : U32
	range = match (maximum - minimum).plus_try(1) {
		Ok(r) => r
		Err(Overflow) => return Pcg.u32
	}

	threshold = Core.negate_wrap_u32(range) % range

	|state| {
		{ value: offset, state: next_state } = u32_below_with_threshold(state, range, threshold)
		{ value: minimum + offset, state: next_state }
	}
}

bounded_i32_helper : int, int -> Pcg.Generator(I32) where [int.to_i32 : int -> I32]
bounded_i32_helper = |x, y| {
	(minimum, maximum) = Core.sort(x.to_i32(), y.to_i32())

	range : U32
	range = match I32.abs_diff(maximum, minimum).plus_try(1) {
		Ok(r) => r
		Err(Overflow) => return Pcg.i32
	}

	threshold = Core.negate_wrap_u32(range) % range
	min_bits = minimum.to_u32_wrap()

	|state| {
		{ value: offset, state: next_state } = u32_below_with_threshold(state, range, threshold)
		{ value: min_bits.plus_wrap(offset).to_i32_wrap(), state: next_state }
	}
}

one_f32_bits : U32
one_f32_bits = 0x3f80_0000

one_f64_bits : U64
one_f64_bits = 0x3ff0_0000_0000_0000

default_u32_permute_multiplier = 277_803_737

default_u32_update_increment = 2_891_336_453

default_u32_update_multiplier = 747_796_405

update : Pcg.State -> Pcg.State
update = |state| {
	next_s = state.s.times_wrap(default_u32_update_multiplier).plus_wrap(state.update_increment)
	{ ..state, s: next_s }
}

add_wrap_u32 : U32, U32 -> U32
add_wrap_u32 = |a, b| a.plus_wrap(b)

mul_wrap_u32 : U32, U32 -> U32
mul_wrap_u32 = |a, b| a.times_wrap(b)

# Tests ------------------------------------------------------------------------

## Regression test for #66: seeding with U32.highest does not overflow.
expect {
	this_seed = Pcg.seed(U32.highest)
	Pcg.step(this_seed, Pcg.static(5)).value == 5
}

# Known-answer test ported from PCG-C `test-low/check-base.c`.
pcg_c_known_answer_test_generator : Pcg.Generator(Str)
pcg_c_known_answer_test_generator = |state| {
	u32_to_hex_str : U32 -> Str
	u32_to_hex_str = |n| {
		digits = [28.U8, 24, 20, 16, 12, 8, 4, 0].iter().map(
			|shift| {
				nibble = n.shr_zf_wrap(shift).bitwise_and(0xF).to_u8_wrap()
				if (nibble < 10) nibble + '0' else (nibble - 10) + 'a'
			},
		).collect()
		"0x${Str.from_utf8_lossy(digits)}"
	}

	card_to_str : U32 -> Str
	card_to_str = |n| {
		ranks = ['A', '2', '3', '4', '5', '6', '7', '8', '9', 'T', 'J', 'Q', 'K']
		suits = ['h', 'c', 'd', 's']

		rank_char = match ranks.get((n // 4).to_u64()) {
			Ok(char) => char
			Err(OutOfBounds) => crash "rank out of bounds"
		}
		suit_char = match suits.get((n % 4).to_u64()) {
			Ok(char) => char
			Err(OutOfBounds) => crash "suit out of bounds"
		}

		Str.from_utf8_lossy([rank_char, suit_char])
	}

	deck_to_str : List(U32) -> Str
	deck_to_str = |deck| {
		groups = [
			deck.sublist({ start: 0, len: 22 }),
			deck.sublist({ start: 22, len: 22 }),
			deck.sublist({ start: 44, len: 22 }),
		]

		groups
			.map(|group| group.map(|card| " ${card_to_str(card)}") |> Str.join_with(""))
			|> Str.join_with("\n\t")
	}

	test_round_to_str : TestRound, U64 -> Str
	test_round_to_str = |round, index| {
		{ u32_list, u32_list_again, coins, rolls, cards } = round

		u32_list_str = u32_list.map(u32_to_hex_str) |> Str.join_with(" ")
		u32_list_again_str = u32_list_again.map(u32_to_hex_str) |> Str.join_with(" ")
		coins_str = coins.map(|n| if (n == 0) 'T' else 'H') |> Str.from_utf8_lossy
		rolls_str = rolls.map(U32.to_str) |> Str.join_with(" ")
		cards_str = deck_to_str(cards)

		\\Round ${(index + 1).to_str()}:
		\\  32bit: ${u32_list_str}
		\\  Again: ${u32_list_again_str}
		\\  Coins: ${coins_str}
		\\  Rolls: ${rolls_str}
		\\  Cards:${cards_str}
	}

	test_rounds = Pcg.list(test_round_generator, 5)(state)
	value = test_rounds.value.map_with_index(test_round_to_str) |> Str.join_with("\n\n")
	{ value, state: test_rounds.state }
}

shuffle_with_u32 : List(a) -> Pcg.Generator(List(a))
shuffle_with_u32 = |items|
	|var $state| {
		if (items.len() < 2) return { value: items, state: $state }

		var $items = items
		for i in (1..<items.len()).iter_rev() {
			{ value: choice_i, state: $state } = Pcg.bounded_u32(0, i.to_u32_wrap())($state)
			$items = match $items.swap(i, choice_i.to_u64()) {
				Ok(l) => l
				Err(OutOfBounds) => crash "error in `shuffle_with_u32`"
			}
		}

		{ value: $items, state: $state }
	}

TestRound : {
	u32_list : List(U32),
	u32_list_again : List(U32),
	coins : List(U32),
	rolls : List(U32),
	cards : List(U32),
}

test_round_generator : Pcg.Generator(TestRound)
test_round_generator = |var $state| {
	{ value: u32_list, state: $state } = Pcg.list(Pcg.u32, 6)($state)
	$state = $state.rewind(6)
	{ value: u32_list_again, state: $state } = Pcg.list(Pcg.u32, 6)($state)
	{ value: coins, state: $state } = Pcg.list(Pcg.bounded_u32(0, 1), 65)($state)
	{ value: rolls, state: $state } = Pcg.list(Pcg.bounded_u32(1, 6), 33)($state)

	random_deck = shuffle_with_u32((0.U32..<52).iter().collect())
	{ value: cards, state: $state } = random_deck($state)

	{
		value: { u32_list, u32_list_again, coins, rolls, cards },
		state: $state,
	}
}

## Known-answer test matching PCG-C `check-oneseq-32-rxs-m-xs-32.out`.
expect {
	state = Pcg.seed(42)
	actual = pcg_c_known_answer_test_generator(state)

	expected =
		\\Round 1:
		\\  32bit: 0x256b5357 0xa5efad32 0x170b7830 0x334a5b22 0x3de5c680 0x9b47b7b3
		\\  Again: 0x256b5357 0xa5efad32 0x170b7830 0x334a5b22 0x3de5c680 0x9b47b7b3
		\\  Coins: HTHTHTHHHTTHTTTTTTHHTTTHHTTTHHTTHHTHTTHHTHHTTTTTHTTTHHHHHHHHTTTTT
		\\  Rolls: 5 5 5 1 5 6 5 1 3 4 5 3 4 5 4 5 2 5 6 4 5 4 4 5 5 6 4 3 6 3 5 4 5
		\\  Cards: 3c 5c Kc 6s Qh 7s Jh 4d 3s 5d 9h Th Qs 7h 4c 7c Qd 2d 3h 5h 2h 6c
		\\	 6d Js Jd 9d 8s 9s 9c Qc Kh 8d 8c 2s Tc 4s Ac 2c Jc Ks As Ah 6h Ad
		\\	 Ts 7d 3d 8h 5s Kd 4h Td
		\\
		\\Round 2:
		\\  32bit: 0xd3ea68f3 0x004a141a 0x08de95da 0xe6f4f6ad 0x1023b258 0x0fdabaa1
		\\  Again: 0xd3ea68f3 0x004a141a 0x08de95da 0xe6f4f6ad 0x1023b258 0x0fdabaa1
		\\  Coins: HTHHTTHHHTTHTTTHTTTHHTHHHHHHHHTHTTHHHHTTTHTTHHHHTTTHHTTHHTTTHHTTH
		\\  Rolls: 2 3 6 1 6 4 2 2 3 1 6 4 3 6 1 2 4 6 4 5 2 2 2 5 1 3 6 2 3 2 2 5 3
		\\  Cards: 6c Kc 5d Ac Tc 3c 7h Qh 7c 2c Kd 8c 2h Qs Qc 2s 6s Ts Jc 4h Ah 5c
		\\	 Qd 8d 4d Th 3d 7s 5s Jd 4c 9h 8h 6d 9c 9s 3s Td Js Kh 9d As 6h 3h
		\\	 2d Ks 4s 7d Jh Ad 5h 8s
		\\
		\\Round 3:
		\\  32bit: 0x6a106195 0xe06d41b2 0xbfd78624 0xe0ef944f 0x57571028 0x10aae72d
		\\  Again: 0x6a106195 0xe06d41b2 0xbfd78624 0xe0ef944f 0x57571028 0x10aae72d
		\\  Coins: HHTTHHTHTTTHHTHTHTHHHTTHHHTTHTTHTTHTTHTTHHTTTHHHTHTHTHHHHTHHTHTHH
		\\  Rolls: 4 6 1 3 1 6 6 1 4 5 1 5 5 6 2 4 6 5 2 5 4 6 4 3 5 2 3 6 6 3 1 2 5
		\\  Cards: 4d Jc 6d 2s 8c 7d Th 6h 5s 3c 3d Qd Ad 4h 2c 7s Tc 4s 3s Td 6s 9c
		\\	 2d 7c 8d 8h Jh Ts 4c 2h 5c 5h Ac 8s Qs Kh Kc 6c Qc 9h 9s 5d Kd Js
		\\	 Qh 3h 7h Ah As Jd 9d Ks
		\\
		\\Round 4:
		\\  32bit: 0xdde49a52 0x79306ca7 0x2bb1673c 0xfde1d6ff 0x0b261fe8 0xe866fced
		\\  Again: 0xdde49a52 0x79306ca7 0x2bb1673c 0xfde1d6ff 0x0b261fe8 0xe866fced
		\\  Coins: HHHHTTTTTTTTHTHTHHTTTHHTHTHHHHHTTTTTTTHTTHTTHTTHHHHHHTHTHTHTHHTTT
		\\  Rolls: 4 1 4 1 2 6 5 5 5 5 1 3 6 4 5 4 6 1 1 5 5 3 6 1 4 1 6 5 1 4 6 3 2
		\\  Cards: Td 7d 3h 2c 5s 6d Ac 8s Kc 5c 4s Qd 2s Kd As 6c 2d Kh 9c 3d 5d 3s
		\\	 Jd 8c 7s 4d 4h Qc 5h Js 7c 9s Ts Qh Ks 6s Th 8d 3c Tc 8h 9h Ad Jh
		\\	 Jc 9d 7h 2h Ah 6h 4c Qs
		\\
		\\Round 5:
		\\  32bit: 0x4253371d 0xcc6b3679 0xb8d7cd7d 0x9e7e0310 0xb1ee5e37 0x6cbff1d2
		\\  Again: 0x4253371d 0xcc6b3679 0xb8d7cd7d 0x9e7e0310 0xb1ee5e37 0x6cbff1d2
		\\  Coins: HHHTHHHTTHTTHTHHTHHTTHTTTHHTHHTTHHHTHHTTHTHHTTTTHTTHHHTTHHTHTTHTH
		\\  Rolls: 2 2 3 2 1 4 4 1 2 4 6 3 2 5 5 4 1 2 2 2 3 3 2 2 6 4 6 4 5 4 2 4 5
		\\  Cards: Kh 4d 8d 5h 4c 8s 3s Qc Js Td Jc 6c 5d 8h 9s 3h Kc Ac Tc 8c 6s 7h
		\\	 Jd 7c Ad Qd Jh 9d As 2c 6d 4h Kd 4s Qs 7s Qh 9h 3d 6h Ts Ks 7d 5c
		\\	 5s 9c 3c 2s 2h 2d Th Ah

	actual.value == expected
}

## Known-answer test matching PCG-C `check-setseq-32-rxs-m-xs-32.out`.
expect {
	state = Pcg.seed_variant(42, 54)
	actual = pcg_c_known_answer_test_generator(state)

	expected =
		\\Round 1:
		\\  32bit: 0xf84b622d 0xdc1e5bb4 0x74fb8ac1 0xb3bbf8de 0x9cf62074 0x2d2f5e33
		\\  Again: 0xf84b622d 0xdc1e5bb4 0x74fb8ac1 0xb3bbf8de 0x9cf62074 0x2d2f5e33
		\\  Coins: HTHHHHTTTTTHHHHHTTTTTHHTTTHTTHTHTTHTTTTTHTTTHHTHTTHTTHTTTTHTTHHHT
		\\  Rolls: 6 1 5 3 2 4 4 6 5 1 1 5 4 2 6 4 6 5 1 6 5 2 5 4 6 2 6 3 5 1 6 4 3
		\\  Cards: Kd 8h Td 9d As 4h 7s 5s 2s Js Qd 5h Ac 3d 8d 2d 3h 8s 7h Th 4d 9s
		\\	 Qc 3s Kc 6d 7c 9h 4c 8c Kh Jh Jc 4s 3c Ah Tc 6s 9c 7d 5c Ks 6c Qs
		\\	 Ad 6h Ts Jd 2h 2c 5d Qh
		\\
		\\Round 2:
		\\  32bit: 0xd6fdef4c 0xb793e894 0x62d8db75 0x51c7462c 0x9bbee1c9 0x9c609fb5
		\\  Again: 0xd6fdef4c 0xb793e894 0x62d8db75 0x51c7462c 0x9bbee1c9 0x9c609fb5
		\\  Coins: TTTHTHTTTHTTHTTHHTTTHHTHTHTHTTTTHTTHHTHTHHHHHTHHHHTHHTTTHHHTHHHTT
		\\  Rolls: 1 6 3 5 2 6 4 1 3 6 2 3 1 1 2 3 2 5 6 2 2 1 6 6 3 3 1 1 1 6 6 2 4
		\\  Cards: 6c Qd 9s 3d 7c 7h Ts 2c 3h Kd 2s Td 6h 8d Jh 2d 2h Ah 5h Th 5c 9c
		\\	 8s Kh As Kc 5s 6d Js Jd 4h 7d 5d Tc 8c Jc 6s 4s 9d 3c 4c Ac Qh Qs
		\\	 7s 4d 9h Ad Ks 8h 3s Qc
		\\
		\\Round 3:
		\\  32bit: 0x7e849685 0x0a1a7a41 0xcf53a482 0xcbc007c5 0x60e65898 0x9179fbd7
		\\  Again: 0x7e849685 0x0a1a7a41 0xcf53a482 0xcbc007c5 0x60e65898 0x9179fbd7
		\\  Coins: THHHHHHTTHHTHHTHHTHHTTHTHTTHHHTTHHHHHTHTHTHTTHTHTTHTHTHHTHTTHTTTH
		\\  Rolls: 6 1 4 4 3 4 6 3 2 5 3 5 2 2 6 6 3 4 6 4 6 1 3 2 2 3 2 2 3 6 2 1 4
		\\  Cards: Jd 8d 6c Jc 2s 9h 4d Kd 5d Qc Ts 8c 5s 3h 5h Ks 6d 4s 7c 5c Kc Js
		\\	 6s Kh Qs 7d 2c Ah 9d 3c 4c 4h 7h 9c 3s 3d As Tc Ac Ad 8s 8h Th Jh
		\\	 2d 6h Qd Qh 9s 7s 2h Td
		\\
		\\Round 4:
		\\  32bit: 0xcc53664c 0xe23c4863 0xa79bb6df 0x96f9b755 0x13a38786 0x34a8f727
		\\  Again: 0xcc53664c 0xe23c4863 0xa79bb6df 0x96f9b755 0x13a38786 0x34a8f727
		\\  Coins: TTTTHTHHTHHTTTHTHTHHHHTHHTTHHHHHHHTHTHHHTHTTTHTTHHHHHTHTTTHHHTHTT
		\\  Rolls: 4 1 5 6 2 3 1 5 4 2 4 4 5 2 1 5 2 6 6 5 2 6 2 1 2 5 3 1 4 6 5 3 3
		\\  Cards: Ad 9h 9d 5c 5d 5s 2s Ac Qs 4c 8s 6d Qh Kd 9c Ts 3d 4d Td 6h 4s 2h
		\\	 Jd 8h 7h Qd Ks Tc 7c 6s 8d As Kh Th Jh 3c 9s Kc Jc 3s 2c 8c 2d Js
		\\	 4h Ah 3h 5h 7d Qc 7s 6c
		\\
		\\Round 5:
		\\  32bit: 0x34c5b8b1 0x818c3828 0x23842fe4 0xd64649b8 0x5d1b76c9 0x18819107
		\\  Again: 0x34c5b8b1 0x818c3828 0x23842fe4 0xd64649b8 0x5d1b76c9 0x18819107
		\\  Coins: TTHHTHTTTHTHTTTTTHHTHTHTTTHHTTHTHTHHHHTTTHTTTTTTHHHTHTTTTHHTHTTTT
		\\  Rolls: 5 6 1 1 5 3 1 6 4 5 3 1 2 4 1 3 5 1 1 5 2 3 2 4 1 1 3 2 3 1 2 4 2
		\\  Cards: 3h 5h 7s 4h 3c 8h 2h Qc 8c 4d 6s 5d Jh Ad 6c 4c 7h Js 7d 6d 8s 9d
		\\	 2d Qs 3s Ts 2c 2s Ac 8d Th Kd 5s Kc 9c 7c 3d Td Jc As Tc Ks Qh Qd
		\\	 6h 9h 4s Jd 5c Ah 9s Kh

	actual.value == expected
}

## fast_forward and rewind are exact inverses and match stepping u32.
expect {
	state = Pcg.seed(42)
	one_step = Pcg.u32(state)
	three_steps = Pcg.list(Pcg.u32, 3)(state)

	actual =
		\\ff1: ${Str.inspect(state.fast_forward(1) == one_step.state)}
		\\ff3: ${Str.inspect(state.fast_forward(3) == three_steps.state)}
		\\rewind1: ${Str.inspect(state.rewind(1) == state.fast_forward(U32.highest))}
		\\roundtrip: ${Str.inspect(state.fast_forward(1).fast_forward(1).fast_forward(2).rewind(4) == state)}
		\\repeat: ${Str.inspect(Pcg.u32(one_step.state.rewind(1)) == one_step)}

	expected =
		\\ff1: True
		\\ff3: True
		\\rewind1: True
		\\roundtrip: True
		\\repeat: True

	actual == expected
}
