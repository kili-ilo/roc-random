import rand.Random
import star.Fuzz
import star.Star
import star.Target

Correctness :: [].{
	all : List(Target)
	all = [
		bounded_integers_target,
		float_bounds_target,
		shuffle_permutation_target,
		combinators_laws_target,
		choice_invariants_target,
		front_door_parity_and_allocs_target,
	]
}

# 1. Bounded integer invariants across all 8 integer types and all algorithms -

BoundedInput : {
	seed : U64,
	a_u8 : U8,
	b_u8 : U8,
	a_i8 : I8,
	b_i8 : I8,
	a_u16 : U16,
	b_u16 : U16,
	a_i16 : I16,
	b_i16 : I16,
	a_u32 : U32,
	b_u32 : U32,
	a_i32 : I32,
	b_i32 : I32,
	a_u64 : U64,
	b_u64 : U64,
	a_i64 : I64,
	b_i64 : I64,
}

bounded_input_gen : Fuzz.Generator(BoundedInput)
bounded_input_gen = {
	seed: Fuzz.u64,
	a_u8: Fuzz.u8,
	b_u8: Fuzz.u8,
	a_i8: Fuzz.i8,
	b_i8: Fuzz.i8,
	a_u16: Fuzz.u16,
	b_u16: Fuzz.u16,
	a_i16: Fuzz.i16,
	b_i16: Fuzz.i16,
	a_u32: Fuzz.u32,
	b_u32: Fuzz.u32,
	a_i32: Fuzz.i32,
	b_i32: Fuzz.i32,
	a_u64: Fuzz.u64,
	b_u64: Fuzz.u64,
	a_i64: Fuzz.i64,
	b_i64: Fuzz.i64,
}.Fuzz

check_bounded_pair = |state, a, b, make_gen, label| {
	lo = if (a <= b) a else b
	hi = if (a <= b) b else a

	forward = Random.step(state, make_gen(a, b))
	reversed = Random.step(state, make_gen(b, a))
	singleton = Random.step(state, make_gen(a, a))

	if forward.value < lo or forward.value > hi {
		crash "${label}: value out of bounds"
	}
	if forward != reversed {
		crash "${label}: reversed bounds changed output or state"
	}
	if singleton.value != a {
		crash "${label}: degenerate range [a, a] did not return a"
	}
}

# With width greater than half the word space, exactly one full interval
# fits. The prefix to discard is highest - hi, independently of the
# wraparound remainder calculation in the implementation.
pcg_rejection_matches = |state, hi, highest, raw, bounded| {
	actual = Random.step(state, bounded(0, hi))
	var $draw = Random.step(state, raw)
	while $draw.value < highest - hi {
		$draw = Random.step($draw.state, raw)
	}
	actual.state == $draw.state and actual.value == $draw.value % (hi + 1)
}

check_pcg_rejection = |seed, offset| {
	state = Random.init({ seed, algorithm: Pcg })
	hi32 = 0x8000_0000.U32 + offset.to_u32_wrap().bitwise_and(0x3fff_ffff)
	hi64 = 0x8000_0000_0000_0000.U64 + offset.bitwise_and(0x3fff_ffff_ffff_ffff)
	pcg_rejection_matches(state, hi32, U32.highest, Random.u32, Random.bounded_u32)
		and pcg_rejection_matches(state, hi64, U64.highest, Random.u64, Random.bounded_u64)
}

# Seed zero discards three words at both widths before accepting the fourth.
expect check_pcg_rejection(0.U64, 0.U64)

check_bounded_integers : BoundedInput -> Fuzz.Outcome
check_bounded_integers = |input| {
	if !check_pcg_rejection(input.seed, input.a_u64) {
		crash "PCG bounded value or state diverged from raw rejection sampling"
	}
	for algorithm in [Xoshiro, Pcg, Philox] {
		state = Random.init({ seed: input.seed, algorithm })

		check_bounded_pair(state, input.a_u8, input.b_u8, Random.bounded_u8, "bounded_u8")
		check_bounded_pair(state, input.a_i8, input.b_i8, Random.bounded_i8, "bounded_i8")
		check_bounded_pair(state, input.a_u16, input.b_u16, Random.bounded_u16, "bounded_u16")
		check_bounded_pair(state, input.a_i16, input.b_i16, Random.bounded_i16, "bounded_i16")
		check_bounded_pair(state, input.a_u32, input.b_u32, Random.bounded_u32, "bounded_u32")
		check_bounded_pair(state, input.a_i32, input.b_i32, Random.bounded_i32, "bounded_i32")
		check_bounded_pair(state, input.a_u64, input.b_u64, Random.bounded_u64, "bounded_u64")
		check_bounded_pair(state, input.a_i64, input.b_i64, Random.bounded_i64, "bounded_i64")
	}
	Fuzz.keep
}

bounded_integers_target : Target
bounded_integers_target = Fuzz.target_with({
	name: "bounded-integers",
	examples: [
		Fuzz.example({
			name: "extremes",
			revision: "1",
			make: || {
				seed: 0,
				a_u8: U8.lowest,
				b_u8: U8.highest,
				a_i8: I8.lowest,
				b_i8: I8.highest,
				a_u16: U16.lowest,
				b_u16: U16.highest,
				a_i16: I16.lowest,
				b_i16: I16.highest,
				a_u32: U32.lowest,
				b_u32: U32.highest,
				a_i32: I32.lowest,
				b_i32: I32.highest,
				a_u64: U64.lowest,
				b_u64: U64.highest,
				a_i64: I64.lowest,
				b_i64: I64.highest,
			},
		}),
		Fuzz.example({
			name: "high-rejection-range",
			revision: "1",
			make: || {
				seed: 42,
				a_u8: 0,
				b_u8: 128,
				a_i8: -64,
				b_i8: 64,
				a_u16: 0,
				b_u16: 32768,
				a_i16: -16384,
				b_i16: 16384,
				a_u32: 0,
				b_u32: 0x8000_0000,
				a_i32: I32.lowest,
				b_i32: I32.highest - 1,
				a_u64: 0,
				b_u64: 0x8000_0000_0000_0000,
				a_i64: I64.lowest,
				b_i64: I64.highest - 1,
			},
		}),
	],
	generator: bounded_input_gen,
	test: check_bounded_integers,
	show: Str.inspect,
})

# 2. Float half-open range invariants [lo, hi) ---------------------------------

FloatInput : {
	seed : U64,
	a32_bits : U32,
	b32_bits : U32,
	a64_bits : U64,
	b64_bits : U64,
}

float_input_gen : Fuzz.Generator(FloatInput)
float_input_gen = {
	a32_bits: Fuzz.u32,
	b32_bits: Fuzz.u32,
	a64_bits: Fuzz.u64,
	b64_bits: Fuzz.u64,
	seed: Fuzz.u64,
}.Fuzz

# Make each pair finite and distinct, even for short, zero-padded fuzz inputs.
# Clear one exponent bit on NaNs/infinities. Flipping the low mantissa bit
# gives a neighbour of equal endpoints, including +0 and -0.
finite32 : U32 -> F32
finite32 = |bits| {
	x = F32.from_bits(bits)
	if (x.is_finite()) x else F32.from_bits(bits.bitwise_xor(0x0080_0000))
}

finite64 : U64 -> F64
finite64 = |bits| {
	x = F64.from_bits(bits)
	if (x.is_finite()) x else F64.from_bits(bits.bitwise_xor(0x0010_0000_0000_0000))
}

valid_float = |result| match result {
	Ok(gen) => gen
	Err(_) => crash "float generator rejected a valid range"
}

check_float_bounds! : FloatInput => Fuzz.Outcome
check_float_bounds! = |input| {
	a32 = finite32(input.a32_bits)
	b32 = finite32(input.b32_bits)
	a64 = finite64(input.a64_bits)
	b64 = finite64(input.b64_bits)
	end32 = if (a32 == b32) F32.from_bits(a32.to_bits().bitwise_xor(1)) else b32
	end64 = if (a64 == b64) F64.from_bits(a64.to_bits().bitwise_xor(1)) else b64
	(lo32, hi32) = if (a32 < end32) (a32, end32) else (end32, a32)
	(lo64, hi64) = if (a64 < end64) (a64, end64) else (end64, a64)

	if hi32 == 0.0 and hi64 == 0.0 {
		Star.mark!("zero upper bound")
	}
	if !(hi32 - lo32).is_finite() and !(hi64 - lo64).is_finite() {
		Star.mark!("overflowing spans")
	}
	if lo32.to_bits().plus_wrap(1) == hi32.to_bits() and lo64.to_bits().plus_wrap(1) == hi64.to_bits() {
		Star.mark!("adjacent positive endpoints")
	}

	gen32 = valid_float(Random.f32(lo32, hi32))
	gen64 = valid_float(Random.f64(lo64, hi64))
	match Random.f32(hi32, lo32) {
		Err(EmptyRange) => {}
		_ => crash "f32 missed a reversed range"
	}
	match Random.f64(lo64, lo64) {
		Err(EmptyRange) => {}
		_ => crash "f64 missed an empty range"
	}

	for algorithm in [Xoshiro, Pcg, Philox] {
		var $state = Random.init({ seed: input.seed, algorithm })

		for _ in 0.U64..<8 {
			{ value: v32, state: $state } = Random.step($state, gen32)
			if !(v32.is_finite() and v32 >= lo32 and v32 < hi32) {
				crash "f32 violated [lo, hi): value=${v32.to_str()}, lo=${lo32.to_str()}, hi=${hi32.to_str()}"
			}

			{ value: v64, state: $state } = Random.step($state, gen64)
			if !(v64.is_finite() and v64 >= lo64 and v64 < hi64) {
				crash "f64 violated [lo, hi): value=${v64.to_str()}, lo=${lo64.to_str()}, hi=${hi64.to_str()}"
			}
		}
	}

	Fuzz.keep
}

float_bounds_target : Target
float_bounds_target = Fuzz.target_with!({
	name: "float-half-open-bounds",
	examples: [
		Fuzz.example({
			name: "negative-subnormal-to-zero",
			revision: "1",
			make: || { seed: 42, a32_bits: 0x8000_0001, b32_bits: 0, a64_bits: 0x8000_0000_0000_0001, b64_bits: 0 },
		}),
		Fuzz.example({
			name: "unit-interval",
			revision: "1",
			make: || {
				seed: 42,
				a32_bits: F32.to_bits(0.0),
				b32_bits: F32.to_bits(1.0),
				a64_bits: F64.to_bits(0.0),
				b64_bits: F64.to_bits(1.0),
			},
		}),
		Fuzz.example({
			name: "one-ulp-apart",
			revision: "1",
			make: || {
				seed: 7,
				a32_bits: F32.to_bits(1.0),
				b32_bits: F32.to_bits(1.0) + 1,
				a64_bits: F64.to_bits(1.0),
				b64_bits: F64.to_bits(1.0) + 1,
			},
		}),
		Fuzz.example({
			name: "full-finite-span",
			revision: "1",
			make: || {
				seed: 99,
				a32_bits: F32.to_bits(-(F32.highest)),
				b32_bits: F32.to_bits(F32.highest),
				a64_bits: F64.to_bits(-(F64.highest)),
				b64_bits: F64.to_bits(F64.highest),
			},
		}),
	],
	generator: float_input_gen,
	test!: check_float_bounds!,
	show: Str.inspect,
}).with_goals(["zero upper bound", "overflowing spans", "adjacent positive endpoints"])

# 3. Shuffle permutation & no-leak oracle --------------------------------------

ShuffleInput : {
	seed : U64,
	items : List(U8),
}

shuffle_input_gen : Fuzz.Generator(ShuffleInput)
shuffle_input_gen = {
	seed: Fuzz.u64,
	items: Fuzz.list(Fuzz.u8, 32),
}.Fuzz

sort_u8 : List(U8) -> List(U8)
sort_u8 = |items|
	items.sort_with(
		|a, b|
			if a < b {
				Before
			} else if a > b {
				After
			} else {
				Same
			},
	)

check_shuffle! : ShuffleInput => Fuzz.Outcome
check_shuffle! = |input| {
	expected_sorted = sort_u8(input.items)

	for algorithm in [Xoshiro, Pcg, Philox] {
		state = Random.init({ seed: input.seed, algorithm })

		Star.expect_no_leaks!(
			|| {
				{ value: shuffled, .. } = Random.step(state, Random.shuffle(input.items))
				if shuffled.len() != input.items.len() {
					crash "shuffle changed list length"
				}
				if sort_u8(shuffled) != expected_sorted {
					crash "shuffle did not preserve multiset of elements"
				}
				shuffled
			},
		)
	}

	Fuzz.keep
}

shuffle_permutation_target : Target
shuffle_permutation_target = Fuzz.target_with!({
	name: "shuffle-permutation",
	examples: [
		Fuzz.example({ name: "empty", revision: "1", make: || { seed: 0, items: [] } }),
		Fuzz.example({ name: "single", revision: "1", make: || { seed: 1, items: [7] } }),
		Fuzz.example({ name: "duplicates", revision: "1", make: || { seed: 42, items: [1, 2, 2, 3, 3, 3, 4] } }),
	],
	generator: shuffle_input_gen,
	test!: check_shuffle!,
	show: Str.inspect,
})

# 4. Combinator algebraic laws -------------------------------------------------

CombinatorInput : {
	seed : U64,
	constant : U32,
	count : U8,
}

combinator_input_gen : Fuzz.Generator(CombinatorInput)
combinator_input_gen = {
	seed: Fuzz.u64,
	constant: Fuzz.u32,
	count: Fuzz.u8_in(0, 12),
}.Fuzz

check_combinators : CombinatorInput -> Fuzz.Outcome
check_combinators = |input| {
	for algorithm in [Xoshiro, Pcg, Philox] {
		state = Random.init({ seed: input.seed, algorithm })

		# static leaves state unchanged
		static_res = Random.step(state, Random.static(input.constant))
		if static_res.value != input.constant or static_res.state != state {
			crash "static altered state or value"
		}

		# map identity & composition
		base = Random.step(state, Random.u32)
		id_mapped = Random.step(state, Random.map(Random.u32, |x| x))
		if id_mapped != base {
			crash "map identity law failed"
		}

		composed = Random.step(state, Random.map(Random.map(Random.u32, |x| x.plus_wrap(7)), |x| x.times_wrap(3)))
		fused = Random.step(state, Random.map(Random.u32, |x| x.plus_wrap(7).times_wrap(3)))
		if composed != fused {
			crash "map composition law failed"
		}

		# record builder agrees with list and step/next
		rec_gen = { a: Random.u64, b: Random.u64, c: Random.u64 }.Random
		rec_res = Random.step(state, rec_gen)
		list_res = Random.step(state, Random.list(Random.u64, 3))
		s1 = Random.step(state, Random.u64)
		s2 = Random.next(s1, Random.u64)
		s3 = Random.next(s2, Random.u64)

		if [rec_res.value.a, rec_res.value.b, rec_res.value.c] != list_res.value or rec_res.state != list_res.state {
			crash "record builder disagreed with list"
		}
		if [s1.value, s2.value, s3.value] != list_res.value or s3.state != list_res.state {
			crash "step/next disagreed with list"
		}

		# chain with static length agrees with list
		n = input.count.to_u64()
		chained = Random.step(state, Random.chain(Random.static(n), |k| Random.list(Random.u8, k)))
		direct = Random.step(state, Random.list(Random.u8, n))
		if chained != direct {
			crash "chain disagreed with list"
		}
	}

	Fuzz.keep
}

combinators_laws_target : Target
combinators_laws_target = Fuzz.target_with({
	name: "combinator-laws",
	examples: [
		Fuzz.example({ name: "zero-count", revision: "1", make: || { seed: 0, constant: 42, count: 0 } }),
		Fuzz.example({ name: "five-items", revision: "1", make: || { seed: 1234, constant: U32.highest, count: 5 } }),
	],
	generator: combinator_input_gen,
	test: check_combinators,
	show: Str.inspect,
})

# 5. Choice & weighted choice invariants ---------------------------------------

ChoiceInput : {
	seed : U64,
	first : U8,
	rest : List(U8),
	zero_first : Bool,
}

choice_input_gen : Fuzz.Generator(ChoiceInput)
choice_input_gen = {
	seed: Fuzz.u64,
	first: Fuzz.u8,
	rest: Fuzz.list(Fuzz.u8, 12),
	zero_first: Fuzz.map(Fuzz.u8_in(0, 1), |b| b == 1),
}.Fuzz

check_choice : ChoiceInput -> Fuzz.Outcome
check_choice = |input| {
	empty_try : Try(Random.Generator(U8), [ListWasEmpty])
	empty_try = Random.choice_try([])
	if !empty_try.is_err() {
		crash "choice_try([]) did not return Err(ListWasEmpty)"
	}

	empty_weighted : Try(Random.Generator(U8), [ListWasEmpty, NegativeWeight(U64), NaNWeight(U64)])
	empty_weighted = Random.choice_weighted_try([])
	match empty_weighted {
		Err(ListWasEmpty) => {}
		_ => crash "choice_weighted_try([]) did not return Err(ListWasEmpty)"
	}
	weights = input.rest.map(|item| (item, 1.0))
	bad_index = 1 + weights.len()
	match Random.choice_weighted((input.first, 0.0), weights.append((input.first, -1.0))) {
		Err(NegativeWeight(i)) if i == bad_index => {}
		_ => crash "choice_weighted missed a negative weight or reported the wrong index"
	}
	match Random.choice_weighted_try(weights.append((input.first, F64.nan))) {
		Err(NaNWeight(i)) if i == weights.len() => {}
		_ => crash "choice_weighted_try missed a NaN or reported the wrong index"
	}

	all_items = [input.first].concat(input.rest)
	allowed = Set.from_list(all_items)

	for algorithm in [Xoshiro, Pcg, Philox] {
		state = Random.init({ seed: input.seed, algorithm })

		# choice & choice_try agree and always pick a member
		picked = Random.step(state, Random.choice(input.first, input.rest))
		match Random.choice_try(all_items) {
			Ok(try_gen) => {
				if Random.step(state, try_gen) != picked {
					crash "choice_try disagreed with choice"
				}
			}
			Err(ListWasEmpty) => crash "choice_try failed on non-empty list"
		}
		if !allowed.contains(picked.value) {
			crash "choice returned an element not in the input"
		}

		# Zero-weight item is never chosen when a positive-weight item exists
		weighted_result =
			if input.zero_first {
				Random.choice_weighted((Zero, 0.0), [(PosA, 1.0), (PosB, 2.5), (ZeroTail, 0.0)])
			} else {
				Random.choice_weighted((PosA, 1.0), [(Zero, 0.0), (PosB, 2.5), (ZeroTail, 0.0)])
			}

		weighted_gen = match weighted_result {
			Ok(g) => g
			Err(_) => crash "choice_weighted rejected valid weights"
		}
		picks = Random.step(state, Random.list(weighted_gen, 16)).value
		for pick in picks {
			if pick == Zero or pick == ZeroTail {
				crash "choice_weighted selected a zero-weight item"
			}
		}

		# Equal weights give an exact 1/2 split even at the ends of the
		# exponent range. Feed the same state to an independent threshold.
		draw = Random.step(state, valid_float(Random.f64(0.0, 1.0)))
		expected = if (draw.value < 0.5) A else B
		scale_bits = input.seed.bitwise_and(0x7fff_ffff_ffff_ffff).bitwise_or(1)
		for w in [F64.from_bits(1), 1e-300, 1.0, finite64(scale_bits), 1e308, F64.highest, F64.infinity] {
			gen = match Random.choice_weighted((A, w), [(Zero, 0.0), (B, w), (Zero, 0.0)]) {
				Ok(g) => g
				Err(_) => crash "choice_weighted rejected equal positive weights"
			}
			if Random.step(state, gen) != { value: expected, state: draw.state } {
				crash "choice_weighted failed scale invariance at w=${w.to_str()}"
			}
		}
	}

	Fuzz.keep
}

choice_invariants_target : Target
choice_invariants_target = Fuzz.target_with({
	name: "choice-invariants",
	examples: [
		Fuzz.example({ name: "single", revision: "1", make: || { seed: 0, first: 1, rest: [], zero_first: True } }),
		Fuzz.example({ name: "several", revision: "1", make: || { seed: 42, first: 10, rest: [20, 30, 40], zero_first: False } }),
	],
	generator: choice_input_gen,
	test: check_choice,
	show: Str.inspect,
})

# 6. Front-door parity, stream independence, and zero-allocation scalar draws --

ParityInput : {
	seed : U64,
	stream : U64,
}

parity_input_gen : Fuzz.Generator(ParityInput)
parity_input_gen = {
	seed: Fuzz.u64,
	stream: Fuzz.u64,
}.Fuzz

check_parity_and_allocs! : ParityInput => Fuzz.Outcome
check_parity_and_allocs! = |input| {
	# Xoshiro front door matches Random.Advanced.Xoshiro bit for bit when stream == 0
	r_x = Random.init({ seed: input.seed })
	a_x = Random.Advanced.Xoshiro.seed(input.seed)

	if Random.step(r_x, Random.u64).value != Random.Advanced.Xoshiro.step(a_x, Random.Advanced.Xoshiro.u64).value {
		crash "Random default u64 disagreed with Random.Advanced.Xoshiro"
	}
	if Random.step(r_x, Random.u32).value != Random.Advanced.Xoshiro.step(a_x, Random.Advanced.Xoshiro.u32).value {
		crash "Random default u32 disagreed with Random.Advanced.Xoshiro"
	}
	if Random.step(r_x, Random.bool).value != Random.Advanced.Xoshiro.step(a_x, Random.Advanced.Xoshiro.bool).value {
		crash "Random default bool disagreed with Random.Advanced.Xoshiro"
	}
	if Random.step(r_x, Random.bounded_u64(1, 1000)).value != Random.Advanced.Xoshiro.step(a_x, Random.Advanced.Xoshiro.bounded_u64(1, 1000)).value {
		crash "Random default bounded_u64 disagreed with Random.Advanced.Xoshiro"
	}
	if F64.to_bits(Random.step(r_x, valid_float(Random.f64(0.0, 1.0))).value) != F64.to_bits(Random.Advanced.Xoshiro.step(a_x, valid_float(Random.Advanced.Xoshiro.f64(0.0, 1.0))).value) {
		crash "Random default f64 disagreed with Random.Advanced.Xoshiro"
	}

	# Pcg front door matches Random.Advanced.Pcg bit for bit when stream == 0
	r_p = Random.init({ seed: input.seed, algorithm: Pcg })
	a_p = Random.Advanced.Pcg.seed(input.seed.to_u32_wrap())

	if Random.step(r_p, Random.u32).value != Random.Advanced.Pcg.step(a_p, Random.Advanced.Pcg.u32).value {
		crash "Random Pcg u32 disagreed with Random.Advanced.Pcg"
	}
	if Random.step(r_p, Random.u64).value != Random.Advanced.Pcg.step(a_p, Random.Advanced.Pcg.u64).value {
		crash "Random Pcg u64 disagreed with Random.Advanced.Pcg"
	}
	if Random.step(r_p, Random.bool).value != Random.Advanced.Pcg.step(a_p, Random.Advanced.Pcg.bool).value {
		crash "Random Pcg bool disagreed with Random.Advanced.Pcg"
	}
	if F64.to_bits(Random.step(r_p, valid_float(Random.f64(0.0, 1.0))).value) != F64.to_bits(Random.Advanced.Pcg.step(a_p, valid_float(Random.Advanced.Pcg.f64(0.0, 1.0))).value) {
		crash "Random Pcg f64 disagreed with Random.Advanced.Pcg"
	}

	# Philox front door matches Random.Advanced.Philox bit for bit when stream == 0
	r_ph = Random.init({ seed: input.seed, algorithm: Philox })
	a_ph = Random.Advanced.Philox.seed(input.seed)

	if Random.step(r_ph, Random.u64).value != Random.Advanced.Philox.step(a_ph, Random.Advanced.Philox.u64).value {
		crash "Random Philox u64 disagreed with Random.Advanced.Philox"
	}
	if Random.step(r_ph, Random.u32).value != Random.Advanced.Philox.step(a_ph, Random.Advanced.Philox.u32).value {
		crash "Random Philox u32 disagreed with Random.Advanced.Philox"
	}
	if Random.step(r_ph, Random.bool).value != Random.Advanced.Philox.step(a_ph, Random.Advanced.Philox.bool).value {
		crash "Random Philox bool disagreed with Random.Advanced.Philox"
	}
	if Random.step(r_ph, Random.bounded_u64(1, 1000)).value != Random.Advanced.Philox.step(a_ph, Random.Advanced.Philox.bounded_u64(1, 1000)).value {
		crash "Random Philox bounded_u64 disagreed with Random.Advanced.Philox"
	}
	if F64.to_bits(Random.step(r_ph, valid_float(Random.f64(0.0, 1.0))).value) != F64.to_bits(Random.Advanced.Philox.step(a_ph, valid_float(Random.Advanced.Philox.f64(0.0, 1.0))).value) {
		crash "Random Philox f64 disagreed with Random.Advanced.Philox"
	}

	# next_stream always advances to a distinct state for all three algorithms
	if r_x.next_stream() == r_x {
		crash "Xoshiro next_stream returned identical state"
	}
	if r_p.next_stream() == r_p {
		crash "Pcg next_stream returned identical state"
	}
	if r_ph.next_stream() == r_ph {
		crash "Philox next_stream returned identical state"
	}

	# Exercise related stream IDs, including the zero branch, all high bits,
	# and the PCG state domain (63 bits, 31 variant bits).
	for algorithm in [Xoshiro, Pcg, Philox] {
		limit = match algorithm {
			Pcg => 0x7fff_ffff_ffff_ffff.U64
			_ => U64.highest
		}
		stream = input.stream.bitwise_and(limit)
		base = Random.init({ seed: input.seed, algorithm, stream })
		flip = (1.U64).shl_wrap(input.seed.to_u8_wrap() % 64)
		for mask in [flip, 0x8000_0000, 0x1_0000_0000, stream, limit] {
			other = stream.bitwise_xor(mask).bitwise_and(limit)
			if stream != other and base == Random.init({ seed: input.seed, algorithm, stream: other }) {
				crash "${Str.inspect(algorithm)} stream collision: ${stream.to_str()}, ${other.to_str()}"
			}
		}
	}
	# Distinct states alone missed streams sharing the high half of
	# every u64. Within a group, PCG must separate both aligned words.
	delta = input.seed.bitwise_and(0x7fff_ffff)
	other_stream = input.stream.bitwise_xor(if (delta == 0) 0x4000_0000 else delta)
	var $left = Random.init({ seed: input.seed, algorithm: Pcg, stream: input.stream })
	var $right = Random.init({ seed: input.seed, algorithm: Pcg, stream: other_stream })
	for _ in 0..<8 {
		a = Random.u32($left)
		b = Random.u32($right)
		if a.value == b.value {
			crash "PCG streams shared an aligned word"
		}
		$left = a.state
		$right = b.state
	}
	ph = Random.init({ seed: input.seed, algorithm: Philox, stream: input.stream })
	if ph.next_stream() != Random.init({ seed: input.seed, algorithm: Philox, stream: input.stream.plus_wrap(1) }) {
		crash "Philox next_stream did not advance the numbered stream"
	}

	# Non-zero stream initializes cleanly in O(1) without heap allocation across all algorithms
	nonzero_stream = if (input.stream == 0) 1 else input.stream
	if Random.init({ seed: input.seed, algorithm: Philox, stream: nonzero_stream }) != Random.from_philox(Random.Advanced.Philox.seed_stream(input.seed, nonzero_stream)) {
		crash "Random Philox stream init disagreed with Random.Advanced.Philox.seed_stream"
	}

	_ = Star.expect_allocs_at_most!(
		0,
		|| {
			st_x = Random.init({ seed: input.seed, stream: nonzero_stream })
			gx1 = Random.step(st_x, Random.u64)
			gx2 = Random.next(gx1, Random.u32)
			gx3 = Random.next(gx2, Random.bool)

			st_p = Random.init({ seed: input.seed, algorithm: Pcg, stream: nonzero_stream })
			gp1 = Random.step(st_p, Random.u64)
			gp2 = Random.next(gp1, Random.u32)
			gp3 = Random.next(gp2, Random.bool)

			st_ph = Random.init({ seed: input.seed, algorithm: Philox, stream: nonzero_stream })
			gph1 = Random.step(st_ph, Random.u64)
			gph2 = Random.next(gph1, Random.u32)
			gph3 = Random.next(gph2, Random.bool)

			gx3.value and gp3.value and gph3.value
		},
	)

	Fuzz.keep
}

front_door_parity_and_allocs_target : Target
front_door_parity_and_allocs_target = Fuzz.target_with!({
	name: "front-door-parity-and-allocs",
	examples: [
		Fuzz.example({ name: "zero", revision: "1", make: || { seed: 0, stream: 1 } }),
		Fuzz.example({ name: "xoshiro-stream-zero-collision", revision: "1", make: || { seed: 42, stream: 0xa811_4697_81e0_95f8 } }),
		Fuzz.example({ name: "highest", revision: "1", make: || { seed: U64.highest, stream: U64.highest } }),
	],
	generator: parity_input_gen,
	test!: check_parity_and_allocs!,
	show: Str.inspect,
})
