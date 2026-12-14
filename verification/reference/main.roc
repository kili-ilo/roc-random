app [main!] {
	pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	rand: "../../package/main.roc",
}

import pf.OsStr
import pf.Stdin
import pf.Stdout
import Answers
import rand.Random.Advanced.Distributions
import rand.Random.Advanced.Math
import rand.Random.Advanced.Pcg
import rand.Random

# Each result refers to the one-based line in the input shard. The footer
# lets the driver distinguish numerical failures from a truncated process.
main! : List(OsStr) => Try({}, _)
main! = |args| {
	var $total = 0.U64
	var $failed = 0.U64
	match args.map(OsStr.display) {
		["--stdin"] => {
			for! item in Stdin.lines() {
				line = item?
				$total = $total + 1
				row = Answers.parse(line) ? |err| InvalidRow($total, err)
				$failed = $failed + check_row!($total, row)?
			}
		}
		[] => {
			for row in Answers.cached {
				$total = $total + 1
				$failed = $failed + check_row!($total, row)?
			}
		}
		_ => return Err(Usage("reference [--stdin]"))
	}
	if $total == 0 {
		return Err(EmptyInput)
	}
	Stdout.line!("DONE ${$total.to_str()} ${$failed.to_str()}")?
	if $failed > 0 {
		return Err(Exit(1))
	}
	Ok({})
}

check_row! : U64, Answers.Case => Try(U64, _)
check_row! = |index, row| match check(row) {
	Ok(_) => Ok(0)
	Err(err) => {
		Stdout.line!("FAIL ${index.to_str()} ${Str.inspect(err)}")?
		Ok(1)
	}
}

close : Str, F64, F64, F64 -> Try({}, [Mismatch(Str, F64, F64, F64)])
close = |name, got, want, tolerance| {
	if got.is_finite() and want.is_finite() and got >= want - tolerance and got <= want + tolerance {
		Ok({})
	} else {
		Err(Mismatch(name, got, want, tolerance))
	}
}

fixed : F64 -> { value : F64, state : F64 }
fixed = |u| { value: u, state: u }

# Count tables deliberately omit up to 1e-26 mass per tail.
check_table : Distributions.CountTable, Answers.Count -> Try({}, _)
check_table = |table, { n, p }| close("count CDF", table.cdf_at(n), p, 2e-11 * p + 2e-26)

check_count : Distributions.CountTable, F64, U64 -> Try({}, _)
check_count = |table, u, n| {
	got = table.sample_u(u)
	sampled = table.generator(fixed)(u).value
	if got == n and sampled == n {
		Ok({})
	} else {
		Err(CountMismatch(got, sampled, n))
	}
}

# Compare the constructor result without ever calling an invalid generator.
outcome = |result| match result {
	Ok(_) => "Ok"
	Err(tag) => Str.inspect(tag)
}

check_contract = |api, input, expected| {
	# JSON has no nonfinite numbers. Use the same string field for finite
	# boundary values, signed zeros, NaN and infinities.
	x = match input {
		"nan" => F64.nan
		"inf" => F64.infinity
		"-inf" => -(F64.infinity)
		_ => F64.from_str(input)?
	}
	actual = match api {
		"f32" => {
			hi = match input {
				"nan" => F32.nan
				"inf" => F32.infinity
				"-inf" => -(F32.infinity)
				_ => F32.from_str(input)?
			}
			outcome(Random.f32(0.0, hi))
		}
		"f64" => outcome(Random.f64(0.0, x))
		"choice_weighted" => outcome(Random.choice_weighted((A, x), [(B, 0.0)]))
		"choice_weighted_try" => outcome(Random.choice_weighted_try([(A, 1.0), (B, x)]))
		"weighted" => outcome(Random.weighted({ weight: x, generator: Random.static(A) }, []))
		"bernoulli" => outcome(Random.bernoulli(x))
		"geometric" => outcome(Random.geometric(x))
		"exponential" => outcome(Random.exponential({ rate: x }))
		"normal" => outcome(Random.normal({ std_dev: x }))
		"normal_above" => outcome(Random.normal({ bounds: Above(x) }))
		"gamma" => outcome(Random.gamma({ shape: x, scale: 1.0 }))
		"beta" => outcome(Random.beta({ alpha: x, beta: 2.0 }))
		"poisson" => outcome(Random.poisson({ lambda: x }))
		"poisson_above_zero" => outcome(Random.poisson({ lambda: x, min: 1 }))
		"binomial" => outcome(Random.binomial({ trials: 8, probability: x }))
		"neg_bin" => outcome(Distributions.neg_bin_table({ mean: 1.0, dispersion: x }))
		"ln" => outcome(Math.ln(x))
		"log1p" => outcome(Math.log1p(x))
		"norm_inv_cdf" => outcome(Math.norm_inv_cdf(x))
		_ => return Err(UnknownApi(api))
	}
	if actual == expected {
		Ok({})
	} else {
		Err(WrongOutcome(api, input, actual, expected))
	}
}

check : Answers.Case -> Try({}, _)
check = |row| match row {
	Contract({ api, input, expected }) => check_contract(api, input, expected)
	PcgStream({ seed, stream, skip, value }) => {
		var $state = Random.init({ seed, stream, algorithm: Pcg })
		for _ in 0.U64..<skip {
			$state = Random.u32($state).state
		}
		got = Random.u64($state).value
		if got == value {
			Ok({})
		} else {
			Err(StreamMismatch(got, value))
		}
	}
	Custom({ knots, log_scale, exponential, bounded, u, x }) => {
		cfg : Distributions.QuantilesConfig
		cfg = {
			knots,
			log_scale,
			tails: if (exponential) Exponential else Linear,
			bounds: if (bounded) Between({ lo: 1.0, hi: 2.0 }) else Unbounded,
		}
		q = Distributions.quantiles_quantile(cfg)?
		gen = Distributions.quantiles(fixed, cfg)?
		f = Distributions.quantiles_cdf(cfg)?
		tol = if (log_scale) 2e-12 * x else 2e-12
		close("custom quantile", q(u), x, tol)?
		close("custom sampler", gen(u).value, x, tol)?
		close("custom CDF", f(x), u, 2e-12)
	}
	PcgBound({ seed, bits, hi, value, steps }) => {
		initial = Pcg.seed(seed)
		(got, state) = if bits == 32 and hi <= 0xffff_ffff {
			sample = Pcg.bounded_u32(0, hi.to_u32_wrap())(initial)
			(sample.value.to_u64(), sample.state)
		} else if bits == 64 {
			sample = Pcg.bounded_u64(0, hi)(initial)
			(sample.value, sample.state)
		} else {
			return Err(InvalidBound)
		}
		if got == value and state == initial.fast_forward(steps) {
			Ok({})
		}
		else {
			Err(BoundedMismatch(bits, got, value, steps))
		}
	}
	Normal({ u, upper, lower, mixed, log_upper }) => {
		normal_cfg : Distributions.NormalConfig
		normal_cfg = { bounds: Above(7.0) }
		log_cfg : Distributions.LogNormalConfig
		log_cfg = { bounds: Above(1096.6331584284585) }
		high = Distributions.normal_quantile(normal_cfg)?
		low = Distributions.normal_quantile({ bounds: Below(-7.0) })?
		both = Distributions.normal_quantile({ bounds: Between({ lo: -1.0, hi: 10.0 }) })?
		log_q = Distributions.log_normal_quantile(log_cfg)?
		gen = Distributions.normal(fixed, normal_cfg)?
		log_gen = Distributions.log_normal(fixed, log_cfg)?
		close("normal upper", high(u), upper, 2e-12)?
		close("normal lower", low(u), lower, 2e-12)?
		close("normal between", both(u), mixed, 2e-12)?
		close("log-normal", log_q(u), log_upper, 2e-12 * log_upper)?
		close("normal sampler", gen(u).value, upper, 2e-12)?
		close("log-normal sampler", log_gen(u).value, log_upper, 2e-12 * log_upper)
	}
	Truncated({ u, triangle, exponential }) => {
		tri = Distributions.triangular_quantile({ mode: 0.0, bounds: Above(0.999998) })?
		knots = [{ p: 0.25, value: 0.0 }, { p: 0.75, value: 2.0 }]
		custom = Distributions.quantiles_quantile({ knots, tails: Exponential, bounds: Above(27.0) })?
		close("triangle", tri(u), triangle, 5e-16)?
		close("exponential tail", custom(u), exponential, 2e-12)
	}
	Pert({ mode, lambda, u, x }) => {
		q = Distributions.pert_quantile({ lo: 0.0, mode, hi: 1.0, lambda })?
		close("PERT", q(u), x, 2e-12 * x)
	}
	PertTail({ lo, mode, hi, lambda, cut, u, x, p }) => {
		cfg : Distributions.PertConfig
		cfg = { lo, mode, hi, lambda, bounds: Above(cut) }
		q = Distributions.pert_quantile(cfg)?
		gen = Distributions.pert(fixed, cfg)?
		f = Distributions.pert_cdf(cfg)?
		tol = 2e-12 * (hi - cut)
		close("conditional PERT quantile", q(u), x, tol)?
		close("conditional PERT sampler", gen(u).value, x, tol)?
		close("conditional PERT CDF", f(x), p, 2e-12)
	}
	IncBeta({ a, b, x, p }) => {
		tolerance = if (a >= 1e4 and b >= 1e4) 1e-9 * p else 2e-11 * p
		got = Math.inc_beta(x, a, b)
		if got < 0.0 or got > 1.0 {
			return Err(OutsideUnitInterval(got))
		}
		close("inc_beta", got, p, tolerance)
	}
	Poisson(c) => check_table(Distributions.poisson_table({ lambda: 1000.0 })?, c)
	Binomial(c) => check_table(Distributions.binomial_table({ trials: 200, probability: 0.125 })?, c)
	NegBin(c) => check_table(Distributions.neg_bin_table({ mean: 8.0, dispersion: 0.25 })?, c)
	PoissonQ({ lambda, u, n }) => check_count(
		Distributions.poisson_table({ lambda: lambda })?,
		u,
		n,
	)
	BinomialQ({ trials, probability, u, n }) => check_count(Distributions.binomial_table({ trials, probability })?, u, n)
	NegBinQ({ mean, dispersion, u, n }) => check_count(Distributions.neg_bin_table({ mean, dispersion })?, u, n)
}

# The checked-in groups must each contain at least one case.
check_group = |select| {
	rows = Answers.cached.keep_if(select)
	!rows.is_empty() and rows.all(
		|row| match check(row) {
			Ok(_) => True
			Err(err) => crash Str.inspect((row, err))
		},
	)
}

expect check_group(
	|row| match row {
		PcgStream(_) => True
		_ => False
	},
)
expect check_group(
	|row| match row {
		Custom(_) => True
		_ => False
	},
)
expect check_group(
	|row| match row {
		Normal(_) => True
		_ => False
	},
)
expect check_group(
	|row| match row {
		Truncated(_) => True
		_ => False
	},
)
expect check_group(
	|row| match row {
		Pert(_) => True
		_ => False
	},
)
expect check_group(
	|row| match row {
		PertTail(_) => True
		_ => False
	},
)
expect check_group(
	|row| match row {
		Contract(_) => True
		_ => False
	},
)
expect check_group(
	|row| match row {
		IncBeta(_) => True
		_ => False
	},
)
expect check_group(
	|row| match row {
		Poisson(_) => True
		_ => False
	},
)
expect check_group(
	|row| match row {
		Binomial(_) => True
		_ => False
	},
)
expect check_group(
	|row| match row {
		NegBin(_) => True
		_ => False
	},
)

expect check_group(
	|row| match row {
		PoissonQ(_) => True
		_ => False
	},
)
expect check_group(
	|row| match row {
		BinomialQ(_) => True
		_ => False
	},
)
expect check_group(
	|row| match row {
		NegBinQ(_) => True
		_ => False
	},
)
