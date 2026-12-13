app [main!] {
	rand: "https://github.com/kili-ilo/roc-random/releases/download/0.9.3/HoULZB8QzktiNPYSe9myzy9JQzm1nMbjDPVWoA63QpVf.tar.zst",
	roc: "0.1.0-RC1",
}

import rand.Xoshiro

# `Xoshiro` has the same API as `Random`; only the seed is a `U64`.
roll_dice : Xoshiro.Generator(List(U8))
roll_dice = Xoshiro.list(Xoshiro.bounded_u8(1, 6), 5)

Reading : {
	temperature : F64,
	sensor : U32,
	ok : Bool,
}

reading_generator : Xoshiro.Generator(Reading)
reading_generator = {
	temperature: Xoshiro.f64(-10.0, 40.0),
	sensor: Xoshiro.bounded_u32(1, 64),
	ok: Xoshiro.bool,
}.Xoshiro

# `jump` splits one seed into non-overlapping streams, e.g. one per worker.
worker_streams : U64 -> List(List(U8))
worker_streams = |seed_num| {
	first = Xoshiro.seed(seed_num)
	second = first.jump()
	third = second.jump()

	[first, second, third].map(|state| Xoshiro.step(state, roll_dice).value)
}

numbers_to_str : List(U8) -> Str
numbers_to_str = |numbers|
	Str.join_with(numbers.map(U8.to_str), ", ")

main! = |_args| {
	dice = Xoshiro.step(Xoshiro.seed(2026), roll_dice)
	reading = Xoshiro.next(dice, reading_generator)

	echo!("Dice: ${numbers_to_str(dice.value)}\n")
	echo!("Reading: ${Str.inspect(reading.value)}\n")

	for stream in worker_streams(7) {
		echo!("Worker: ${numbers_to_str(stream)}\n")
	}
	Ok({})
}

expect {
	dice = Xoshiro.step(Xoshiro.seed(2026), roll_dice)
	reading = Xoshiro.next(dice, reading_generator)

	dice.value == [3, 4, 5, 6, 1]
		and reading.value.sensor == 52
		and reading.value.ok
		and worker_streams(7) == [[1, 2, 5, 3, 6], [6, 3, 6, 6, 6], [4, 1, 1, 3, 5]]
}
