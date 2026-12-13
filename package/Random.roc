import Core
import Pcg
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
## Set `algorithm: Pcg` in `Random.init` to use PCG32 through this API, or
## import `Advanced.Xoshiro` / `Advanced.Pcg` directly for algorithm-specific
## operations (`jump`, `long_jump`, `fast_forward`, `rewind`, `seed_variant`).
##
## Not cryptographically secure. Do not use for keys, tokens, or secrets.
Random :: [].{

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
	Algorithm := [
		Xoshiro,
		Pcg,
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
	## ```
	Config := {
		seed : U64,
		algorithm : Algorithm ?? Xoshiro,
		stream : U64 ?? 0,
	}

	## Opaque generator state produced by `Random.init`.
	State :: [
		Xoshiro(Xoshiro.State),
		Pcg(Pcg.State),
	].{
		is_eq : _
		to_hash : _

		## Advance to an independent stream derived from this state.
		##
		## For `Xoshiro`, this jumps 2^128 steps ahead (identical to
		## `Advanced.Xoshiro.State.jump`). For `Pcg`, this derives a distinct
		## PCG stream variant.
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
			}
	}

	## Initialize a `Random.State` from a `Config` record.
	##
	## With `stream: 0` (the default), `Xoshiro` matches `Advanced.Xoshiro.seed(seed)`
	## and `Pcg` matches `Advanced.Pcg.seed(seed.to_u32_wrap())` bit for bit.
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
		}

	## Wrap an `Advanced.Xoshiro.State` into a unified `Random.State`.
	from_xoshiro : Xoshiro.State -> State
	from_xoshiro = |state| State.(Xoshiro(state))

	## Wrap an `Advanced.Pcg.State` into a unified `Random.State`.
	from_pcg : Pcg.State -> State
	from_pcg = |state| State.(Pcg(state))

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
		}

	## Construct a `Generator` for 8-bit unsigned integers between two bounds (inclusive).
	bounded_u8 : U8, U8 -> Generator(U8)
	bounded_u8 = |x, y| {
		xoshiro_gen = Xoshiro.bounded_u8(x, y)
		pcg_gen = Pcg.bounded_u8(x, y)
		dispatch(xoshiro_gen, pcg_gen)
	}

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
		}

	## Construct a `Generator` for 8-bit signed integers between two bounds (inclusive).
	bounded_i8 : I8, I8 -> Generator(I8)
	bounded_i8 = |x, y| {
		xoshiro_gen = Xoshiro.bounded_i8(x, y)
		pcg_gen = Pcg.bounded_i8(x, y)
		dispatch(xoshiro_gen, pcg_gen)
	}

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
		}

	## Construct a `Generator` for 16-bit unsigned integers between two bounds (inclusive).
	bounded_u16 : U16, U16 -> Generator(U16)
	bounded_u16 = |x, y| {
		xoshiro_gen = Xoshiro.bounded_u16(x, y)
		pcg_gen = Pcg.bounded_u16(x, y)
		dispatch(xoshiro_gen, pcg_gen)
	}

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
		}

	## Construct a `Generator` for 16-bit signed integers between two bounds (inclusive).
	bounded_i16 : I16, I16 -> Generator(I16)
	bounded_i16 = |x, y| {
		xoshiro_gen = Xoshiro.bounded_i16(x, y)
		pcg_gen = Pcg.bounded_i16(x, y)
		dispatch(xoshiro_gen, pcg_gen)
	}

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
		}

	## Construct a `Generator` for 32-bit unsigned integers between two bounds (inclusive).
	bounded_u32 : U32, U32 -> Generator(U32)
	bounded_u32 = |x, y| {
		xoshiro_gen = Xoshiro.bounded_u32(x, y)
		pcg_gen = Pcg.bounded_u32(x, y)
		dispatch(xoshiro_gen, pcg_gen)
	}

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
		}

	## Construct a `Generator` for 32-bit signed integers between two bounds (inclusive).
	bounded_i32 : I32, I32 -> Generator(I32)
	bounded_i32 = |x, y| {
		xoshiro_gen = Xoshiro.bounded_i32(x, y)
		pcg_gen = Pcg.bounded_i32(x, y)
		dispatch(xoshiro_gen, pcg_gen)
	}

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
		}

	## Construct a `Generator` for 64-bit unsigned integers between two bounds (inclusive).
	bounded_u64 : U64, U64 -> Generator(U64)
	bounded_u64 = |x, y| {
		xoshiro_gen = Xoshiro.bounded_u64(x, y)
		pcg_gen = Pcg.bounded_u64(x, y)
		dispatch(xoshiro_gen, pcg_gen)
	}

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
		}

	## Construct a `Generator` for 64-bit signed integers between two bounds (inclusive).
	bounded_i64 : I64, I64 -> Generator(I64)
	bounded_i64 = |x, y| {
		xoshiro_gen = Xoshiro.bounded_i64(x, y)
		pcg_gen = Pcg.bounded_i64(x, y)
		dispatch(xoshiro_gen, pcg_gen)
	}

	## `Generator` for an `F32` in `[lo, hi)` (excluding `hi`).
	##
	## Prefer `bounded_*` integer generators if you intend to convert to an integer.
	f32 : F32, F32 -> Generator(F32)
	f32 = |lo, hi| {
		xoshiro_gen = Xoshiro.f32(lo, hi)
		pcg_gen = Pcg.f32(lo, hi)
		dispatch(xoshiro_gen, pcg_gen)
	}

	## `Generator` for an `F64` in `[lo, hi)` (excluding `hi`).
	##
	## Prefer `bounded_*` integer generators if you intend to convert to an integer.
	f64 : F64, F64 -> Generator(F64)
	f64 = |lo, hi| {
		xoshiro_gen = Xoshiro.f64(lo, hi)
		pcg_gen = Pcg.f64(lo, hi)
		dispatch(xoshiro_gen, pcg_gen)
	}

	## Randomly choose from a non-empty collection of items.
	choice : a, List(a) -> Generator(a)
	choice = |first, rest| {
		xoshiro_gen = Xoshiro.choice(first, rest)
		pcg_gen = Pcg.choice(first, rest)
		dispatch(xoshiro_gen, pcg_gen)
	}

	## Randomly choose an item from a `List`, returning `Err(ListWasEmpty)` if empty.
	choice_try : List(a) -> Try(Generator(a), [ListWasEmpty])
	choice_try = |items|
		match items {
			[] => Err(ListWasEmpty)
			[first, .. as rest] => Ok(choice(first, rest))
		}

	## Randomly choose from a non-empty collection of weighted items.
	choice_weighted : (a, F64), List((a, F64)) -> Generator(a)
	choice_weighted = |first, rest| {
		xoshiro_gen = Xoshiro.choice_weighted(first, rest)
		pcg_gen = Pcg.choice_weighted(first, rest)
		dispatch(xoshiro_gen, pcg_gen)
	}

	## Randomly choose from a list of weighted items, returning `Err(ListWasEmpty)` if empty.
	choice_weighted_try : List((a, F64)) -> Try(Generator(a), [ListWasEmpty])
	choice_weighted_try = |items|
		match items {
			[] => Err(ListWasEmpty)
			[first, .. as rest] => Ok(choice_weighted(first, rest))
		}
}

# Internal helpers -------------------------------------------------------------

dispatch : Xoshiro.Generator(a), Pcg.Generator(a) -> Random.Generator(a)
dispatch = |xoshiro_gen, pcg_gen|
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

## Distinct streams and next_stream produce independent sequences.
expect {
	s0 = Random.init({ seed: 42 })
	s1 = Random.init({ seed: 42, stream: 1 })
	s2 = s0.next_stream()
	p0 = Random.init({ seed: 42, algorithm: Pcg })
	p1 = Random.init({ seed: 42, algorithm: Pcg, stream: 1 })
	p2 = p0.next_stream()

	v0 = Random.list(Random.u64, 4)(s0).value
	v1 = Random.list(Random.u64, 4)(s1).value
	v2 = Random.list(Random.u64, 4)(s2).value
	pv0 = Random.list(Random.u32, 4)(p0).value
	pv1 = Random.list(Random.u32, 4)(p1).value
	pv2 = Random.list(Random.u32, 4)(p2).value

	v0 != v1 and v0 != v2 and v1 != v2 and pv0 != pv1 and pv0 != pv2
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

## Bounded integer generators respect bounds for both algorithms across many seeds.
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

	check_bounds(Xoshiro) and check_bounds(Pcg)
}

## Reversed integer bounds produce identical outputs and states.
expect test_many_seeds(
	|s| {
		st = Random.init({ seed: s })
		Random.step(st, Random.bounded_i32(-50, 50)) == Random.step(st, Random.bounded_i32(50, -50))
	},
)

## Full-range integer bounds never overflow for either algorithm.
expect {
	for algorithm in [Xoshiro, Pcg] {
		st = Random.init({ seed: 6, algorithm })
		_ = Random.bounded_u32(U32.lowest, U32.highest)(st)
		_ = Random.bounded_i32(I32.lowest, I32.highest)(st)
		_ = Random.bounded_u64(U64.lowest, U64.highest)(st)
		_ = Random.bounded_i64(I64.lowest, I64.highest)(st)
	}
	True
}

## Float generators stay within [lo, hi) for both algorithms.
expect {
	check_floats = |algorithm|
		test_many_seeds(
			|s| {
				st = Random.init({ seed: s, algorithm })
				x32 = Random.step(st, Random.f32(-0.1, 0.2)).value
				x64 = Random.step(st, Random.f64(-1000.0, 5000.0)).value
				x32 >= -0.1 and x32 < 0.2 and x64 >= -1000.0 and x64 < 5000.0
			},
		)

	check_floats(Xoshiro) and check_floats(Pcg)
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

## from_xoshiro and from_pcg match direct Advanced state outputs.
expect {
	x = Xoshiro.seed(7).jump()
	p = Pcg.seed(7).fast_forward(5)
	Random.step(Random.from_xoshiro(x), Random.u64).value == Xoshiro.step(x, Xoshiro.u64).value
		and Random.step(Random.from_pcg(p), Random.u32).value == Pcg.step(p, Pcg.u32).value
}
