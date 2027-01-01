app [main!] {
	rand: "../package/main.roc",
	roc: "0.1.0",
}

import rand.Random.Simple

Turn : {
	attack : I64,
	block : I64,
	critical_roll : I64,
}

# Compare with state-threading.roc: `var $rng` replaces the chain of `step` and `next`.
turn_from_seed : U64 -> Turn
turn_from_seed = |seed_num| {
	var $rng = Simple.seed(seed_num)
	(attack, $rng) = $rng.int(6, 12)
	(block, $rng) = $rng.int(0, 5)
	(critical_roll, _) = $rng.int(1, 20)

	{ attack, block, critical_roll }
}

Party : {
	leader : Str,
	scouts : List(Str),
	march_order : List(Str),
	weather : F64,
}

# Methods whose arguments can be invalid return `Try`, so `?` passes errors on.
party_from_seed : U64 -> Try(Party, [ListWasEmpty, NotEnoughItems, NonFiniteBounds, EmptyRange])
party_from_seed = |seed_num| {
	names = ["Ada", "Bo", "Cy", "Dee", "Eli"]

	var $rng = Simple.seed(seed_num)
	(leader, $rng) = $rng.choice(names)?
	(scouts, $rng) = $rng.sample(names, 2)?
	(march_order, $rng) = $rng.shuffle(names)
	(weather, _) = $rng.uniform(0.0, 1.0)?

	Ok({ leader, scouts, march_order, weather })
}

main! = |_args| {
	turn = turn_from_seed(123)
	echo!("Turn: ${Str.inspect(turn)}\n")

	party = party_from_seed(42)?
	echo!("Party: ${Str.inspect(party)}\n")
	Ok({})
}

expect {
	# Simple.seed uses the same generator as Random.init, so values match state-threading.roc.
	turn_from_seed(123) == { attack: 10, block: 5, critical_roll: 14 }
}

expect {
	party_from_seed(42)
		== Ok({
			leader: "Eli",
			scouts: ["Bo", "Eli"],
			march_order: ["Cy", "Ada", "Bo", "Eli", "Dee"],
			weather: 0.6051224486571726,
		})
}
