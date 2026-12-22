app [main!] {
	rand: "https://github.com/kili-ilo/roc-random/releases/download/0.10.0/DEXPx4NGqzcbSio29GeFZBtCQkNJzQDRxwafsB8k8H2C.tar.zst",
	roc: "0.1.0",
}

import rand.Random

Turn : {
	attack : U32,
	block : U32,
	critical_roll : U8,
}

turn_from_seed : U64 -> Turn
turn_from_seed = |seed_num| {
	attack = Random.step(Random.init({ seed: seed_num }), Random.bounded_u32(6, 12))
	block = Random.next(attack, Random.bounded_u32(0, 5))
	critical_roll = Random.next(block, Random.bounded_u8(1, 20))

	{
		attack: attack.value,
		block: block.value,
		critical_roll: critical_roll.value,
	}
}

main! = |_args| {
	turn = turn_from_seed(123)

	echo!("Turn: ${Str.inspect(turn)}\n")
	Ok({})
}

expect {
	turn = turn_from_seed(123)
	turn == { attack: 10, block: 5, critical_roll: 14 }
}
