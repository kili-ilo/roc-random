app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	rand: "../../package/main.roc",
}

import pf.OsStr
import pf.Stdin
import pf.Stdout
import rand.Random
import rand.Random.Advanced.Distributions

Request : {
	law : [
		Gamma({ shape : F64, scale : F64 }),
		Beta({ alpha : F64, beta : F64 }),
		Pert({ lo : F64, mode : F64, hi : F64, lambda : F64 }),
	],
	cuts : List(F64),
	seed : U64,
	draws : U64,
}

main! : List(OsStr) => Try({}, _)
main! = |_args| {
	for! item in Stdin.lines() {
		row : Request
		row = Json.parse(item?)?
		(gen, lower, upper) = match row.law {
			Gamma({ shape, scale }) => (Random.gamma({ shape, scale })?, 0.0, F64.infinity)
			Beta({ alpha, beta }) => (Random.beta({ alpha, beta })?, 0.0, 1.0)
			Pert({ lo, mode, hi, lambda }) => (
				Distributions.pert(Random.unit_open_f64, { lo, mode, hi, lambda })?,
				lo,
				hi,
			)
		}
		for algorithm in [Xoshiro, Pcg, Philox] {
			var $state = Random.init({ seed: row.seed, algorithm })
			var $bins = row.cuts.map(|_| 0.U64).append(0)
			for i in 0.U64..<row.draws {
				{ value, state: $state } = Random.step($state, gen)
				if !value.is_finite() or value < lower or value > upper {
					return Err(OutsideSupport(row.law, algorithm, row.seed, i, value))
				}
				# Bin j counts draws in (cuts[j - 1], cuts[j]].
				var $j = 0.U64
				for cut in row.cuts {
					if value <= cut {
						break
					}
					$j = $j + 1
				}
				count = $bins.get($j)?
				$bins = $bins.set($j, count + 1)?
			}
			Stdout.line!(Str.join_with($bins.map(U64.to_str), " "))?
		}
	}
	Ok({})
}
