app [main!] {
	rand: "https://github.com/kili-ilo/roc-random/releases/download/0.10.0/DEXPx4NGqzcbSio29GeFZBtCQkNJzQDRxwafsB8k8H2C.tar.zst",
	roc: "0.1.0",
}

import rand.Random

roll_count : U64
roll_count = 5

rolls_from_seed : U64 -> List(U8)
rolls_from_seed = |seed_num| {
	dice = Random.list(Random.bounded_u8(1, 6), roll_count)

	Random.step(Random.init({ seed: seed_num }), dice).value
}

total : List(U8) -> U32
total = |rolls|
	rolls.fold(0, |sum, roll| sum + roll.to_u32())

rolls_to_str : List(U8) -> Str
rolls_to_str = |rolls|
	Str.join_with(rolls.map(U8.to_str), ", ")

main! = |_args| {
	rolls = rolls_from_seed(2026)

	echo!("Rolls: ${rolls_to_str(rolls)}\n")
	echo!("Total: ${U32.to_str(total(rolls))}\n")
	Ok({})
}

expect {
	rolls = rolls_from_seed(2026)

	rolls == [3, 4, 5, 6, 1] and total(rolls) == 19
}
