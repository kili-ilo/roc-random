## Streams raw generator output to stdout for PractRand's RNG_test.
##
## ```
## verification/xoshiro/run_practrand.sh xoshiro 42 256GB   # does all of the below
##
## roc build verification/xoshiro/practrand.roc --output=practrand-stream
## ./practrand-stream xoshiro 42 | RNG_test stdin64 -tlmax 256GB
## ./practrand-stream interleaved 0 | RNG_test stdin64 -tlmax 64GB
## ./practrand-stream pcg 42 | RNG_test stdin32 -tlmax 64GB
## ```
##
## Modes:
## - `xoshiro SEED`: one `Random.Advanced.Xoshiro.seed(SEED)` stream, 64-bit words.
## - `interleaved FIRST`: eight streams seeded FIRST..FIRST+7, one word from each
##   in turn. This checks that nearby seeds give unrelated streams.
## - `pcg SEED`: `Random.Advanced.Pcg.seed(SEED)`, 32-bit words, for comparison.
##
## Words are written little-endian. Runs until stdout is closed.
app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	rand: "../../package/main.roc",
}

import pf.OsStr
import pf.Stdout
import rand.Random.Advanced.Pcg
import rand.Random.Advanced.Xoshiro

# 64 KiB per write
words_per_chunk : U64
words_per_chunk = 8192

push_u64 : List(U8), U64 -> List(U8)
push_u64 = |bytes, x| {
	var $out = bytes
	for i in 0.U8..<8 {
		$out = $out.append(x.shr_zf_wrap(i * 8).to_u8_wrap())
	}
	$out
}

push_u32 : List(U8), U32 -> List(U8)
push_u32 = |bytes, x| {
	var $out = bytes
	for i in 0.U8..<4 {
		$out = $out.append(x.shr_zf_wrap(i * 8).to_u8_wrap())
	}
	$out
}

xoshiro_chunk : Xoshiro.State -> (List(U8), Xoshiro.State)
xoshiro_chunk = |state| {
	var $state = state
	var $bytes = List.with_capacity(words_per_chunk * 8)
	for _ in 0..<words_per_chunk {
		{ value, state: $state } = Xoshiro.u64($state)
		$bytes = push_u64($bytes, value)
	}
	($bytes, $state)
}

interleaved_chunk : List(Xoshiro.State) -> (List(U8), List(Xoshiro.State))
interleaved_chunk = |states| {
	var $states = states
	var $bytes = List.with_capacity(words_per_chunk * 8)
	for _ in 0..<(words_per_chunk // states.len()) {
		var $next = List.with_capacity(states.len())
		for state in $states {
			{ value, state: next_state } = Xoshiro.u64(state)
			$bytes = push_u64($bytes, value)
			$next = $next.append(next_state)
		}
		$states = $next
	}
	($bytes, $states)
}

pcg_chunk : Pcg.State -> (List(U8), Pcg.State)
pcg_chunk = |state| {
	var $state = state
	var $bytes = List.with_capacity(words_per_chunk * 8)
	for _ in 0..<(words_per_chunk * 2) {
		{ value, state: $state } = Pcg.u32($state)
		$bytes = push_u32($bytes, value)
	}
	($bytes, $state)
}

parse_u64 : OsStr -> Try(U64, [BadSeed])
parse_u64 = |arg|
	match OsStr.to_str_try(arg) {
		Ok(str) => Ok(U64.from_str(str) ? |_| BadSeed)
		Err(_) => Err(BadSeed)
	}

main! : List(OsStr) => Try({}, _)
main! = |args| {
	(mode, seed) = match args {
		[m, s] => (OsStr.to_str_try(m) ? |_| BadMode, parse_u64(s)?)
		_ => return Err(Usage("usage: practrand-stream (xoshiro|interleaved|pcg) SEED"))
	}

	match mode {
		"xoshiro" => {
			var $state = Xoshiro.seed(seed)
			while True {
				(bytes, next_state) = xoshiro_chunk($state)
				$state = next_state
				Stdout.write_bytes!(bytes)?
			}
		}
		"interleaved" => {
			var $states = (0..<8).iter().map(|i| Xoshiro.seed(seed.plus_wrap(i))).collect()
			while True {
				(bytes, next_states) = interleaved_chunk($states)
				$states = next_states
				Stdout.write_bytes!(bytes)?
			}
		}
		"pcg" => {
			var $state = Pcg.seed(seed.to_u32_wrap())
			while True {
				(bytes, next_state) = pcg_chunk($state)
				$state = next_state
				Stdout.write_bytes!(bytes)?
			}
		}
		_ => Err(UnknownMode(mode))
	}
}
