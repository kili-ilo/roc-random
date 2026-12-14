app [main!] { rand: "../../package/main.roc" }

import rand.Random.Advanced.Xoshiro

# Prints the same lines as reference.c (except the one built from a raw state,
# which is covered by `package/Xoshiro.roc`'s own tests), so check_reference.sh can diff them.

line : Str, Xoshiro.Generator(a), Xoshiro.State, U64, (a -> Str) -> Str
line = |name, generator, state, count, to_str| {
	values = Xoshiro.list(generator, count)(state).value
	"${name}: ${Str.join_with(values.map(to_str), " ")}"
}

bit = |b| if (b) "1" else "0"

main! = |_args| {
	seed = Xoshiro.seed
	lines = [
		line("u64 seed=0", Xoshiro.u64, seed(0), 4, U64.to_str),
		line("u64 seed=42", Xoshiro.u64, seed(42), 4, U64.to_str),
		line("u64 seed=18446744073709551615", Xoshiro.u64, seed(U64.highest), 4, U64.to_str),
		line("u32 seed=42", Xoshiro.u32, seed(42), 4, U32.to_str),
		line("u64 seed=7 jump", Xoshiro.u64, seed(7).jump(), 3, U64.to_str),
		line("u64 seed=7 long_jump", Xoshiro.u64, seed(7).long_jump(), 3, U64.to_str),
		line("bounded_u64(1,6) seed=42", Xoshiro.bounded_u64(1, 6), seed(42), 10, U64.to_str),
		line("bounded_u64(0,2^63) seed=1", Xoshiro.bounded_u64(0, 0x8000_0000_0000_0000), seed(1), 5, U64.to_str),
		line("bounded_i64(-1000,1000) seed=3", Xoshiro.bounded_i64(-1000, 1000), seed(3), 5, I64.to_str),
		line("f64(0,1) bits seed=42", Xoshiro.f64(0.0, 1.0)?, seed(42), 3, |x| F64.to_bits(x).to_str()),
		line("f32(0,1) bits seed=42", Xoshiro.f32(0.0, 1.0)?, seed(42), 3, |x| F32.to_bits(x).to_str()),
		line("f64(-5,5) bits seed=8", Xoshiro.f64(-5.0, 5.0)?, seed(8), 3, |x| F64.to_bits(x).to_str()),
		line("bool seed=42", Xoshiro.bool, seed(42), 8, bit),
	]

	echo!("${Str.join_with(lines, "\n")}\n")
	Ok({})
}
