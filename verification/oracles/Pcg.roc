import rand.Random
import star.Model
import star.Solve
import star.Target

## PCG32-specific state-machine models and bitvector proofs.
Pcg :: [].{
	all : List(Target)
	all = [
		seek_explore_target,
		seek_walk_target,
		increment_odd_target,
		stream_id_target,
		rewind_negation_target,
	]
}

# State-machine model: step / fast_forward / rewind group action ---------------

Event := [StepU32, FastForward1, FastForward2, Rewind1, Rewind2].{
	is_eq : _
}

ModelState := {
	state : Random.Advanced.Pcg.State,
	offset : I64,
}.{
	is_eq : _
	to_hash : _
}

origin : Random.Advanced.Pcg.State
origin = Random.Advanced.Pcg.seed(42)

at_offset : I64 -> Random.Advanced.Pcg.State
at_offset = |offset|
	if offset >= 0 {
		origin.fast_forward(offset.to_u32_wrap())
	} else {
		origin.rewind((-offset).to_u32_wrap())
	}

machine : Model.Machine(ModelState, Event)
machine = {
	init: ModelState.{ state: origin, offset: 0 },
	enabled: |ModelState.({ offset, .. })| {
		var $events = []
		if offset <= 2 {
			$events = $events.append(StepU32).append(FastForward1)
		}
		if offset <= 1 {
			$events = $events.append(FastForward2)
		}
		if offset >= -2 {
			$events = $events.append(Rewind1)
		}
		if offset >= -1 {
			$events = $events.append(Rewind2)
		}
		$events
	},
	step: |ModelState.({ state, offset }), event|
		match event {
			StepU32 => ModelState.{ state: Random.Advanced.Pcg.u32(state).state, offset: offset + 1 }
			FastForward1 => ModelState.{ state: state.fast_forward(1), offset: offset + 1 }
			FastForward2 => ModelState.{ state: state.fast_forward(2), offset: offset + 2 }
			Rewind1 => ModelState.{ state: state.rewind(1), offset: offset - 1 }
			Rewind2 => ModelState.{ state: state.rewind(2), offset: offset - 2 }
		},
	rules: [
		Model.always(
			"PCG state always matches canonical offset from origin",
			|ModelState.({ state, offset })| state == at_offset(offset),
		),
		Model.step_always(
			"u32 step advances identically to fast_forward(1)",
			|{ before: ModelState.({ state: before, .. }), event, after: ModelState.({ state: after, .. }) }|
				event != StepU32 or after == before.fast_forward(1),
		),
		Model.step_always(
			"rewind(k) is the exact left inverse of fast_forward(k)",
			|{ before: ModelState.({ state: before, .. }), event, after: ModelState.({ state: after, .. }) }|
				match event {
					FastForward1 => after.rewind(1) == before
					FastForward2 => after.rewind(2) == before
					Rewind1 => after.fast_forward(1) == before
					Rewind2 => after.fast_forward(2) == before
					StepU32 => after.rewind(1) == before
				},
		),
		Model.sometimes("reaches negative offset before origin", |ModelState.({ offset, .. })| offset == -3),
		Model.sometimes("reaches positive offset ahead of origin", |ModelState.({ offset, .. })| offset == 3),
	],
}

tour : List(Event)
tour = [Rewind2, Rewind1, FastForward2, FastForward2, StepU32, FastForward1]

seek_explore_target : Target
seek_explore_target = Model.explore_exact_target({
	name: "pcg-seek-model-explore",
	machine,
	depth: 12,
	show_state: |ModelState.({ offset, .. })| "Pcg(offset=${offset.to_str()})",
	show_event: Str.inspect,
})

seek_walk_target : Target
seek_walk_target = Model.walk_target({
	name: "pcg-seek-model-walk",
	machine,
	examples: [
		Model.walk_example(machine, { name: "full-window-tour", revision: "1", trace: tour }),
	],
})

# Bitvector proofs (Solve) -----------------------------------------------------

## For all 2^32 PCG sequence IDs, `(sequence_id << 1) | 1` is always odd
## (required by the Hull-Dobell theorem for a full 2^32 LCG period).
increment_odd_target : Target
increment_odd_target = Solve.prove_target({
	name: "proof-pcg-increment-always-odd",
	vars: Solve.u32,
	claim: |sequence_id| {
		increment = sequence_id.shl_wrap(1).bitwise_or(Solve.Uint.of_width(1, 32))
		increment.bitwise_and(Solve.Uint.of_width(1, 32)).eq(Solve.Uint.of_width(1, 32))
	},
})

## Recover the 31-bit index from the increment in any fixed stream group.
## A left inverse proves injectivity even when adding the default ID wraps.
## The group mask is arbitrary, so the proof includes group zero (mask zero).
stream_id_target : Target
stream_id_target = Solve.prove_target({
	name: "proof-pcg-stream-index-injective",
	vars: { stream: Solve.u32, group_mask: Solve.u32 }.Solve,
	claim: |{ stream, group_mask }| {
		mask = Solve.Uint.of_width(0x7fff_ffff, 32)
		base = Solve.Uint.of_width(2_891_336_453, 32).shr_wrap(1)
		id = base.plus_wrap(stream.bitwise_xor(group_mask))
		increment = id.shl_wrap(1).bitwise_or(Solve.Uint.of_width(1, 32))
		decoded = increment.shr_wrap(1).minus_wrap(base).bitwise_xor(group_mask)
		decoded.bitwise_and(mask).eq(stream.bitwise_and(mask))
	},
})

## For all 2^32 rewind deltas, two's complement wrapping negation is the exact
## additive inverse mod 2^32: `delta +_wrap (~delta +_wrap 1) == 0`.
rewind_negation_target : Target
rewind_negation_target = Solve.prove_target({
	name: "proof-pcg-rewind-negation-inverse",
	vars: Solve.u32,
	claim: |delta| {
		neg = delta.bitwise_not().plus_wrap(Solve.Uint.of_width(1, 32))
		delta.plus_wrap(neg).eq(Solve.Uint.of_width(0, 32))
	},
})

## Exhaustive BFS verifies the PCG seek model across all reachable offsets.
expect Model.check(machine, { depth: 12 }).verdict == Holds(Exhausted)

## Direct bitvector proof check under `roc test`.
expect Solve.prove(Solve.u32, |s| s.shl_wrap(1).bitwise_or(Solve.Uint.of_width(1, 32)).bitwise_and(Solve.Uint.of_width(1, 32)).eq(Solve.Uint.of_width(1, 32))) == Ok(Proved)
