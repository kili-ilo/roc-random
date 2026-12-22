app [main!] {
	rand: "https://github.com/kili-ilo/roc-random/releases/download/0.10.0/DEXPx4NGqzcbSio29GeFZBtCQkNJzQDRxwafsB8k8H2C.tar.zst",
	roc: "0.1.0",
}

import rand.Random

Color : { red : U8, green : U8, blue : U8, alpha : U8 }

state = Random.init({ seed: 12345 })

color_generator : Random.Generator(Color)
color_generator = {
	red: Random.u8,
	green: Random.u8,
	blue: Random.u8,
	alpha: Random.u8,
}.Random

main! = |_args| {
	{ value: color, .. } = Random.step(state, color_generator)
	echo!("Color generated: ${Str.inspect(color)}\n")
	Ok({})
}

expect {
	{ value: color, .. } = Random.step(state, color_generator)
	color == { red: 130, green: 83, blue: 252, alpha: 83 }
}
