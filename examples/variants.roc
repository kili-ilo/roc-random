app [main!] {
	rand: "https://github.com/kili-ilo/roc-random/releases/download/0.10.0/DEXPx4NGqzcbSio29GeFZBtCQkNJzQDRxwafsB8k8H2C.tar.zst",
	roc: "0.1.0",
}

import rand.Random

# Create independent streams from one seed using `stream` in `Random.init`,
# or advance to a fresh stream via `state.next_stream()`.
stream_numbers : U64 -> List(U32)
stream_numbers = |stream_id| {
	numbers = Random.list(Random.bounded_u32(0, 99), 4)

	Random.step(Random.init({ seed: 1234, stream: stream_id }), numbers).value
}

numbers_to_str : List(U32) -> Str
numbers_to_str = |numbers|
	Str.join_with(numbers.map(U32.to_str), ", ")

main! = |_args| {
	default_stream = stream_numbers(0)
	stream_a = stream_numbers(1)
	stream_b = stream_numbers(2)
	jumped = Random.step(Random.init({ seed: 1234 }).next_stream(), Random.list(Random.bounded_u32(0, 99), 4)).value

	echo!("Stream 0: ${numbers_to_str(default_stream)}\n")
	echo!("Stream 1: ${numbers_to_str(stream_a)}\n")
	echo!("Stream 2: ${numbers_to_str(stream_b)}\n")
	echo!("Next stream: ${numbers_to_str(jumped)}\n")
	Ok({})
}

expect {
	default_stream = stream_numbers(0)
	stream_a = stream_numbers(1)
	stream_b = stream_numbers(2)

	default_stream == [75, 42, 95, 0]
		and stream_a == [39, 77, 73, 63]
		and stream_b == [63, 47, 87, 93]
}
