import rand.Random
import star.Fuzz
import star.Model
import star.Solve
import star.Target

## Philox-4x64-10 differential reference oracle, state-machine models, and bitvector proofs.
Philox :: [].{
	all : List(Target)
	all = [
		block_differential_target,
		seek_explore_target,
		seek_walk_target,
		weyl_step_bijective_target,
	]
}

# 1. Differential oracle against an independent 32-bit-limb schoolbook Philox --

BlockInput : {
	k0 : U64,
	k1 : U64,
	c0 : U64,
	c1 : U64,
	c2 : U64,
	c3 : U64,
	flip_bit : U8,
}

block_input_gen : Fuzz.Generator(BlockInput)
block_input_gen = {
	k0: Fuzz.u64,
	k1: Fuzz.u64,
	c0: Fuzz.u64,
	c1: Fuzz.u64,
	c2: Fuzz.u64,
	c3: Fuzz.u64,
	flip_bit: Fuzz.u8_in(0, 63),
}.Fuzz

ref_m0 : U64
ref_m0 = 0xD2E7_470E_E14C_6C93

ref_m1 : U64
ref_m1 = 0xCA5A_8263_9512_1157

ref_w0 : U64
ref_w0 = 0x9E37_79B9_7F4A_7C15

ref_w1 : U64
ref_w1 = 0xBB67_AE85_84CA_A73B

# Independent 64x64 -> (hi, lo) multiplication via 32-bit schoolbook limbs (no U128).
mulhilo_schoolbook : U64, U64 -> (U64, U64)
mulhilo_schoolbook = |a, b| {
	mask32 = 0xFFFF_FFFF.U64
	a_lo = a.bitwise_and(mask32)
	a_hi = a.shr_zf_wrap(32)
	b_lo = b.bitwise_and(mask32)
	b_hi = b.shr_zf_wrap(32)

	p0 = a_lo.times_wrap(b_lo)
	p1 = a_lo.times_wrap(b_hi)
	p2 = a_hi.times_wrap(b_lo)
	p3 = a_hi.times_wrap(b_hi)

	p0_lo = p0.bitwise_and(mask32)
	p0_hi = p0.shr_zf_wrap(32)
	mid = p0_hi + p1.bitwise_and(mask32) + p2.bitwise_and(mask32)

	lo = p0_lo.bitwise_or(mid.bitwise_and(mask32).shl_wrap(32))
	hi = p3 + p1.shr_zf_wrap(32) + p2.shr_zf_wrap(32) + mid.shr_zf_wrap(32)
	(hi, lo)
}

# Independent Philox-4x64-10 reference using schoolbook mulhilo.
ref_philox_block : (U64, U64), (U64, U64, U64, U64) -> (U64, U64, U64, U64)
ref_philox_block = |(k0_in, k1_in), (c0_in, c1_in, c2_in, c3_in)| {
	var $k0 = k0_in
	var $k1 = k1_in
	var $c0 = c0_in
	var $c1 = c1_in
	var $c2 = c2_in
	var $c3 = c3_in
	var $round = 0.U8

	while $round < 10 {
		if $round > 0 {
			$k0 = $k0.plus_wrap(ref_w0)
			$k1 = $k1.plus_wrap(ref_w1)
		}
		(hi0, lo0) = mulhilo_schoolbook(ref_m0, $c0)
		(hi1, lo1) = mulhilo_schoolbook(ref_m1, $c2)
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

check_block_differential : BlockInput -> Fuzz.Outcome
check_block_differential = |input| {
	key = (input.k0, input.k1)
	ctr = (input.c0, input.c1, input.c2, input.c3)

	actual = Random.Advanced.Philox.block(key, ctr)
	expected = ref_philox_block(key, ctr)

	if actual != expected {
		crash "Philox.block disagreed with schoolbook mulhilo reference"
	}

	# Single-bit flip sensitivity across key and counter lanes
	bit = (1.U64).shl_wrap(input.flip_bit % 64)
	if Random.Advanced.Philox.block((input.k0.bitwise_xor(bit), input.k1), ctr) == actual {
		crash "Philox.block collided after flipping a bit in k0"
	}
	if Random.Advanced.Philox.block((input.k0, input.k1.bitwise_xor(bit)), ctr) == actual {
		crash "Philox.block collided after flipping a bit in k1"
	}
	if Random.Advanced.Philox.block(key, (input.c0.bitwise_xor(bit), input.c1, input.c2, input.c3)) == actual {
		crash "Philox.block collided after flipping a bit in c0"
	}
	if Random.Advanced.Philox.block(key, (input.c0, input.c1.bitwise_xor(bit), input.c2, input.c3)) == actual {
		crash "Philox.block collided after flipping a bit in c1"
	}
	if Random.Advanced.Philox.block(key, (input.c0, input.c1, input.c2.bitwise_xor(bit), input.c3)) == actual {
		crash "Philox.block collided after flipping a bit in c2"
	}
	if Random.Advanced.Philox.block(key, (input.c0, input.c1, input.c2, input.c3.bitwise_xor(bit))) == actual {
		crash "Philox.block collided after flipping a bit in c3"
	}

	Fuzz.keep
}

block_differential_target : Target
block_differential_target = Fuzz.target_with({
	name: "philox-block-differential",
	examples: [
		Fuzz.example({
			name: "random123-all-zero",
			revision: "1",
			make: || { k0: 0, k1: 0, c0: 0, c1: 0, c2: 0, c3: 0, flip_bit: 0 },
		}),
		Fuzz.example({
			name: "random123-all-ones",
			revision: "1",
			make: || {
				k0: U64.highest,
				k1: U64.highest,
				c0: U64.highest,
				c1: U64.highest,
				c2: U64.highest,
				c3: U64.highest,
				flip_bit: 63,
			},
		}),
		Fuzz.example({
			name: "random123-pi-vector",
			revision: "1",
			make: || {
				k0: 0x4528_21e6_38d0_1377,
				k1: 0xbe54_66cf_34e9_0c6c,
				c0: 0x243f_6a88_85a3_08d3,
				c1: 0x1319_8a2e_0370_7344,
				c2: 0xa409_3822_299f_31d0,
				c3: 0x082e_fa98_ec4e_6c89,
				flip_bit: 31,
			},
		}),
	],
	generator: block_input_gen,
	test: check_block_differential,
	show: Str.inspect,
})

# 2. State-machine model: step / seek / next_stream over (stream, step) --------

Event := [StepU64, Seek1, Seek4, Seek5, NextStream].{
	is_eq : _
}

ModelState := {
	state : Random.Advanced.Philox.State,
	stream : U64,
	step : U64,
}.{
	is_eq : _
	to_hash : _
}

model_seed : U64
model_seed = 7

step_n : Random.Advanced.Philox.State, U64 -> Random.Advanced.Philox.State
step_n = |initial, count| {
	var $s = initial
	for _ in 0.U64..<count {
		$s = Random.Advanced.Philox.u64($s).state
	}
	$s
}

canonical_state : U64, U64 -> Random.Advanced.Philox.State
canonical_state = |stream, step|
	step_n(Random.Advanced.Philox.seed_stream(model_seed, stream), step)

machine : Model.Machine(ModelState, Event)
machine = {
	init: ModelState.{ state: Random.Advanced.Philox.seed(model_seed), stream: 0, step: 0 },
	enabled: |ModelState.({ stream, step, .. })| {
		var $events = []
		if step <= 8 {
			$events = $events.append(StepU64).append(Seek1)
		}
		if step <= 5 {
			$events = $events.append(Seek4)
		}
		if step <= 4 {
			$events = $events.append(Seek5)
		}
		if stream < 2 {
			$events = $events.append(NextStream)
		}
		$events
	},
	step: |ModelState.({ state, stream, step }), event|
		match event {
			StepU64 => ModelState.{ state: Random.Advanced.Philox.u64(state).state, stream, step: step + 1 }
			Seek1 => ModelState.{ state: state.seek(1), stream, step: step + 1 }
			Seek4 => ModelState.{ state: state.seek(4), stream, step: step + 4 }
			Seek5 => ModelState.{ state: state.seek(5), stream, step: step + 5 }
			NextStream => ModelState.{ state: state.next_stream(), stream: stream + 1, step: 0 }
		},
	rules: [
		Model.always(
			"Philox state matches canonical (stream, step) from repeated u64 stepping",
			|ModelState.({ state, stream, step })| state == canonical_state(stream, step),
		),
		Model.step_always(
			"seek(k) matches k repeated u64 steps across 4-word block boundaries",
			|{ before: ModelState.({ state: before, .. }), event, after: ModelState.({ state: after, .. }) }|
				match event {
					StepU64 => after == before.seek(1)
					Seek1 => after == step_n(before, 1)
					Seek4 => after == step_n(before, 4)
					Seek5 => after == step_n(before, 5)
					NextStream => after == before.next_stream()
				},
		),
		Model.always(
			"Random.from_philox(s).next_stream() matches Random.from_philox(s.next_stream())",
			|ModelState.({ state, .. })|
				Random.from_philox(state).next_stream() == Random.from_philox(state.next_stream()),
		),
		Model.always(
			"u64 step always advances state",
			|ModelState.({ state, .. })| Random.Advanced.Philox.u64(state).state != state,
		),
		Model.sometimes(
			"crosses two 4-word block boundaries on stream 2",
			|ModelState.({ stream, step, .. })| stream == 2 and step == 9,
		),
	],
}

tour : List(Event)
tour = [StepU64, Seek4, Seek4, NextStream, Seek5, Seek4, NextStream, Seek1, Seek5, StepU64]

seek_explore_target : Target
seek_explore_target = Model.explore_exact_target({
	name: "philox-seek-model-explore",
	machine,
	depth: 8,
	show_state: |ModelState.({ stream, step, .. })|
		"Philox(stream=${stream.to_str()}, step=${step.to_str()})",
	show_event: Str.inspect,
})

seek_walk_target : Target
seek_walk_target = Model.walk_target({
	name: "philox-seek-model-walk",
	machine,
	examples: [
		Model.walk_example(machine, { name: "block-boundary-and-stream-tour", revision: "1", trace: tour }),
	],
})

# 3. Bitvector proof (Solve) ---------------------------------------------------

## For all 2^64 keys, advancing by either Philox Weyl constant and subtracting
## it back is the exact identity modulo 2^64 (lossless key schedule).
weyl_step_bijective_target : Target
weyl_step_bijective_target = Solve.prove_target({
	name: "proof-philox-weyl-step-bijective",
	vars: Solve.u64,
	claim: |k| {
		w0 = Solve.Uint.of_width(ref_w0, 64)
		w1 = Solve.Uint.of_width(ref_w1, 64)
		Solve.all([
			k.plus_wrap(w0).minus_wrap(w0).eq(k),
			k.plus_wrap(w1).minus_wrap(w1).eq(k),
		])
	},
})

## Random123 known-answer vectors match both Random.Advanced.Philox.block and the schoolbook reference.
expect {
	z = Random.Advanced.Philox.block((0, 0), (0, 0, 0, 0))
	o = Random.Advanced.Philox.block(
		(U64.highest, U64.highest),
		(U64.highest, U64.highest, U64.highest, U64.highest),
	)
	p = Random.Advanced.Philox.block(
		(0x4528_21e6_38d0_1377, 0xbe54_66cf_34e9_0c6c),
		(0x243f_6a88_85a3_08d3, 0x1319_8a2e_0370_7344, 0xa409_3822_299f_31d0, 0x082e_fa98_ec4e_6c89),
	)

	z == (0x1655_4d9e_ca36_314c, 0xdb20_fe9d_672d_0fdc, 0xd7e7_72ce_e186_176b, 0x7e68_b68a_ec7b_a23b)
		and z == ref_philox_block((0, 0), (0, 0, 0, 0))
		and o == (0x87b0_92c3_013f_e90b, 0x438c_3c67_be8d_0224, 0x9cc7_d7c6_9cd7_77b6, 0xa09c_aebf_594f_0ba0)
		and o == ref_philox_block(
			(U64.highest, U64.highest),
			(U64.highest, U64.highest, U64.highest, U64.highest),
		)
		and p == (0xa528_f454_03e6_1d95, 0x38c7_2dbd_566e_9788, 0xa5a1_610e_72fd_18b5, 0x57bd_43b5_e52b_7fe6)
		and p == ref_philox_block(
			(0x4528_21e6_38d0_1377, 0xbe54_66cf_34e9_0c6c),
			(0x243f_6a88_85a3_08d3, 0x1319_8a2e_0370_7344, 0xa409_3822_299f_31d0, 0x082e_fa98_ec4e_6c89),
		)
}

## Exhaustive BFS verifies the Philox seek/stream model across all 30 states.
expect Model.check(machine, { depth: 8 }) == { verdict: Holds(Exhausted), states: 30, depth: 5 }

## Direct bitvector proof check under `roc test`.
expect Solve.prove(
	Solve.u64,
	|k| {
		w0 = Solve.Uint.of_width(ref_w0, 64)
		w1 = Solve.Uint.of_width(ref_w1, 64)
		Solve.all([
			k.plus_wrap(w0).minus_wrap(w0).eq(k),
			k.plus_wrap(w1).minus_wrap(w1).eq(k),
		])
	},
) == Ok(Proved)
