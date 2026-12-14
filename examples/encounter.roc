app [main!] {
	rand: "https://github.com/kili-ilo/roc-random/releases/download/0.10.0/DEXPx4NGqzcbSio29GeFZBtCQkNJzQDRxwafsB8k8H2C.tar.zst",
	roc: "0.1.0",
}

import rand.Random

Encounter : {
	enemies : U8,
	treasure : U32,
	x : I32,
	y : I32,
}

encounter_from_seed : U64 -> Encounter
encounter_from_seed = |seed_num| {
	encounter_generator : Random.Generator(Encounter)
	encounter_generator = {
		enemies: Random.bounded_u8(1, 4),
		treasure: Random.bounded_u32(25, 250),
		x: Random.bounded_i32(-10, 10),
		y: Random.bounded_i32(-10, 10),
	}.Random

	Random.step(Random.init({ seed: seed_num }), encounter_generator).value
}

main! = |_args| {
	encounter = encounter_from_seed(99)

	echo!("Encounter: ${Str.inspect(encounter)}\n")
	Ok({})
}

expect {
	encounter = encounter_from_seed(99)
	encounter == { enemies: 1, treasure: 205, x: 0, y: -10 }
}
