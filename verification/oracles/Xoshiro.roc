import rand.Random
import star.Model
import star.Solve
import star.Target

## Xoshiro256++-specific state-machine models and bitvector proofs.
Xoshiro :: [].{
	all : List(Target)
	all = [
		jump_explore_target,
		jump_walk_target,
		rotl_23_bijective_target,
		rotl_45_bijective_target,
		stream_zero_swap_target,
	]
}

# State-machine model: step / jump / long_jump commutativity -------------------

Event := [StepU64, Jump, LongJump].{
	is_eq : _
}

ModelState := {
	state : Random.Advanced.Xoshiro.State,
	steps : U64,
	jumps : U64,
	long_jumps : U64,
}.{
	is_eq : _
	to_hash : _
}

origin : Random.Advanced.Xoshiro.State
origin = Random.Advanced.Xoshiro.seed(7)

canonical_state : U64, U64, U64 -> Random.Advanced.Xoshiro.State
canonical_state = |steps, jumps, long_jumps| {
	var $s = origin
	for _ in 0.U64..<steps {
		$s = Random.Advanced.Xoshiro.u64($s).state
	}
	for _ in 0.U64..<jumps {
		$s = $s.jump()
	}
	for _ in 0.U64..<long_jumps {
		$s = $s.long_jump()
	}
	$s
}

machine : Model.Machine(ModelState, Event)
machine = {
	init: ModelState.{ state: origin, steps: 0, jumps: 0, long_jumps: 0 },
	enabled: |ModelState.({ steps, jumps, long_jumps, .. })| {
		var $events = []
		if steps < 2 {
			$events = $events.append(StepU64)
		}
		if jumps < 2 {
			$events = $events.append(Jump)
		}
		if long_jumps < 2 {
			$events = $events.append(LongJump)
		}
		$events
	},
	step: |ModelState.({ state, steps, jumps, long_jumps }), event|
		match event {
			StepU64 => ModelState.{ state: Random.Advanced.Xoshiro.u64(state).state, steps: steps + 1, jumps, long_jumps }
			Jump => ModelState.{ state: state.jump(), steps, jumps: jumps + 1, long_jumps }
			LongJump => ModelState.{ state: state.long_jump(), steps, jumps, long_jumps: long_jumps + 1 }
		},
	rules: [
		Model.always(
			"step, jump, and long_jump commute in every order",
			|ModelState.({ state, steps, jumps, long_jumps })| state == canonical_state(steps, jumps, long_jumps),
		),
		Model.always(
			"Random.State.next_stream matches Random.Advanced.Xoshiro.State.jump",
			|ModelState.({ state, .. })|
				Random.from_xoshiro(state).next_stream() == Random.from_xoshiro(state.jump()),
		),
		Model.always(
			"state advances on step (never stuck in absorbing zero state)",
			|ModelState.({ state, .. })| Random.Advanced.Xoshiro.u64(state).state != state,
		),
		Model.sometimes(
			"reaches every coordinate (2 steps, 2 jumps, 2 long_jumps)",
			|ModelState.({ steps, jumps, long_jumps, .. })| steps == 2 and jumps == 2 and long_jumps == 2,
		),
	],
}

tour : List(Event)
tour = [LongJump, StepU64, Jump, LongJump, Jump, StepU64]

jump_explore_target : Target
jump_explore_target = Model.explore_exact_target({
	name: "xoshiro-jump-model-explore",
	machine,
	depth: 8,
	show_state: |ModelState.({ steps, jumps, long_jumps, .. })|
		"Xoshiro(steps=${steps.to_str()}, jumps=${jumps.to_str()}, long_jumps=${long_jumps.to_str()})",
	show_event: Str.inspect,
})

jump_walk_target : Target
jump_walk_target = Model.walk_target({
	name: "xoshiro-jump-model-walk",
	machine,
	examples: [
		Model.walk_example(machine, { name: "interleaved-commutativity", revision: "1", trace: tour }),
	],
})

# Bitvector proofs (Solve) -----------------------------------------------------

rotl64 : Solve.Uint, U8 -> Solve.Uint
rotl64 = |x, k| x.shl_wrap(k).bitwise_or(x.shr_wrap(64 - k))

## For all 2^64 values, xoshiro256++'s 23-bit output rotation is an exact bijection.
rotl_23_bijective_target : Target
rotl_23_bijective_target = Solve.prove_target({
	name: "proof-xoshiro-rotl-23-bijective",
	vars: Solve.u64,
	claim: |x| rotl64(rotl64(x, 23), 41).eq(x),
})

## For all 2^64 values, xoshiro256++'s 45-bit state rotation is an exact bijection.
rotl_45_bijective_target : Target
rotl_45_bijective_target = Solve.prove_target({
	name: "proof-xoshiro-rotl-45-bijective",
	vars: Solve.u64,
	claim: |x| rotl64(rotl64(x, 45), 19).eq(x),
})

## The raw mixer permutes IDs via odd multiplication, xor-shifts, addition
## and XOR. Express outputs relative to the seed (XOR each with the seed).
## For nonzero IDs, raw differs from the old stream-zero output displaced.
## Show the adjustment avoids zero and admits a left inverse in this domain.
stream_zero_swap_target : Target
stream_zero_swap_target = Solve.prove_when_target({
	name: "proof-xoshiro-stream-zero-swap",
	vars: { raw: Solve.u64, displaced: Solve.u64 }.Solve,
	given: |{ raw, displaced }| raw.neq(displaced),
	claim: |{ raw, displaced }| {
		zero = Solve.Uint.of_width(0, 64)
		adjusted = Solve.if_else(raw.eq(zero), displaced, raw)
		inverse = Solve.if_else(adjusted.eq(displaced), zero, adjusted)
		Solve.all([adjusted.neq(zero), inverse.eq(raw)])
	},
})

## Exhaustive BFS verifies the Xoshiro jump-commutativity model across all 27 states.
expect Model.check(machine, { depth: 8 }) == { verdict: Holds(Exhausted), states: 27, depth: 6 }

## Direct bitvector proof check under `roc test`.
expect Solve.prove(Solve.u64, |x| rotl64(rotl64(x, 23), 41).eq(x)) == Ok(Proved)
