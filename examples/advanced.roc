app [main!] {
	rand: "https://github.com/kili-ilo/roc-random/releases/download/0.9.3/HoULZB8QzktiNPYSe9myzy9JQzm1nMbjDPVWoA63QpVf.tar.zst",
	roc: "0.1.0",
}

import rand.Advanced
import rand.Random

# Most code uses `Random.init({ seed: ... })`. Reach for `Advanced.Xoshiro` or
# `Advanced.Pcg` when you need direct algorithm-specific operations like
# `jump` / `long_jump` or `fast_forward` / `rewind`.

roll_dice : Advanced.Xoshiro.Generator(List(U8))
roll_dice = Advanced.Xoshiro.list(Advanced.Xoshiro.bounded_u8(1, 6), 5)

# Split one xoshiro256++ seed into non-overlapping 2^128-step worker streams.
worker_streams : U64 -> List(List(U8))
worker_streams = |seed_num| {
	first = Advanced.Xoshiro.seed(seed_num)
	second = first.jump()
	third = second.jump()

	[first, second, third].map(|state| Advanced.Xoshiro.step(state, roll_dice).value)
}

# PCG supports O(log n) `fast_forward` and `rewind` over its 2^32 cycle.
pcg_rewind_demo : U32 -> Bool
pcg_rewind_demo = |seed_num| {
	initial = Advanced.Pcg.seed(seed_num)
	first_three = Advanced.Pcg.list(Advanced.Pcg.u32, 3)(initial)
	replayed = Advanced.Pcg.list(Advanced.Pcg.u32, 3)(first_three.state.rewind(3))

	first_three.value == replayed.value
}

numbers_to_str : List(U8) -> Str
numbers_to_str = |numbers|
	Str.join_with(numbers.map(U8.to_str), ", ")

main! = |_args| {
	# You can also opt into PCG through the unified front door.
	pcg_via_front_door = Random.step(Random.init({ seed: 42, algorithm: Pcg }), Random.u32).value

	for stream in worker_streams(7) {
		echo!("Worker: ${numbers_to_str(stream)}\n")
	}
	echo!("PCG rewind matched: ${Str.inspect(pcg_rewind_demo(42))}\n")
	echo!("PCG front-door u32: ${pcg_via_front_door.to_str()}\n")
	Ok({})
}

expect {
	worker_streams(7) == [[1, 2, 5, 3, 6], [6, 3, 6, 6, 6], [4, 1, 1, 3, 5]]
		and pcg_rewind_demo(42)
		and Random.step(Random.init({ seed: 42, algorithm: Pcg }), Random.u32).value
			== Advanced.Pcg.step(Advanced.Pcg.seed(42), Advanced.Pcg.u32).value
}
