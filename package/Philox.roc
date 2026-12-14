import Core

## Philox-4x64-10 produces four 64-bit words per block. For a fixed
## 128-bit key it permutes 256-bit counters. The counter spans 2^258
## words, divided into 2^64 numbered streams of 2^194 words each.
##
## ```roc
## import rand.Random.Advanced.Philox
##
## state = Philox.seed(42).seek(1_000_000)
## word = Philox.step(state, Philox.u64).value
## ```
##
## John K. Salmon, Mark A. Moraes, Ron O. Dror and David E. Shaw described
## the algorithm in “Parallel Random Numbers: As Easy as 1, 2, 3” (SC11).
##
## Do not use Philox for cryptographic keys, tokens or secrets.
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

		## Compare two states with `==`. Equal states replay the same draws.
		##
		## ```roc
		## first = Philox.seed(42)
		## expect first == Philox.seed_stream(42, 0)
		## ```
		is_eq : _

		## Use states as keys in a `Dict` or members of a `Set`.
		##
		## ```roc
		## first = Philox.seed(42)
		## seen = Set.from_list([first, Philox.step(first, Philox.u32).state])
		## expect seen.len() == 2
		## ```
		to_hash : _

		## Advance by `steps` 64-bit outputs in constant time. For example,
		## `seek(5)` leaves the generator ready to return the sixth word.
		##
		## ```roc
		## sixth = Philox.step(Philox.seed(42).seek(5), Philox.u64).value
		## ```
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

		## Advance to the next numbered stream in O(1) time.
		##
		## Increments the stream coordinate `c3` and resets `(c0, c1, c2)` and
		## the lane index to `0`. Each stream holds 2^194 64-bit outputs.
		## `seed_stream(s, k).next_stream() == seed_stream(s, k.plus_wrap(1))`.
		## Avoid assigning the same coordinate to a worker via both methods.
		##
		## ```roc
		## worker = Philox.seed_stream(42, 7)
		## expect worker.next_stream() == Philox.seed_stream(42, 8)
		## ```
		next_stream : State -> State
		next_stream = |state|
			make_state(state.k0, state.k1, 0, 0, 0, state.c3.plus_wrap(1), 0)
	}

	## Construct an initial `State` from a `U64` seed using SplitMix64.
	##
	## Derives the 128-bit key `(k0, k1)` from `initial_seed` with counter
	## `(0, 0, 0, 0)`. Equivalent to `seed_stream(initial_seed, 0)`.
	##
	## ```roc
	## initial = Philox.seed(42)
	## ```
	seed : U64 -> State
	seed = |initial_seed| seed_stream(initial_seed, 0)

	## Construct a `State` for a specific stream coordinate from a `U64` seed.
	##
	## Places `stream` in the high counter word `c3`, leaving `(c0, c1, c2)`
	## for up to 2^194 sequential 64-bit outputs per stream. With `stream == 0`,
	## matches `seed(initial_seed)` bit for bit.
	##
	## ```roc
	## worker = Philox.seed_stream(42, 7)
	## ```
	seed_stream : U64, U64 -> State
	seed_stream = |initial_seed, stream| {
		x0 = initial_seed.plus_wrap(splitmix64_gamma)
		x1 = x0.plus_wrap(splitmix64_gamma)
		make_state(splitmix64_mix(x0), splitmix64_mix(x1), 0, 0, 0, stream, 0)
	}

	## Start at the first word of the supplied block. Set `k0` and `k1`
	## directly for reproducibility with other Philox implementations.
	## Omitted counter words default to zero.
	##
	## ```roc
	## state = Philox.from_key_counter({ k0: 0, k1: 0, c0: 1 })
	## ```
	from_key_counter : KeyCounter -> State
	from_key_counter = |{ k0, k1, c0, c1, c2, c3 }|
		make_state(k0, k1, c0, c1, c2, c3, 0)

	## Compute four words for this key and counter using the Random123
	## Philox-4x64-10 transform. Counter word `c0` comes first.
	##
	## NumPy's Philox increments the counter before returning a block.
	## For the first block with NumPy's explicit zero key and zero counter,
	## pass the counter `(1, 0, 0, 0)` here.
	##
	## ```roc
	## words = Philox.block((0, 0), (1, 0, 0, 0))
	## ```
	block : (U64, U64), (U64, U64, U64, U64) -> (U64, U64, U64, U64)
	block = |(k0, k1), (c0, c1, c2, c3)| philox_rounds(k0, k1, c0, c1, c2, c3)

	## Draw a value and return it with the updated state.
	##
	## ```roc
	## die = Philox.bounded_u8(1, 6)
	## { value: roll, state: after_roll } = Philox.step(Philox.seed(42), die)
	## ```
	step : State, Generator(value) -> Generation(value)
	step = Core.step

	## Continue from the state returned by the previous draw.
	##
	## ```roc
	## first = Philox.step(Philox.seed(42), Philox.bool)
	## second = Philox.next(first, Philox.bounded_u8(1, 6))
	## ```
	next : Generation(_), Generator(value) -> Generation(value)
	next = Core.next

	## Return a fixed value and leave the state unchanged.
	##
	## ```roc
	## no_rain = Philox.static(0.0)
	## ```
	static : value -> Generator(value)
	static = Core.static

	## Transform a draw without consuming extra random values.
	##
	## ```roc
	## percent = Philox.map(Philox.bounded_u8(0, 100), |n| "${n.to_str()}%")
	## ```
	map : Generator(a), (a -> b) -> Generator(b)
	map = Core.map

	## Draw twice in order, then combine the results.
	##
	## ```roc
	## die = Philox.bounded_u8(1, 6)
	## total = Philox.map2(die, die, |a, b| a + b)
	## ```
	map2 : Generator(a), Generator(b), (a, b -> c) -> Generator(c)
	map2 = Core.map2

	## Use the first draw to choose the next generator.
	##
	## ```roc
	## length = Philox.bounded_u64(1, 10)
	## bytes = Philox.chain(length, |n| Philox.list(Philox.u8, n))
	## ```
	chain : Generator(a), (a -> Generator(b)) -> Generator(b)
	chain = Core.chain

	## Generate a list of `length` random values.
	##
	## ```roc
	## five_dice = Philox.list(Philox.bounded_u8(1, 6), 5)
	## ```
	list : Generator(a), U64 -> Generator(List(a))
	list = Core.list

	## Generate a uniformly shuffled copy of a `List` using Fisher-Yates.
	##
	## ```roc
	## order = Philox.shuffle(["Ada", "Bo", "Cy"])
	## ```
	shuffle : List(a) -> Generator(List(a))
	shuffle = |items| Core.shuffle_with(items, below_step)

	## A `Generator` that produces `True` or `False` with equal probability.
	##
	## ```roc
	## heads = Philox.step(Philox.seed(42), Philox.bool).value
	## ```
	bool : Generator(Bool)
	bool = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value >= 0x8000_0000_0000_0000, state: next_state }
	}

	## A `Generator` for the full range of 8-bit unsigned integers.
	##
	## ```roc
	## red = Philox.step(Philox.seed(42), Philox.u8).value
	## ```
	u8 : Generator(U8)
	u8 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.shr_zf_wrap(32).to_u8_wrap(), state: next_state }
	}

	## Construct a `Generator` for 8-bit unsigned integers between two bounds (inclusive).
	##
	## ```roc
	## die = Philox.bounded_u8(1, 6)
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
	## offset = Philox.step(Philox.seed(42), Philox.i8).value
	## ```
	i8 : Generator(I8)
	i8 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.shr_zf_wrap(32).to_i8_wrap(), state: next_state }
	}

	## Construct a `Generator` for 8-bit signed integers between two bounds (inclusive).
	##
	## ```roc
	## shift = Philox.bounded_i8(-5, 5)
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
	## word = Philox.step(Philox.seed(42), Philox.u16).value
	## ```
	u16 : Generator(U16)
	u16 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.shr_zf_wrap(32).to_u16_wrap(), state: next_state }
	}

	## Construct a `Generator` for 16-bit unsigned integers between two bounds (inclusive).
	##
	## ```roc
	## port = Philox.bounded_u16(8000, 9000)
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
	## amplitude = Philox.step(Philox.seed(42), Philox.i16).value
	## ```
	i16 : Generator(I16)
	i16 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.shr_zf_wrap(32).to_i16_wrap(), state: next_state }
	}

	## Construct a `Generator` for 16-bit signed integers between two bounds (inclusive).
	##
	## ```roc
	## sample = Philox.bounded_i16(-1000, 1000)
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
	## Uses the upper 32 bits of `u64`.
	##
	## ```roc
	## pixel = Philox.step(Philox.seed(42), Philox.u32).value
	## ```
	u32 : Generator(U32)
	u32 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.shr_zf_wrap(32).to_u32_wrap(), state: next_state }
	}

	## Construct a `Generator` for 32-bit unsigned integers between two bounds (inclusive).
	##
	## ```roc
	## score = Philox.bounded_u32(25, 75)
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
	## position = Philox.step(Philox.seed(42), Philox.i32).value
	## ```
	i32 : Generator(I32)
	i32 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.shr_zf_wrap(32).to_i32_wrap(), state: next_state }
	}

	## Construct a `Generator` for 32-bit signed integers between two bounds (inclusive).
	##
	## ```roc
	## coordinate = Philox.bounded_i32(-100, 100)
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
	## Draws each of the four words from the cached Philox-4x64-10 block before
	## incrementing the 256-bit counter and evaluating the next block.
	##
	## ```roc
	## seed = Philox.step(Philox.seed(42), Philox.u64).value
	## ```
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
	##
	## ```roc
	## index = Philox.bounded_u64(0, 9999)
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
	## delta = Philox.step(Philox.seed(42), Philox.i64).value
	## ```
	i64 : Generator(I64)
	i64 = |state| {
		{ value, state: next_state } = u64(state)
		{ value: value.to_i64_wrap(), state: next_state }
	}

	## Construct a `Generator` for 64-bit signed integers between two bounds (inclusive).
	##
	## ```roc
	## time_offset = Philox.bounded_i64(-5000, 5000)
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
	## opacity = Philox.f32(0.0, 1.0)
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
	## angle = Philox.f64(0.0, 360.0)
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
	## distributions directly on `Philox.State`.
	##
	## ```roc
	## probability = Philox.step(Philox.seed(42), Philox.unit_open_f64).value
	## ```
	unit_open_f64 : Generator(F64)
	unit_open_f64 = |state| {
		{ value: raw, state: next_state } = u64(state)
		{ value: Core.unit_open_from_u64(raw), state: next_state }
	}

	## Randomly choose from a non-empty collection of items.
	##
	## ```roc
	## suit = Philox.choice("Hearts", ["Diamonds", "Clubs", "Spades"])
	## ```
	choice : a, List(a) -> Generator(a)
	choice = |first, rest| Core.choice_with(first, rest, below)

	## Randomly choose an item from a `List`, returning `Err(ListWasEmpty)` if empty.
	##
	## ```roc
	## player = Philox.choice_try(["Ada", "Bo", "Cy"])?
	## ```
	choice_try : List(a) -> Try(Generator(a), [ListWasEmpty])
	choice_try = |items| Core.choice_try_with(items, below)

	## Randomly choose from a non-empty collection of weighted items.
	## All-zero weights give uniform choice. Positive infinities give uniform
	## choice among those entries. Negative and NaN weights crash.
	##
	## ```roc
	## rarity = Philox.choice_weighted(("Common", 7.0), [("Rare", 1.0)])
	## ```
	choice_weighted : (a, F64), List((a, F64)) -> Generator(a)
	choice_weighted = |first, rest| Core.choice_weighted_with(first, rest, f64, below)

	## Randomly choose from a list of weighted items, returning `Err(ListWasEmpty)` if empty.
	## The same weight rules as `choice_weighted` apply.
	##
	## ```roc
	## terrain = Philox.choice_weighted_try([("Water", 7.0), ("Land", 3.0)])?
	## ```
	choice_weighted_try : List((a, F64)) -> Try(Generator(a), [ListWasEmpty])
	choice_weighted_try = |items| Core.choice_weighted_try_with(items, f64, below)
}

# Philox-4x64-10 and SplitMix64 internals --------------------------------------

philox_m0_128 : U128
philox_m0_128 = 0xD2E7_470E_E14C_6C93

philox_m1_128 : U128
philox_m1_128 = 0xCA5A_8263_9512_1157

philox_w0 : U64
philox_w0 = 0x9E37_79B9_7F4A_7C15

philox_w1 : U64
philox_w1 = 0xBB67_AE85_84CA_A73B

# Ten Philox-4x64 rounds; the key advances by the Weyl constants after each round.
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
		p0 = philox_m0_128 * $c0.to_u128()
		p1 = philox_m1_128 * $c2.to_u128()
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
		$k0 = $k0.plus_wrap(philox_w0)
		$k1 = $k1.plus_wrap(philox_w1)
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
below_step : Philox.State, U64 -> Philox.Generation(U64)
below_step = |var $state, range| {
	range_128 = range.to_u128()
	{ value: x, state: $state } = Philox.u64($state)
	var $m = x.to_u128() * range_128

	if $m.to_u64_wrap() < range {
		threshold = Core.negate_wrap_u64(range) % range

		while $m.to_u64_wrap() < threshold {
			{ value: retry, state: $state } = Philox.u64($state)
			$m = retry.to_u128() * range_128
		}
	}

	{ value: $m.shr_zf_wrap(64).to_u64_wrap(), state: $state }
}

below : U64 -> Philox.Generator(U64)
below = |range| |state| below_step(state, range)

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
