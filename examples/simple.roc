app [main!] {
	rand: "../package/main.roc",
	roc: "0.1.0",
}

import rand.Random

# Initialize state through the unified front door (uses xoshiro256++ by default).
state = Random.init({ seed: 1234 })

main! = |_args| {
	# Generate a random number in the range 25-75 inclusive and convert it to a Str.
	generator = Random.map(Random.bounded_u32(25, 75), U32.to_str)
	{ value, .. } = Random.step(state, generator)

	echo!("Random number is ${value}\n")
	Ok({})
}

expect {
	generator = Random.map(Random.bounded_u32(25, 75), U32.to_str)
	generation = Random.step(state, generator)
	generation.value == "63"
}
