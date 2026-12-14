## Compares the speed of `Random.Advanced.Xoshiro` and `Random.Advanced.Pcg` generators.
##
## ```
## roc build verification/xoshiro/bench.roc --output=bench && ./bench
## ```
##
## Each row draws 10 million values in a loop and reports nanoseconds per
## value. Numbers vary by machine; compare the two columns, not absolute values.
## For complexity-checked benchmarks and allocation profiling, see `verification/oracles/`.
app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	rand: "../../package/main.roc",
}

import pf.Monotonic
import pf.OsStr
import pf.Stdout
import rand.Random.Advanced.Pcg
import rand.Random.Advanced.Xoshiro

draws : U64
draws = 10_000_000

# Draw `draws` values, folding them into a checksum so none can be optimized away.
run = |generator, state, to_u64| {
	var $state = state
	var $sum = 0.U64
	for _ in 0..<draws {
		{ value, state: $state } = generator($state)
		$sum = $sum.bitwise_xor(to_u64(value))
	}
	$sum
}

time! : ({} -> U64) => (U64, U64)
time! = |thunk| {
	start = Monotonic.now!()
	checksum = thunk({})
	nanos = Monotonic.now!().since(start).to_nanos()
	(nanos, checksum)
}

row! : Str, ({} -> U64), ({} -> U64) => Try({}, _)
row! = |name, xoshiro, pcg| {
	(x_nanos, x_sum) = time!(xoshiro)
	(p_nanos, p_sum) = time!(pcg)
	per = |nanos| {
		tenths = (nanos * 10) // draws
		"${(tenths // 10).to_str()}.${(tenths % 10).to_str()}"
	}
	# The checksums are printed so the work can't be skipped.
	Stdout.line!("| `${name}` | ${per(x_nanos)} | ${per(p_nanos)} | ${(x_sum.bitwise_xor(p_sum) % 10).to_str()} |")
}

f64_bits = |x| F64.to_bits(x)

main! : List(OsStr) => Try({}, _)
main! = |args| {
	# Seed from a runtime value so the compiler can't precompute anything.
	seed_num = args.len()
	x = Xoshiro.seed(seed_num)
	p = Pcg.seed(seed_num.to_u32_wrap())

	Stdout.line!("ns per value, ${draws.to_str()} draws each:\n")?
	Stdout.line!("| generator | Advanced.Xoshiro | Advanced.Pcg | (checksum) |")?
	Stdout.line!("| --- | ---: | ---: | --- |")?
	row!("u32", |_| run(Xoshiro.u32, x, U32.to_u64), |_| run(Pcg.u32, p, U32.to_u64))?
	row!("u64", |_| run(Xoshiro.u64, x, |v| v), |_| run(Pcg.u64, p, |v| v))?
	row!("bounded_u32(1, 6)", |_| run(Xoshiro.bounded_u32(1, 6), x, U32.to_u64), |_| run(Pcg.bounded_u32(1, 6), p, U32.to_u64))?
	row!("bounded_u64(0, 10^12)", |_| run(Xoshiro.bounded_u64(0, 1_000_000_000_000), x, |v| v), |_| run(Pcg.bounded_u64(0, 1_000_000_000_000), p, |v| v))?
	x_float = Xoshiro.f64(0, 1)?
	p_float = Pcg.f64(0, 1)?
	row!("f64(0, 1)", |_| run(x_float, x, f64_bits), |_| run(p_float, p, f64_bits))?
	row!("bool", |_| run(Xoshiro.bool, x, |b| if (b) 1 else 0), |_| run(Pcg.bool, p, |b| if (b) 1 else 0))?
	Ok({})
}
