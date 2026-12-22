app [main!] {
	rand: "https://github.com/kili-ilo/roc-random/releases/download/0.10.0/DEXPx4NGqzcbSio29GeFZBtCQkNJzQDRxwafsB8k8H2C.tar.zst",
	roc: "0.1.0",
}

import rand.Random

# Most code uses `Random.init({ seed: ... })`. Reach for `Random.Advanced.Xoshiro`,
# `Random.Advanced.Pcg`, or `Random.Advanced.Philox` when you need direct
# algorithm-specific operations such as `jump`/`long_jump`, `fast_forward`/`rewind`,
# or O(1) `seek`.

roll_dice : Random.Advanced.Xoshiro.Generator(List(U8))
roll_dice = Random.Advanced.Xoshiro.list(Random.Advanced.Xoshiro.bounded_u8(1, 6), 5)

# Split one xoshiro256++ seed into non-overlapping 2^128-step worker streams.
worker_streams : U64 -> List(List(U8))
worker_streams = |seed_num| {
	first = Random.Advanced.Xoshiro.seed(seed_num)
	second = first.jump()
	third = second.jump()

	[first, second, third].map(|state| Random.Advanced.Xoshiro.step(state, roll_dice).value)
}

# PCG supports O(log n) `fast_forward` and `rewind` over its 2^32 cycle.
pcg_rewind_demo : U32 -> Bool
pcg_rewind_demo = |seed_num| {
	initial = Random.Advanced.Pcg.seed(seed_num)
	first_three = Random.Advanced.Pcg.list(Random.Advanced.Pcg.u32, 3)(initial)
	replayed = Random.Advanced.Pcg.list(Random.Advanced.Pcg.u32, 3)(first_three.state.rewind(3))

	first_three.value == replayed.value
}

# Philox supports O(1) random-access `seek` to any 64-bit output offset.
philox_seek_demo : U64 -> Bool
philox_seek_demo = |seed_num| {
	initial = Random.Advanced.Philox.seed(seed_num)
	stepped = Random.Advanced.Philox.list(Random.Advanced.Philox.u64, 6)(initial).value
	jumped = Random.Advanced.Philox.step(initial.seek(5), Random.Advanced.Philox.u64).value

	match stepped.get(5) {
		Ok(sixth) => sixth == jumped
		Err(_) => False
	}
}

numbers_to_str : List(U8) -> Str
numbers_to_str = |numbers|
	Str.join_with(numbers.map(U8.to_str), ", ")

main! = |_args| {
	pcg_via_front_door = Random.step(Random.init({ seed: 42, algorithm: Pcg }), Random.u32).value
	philox_via_front_door = Random.step(Random.init({ seed: 42, algorithm: Philox }), Random.u64).value

	for stream in worker_streams(7) {
		echo!("Worker: ${numbers_to_str(stream)}\n")
	}
	echo!("PCG rewind matched: ${Str.inspect(pcg_rewind_demo(42))}\n")
	echo!("Philox seek matched: ${Str.inspect(philox_seek_demo(42))}\n")
	echo!("PCG front-door u32: ${pcg_via_front_door.to_str()}\n")
	echo!("Philox front-door u64: ${philox_via_front_door.to_str()}\n")
	Ok({})
}

expect {
	worker_streams(7) == [[1, 2, 5, 3, 6], [6, 3, 6, 6, 6], [4, 1, 1, 3, 5]]
		and pcg_rewind_demo(42)
		and philox_seek_demo(42)
		and Random.step(Random.init({ seed: 42, algorithm: Pcg }), Random.u32).value
			== Random.Advanced.Pcg.step(Random.Advanced.Pcg.seed(42), Random.Advanced.Pcg.u32).value
		and Random.step(Random.init({ seed: 42, algorithm: Philox }), Random.u64).value
			== Random.Advanced.Philox.step(Random.Advanced.Philox.seed(42), Random.Advanced.Philox.u64).value
}
