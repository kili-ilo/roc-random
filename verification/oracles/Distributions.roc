import rand.Random
import star.Fuzz
import star.Star
import star.Target

## Non-uniform distribution correctness, monotonicity, error validation,
## CDF/quantile inversion, CountTable log-PMF reference, custom uniform source,
## allocation, leak, parity, and CLT moment oracles.
Distributions :: [].{
	all : List(Target)
	all = [
		unit_open_f64_invariants_target,
		continuous_distributions_target,
		discrete_distributions_target,
		distribution_moments_and_parity_target,
		distribution_cdf_quantile_inversion_target,
		count_table_log_pmf_oracle_target,
		custom_uniform_source_oracle_target,
	]
}

# Helpers ----------------------------------------------------------------------

two_pow_neg_52 : F64
two_pow_neg_52 = F64.from_bits(0x3cb0_0000_0000_0000)

u_min_open : F64
u_min_open = F64.from_bits(0x3ca0_0000_0000_0000)

u_max_open : F64
u_max_open = 1.0 - F64.from_bits(0x3ca0_0000_0000_0000)

midpoint_from_u64 : U64 -> F64
midpoint_from_u64 = |bits| (bits.shr_zf_wrap(12).to_f64() + 0.5) * two_pow_neg_52

abs_f64 : F64 -> F64
abs_f64 = |x| if (x < 0.0) 0.0 - x else x

# At the right endpoint lo + (hi - lo) can round above hi.
mode_in_span : F64, F64, U8 -> F64
mode_in_span = |lo, hi, fraction| if (fraction == 255) hi else lo + (hi - lo) * (fraction.to_f64() / 255.0)

expect_ok : Try(a, _), Str -> a
expect_ok = |res, label|
	match res {
		Ok(v) => v
		Err(_) => crash "${label}: expected Ok, got Err"
	}

check_err : Try(_, err), (err -> Bool), Str -> {}
check_err = |res, is_expected, label|
	match res {
		Ok(_) => crash "${label}: expected Err, got Ok"
		Err(actual) =>
			if !is_expected(actual) {
				crash "${label}: unexpected error variant"
			}
	}

# 1. unit_open_f64 invariants across all 3 algorithms --------------------------

UnitOpenInput : {
	seed : U64,
	n : U32,
}

unit_open_input_gen : Fuzz.Generator(UnitOpenInput)
unit_open_input_gen = {
	seed: Fuzz.u64,
	n: Fuzz.u32,
}.Fuzz

check_unit_open_f64 : UnitOpenInput -> Fuzz.Outcome
check_unit_open_f64 = |input| {
	n_u64 = if (input.n == 0) 1.U64 else input.n.to_u64()
	n_f64 = n_u64.to_f64()

	for algorithm in [Xoshiro, Pcg, Philox] {
		var $state = Random.init({ seed: input.seed, algorithm })

		for _ in 0.U64..<16 {
			{ value: u, state: $state } = Random.step($state, Random.unit_open_f64)
			if !u.is_finite() or u == 0.0 or u == 1.0 or u < u_min_open or u > u_max_open {
				crash "unit_open_f64 out of [2^-53, 1 - 2^-53]: ${u.to_str()}"
			}
			# floor(u * n) < n for fuzzed n and critical boundary denominators
			scaled = (u * n_f64).to_u64_wrap()
			if scaled >= n_u64 {
				crash "unit_open_f64 violated floor(u * n) < n"
			}
			for edge_n in [1.U64, 2, 3, 7, 9, 17, 1_000_000] {
				if (u * edge_n.to_f64()).to_u64_wrap() >= edge_n {
					crash "unit_open_f64 violated floor(u * edge_n) < edge_n"
				}
			}
		}
	}

	Fuzz.keep
}

unit_open_f64_invariants_target : Target
unit_open_f64_invariants_target = Fuzz.target_with({
	name: "unit-open-f64-invariants",
	examples: [
		Fuzz.example({ name: "seed-0-n-1", revision: "1", make: || { seed: 0, n: 1 } }),
		Fuzz.example({ name: "seed-42-n-max", revision: "1", make: || { seed: 42, n: U32.highest } }),
		Fuzz.example({ name: "seed-max-n-7", revision: "1", make: || { seed: U64.highest, n: 7 } }),
	],
	generator: unit_open_input_gen,
	test: check_unit_open_f64,
	show: Str.inspect,
})

# 2. Continuous distributions: bounds, monotonicity, errors, allocs, leaks -----

ContinuousInput : {
	seed : U64,
	mean_raw : I16,
	std_raw : U16,
	rate_raw : U16,
	shape_small_raw : U8,
	shape_large_raw : U16,
	alpha_raw : U8,
	beta_raw : U8,
	mode_frac_raw : U8,
	algo_idx : U8,
}

continuous_input_gen : Fuzz.Generator(ContinuousInput)
continuous_input_gen = {
	seed: Fuzz.u64,
	mean_raw: Fuzz.i16,
	std_raw: Fuzz.u16,
	rate_raw: Fuzz.u16,
	shape_small_raw: Fuzz.u8,
	shape_large_raw: Fuzz.u16,
	alpha_raw: Fuzz.u8,
	beta_raw: Fuzz.u8,
	mode_frac_raw: Fuzz.u8,
	algo_idx: Fuzz.u8_in(0, 2),
}.Fuzz

pick_algorithm : U8 -> Random.Algorithm
pick_algorithm = |idx|
	match idx % 3 {
		0 => Xoshiro
		1 => Pcg
		_ => Philox
	}

check_continuous! : ContinuousInput => Fuzz.Outcome
check_continuous! = |input| {
	algorithm = pick_algorithm(input.algo_idx)
	state = Random.init({ seed: input.seed, algorithm })

	# Scale integer fuzz bytes into well-conditioned finite parameter domains.
	mean = input.mean_raw.to_f64() / 327.68
	std_dev = 0.25 + (input.std_raw.to_f64() / 65535.0) * 9.75
	mu = input.mean_raw.to_f64() / 8192.0
	sigma = 0.1 + (input.std_raw.to_f64() / 65535.0) * 1.4
	rate = 0.1 + (input.rate_raw.to_f64() / 65535.0) * 19.9
	shape_small = 0.25 + (input.shape_small_raw.to_f64() / 255.0) * 0.7
	shape_large = 1.0 + (input.shape_large_raw.to_f64() / 65535.0) * 19.0
	gamma_scale = 0.2 + (input.rate_raw.to_f64() / 65535.0) * 4.8
	alpha = 0.25 + (input.alpha_raw.to_f64() / 255.0) * 7.75
	beta_param = 0.25 + (input.beta_raw.to_f64() / 255.0) * 7.75
	tri_lo = mean - std_dev
	tri_hi = mean + 2.0 * std_dev
	tri_mode = mode_in_span(tri_lo, tri_hi, input.mode_frac_raw)

	# Pre-build scalar continuous generators.
	norm_gen = expect_ok(Random.normal({ mean, std_dev }), "normal")
	norm_between = expect_ok(
		Random.normal({ mean, std_dev, bounds: Between({ lo: mean - 1.5 * std_dev, hi: mean + 1.5 * std_dev }) }),
		"normal-between",
	)
	norm_above = expect_ok(
		Random.normal({ mean, std_dev, bounds: Above(mean + 0.5 * std_dev) }),
		"normal-above",
	)
	norm_below = expect_ok(
		Random.normal({ mean, std_dev, bounds: Below(mean - 0.5 * std_dev) }),
		"normal-below",
	)
	ln_gen = expect_ok(Random.log_normal({ mu, sigma }), "log_normal")
	ln_trunc = expect_ok(
		Random.log_normal({ mu: 0.0, sigma: 0.5, bounds: Between({ lo: 0.5, hi: 2.5 }) }),
		"log_normal-between",
	)
	exp_gen = expect_ok(Random.exponential({ rate: rate }), "exponential")
	tri_gen = expect_ok(Random.triangular({ lo: tri_lo, hi: tri_hi, mode: tri_mode }), "triangular")
	tri_t_lo = tri_lo + 0.2 * (tri_hi - tri_lo)
	tri_t_hi = tri_lo + 0.8 * (tri_hi - tri_lo)
	tri_trunc = expect_ok(
		Random.triangular({ lo: tri_lo, hi: tri_hi, mode: tri_mode, bounds: Between({ lo: tri_t_lo, hi: tri_t_hi }) }),
		"triangular-between",
	)
	pert_gen = expect_ok(
		Random.Advanced.Distributions.pert(Random.unit_open_f64, { lo: tri_lo, mode: tri_mode, hi: tri_hi, lambda: 4.0 }),
		"pert",
	)
	pert_trunc = expect_ok(
		Random.Advanced.Distributions.pert(
			Random.unit_open_f64,
			{ lo: tri_lo, mode: tri_mode, hi: tri_hi, lambda: 4.0, bounds: Between({ lo: tri_t_lo, hi: tri_t_hi }) },
		),
		"pert-between",
	)
	gamma_small_gen = expect_ok(Random.gamma({ shape: shape_small, scale: gamma_scale }), "gamma-small")
	gamma_large_gen = expect_ok(Random.gamma({ shape: shape_large, scale: gamma_scale }), "gamma-large")
	beta_gen = expect_ok(Random.beta({ alpha, beta: beta_param }), "beta")

	# Couple extreme shapes to force both Gamma draws into the same
	# magnitude regime. Ratios of huge draws should concentrate at the mean.
	for (a, b) in [(F64.from_bits(1), 1e-310), (1e-310, 1e-310), (1e308, 1e308), (1.2e308, 1e308)] {
		gen = expect_ok(Random.beta({ alpha: a, beta: b }), "beta-extreme")
		for value in Random.step(state, Random.list(gen, 4)).value {
			if !(value >= 0.0 and value <= 1.0) {
				crash "beta(${a.to_str()}, ${b.to_str()}) outside [0,1]"
			}
			if a >= 1e308 and abs_f64(value - 1.0 / (1.0 + b / a)) > 1e-12 {
				crash "beta with overflowing shape sum failed concentration at its mean"
			}
		}
	}

	# Check finiteness and strict bounds over multiple draws.
	var $s = state
	for _ in 0.U64..<8 {
		{ value: sn, state: $s } = Random.step($s, Random.standard_normal)
		if !sn.is_finite() {
			crash "standard_normal returned non-finite"
		}

		{ value: se, state: $s } = Random.step($s, Random.standard_exponential)
		if !se.is_finite() or se < 0.0 {
			crash "standard_exponential out of [0, +inf)"
		}

		{ value: nv, state: $s } = Random.step($s, norm_gen)
		if !nv.is_finite() {
			crash "normal returned non-finite"
		}

		{ value: nb, state: $s } = Random.step($s, norm_between)
		if !nb.is_finite() or nb < mean - 1.5 * std_dev or nb > mean + 1.5 * std_dev {
			crash "normal Between out of bounds"
		}

		{ value: na, state: $s } = Random.step($s, norm_above)
		if !na.is_finite() or na < mean + 0.5 * std_dev {
			crash "normal Above out of bounds"
		}

		{ value: nbl, state: $s } = Random.step($s, norm_below)
		if !nbl.is_finite() or nbl > mean - 0.5 * std_dev {
			crash "normal Below out of bounds"
		}

		{ value: lnv, state: $s } = Random.step($s, ln_gen)
		if !lnv.is_finite() or !(lnv > 0.0) {
			crash "log_normal not finite and > 0"
		}

		{ value: lnt, state: $s } = Random.step($s, ln_trunc)
		if !lnt.is_finite() or lnt < 0.5 or lnt > 2.5 {
			crash "log_normal Between out of bounds"
		}

		{ value: ev, state: $s } = Random.step($s, exp_gen)
		if !ev.is_finite() or ev < 0.0 {
			crash "exponential negative or non-finite"
		}

		{ value: tv, state: $s } = Random.step($s, tri_gen)
		if !tv.is_finite() or tv < tri_lo or tv > tri_hi {
			crash "triangular out of [lo, hi]"
		}

		{ value: tt, state: $s } = Random.step($s, tri_trunc)
		if !tt.is_finite() or tt < tri_t_lo or tt > tri_t_hi {
			crash "triangular Between out of bounds"
		}

		{ value: pv, state: $s } = Random.step($s, pert_gen)
		if !pv.is_finite() or pv < tri_lo or pv > tri_hi {
			crash "pert out of [lo, hi]"
		}

		{ value: pt, state: $s } = Random.step($s, pert_trunc)
		if !pt.is_finite() or pt < tri_t_lo or pt > tri_t_hi {
			crash "pert Between out of bounds"
		}

		{ value: gs, state: $s } = Random.step($s, gamma_small_gen)
		if !gs.is_finite() or gs < 0.0 {
			crash "gamma (shape < 1) out of [0, +inf)"
		}

		{ value: gl, state: $s } = Random.step($s, gamma_large_gen)
		if !gl.is_finite() or gl < 0.0 {
			crash "gamma (shape >= 1) out of [0, +inf)"
		}

		{ value: bv, state: $s } = Random.step($s, beta_gen)
		if !bv.is_finite() or bv < 0.0 or bv > 1.0 {
			crash "beta out of [0, 1]"
		}
	}

	# Quantiles: linear & log scale, linear & exponential tails, untruncated & truncated, zero-leak.
	Star.expect_no_leaks!(
		|| {
			lin_knots = [{ p: 0.1, value: -10.0 }, { p: 0.5, value: 0.0 }, { p: 0.9, value: 10.0 }]
			pos_knots = [{ p: 0.1, value: 1.0 }, { p: 0.5, value: 2.5 }, { p: 0.9, value: 5.0 }]

			q_lin_lin = expect_ok(
				Random.Advanced.Distributions.quantiles(Random.unit_open_f64, { knots: lin_knots, log_scale: False, tails: Linear }),
				"q-lin-lin",
			)
			q_lin_exp = expect_ok(
				Random.Advanced.Distributions.quantiles(Random.unit_open_f64, { knots: lin_knots, log_scale: False, tails: Exponential }),
				"q-lin-exp",
			)
			q_lin_trunc = expect_ok(
				Random.Advanced.Distributions.quantiles(
					Random.unit_open_f64,
					{ knots: lin_knots, log_scale: False, tails: Exponential, bounds: Between({ lo: -5.0, hi: 15.0 }) },
				),
				"q-lin-trunc",
			)
			q_log_lin = expect_ok(
				Random.Advanced.Distributions.quantiles(Random.unit_open_f64, { knots: pos_knots, log_scale: True, tails: Linear }),
				"q-log-lin",
			)
			q_log_exp = expect_ok(
				Random.Advanced.Distributions.quantiles(Random.unit_open_f64, { knots: pos_knots, log_scale: True, tails: Exponential }),
				"q-log-exp",
			)
			q_log_trunc = expect_ok(
				Random.Advanced.Distributions.quantiles(
					Random.unit_open_f64,
					{ knots: pos_knots, log_scale: True, tails: Exponential, bounds: Between({ lo: 1.5, hi: 6.0 }) },
				),
				"q-log-trunc",
			)

			var $qs = state
			var $acc = 0.0
			for _ in 0.U64..<8 {
				{ value: v1, state: $qs } = Random.step($qs, q_lin_lin)
				{ value: v2, state: $qs } = Random.step($qs, q_lin_exp)
				{ value: v3, state: $qs } = Random.step($qs, q_lin_trunc)
				{ value: v4, state: $qs } = Random.step($qs, q_log_lin)
				{ value: v5, state: $qs } = Random.step($qs, q_log_exp)
				{ value: v6, state: $qs } = Random.step($qs, q_log_trunc)

				if !v1.is_finite() or !v2.is_finite() {
					crash "quantiles linear scale returned non-finite"
				}
				if !v3.is_finite() or v3 < -5.0 or v3 > 15.0 {
					crash "quantiles truncated linear out of [-5, 15]"
				}
				if !v4.is_finite() or !(v4 > 0.0) or !v5.is_finite() or !(v5 > 0.0) {
					crash "quantiles log scale returned non-positive or non-finite"
				}
				if !v6.is_finite() or v6 < 1.5 or v6 > 6.0 {
					crash "quantiles truncated log out of [1.5, 6.0]"
				}
				$acc = $acc + v1 + v2 + v3 + v4 + v5 + v6
			}
			$acc
		},
	)

	# Pathwise monotonicity under common random numbers (same seed).
	norm_hi = expect_ok(Random.normal({ mean: mean + 1.0, std_dev }), "normal-hi")
	if !(Random.step(state, norm_hi).value > Random.step(state, norm_gen).value) {
		crash "normal violated pathwise monotonicity in mean"
	}

	ln_hi = expect_ok(Random.log_normal({ mu: mu + 0.5, sigma }), "log-normal-hi")
	if !(Random.step(state, ln_hi).value > Random.step(state, ln_gen).value) {
		crash "log_normal violated pathwise monotonicity in mu"
	}

	exp_slower = expect_ok(Random.exponential({ rate: rate * 0.5 }), "exp-slower")
	if !(Random.step(state, exp_slower).value > Random.step(state, exp_gen).value) {
		crash "exponential violated pathwise monotonicity in rate"
	}

	# Invalid parameter rejection checks.
	check_err(Random.normal({ std_dev: 0.0 }), |e| e == InvalidParams, "normal std_dev=0")
	check_err(Random.normal({ std_dev: -1.0 }), |e| e == InvalidParams, "normal std_dev<0")
	check_err(Random.normal({ bounds: Between({ lo: 2.0, hi: 2.0 }) }), |e| e == InvalidParams, "normal lo==hi")
	check_err(Random.normal({ bounds: Above(20.0) }), |e| e == TruncationMassTooSmall, "normal impossible tail")
	check_err(Random.log_normal({ sigma: 0.0 }), |e| e == InvalidParams, "log_normal sigma=0")
	check_err(Random.log_normal({ bounds: Below(0.0) }), |e| e == TruncationMassTooSmall, "log_normal <=0")
	check_err(Random.exponential({ rate: 0.0 }), |e| e == InvalidRate, "exponential rate=0")
	check_err(Random.exponential({ rate: -3.0 }), |e| e == InvalidRate, "exponential rate<0")
	check_err(Random.triangular({ lo: 5.0, hi: 5.0, mode: 5.0 }), |e| e == InvalidParams, "triangular lo==hi")
	check_err(Random.triangular({ lo: 0.0, hi: 1.0, mode: 2.0 }), |e| e == InvalidParams, "triangular mode>hi")
	check_err(Random.triangular({ lo: 0.0, hi: 1.0, mode: 0.5, bounds: Above(2.0) }), |e| e == TruncationMassTooSmall, "triangular empty bounds")
	check_err(Random.Advanced.Distributions.pert(Random.unit_open_f64, { lo: 1.0, mode: 2.0, hi: 3.0, lambda: 0.0 }), |e| e == InvalidParams, "pert lambda=0")
	check_err(Random.Advanced.Distributions.pert(Random.unit_open_f64, { lo: 3.0, mode: 2.0, hi: 1.0 }), |e| e == InvalidParams, "pert lo>hi")
	check_err(Random.Advanced.Distributions.pert(Random.unit_open_f64, { lo: 0.0, mode: 0.5, hi: 1.0, bounds: Above(2.0) }), |e| e == TruncationMassTooSmall, "pert empty bounds")
	check_err(Random.gamma({ shape: 0.0 }), |e| e == InvalidParams, "gamma shape=0")
	check_err(Random.gamma({ shape: 2.0, scale: -1.0 }), |e| e == InvalidParams, "gamma scale<0")
	check_err(Random.beta({ alpha: 0.0, beta: 1.0 }), |e| e == InvalidParams, "beta alpha=0")
	check_err(Random.beta({ alpha: 1.0, beta: -1.0 }), |e| e == InvalidParams, "beta beta<0")
	check_err(Random.Advanced.Distributions.quantiles(Random.unit_open_f64, { knots: [{ p: 0.5, value: 1.0 }] }), |e| e == InvalidKnots, "quantiles 1 knot")
	check_err(
		Random.Advanced.Distributions.quantiles(Random.unit_open_f64, { knots: [{ p: 0.5, value: 1.0 }, { p: 0.5, value: 2.0 }] }),
		|e| e == InvalidKnots,
		"quantiles duplicate p",
	)
	check_err(
		Random.Advanced.Distributions.quantiles(Random.unit_open_f64, { knots: [{ p: 0.1, value: 1.0 }, { p: 0.9, value: 100.0 }], log_scale: True, tails: Exponential }),
		|e| e == InfiniteTailVariance,
		"quantiles infinite Pareto tail variance",
	)

	# Zero heap allocations per draw for pre-built scalar continuous generators.
	_ = Star.expect_allocs_at_most!(
		0,
		|| {
			g1 = Random.step(state, Random.standard_normal)
			g2 = Random.next(g1, Random.standard_exponential)
			g3 = Random.next(g2, norm_gen)
			g4 = Random.next(g3, norm_between)
			g5 = Random.next(g4, ln_gen)
			g6 = Random.next(g5, exp_gen)
			g7 = Random.next(g6, tri_gen)
			g8 = Random.next(g7, pert_gen)
			g9 = Random.next(g8, gamma_small_gen)
			g10 = Random.next(g9, gamma_large_gen)
			g11 = Random.next(g10, beta_gen)
			g11.value
		},
	)

	Fuzz.keep
}

continuous_distributions_target : Target
continuous_distributions_target = Fuzz.target_with!({
	name: "continuous-distributions",
	examples: [
		Fuzz.example({
			name: "xoshiro-baseline",
			revision: "1",
			make: || {
				seed: 42,
				mean_raw: 0,
				std_raw: 6553,
				rate_raw: 3276,
				shape_small_raw: 128,
				shape_large_raw: 6553,
				alpha_raw: 64,
				beta_raw: 160,
				mode_frac_raw: 128,
				algo_idx: 0,
			},
		}),
		Fuzz.example({
			name: "philox-extremes",
			revision: "1",
			make: || {
				seed: U64.highest,
				mean_raw: I16.lowest,
				std_raw: U16.highest,
				rate_raw: 0,
				shape_small_raw: 0,
				shape_large_raw: 0,
				alpha_raw: 0,
				beta_raw: 255,
				mode_frac_raw: 0,
				algo_idx: 2,
			},
		}),
	],
	generator: continuous_input_gen,
	test!: check_continuous!,
	show: Str.inspect,
})

# 3. Discrete distributions: bounds, NegBin==Poisson parity, allocs, leaks -----

DiscreteInput : {
	seed : U64,
	prob_raw : U16,
	lambda_raw : U16,
	disp_raw : U16,
	trials : U8,
	algo_idx : U8,
}

discrete_input_gen : Fuzz.Generator(DiscreteInput)
discrete_input_gen = {
	seed: Fuzz.u64,
	prob_raw: Fuzz.u16,
	lambda_raw: Fuzz.u16,
	disp_raw: Fuzz.u16,
	trials: Fuzz.u8_in(1, 60),
	algo_idx: Fuzz.u8_in(0, 2),
}.Fuzz

check_discrete! : DiscreteInput => Fuzz.Outcome
check_discrete! = |input| {
	algorithm = pick_algorithm(input.algo_idx)
	state = Random.init({ seed: input.seed, algorithm })

	p = 0.05 + (input.prob_raw.to_f64() / 65535.0) * 0.9
	lambda = 0.25 + (input.lambda_raw.to_f64() / 65535.0) * 24.75
	dispersion = 0.05 + (input.disp_raw.to_f64() / 65535.0) * 2.95
	trials = input.trials.to_u64()

	# Build tables inside expect_no_leaks!, check all invariants, and verify zero-alloc draws.
	Star.expect_no_leaks!(
		|| {
			bern_gen = expect_ok(Random.bernoulli(p), "bernoulli")
			bern_zero = expect_ok(Random.bernoulli(0.0), "bernoulli-0")
			bern_one = expect_ok(Random.bernoulli(1.0), "bernoulli-1")
			geom_gen = expect_ok(Random.geometric(p), "geometric")
			geom_one = expect_ok(Random.geometric(1.0), "geometric-1")

			pois_zero = expect_ok(Random.poisson({ lambda: 0.0 }), "poisson-0")
			pois_mod = expect_ok(Random.poisson({ lambda: lambda }), "poisson-mod")
			pois_big = expect_ok(Random.poisson({ lambda: 1000.0 }), "poisson-1000")
			pois_trunc = expect_ok(Random.poisson({ lambda, min: 1, max: 15 }), "poisson-trunc")

			nb_zero_disp = expect_ok(Random.Advanced.Distributions.neg_bin(Random.unit_open_f64, { mean: lambda, dispersion: 0.0 }), "neg_bin-disp-0")
			nb_pos = expect_ok(Random.Advanced.Distributions.neg_bin(Random.unit_open_f64, { mean: lambda, dispersion }), "neg_bin-pos")
			nb_trunc = expect_ok(Random.Advanced.Distributions.neg_bin(Random.unit_open_f64, { mean: lambda, dispersion, min: 2, max: 20 }), "neg_bin-trunc")

			bin_zero_t = expect_ok(Random.binomial({ trials: 0, probability: p }), "binomial-t0")
			bin_p0 = expect_ok(Random.binomial({ trials, probability: 0.0 }), "binomial-p0")
			bin_p1 = expect_ok(Random.binomial({ trials, probability: 1.0 }), "binomial-p1")
			bin_gen = expect_ok(Random.binomial({ trials, probability: p }), "binomial")
			bin_max = if (trials > 1) trials - 1 else trials
			bin_min = if (bin_max > 0) 1.U64 else 0.U64
			bin_trunc = expect_ok(Random.binomial({ trials, probability: p, min: bin_min, max: bin_max }), "binomial-trunc")

			mix_gen = expect_ok(
				Random.weighted(
					{ weight: 0.0, generator: Random.static(0.U64) },
					[
						{ weight: 1.5, generator: Random.static(1.U64) },
						{ weight: 0.0, generator: Random.static(99.U64) },
						{ weight: 3.5, generator: Random.static(2.U64) },
					],
				),
				"weighted",
			)
			mix_try_gen = expect_ok(
				Random.weighted_try([
					{ weight: 0.0, generator: Random.static(0.U64) },
					{ weight: 1.5, generator: Random.static(1.U64) },
					{ weight: 0.0, generator: Random.static(99.U64) },
					{ weight: 3.5, generator: Random.static(2.U64) },
				]),
				"weighted_try",
			)

			# Exact NegBin(m, 0) == Poisson(m) parity across 12 draws (values and states).
			if Random.step(state, Random.list(nb_zero_disp, 12)) != Random.step(state, Random.list(pois_mod, 12)) {
				crash "neg_bin(mean, dispersion: 0.0) disagreed with poisson(mean)"
			}

			# weighted_try agrees with weighted bit-for-bit.
			if Random.step(state, Random.list(mix_try_gen, 12)) != Random.step(state, Random.list(mix_gen, 12)) {
				crash "weighted_try disagreed with weighted"
			}

			var $s = state
			var $acc = 0.U64
			for _ in 0.U64..<12 {
				if Random.step($s, bern_zero).value != False {
					crash "bernoulli(0.0) returned True"
				}
				if Random.step($s, bern_one).value != True {
					crash "bernoulli(1.0) returned False"
				}
				if Random.step($s, geom_one).value != 0 {
					crash "geometric(1.0) returned non-zero"
				}
				if Random.step($s, pois_zero).value != 0 {
					crash "poisson(0.0) returned non-zero"
				}
				if Random.step($s, bin_zero_t).value != 0 {
					crash "binomial(0, p) returned non-zero"
				}
				if Random.step($s, bin_p0).value != 0 {
					crash "binomial(n, 0.0) returned non-zero"
				}
				if Random.step($s, bin_p1).value != trials {
					crash "binomial(n, 1.0) did not return trials"
				}

				{ value: bv, state: $s } = Random.step($s, bern_gen)
				{ value: gv, state: $s } = Random.step($s, geom_gen)
				{ value: pb, state: $s } = Random.step($s, pois_big)
				{ value: pt, state: $s } = Random.step($s, pois_trunc)
				{ value: nbp, state: $s } = Random.step($s, nb_pos)
				{ value: nbt, state: $s } = Random.step($s, nb_trunc)
				{ value: binv, state: $s } = Random.step($s, bin_gen)
				{ value: bint, state: $s } = Random.step($s, bin_trunc)
				{ value: mv, state: $s } = Random.step($s, mix_gen)

				if pb < 700 or pb > 1300 {
					crash "poisson(1000.0) draw wildly out of range (possible underflow): ${pb.to_str()}"
				}
				if pt < 1 or pt > 15 {
					crash "truncated poisson out of [1, 15]"
				}
				if nbt < 2 or nbt > 20 {
					crash "truncated neg_bin out of [2, 20]"
				}
				if binv > trials {
					crash "binomial exceeded trials"
				}
				if bint < bin_min or bint > bin_max {
					crash "truncated binomial out of [min, max]"
				}
				if mv != 1 and mv != 2 {
					crash "weighted selected a zero-weight generator"
				}

				$acc = $acc.plus_wrap(gv).plus_wrap(pb).plus_wrap(pt).plus_wrap(nbp).plus_wrap(nbt).plus_wrap(binv).plus_wrap(bint).plus_wrap(mv).plus_wrap(if (bv) 1 else 0)
			}

			$acc
		},
	)

	# Verify zero heap allocations per draw on pre-built discrete tables and mixtures.
	bern_pre = expect_ok(Random.bernoulli(p), "bernoulli-pre")
	geom_pre = expect_ok(Random.geometric(p), "geometric-pre")
	pois_pre = expect_ok(Random.poisson({ lambda: lambda }), "poisson-pre")
	nb_pre = expect_ok(Random.Advanced.Distributions.neg_bin(Random.unit_open_f64, { mean: lambda, dispersion }), "neg_bin-pre")
	bin_pre = expect_ok(Random.binomial({ trials, probability: p }), "binomial-pre")
	mix_pre = expect_ok(
		Random.weighted(
			{ weight: 1.5, generator: Random.static(1.U64) },
			[{ weight: 3.5, generator: Random.static(2.U64) }],
		),
		"weighted-pre",
	)
	_ = Star.expect_allocs_at_most!(
		0,
		|| {
			d1 = Random.step(state, bern_pre)
			d2 = Random.next(d1, geom_pre)
			d3 = Random.next(d2, pois_pre)
			d4 = Random.next(d3, nb_pre)
			d5 = Random.next(d4, bin_pre)
			d6 = Random.next(d5, mix_pre)
			d6.value
		},
	)

	# Error rejection checks for discrete distributions and weighted mixtures.
	check_err(Random.bernoulli(-0.1), |e| e == InvalidProbability, "bernoulli p<0")
	check_err(Random.bernoulli(1.1), |e| e == InvalidProbability, "bernoulli p>1")
	check_err(Random.bernoulli(F64.nan), |e| e == InvalidProbability, "bernoulli NaN")
	# Bernoulli accepts zero. Geometric excludes it. Check both sides of
	# the domain with magnitudes that cover subnormals through O(1).
	epsilon = F64.from_bits(1 + (input.prob_raw.to_u64() % 1023).shl_wrap(52))
	_ = expect_ok(Random.geometric(epsilon), "geometric positive")
	check_err(Random.geometric(0.0 - epsilon), |e| e == InvalidProbability, "geometric negative")
	check_err(Random.bernoulli(0.0 - epsilon), |e| e == InvalidProbability, "bernoulli negative")
	check_err(Random.geometric(0.0), |e| e == InvalidProbability, "geometric p=0")
	check_err(Random.geometric(F64.infinity), |e| e == InvalidProbability, "geometric infinity")
	check_err(Random.poisson({ lambda: 18446744073709551616.0 }), |e| e == SupportTooWide, "poisson exceeds U64")
	check_err(Random.geometric(1.5), |e| e == InvalidProbability, "geometric p>1")
	check_err(Random.poisson({ lambda: -1.0 }), |e| e == InvalidParams, "poisson lambda<0")
	check_err(Random.poisson({ lambda: 3.0, min: 5, max: 4 }), |e| e == EmptySupport, "poisson min>max")
	check_err(Random.poisson({ lambda: 0.0, min: 1 }), |e| e == EmptySupport, "poisson lambda=0 min=1")
	check_err(Random.Advanced.Distributions.neg_bin(Random.unit_open_f64, { mean: 0.0 }), |e| e == InvalidParams, "neg_bin mean=0")
	check_err(Random.Advanced.Distributions.neg_bin(Random.unit_open_f64, { mean: 5.0, dispersion: -0.1 }), |e| e == InvalidParams, "neg_bin dispersion<0")
	check_err(Random.Advanced.Distributions.neg_bin(Random.unit_open_f64, { mean: 5.0, min: 6, max: 2 }), |e| e == EmptySupport, "neg_bin min>max")
	check_err(Random.binomial({ trials: 10, probability: -0.1 }), |e| e == InvalidParams, "binomial p<0")
	check_err(Random.binomial({ trials: 10, probability: 1.5 }), |e| e == InvalidParams, "binomial p>1")
	check_err(Random.binomial({ trials: 10, probability: 0.5, min: 11 }), |e| e == EmptySupport, "binomial min>trials")
	check_err(Random.binomial({ trials: 10, probability: 1.0, max: 9 }), |e| e == EmptySupport, "binomial p=1 max<trials")

	empty_weighted : Try(Random.Generator(U64), [ListWasEmpty, InvalidWeights])
	empty_weighted = Random.weighted_try([])
	check_err(empty_weighted, |e| e == ListWasEmpty, "weighted_try empty")
	check_err(
		Random.weighted({ weight: 0.0, generator: Random.static(1.U64) }, [{ weight: 0.0, generator: Random.static(2.U64) }]),
		|e| e == InvalidWeights,
		"weighted all-zero",
	)
	check_err(
		Random.weighted({ weight: -1.0, generator: Random.static(1.U64) }, [{ weight: 2.0, generator: Random.static(2.U64) }]),
		|e| e == InvalidWeights,
		"weighted negative",
	)
	check_err(
		Random.weighted({ weight: F64.nan, generator: Random.static(1.U64) }, [{ weight: 2.0, generator: Random.static(2.U64) }]),
		|e| e == InvalidWeights,
		"weighted NaN",
	)

	Fuzz.keep
}

discrete_distributions_target : Target
discrete_distributions_target = Fuzz.target_with!({
	name: "discrete-distributions",
	examples: [
		Fuzz.example({ name: "xoshiro-typical", revision: "1", make: || { seed: 42, prob_raw: 22000, lambda_raw: 12000, disp_raw: 10000, trials: 20, algo_idx: 0 } }),
		Fuzz.example({ name: "pcg-edge", revision: "1", make: || { seed: 0, prob_raw: 0, lambda_raw: 0, disp_raw: 0, trials: 1, algo_idx: 1 } }),
		Fuzz.example({ name: "philox-high", revision: "1", make: || { seed: U64.highest, prob_raw: U16.highest, lambda_raw: U16.highest, disp_raw: U16.highest, trials: 60, algo_idx: 2 } }),
	],
	generator: discrete_input_gen,
	test!: check_discrete!,
	show: Str.inspect,
})

# 4. Front-door parity & CLT sample-mean oracle --------------------------------

MomentsInput : {
	seed : U64,
	algo_idx : U8,
}

moments_input_gen : Fuzz.Generator(MomentsInput)
moments_input_gen = {
	seed: Fuzz.u64,
	algo_idx: Fuzz.u8_in(0, 2),
}.Fuzz

sample_mean_f64 : Random.State, Random.Generator(F64), U64 -> F64
sample_mean_f64 = |initial, gen, n| {
	var $state = initial
	var $sum = 0.0
	for _ in 0.U64..<n {
		{ value, state: $state } = Random.step($state, gen)
		$sum = $sum + value
	}
	$sum / n.to_f64()
}

sample_mean_u64 : Random.State, Random.Generator(U64), U64 -> F64
sample_mean_u64 = |initial, gen, n| {
	var $state = initial
	var $sum = 0.0
	for _ in 0.U64..<n {
		{ value, state: $state } = Random.step($state, gen)
		$sum = $sum + value.to_f64()
	}
	$sum / n.to_f64()
}

check_moments_and_parity : MomentsInput -> Fuzz.Outcome
check_moments_and_parity = |input| {
	# Bit-for-bit front-door parity across Xoshiro, Pcg, and Philox on
	# standard_normal, poisson, triangular, and weighted.
	r_pois = expect_ok(Random.poisson({ lambda: 6.5 }), "r-pois")
	r_tri = expect_ok(Random.triangular({ lo: 0.0, hi: 10.0, mode: 2.0 }), "r-tri")
	r_mix = expect_ok(
		Random.weighted(
			{ weight: 1.0, generator: Random.static(10.U64) },
			[{ weight: 3.0, generator: Random.static(20.U64) }],
		),
		"r-mix",
	)

	# Xoshiro parity
	rx = Random.init({ seed: input.seed, algorithm: Xoshiro })
	ax = Random.Advanced.Xoshiro.seed(input.seed)
	ax_sn = Random.Advanced.Distributions.standard_normal(Random.Advanced.Xoshiro.unit_open_f64)
	ax_pois = expect_ok(Random.Advanced.Distributions.poisson(Random.Advanced.Xoshiro.unit_open_f64, { lambda: 6.5 }), "ax-pois")
	ax_tri = expect_ok(Random.Advanced.Distributions.triangular(Random.Advanced.Xoshiro.unit_open_f64, { lo: 0.0, hi: 10.0, mode: 2.0 }), "ax-tri")
	ax_mix = expect_ok(
		Random.Advanced.Distributions.weighted(
			Random.Advanced.Xoshiro.unit_open_f64,
			{ weight: 1.0, generator: Random.Advanced.Xoshiro.static(10.U64) },
			[{ weight: 3.0, generator: Random.Advanced.Xoshiro.static(20.U64) }],
		),
		"ax-mix",
	)
	if F64.to_bits(Random.step(rx, Random.standard_normal).value) != F64.to_bits(Random.Advanced.Xoshiro.step(ax, ax_sn).value) {
		crash "Random Xoshiro standard_normal disagreed with Random.Advanced.Distributions + Random.Advanced.Xoshiro"
	}
	if Random.step(rx, r_pois).value != Random.Advanced.Xoshiro.step(ax, ax_pois).value {
		crash "Random Xoshiro poisson disagreed with Random.Advanced.Distributions + Random.Advanced.Xoshiro"
	}
	if F64.to_bits(Random.step(rx, r_tri).value) != F64.to_bits(Random.Advanced.Xoshiro.step(ax, ax_tri).value) {
		crash "Random Xoshiro triangular disagreed with Random.Advanced.Distributions + Random.Advanced.Xoshiro"
	}
	if Random.step(rx, r_mix).value != Random.Advanced.Xoshiro.step(ax, ax_mix).value {
		crash "Random Xoshiro weighted disagreed with Random.Advanced.Distributions + Random.Advanced.Xoshiro"
	}

	# Pcg parity
	rp = Random.init({ seed: input.seed, algorithm: Pcg })
	ap = Random.Advanced.Pcg.seed(input.seed.to_u32_wrap())
	ap_sn = Random.Advanced.Distributions.standard_normal(Random.Advanced.Pcg.unit_open_f64)
	ap_pois = expect_ok(Random.Advanced.Distributions.poisson(Random.Advanced.Pcg.unit_open_f64, { lambda: 6.5 }), "ap-pois")
	ap_tri = expect_ok(Random.Advanced.Distributions.triangular(Random.Advanced.Pcg.unit_open_f64, { lo: 0.0, hi: 10.0, mode: 2.0 }), "ap-tri")
	ap_mix = expect_ok(
		Random.Advanced.Distributions.weighted(
			Random.Advanced.Pcg.unit_open_f64,
			{ weight: 1.0, generator: Random.Advanced.Pcg.static(10.U64) },
			[{ weight: 3.0, generator: Random.Advanced.Pcg.static(20.U64) }],
		),
		"ap-mix",
	)
	if F64.to_bits(Random.step(rp, Random.standard_normal).value) != F64.to_bits(Random.Advanced.Pcg.step(ap, ap_sn).value) {
		crash "Random Pcg standard_normal disagreed with Random.Advanced.Distributions + Random.Advanced.Pcg"
	}
	if Random.step(rp, r_pois).value != Random.Advanced.Pcg.step(ap, ap_pois).value {
		crash "Random Pcg poisson disagreed with Random.Advanced.Distributions + Random.Advanced.Pcg"
	}
	if F64.to_bits(Random.step(rp, r_tri).value) != F64.to_bits(Random.Advanced.Pcg.step(ap, ap_tri).value) {
		crash "Random Pcg triangular disagreed with Random.Advanced.Distributions + Random.Advanced.Pcg"
	}
	if Random.step(rp, r_mix).value != Random.Advanced.Pcg.step(ap, ap_mix).value {
		crash "Random Pcg weighted disagreed with Random.Advanced.Distributions + Random.Advanced.Pcg"
	}

	# Philox parity
	rph = Random.init({ seed: input.seed, algorithm: Philox })
	aph = Random.Advanced.Philox.seed(input.seed)
	aph_sn = Random.Advanced.Distributions.standard_normal(Random.Advanced.Philox.unit_open_f64)
	aph_pois = expect_ok(Random.Advanced.Distributions.poisson(Random.Advanced.Philox.unit_open_f64, { lambda: 6.5 }), "aph-pois")
	aph_tri = expect_ok(Random.Advanced.Distributions.triangular(Random.Advanced.Philox.unit_open_f64, { lo: 0.0, hi: 10.0, mode: 2.0 }), "aph-tri")
	aph_mix = expect_ok(
		Random.Advanced.Distributions.weighted(
			Random.Advanced.Philox.unit_open_f64,
			{ weight: 1.0, generator: Random.Advanced.Philox.static(10.U64) },
			[{ weight: 3.0, generator: Random.Advanced.Philox.static(20.U64) }],
		),
		"aph-mix",
	)
	if F64.to_bits(Random.step(rph, Random.standard_normal).value) != F64.to_bits(Random.Advanced.Philox.step(aph, aph_sn).value) {
		crash "Random Philox standard_normal disagreed with Random.Advanced.Distributions + Random.Advanced.Philox"
	}
	if Random.step(rph, r_pois).value != Random.Advanced.Philox.step(aph, aph_pois).value {
		crash "Random Philox poisson disagreed with Random.Advanced.Distributions + Random.Advanced.Philox"
	}
	if F64.to_bits(Random.step(rph, r_tri).value) != F64.to_bits(Random.Advanced.Philox.step(aph, aph_tri).value) {
		crash "Random Philox triangular disagreed with Random.Advanced.Distributions + Random.Advanced.Philox"
	}
	if Random.step(rph, r_mix).value != Random.Advanced.Philox.step(aph, aph_mix).value {
		crash "Random Philox weighted disagreed with Random.Advanced.Distributions + Random.Advanced.Philox"
	}

	# CLT sample-mean checks (N = 4000, tolerance = 6 standard errors).
	n = 4000.U64
	algorithm = pick_algorithm(input.algo_idx)
	base_state = Random.init({ seed: input.seed, algorithm })

	# Normal(10, 2): mean = 10.0, 6 * SE = 6 * 2 / sqrt(4000) = 0.18974
	m_norm = sample_mean_f64(base_state, expect_ok(Random.normal({ mean: 10.0, std_dev: 2.0 }), "clt-norm"), n)
	if abs_f64(m_norm - 10.0) > 0.18974 {
		crash "Normal(10, 2) sample mean outside 6 SE: ${m_norm.to_str()}"
	}

	# Exp(2): mean = 0.5, 6 * SE = 6 * 0.5 / sqrt(4000) = 0.04743
	m_exp = sample_mean_f64(base_state.next_stream(), expect_ok(Random.exponential({ rate: 2.0 }), "clt-exp"), n)
	if abs_f64(m_exp - 0.5) > 0.04743 {
		crash "Exp(2) sample mean outside 6 SE: ${m_exp.to_str()}"
	}

	# Poisson(7): mean = 7.0, 6 * SE = 6 * sqrt(7 / 4000) = 0.25100
	m_pois = sample_mean_u64(base_state, expect_ok(Random.poisson({ lambda: 7.0 }), "clt-pois"), n)
	if abs_f64(m_pois - 7.0) > 0.25100 {
		crash "Poisson(7) sample mean outside 6 SE: ${m_pois.to_str()}"
	}

	# Zero-truncated Poisson(2): mean = 2 / (1 - e^-2) = 2.3130352855, 6 * SE = 0.11959
	m_ztp = sample_mean_u64(base_state.next_stream(), expect_ok(Random.poisson({ lambda: 2.0, min: 1 }), "clt-ztp"), n)
	if abs_f64(m_ztp - 2.3130352855) > 0.11959 {
		crash "Zero-truncated Poisson(2) sample mean outside 6 SE: ${m_ztp.to_str()}"
	}

	# Binomial(20, 0.35): mean = 7.0, 6 * SE = 6 * sqrt(4.55 / 4000) = 0.20236
	m_bin = sample_mean_u64(base_state, expect_ok(Random.binomial({ trials: 20, probability: 0.35 }), "clt-bin"), n)
	if abs_f64(m_bin - 7.0) > 0.20236 {
		crash "Binomial(20, 0.35) sample mean outside 6 SE: ${m_bin.to_str()}"
	}

	# Triangular(0, 10, 2): mean = 4.0, 6 * SE = 6 * sqrt((14/3) / 4000) = 0.20494
	m_tri = sample_mean_f64(base_state.next_stream(), r_tri, n)
	if abs_f64(m_tri - 4.0) > 0.20494 {
		crash "Triangular(0, 10, 2) sample mean outside 6 SE: ${m_tri.to_str()}"
	}

	# Beta(2, 5): mean = 2/7 = 0.2857142857, 6 * SE = 6 * sqrt((10/392) / 4000) = 0.015152
	m_beta = sample_mean_f64(base_state, expect_ok(Random.beta({ alpha: 2.0, beta: 5.0 }), "clt-beta"), n)
	if abs_f64(m_beta - (2.0 / 7.0)) > 0.015152 {
		crash "Beta(2, 5) sample mean outside 6 SE: ${m_beta.to_str()}"
	}

	Fuzz.keep
}

distribution_moments_and_parity_target : Target
distribution_moments_and_parity_target = Fuzz.target_with({
	name: "distribution-moments-and-parity",
	examples: [
		Fuzz.example({ name: "xoshiro-seed-42", revision: "1", make: || { seed: 42, algo_idx: 0 } }),
		Fuzz.example({ name: "pcg-seed-42", revision: "1", make: || { seed: 42, algo_idx: 1 } }),
		Fuzz.example({ name: "philox-seed-42", revision: "1", make: || { seed: 42, algo_idx: 2 } }),
	],
	generator: moments_input_gen,
	test: check_moments_and_parity,
	show: Str.inspect,
})

# 5. Continuous CDF / inverse-CDF inversion, monotonicity, bounds & symmetry --

InversionInput : {
	u1_bits : U64,
	u2_bits : U64,
	mean_raw : I16,
	std_raw : U16,
	mu_raw : I16,
	sigma_raw : U16,
	rate_raw : U16,
	mode_frac_raw : U8,
	pert_lambda_raw : U8,
}

inversion_input_gen : Fuzz.Generator(InversionInput)
inversion_input_gen = {
	u1_bits: Fuzz.u64,
	u2_bits: Fuzz.u64,
	mean_raw: Fuzz.i16,
	std_raw: Fuzz.u16,
	mu_raw: Fuzz.i16,
	sigma_raw: Fuzz.u16,
	rate_raw: Fuzz.u16,
	mode_frac_raw: Fuzz.u8,
	pert_lambda_raw: Fuzz.u8,
}.Fuzz

check_cdf_quantile_pair : (F64 -> F64), (F64 -> F64), F64, F64, Bool, F64, F64, Str -> {}
check_cdf_quantile_pair = |q, cdf, lo_bound, hi_bound, strictly_positive, u_lo, u_hi, label| {
	probes = [u_lo, u_hi, u_min_open, u_max_open, 1e-6, 0.5, 0.9, 0.99, 0.99999]

	for u in probes {
		x = q(u)
		if !x.is_finite() {
			crash "${label}: quantile returned non-finite at u=${u.to_str()}"
		}
		if x < lo_bound or x > hi_bound {
			crash "${label}: quantile ${x.to_str()} out of [${lo_bound.to_str()}, ${hi_bound.to_str()}] at u=${u.to_str()}"
		}
		if strictly_positive and !(x > 0.0) {
			crash "${label}: quantile ${x.to_str()} not strictly positive at u=${u.to_str()}"
		}
		p = cdf(x)
		if !p.is_finite() or p < 0.0 or p > 1.0 {
			crash "${label}: cdf returned out-of-range ${p.to_str()} at x=${x.to_str()}"
		}
		# The CDF can round to a support endpoint. In that case the CDF
		# across a few ULPs of x must still bracket the target. Separate
		# closed-form and survival tests below avoid the CDF rounding floor.
		tail = if (u <= 0.5) u else 1.0 - u
		tol = 1e-9 * tail + 64.0 * two_pow_neg_52
		if abs_f64(p - u) > tol {
			dx = 8.0 * two_pow_neg_52 * abs_f64(x)
			if !(cdf(x - dx) <= u + tol and cdf(x + dx) >= u - tol) {
				crash "${label}: CDF does not bracket u=${u.to_str()}, x=${x.to_str()}, cdf=${p.to_str()}"
			}
		}
	}

	# Monotonicity on fuzzed ordered pair u_lo <= u_hi and across sorted midpoints.
	if q(u_lo) > q(u_hi) {
		crash "${label}: quantile violated monotonicity on fuzzed pair (${u_lo.to_str()}, ${u_hi.to_str()})"
	}
	if cdf(q(u_lo)) > cdf(q(u_hi)) {
		crash "${label}: cdf violated monotonicity on fuzzed pair"
	}

	sorted_extremes = [u_min_open, 1e-6, 0.5, 0.9, 0.99, 0.99995, 0.99999, u_max_open]
	var $prev_x = -(F64.infinity)
	for u in sorted_extremes {
		x = q(u)
		if x <= $prev_x {
			crash "${label}: quantile violated monotonicity across extremes at u=${u.to_str()}"
		}
		$prev_x = x
	}
}

# By conditioning on increasingly small masses, force *rescaled* tail
# probabilities well below the smallest raw uniform. Reflection computes
# the small tail directly and preserves its relative accuracy.
check_normal_tails : F64 -> {}
check_normal_tails = |cut| {
	mass = Random.Advanced.Math.norm_cdf(0.0 - cut)
	above = expect_ok(Random.Advanced.Distributions.normal_quantile({ bounds: Above(cut) }), "tail-above")
	below = expect_ok(Random.Advanced.Distributions.normal_quantile({ bounds: Below(0.0 - cut) }), "tail-below")
	log_q = expect_ok(Random.Advanced.Distributions.log_normal_quantile({ bounds: Above(Random.Advanced.Math.exp(cut)) }), "tail-log")
	gen = expect_ok(Random.Advanced.Distributions.normal(|s| { value: s, state: s }, { bounds: Above(cut) }), "tail-sampler")
	for u in [0.5, 0.99995, 0.99999, u_max_open] {
		tail = 1.0 - u
		log_x = expect_ok(Random.Advanced.Math.ln(log_q(u)), "ln-log-quantile")
		for x in [above(u), gen(u).value, 0.0 - below(tail), log_x] {
			ratio = Random.Advanced.Math.norm_cdf(0.0 - x) / mass
			if !(abs_f64(ratio - tail) <= 1e-10 * tail) {
				crash "normal conditional survival mismatch at cut=${cut.to_str()}, u=${u.to_str()}"
			}
		}
	}
}

# At the upper endpoint mode, the PERT CDF is x^(lambda+1).
# Integer powers give an oracle independent of inc_beta and its inverse.
check_pert_power : U64 -> {}
check_pert_power = |lambda| {
	q = expect_ok(Random.Advanced.Distributions.pert_quantile({ lo: 0.0, mode: 1.0, hi: 1.0, lambda: lambda.to_f64() }), "pert-power")
	for u in [u_min_open, 1e-12, 1e-6, 0.5] {
		x = q(u)
		var $p = x
		for _ in 0.U64..<lambda {
			$p = $p * x
		}
		if !(abs_f64($p - u) <= 1e-9 * u) {
			crash "PERT closed form failed at lambda=${lambda.to_str()}, u=${u.to_str()}"
		}
	}
	# At the left mode, even a probability above the median can produce
	# a tiny quantile. Check -log(S(x)) without forming 1-x.
	shape = F64.from_bits((1023 + lambda % 61).shl_wrap(52))
	left = expect_ok(Random.Advanced.Distributions.pert_quantile({ lo: 0.0, mode: 0.0, hi: 1.0, lambda: shape }), "pert-left")
	var $prev = 0.0
	for u in [u_min_open, 0.5, 0.51, 0.75, 0.99] {
		x = left(u)
		target = expect_ok(Random.Advanced.Math.log1p(0.0 - u), "log survival")
		log_s = (shape + 1.0) * expect_ok(Random.Advanced.Math.log1p(0.0 - x), "PERT log survival")
		if !(x >= $prev and abs_f64(log_s - target) <= 2e-12 * abs_f64(target)) {
			crash "PERT endpoint inverse failed at lambda=${shape.to_str()}, u=${u.to_str()}"
		}
		$prev = x
	}
}

expect {
	check_pert_power(60)
	True
}

# Direct inversion accepts a finer probability grid than Random.unit_open_f64.
expect {
	q = Random.Advanced.Distributions.normal_quantile({})?
	e = Random.Advanced.Distributions.exponential_quantile({ rate: 2.0 })?
	[1e-30, 1e-100, 1e-300].all(
		|u| {
			back = Random.Advanced.Math.norm_cdf(q(u))
			abs_f64(back / u - 1.0) < 1e-11 and abs_f64(2.0 * e(u) / u - 1.0) < 1e-14
		},
	)
}

## With every uniform fixed at 1/2, each accepted normal proposal is zero.
## The first ratio uses Gamma draws 2 - 1/3 and (1 + 1/52 - 1/3) * 2^-52.
## The second uses 2^53 and ln(2). Both ratios are between half and one
## binary64 step below one. Changing the boost to 2^-53 rounds back to one.
expect {
	half = |s| { value: 0.5, state: s }
	log_space = Random.Advanced.Distributions.beta(half, { alpha: 2.0, beta: 1.0 / 52.0 })?
	direct = Random.Advanced.Distributions.beta(half, { alpha: 9007199254740992.0, beta: 1.0 })?
	endpoint = Random.Advanced.Distributions.beta(half, { alpha: 2.0, beta: 1.0 / 53.0 })?
	log_space({}).value == u_max_open and direct({}).value == u_max_open and endpoint({}).value == 1.0
}

# Intermediate overflow and underflow must not destroy representable answers.
expect {
	fixed = |u| { value: u, state: u }
	cdf = Random.Advanced.Distributions.normal_cdf({ mean: -1e308, std_dev: 1e308 })?
	q = Random.Advanced.Distributions.normal_quantile({ mean: -1e308, std_dev: 1e308 })?
	gamma = Random.Advanced.Distributions.gamma(fixed, { shape: 0.0008, scale: 1e300 })?
	knots = [{ p: 0.1, value: -1.1e308 }, { p: 0.2, value: -1e308 }, { p: 0.8, value: 1e308 }, { p: 0.9, value: 1.1e308 }]
	custom = Random.Advanced.Distributions.quantiles_quantile({ knots: knots })?
	inv = Random.Advanced.Distributions.quantiles_cdf({ knots: knots })?
	draw = Random.Advanced.Distributions.quantiles(fixed, { knots: knots })?
	abs_f64(cdf(1e308) - Random.Advanced.Math.norm_cdf(2.0)) < 1e-14
		and abs_f64(q(0.97) / 1e308 - 0.8807936081512508) < 1e-14
		and abs_f64(gamma(0.5).value / 3.4429839795329576e-77 - 1.0) < 1e-12
		and abs_f64(custom(0.5) / 1e308) < 1e-15
		and draw(0.5).value == custom(0.5) and abs_f64(inv(0.0) - 0.5) < 1e-15
}

expect {
	q = Random.Advanced.Distributions.normal_quantile({ bounds: Between({ lo: 0.0, hi: 3e-12 }) })?
	cfg : Random.Advanced.Distributions.PertConfig
	cfg = { lo: 0.0, mode: 0.5, hi: 1.0, bounds: Between({ lo: 0.5, hi: 0.500000000001 }) }
	p = Random.Advanced.Distributions.pert_quantile(cfg)?
	f = Random.Advanced.Distributions.pert_cdf(cfg)?
	# Half a representable step on this particular interval is about 5.55e-5.
	[0.125, 0.5, 0.875].all(|u| abs_f64(q(u) / 3e-12 - u) < 1e-14 and abs_f64(f(p(u)) - u) < 5.56e-5)
}

## Close probabilities at a truncation boundary must stay ordered even when
## both inverse solutions fit inside the Newton solver's stopping tolerance.
expect {
	mean = 13312.0 / 327.68
	std_dev = 0.25 + (46260.0 / 65535.0) * 9.75
	lo = mean - std_dev
	hi = mean + 2.0 * std_dev
	mode = lo + 0.2 * (hi - lo)
	cut = lo + 0.65 * (hi - lo)
	q = Random.Advanced.Distributions.pert_quantile({ lo, mode, hi, lambda: 6.0, bounds: Above(cut) })?
	low = q(midpoint_from_u64(0))
	high = q(midpoint_from_u64(46260))
	cut <= low and low <= high and high - cut < 1e-12
}

## Adjacent binary64 inputs from the upper-tail PERT fuzz case. The reference
## probabilities use 80-digit regularized beta integrals over the retained tail.
expect {
	f = Random.Advanced.Distributions.pert_cdf({
		lo: -30.576383817449646,
		mode: -25.692467589479858,
		hi: -6.156802677600709,
		lambda: 1.0,
		bounds: Above(-14.703656076547835),
	})?
	left = f(-12.610534876685554)
	right = f(-12.610534876685552)
	left < right and abs_f64(left - 0.3882352941176474) <= two_pow_neg_52
		and abs_f64(right - 0.3882352941176477) <= two_pow_neg_52
}

## Nearby interior targets remain ordered when the reflected beta exponent
## is below one and the other exponent is above one.
expect {
	q = Random.Advanced.Distributions.pert_quantile({
		lo: 16.136814662787536,
		mode: 19.865370396365016,
		hi: 34.77959333067493,
		lambda: 1.0 + (99.0 / 255.0) * 5.0,
		bounds: Above(28.25462079691434),
	})?
	q(0.3882352941176471) <= q(0.3882352941176478)
}

## The same ordering must hold after an affine change of support. These
## adjacent x values have distinct 80-digit conditional beta probabilities.
expect {
	f = Random.Advanced.Distributions.pert_cdf({
		lo: -28.56883185891544,
		mode: -24.840008329503675,
		hi: -9.924714211856617,
		lambda: 1.0 + (156.0 / 255.0) * 5.0,
		bounds: Above(-16.450155388327204),
	})?
	left = f(-15.687012300473677)
	right = f(-15.687012300473675)
	left < right and abs_f64(left - 0.38823529411764685) <= 4.0 * two_pow_neg_52
		and abs_f64(right - 0.3882352941176476) <= 4.0 * two_pow_neg_52
}

## A truncated normal must also preserve order when the two targets
## differ by just four binary64 steps.
expect {
	q = Random.Advanced.Distributions.normal_quantile({
		mean: -22.18017578125,
		std_dev: 6.091966124971389,
		bounds: Above(-19.134192718764304),
	})?
	q(0.38823529411764757) <= q(0.3882352941176478)
}

check_cdf_quantile_inversion! : InversionInput => Fuzz.Outcome
check_cdf_quantile_inversion! = |input| {
	cut = 0.5 + 6.5 * (input.mode_frac_raw.to_f64() / 255.0)
	check_normal_tails(cut)
	if cut >= 7.0 {
		Star.mark!("normal mass near rejection threshold")
	}
	lambda = 1 + input.pert_lambda_raw.to_u64() % 100
	check_pert_power(lambda)
	if lambda == 100 {
		Star.mark!("concentrated endpoint PERT")
	}
	u_a = midpoint_from_u64(input.u1_bits)
	u_b = midpoint_from_u64(input.u2_bits)
	(u_lo, u_hi) = if (u_a <= u_b) (u_a, u_b) else (u_b, u_a)

	mean = input.mean_raw.to_f64() / 327.68
	std_dev = 0.25 + (input.std_raw.to_f64() / 65535.0) * 9.75
	mu = input.mu_raw.to_f64() / 8192.0
	sigma = 0.1 + (input.sigma_raw.to_f64() / 65535.0) * 1.4
	rate = 0.1 + (input.rate_raw.to_f64() / 65535.0) * 19.9
	tri_lo = mean - std_dev
	tri_hi = mean + 2.0 * std_dev
	tri_span = tri_hi - tri_lo
	tri_mode = mode_in_span(tri_lo, tri_hi, input.mode_frac_raw)
	tri_t_lo = tri_lo + 0.2 * tri_span
	tri_t_hi = tri_lo + 0.8 * tri_span
	pert_lambda = 1.0 + (input.pert_lambda_raw.to_f64() / 255.0) * 5.0

	neg_inf = -(F64.infinity)
	pos_inf = F64.infinity

	# Normal: untruncated + Between + Above + Below
	norm_cfg = { mean, std_dev, bounds: Unbounded }
	norm_q = expect_ok(Random.Advanced.Distributions.normal_quantile(norm_cfg), "norm-q")
	norm_cdf = expect_ok(Random.Advanced.Distributions.normal_cdf(norm_cfg), "norm-cdf")
	check_cdf_quantile_pair(norm_q, norm_cdf, neg_inf, pos_inf, False, u_lo, u_hi, "normal-unbounded")

	# Exact antithetic symmetry for untruncated Normal: Q(u) + Q(1 - u) ≈ 2 * mean.
	sym_tol = 1e-11 * (1.0 + abs_f64(mean) + std_dev)
	for u in [u_lo, u_hi, u_min_open, u_max_open, 0.5, 0.9, 0.99] {
		sym_sum = norm_q(u) + norm_q(1.0 - u)
		if abs_f64(sym_sum - 2.0 * mean) > sym_tol {
			crash "normal_quantile violated antithetic symmetry at u=${u.to_str()}: sum=${sym_sum.to_str()}, 2*mean=${(2.0 * mean).to_str()}"
		}
	}

	nb_lo = mean - 1.5 * std_dev
	nb_hi = mean + 1.5 * std_dev
	norm_between_cfg = { mean, std_dev, bounds: Between({ lo: nb_lo, hi: nb_hi }) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.normal_quantile(norm_between_cfg), "norm-between-q"),
		expect_ok(Random.Advanced.Distributions.normal_cdf(norm_between_cfg), "norm-between-cdf"),
		nb_lo,
		nb_hi,
		False,
		u_lo,
		u_hi,
		"normal-between",
	)

	na_lo = mean + 0.5 * std_dev
	norm_above_cfg = { mean, std_dev, bounds: Above(na_lo) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.normal_quantile(norm_above_cfg), "norm-above-q"),
		expect_ok(Random.Advanced.Distributions.normal_cdf(norm_above_cfg), "norm-above-cdf"),
		na_lo,
		pos_inf,
		False,
		u_lo,
		u_hi,
		"normal-above",
	)

	nbl_hi = mean - 0.5 * std_dev
	norm_below_cfg = { mean, std_dev, bounds: Below(nbl_hi) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.normal_quantile(norm_below_cfg), "norm-below-q"),
		expect_ok(Random.Advanced.Distributions.normal_cdf(norm_below_cfg), "norm-below-cdf"),
		neg_inf,
		nbl_hi,
		False,
		u_lo,
		u_hi,
		"normal-below",
	)

	# LogNormal: untruncated + Between + Above
	ln_cfg = { mu, sigma, bounds: Unbounded }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.log_normal_quantile(ln_cfg), "ln-q"),
		expect_ok(Random.Advanced.Distributions.log_normal_cdf(ln_cfg), "ln-cdf"),
		0.0,
		pos_inf,
		True,
		u_lo,
		u_hi,
		"log-normal-unbounded",
	)

	ln_lo = Random.Advanced.Math.exp(mu - sigma)
	ln_hi = Random.Advanced.Math.exp(mu + sigma)
	ln_between_cfg = { mu, sigma, bounds: Between({ lo: ln_lo, hi: ln_hi }) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.log_normal_quantile(ln_between_cfg), "ln-between-q"),
		expect_ok(Random.Advanced.Distributions.log_normal_cdf(ln_between_cfg), "ln-between-cdf"),
		ln_lo,
		ln_hi,
		True,
		u_lo,
		u_hi,
		"log-normal-between",
	)

	ln_above_lo = Random.Advanced.Math.exp(mu + 0.5 * sigma)
	ln_above_cfg = { mu, sigma, bounds: Above(ln_above_lo) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.log_normal_quantile(ln_above_cfg), "ln-above-q"),
		expect_ok(Random.Advanced.Distributions.log_normal_cdf(ln_above_cfg), "ln-above-cdf"),
		ln_above_lo,
		pos_inf,
		True,
		u_lo,
		u_hi,
		"log-normal-above",
	)

	# Exponential
	exp_cfg = { rate: rate }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.exponential_quantile(exp_cfg), "exp-q"),
		expect_ok(Random.Advanced.Distributions.exponential_cdf(exp_cfg), "exp-cdf"),
		0.0,
		pos_inf,
		False,
		u_lo,
		u_hi,
		"exponential",
	)

	# Triangular: untruncated + truncated
	tri_cfg = { lo: tri_lo, hi: tri_hi, mode: tri_mode, bounds: Unbounded }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.triangular_quantile(tri_cfg), "tri-q"),
		expect_ok(Random.Advanced.Distributions.triangular_cdf(tri_cfg), "tri-cdf"),
		tri_lo,
		tri_hi,
		False,
		u_lo,
		u_hi,
		"triangular-unbounded",
	)

	tri_trunc_cfg = { lo: tri_lo, hi: tri_hi, mode: tri_mode, bounds: Between({ lo: tri_t_lo, hi: tri_t_hi }) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.triangular_quantile(tri_trunc_cfg), "tri-trunc-q"),
		expect_ok(Random.Advanced.Distributions.triangular_cdf(tri_trunc_cfg), "tri-trunc-cdf"),
		tri_t_lo,
		tri_t_hi,
		False,
		u_lo,
		u_hi,
		"triangular-between",
	)

	# PERT: untruncated + Between + upper-tail reflection (u_lo > split)
	pert_cfg = { lo: tri_lo, mode: tri_mode, hi: tri_hi, lambda: pert_lambda, bounds: Unbounded }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.pert_quantile(pert_cfg), "pert-q"),
		expect_ok(Random.Advanced.Distributions.pert_cdf(pert_cfg), "pert-cdf"),
		tri_lo,
		tri_hi,
		False,
		u_lo,
		u_hi,
		"pert-unbounded",
	)

	pert_trunc_cfg = { lo: tri_lo, mode: tri_mode, hi: tri_hi, lambda: pert_lambda, bounds: Between({ lo: tri_t_lo, hi: tri_t_hi }) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.pert_quantile(pert_trunc_cfg), "pert-trunc-q"),
		expect_ok(Random.Advanced.Distributions.pert_cdf(pert_trunc_cfg), "pert-trunc-cdf"),
		tri_t_lo,
		tri_t_hi,
		False,
		u_lo,
		u_hi,
		"pert-between",
	)

	pert_upper_lo = tri_lo + 0.65 * tri_span
	pert_upper_cfg = { lo: tri_lo, mode: tri_lo + 0.2 * tri_span, hi: tri_hi, lambda: pert_lambda, bounds: Above(pert_upper_lo) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.pert_quantile(pert_upper_cfg), "pert-upper-q"),
		expect_ok(Random.Advanced.Distributions.pert_cdf(pert_upper_cfg), "pert-upper-cdf"),
		pert_upper_lo,
		tri_hi,
		False,
		u_lo,
		u_hi,
		"pert-above-upper-tail",
	)

	# Quantiles: linear & log scale, linear & exponential tails, untruncated & truncated
	lin_knots = [{ p: 0.1, value: -10.0 }, { p: 0.5, value: 0.0 }, { p: 0.9, value: 10.0 }]
	pos_knots = [{ p: 0.1, value: 1.0 }, { p: 0.5, value: 2.5 }, { p: 0.9, value: 5.0 }]

	q_ll_cfg = { knots: lin_knots, log_scale: False, tails: Linear, bounds: Unbounded }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.quantiles_quantile(q_ll_cfg), "q-ll-q"),
		expect_ok(Random.Advanced.Distributions.quantiles_cdf(q_ll_cfg), "q-ll-cdf"),
		neg_inf,
		pos_inf,
		False,
		u_lo,
		u_hi,
		"quantiles-lin-lin",
	)

	q_ll_t_cfg = { knots: lin_knots, log_scale: False, tails: Linear, bounds: Between({ lo: -5.0, hi: 8.0 }) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.quantiles_quantile(q_ll_t_cfg), "q-ll-t-q"),
		expect_ok(Random.Advanced.Distributions.quantiles_cdf(q_ll_t_cfg), "q-ll-t-cdf"),
		-5.0,
		8.0,
		False,
		u_lo,
		u_hi,
		"quantiles-lin-lin-trunc",
	)

	q_le_cfg = { knots: lin_knots, log_scale: False, tails: Exponential, bounds: Unbounded }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.quantiles_quantile(q_le_cfg), "q-le-q"),
		expect_ok(Random.Advanced.Distributions.quantiles_cdf(q_le_cfg), "q-le-cdf"),
		neg_inf,
		pos_inf,
		False,
		u_lo,
		u_hi,
		"quantiles-lin-exp",
	)

	q_le_t_cfg = { knots: lin_knots, log_scale: False, tails: Exponential, bounds: Between({ lo: -5.0, hi: 15.0 }) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.quantiles_quantile(q_le_t_cfg), "q-le-t-q"),
		expect_ok(Random.Advanced.Distributions.quantiles_cdf(q_le_t_cfg), "q-le-t-cdf"),
		-5.0,
		15.0,
		False,
		u_lo,
		u_hi,
		"quantiles-lin-exp-trunc",
	)

	q_le_up_cfg = { knots: lin_knots, log_scale: False, tails: Exponential, bounds: Above(12.0) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.quantiles_quantile(q_le_up_cfg), "q-le-up-q"),
		expect_ok(Random.Advanced.Distributions.quantiles_cdf(q_le_up_cfg), "q-le-up-cdf"),
		12.0,
		pos_inf,
		False,
		u_lo,
		u_hi,
		"quantiles-lin-exp-upper",
	)

	q_gl_cfg = { knots: pos_knots, log_scale: True, tails: Linear, bounds: Unbounded }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.quantiles_quantile(q_gl_cfg), "q-gl-q"),
		expect_ok(Random.Advanced.Distributions.quantiles_cdf(q_gl_cfg), "q-gl-cdf"),
		0.0,
		pos_inf,
		True,
		u_lo,
		u_hi,
		"quantiles-log-lin",
	)

	q_gl_t_cfg = { knots: pos_knots, log_scale: True, tails: Linear, bounds: Between({ lo: 1.5, hi: 4.5 }) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.quantiles_quantile(q_gl_t_cfg), "q-gl-t-q"),
		expect_ok(Random.Advanced.Distributions.quantiles_cdf(q_gl_t_cfg), "q-gl-t-cdf"),
		1.5,
		4.5,
		True,
		u_lo,
		u_hi,
		"quantiles-log-lin-trunc",
	)

	q_ge_cfg = { knots: pos_knots, log_scale: True, tails: Exponential, bounds: Unbounded }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.quantiles_quantile(q_ge_cfg), "q-ge-q"),
		expect_ok(Random.Advanced.Distributions.quantiles_cdf(q_ge_cfg), "q-ge-cdf"),
		0.0,
		pos_inf,
		True,
		u_lo,
		u_hi,
		"quantiles-log-exp",
	)

	q_ge_t_cfg = { knots: pos_knots, log_scale: True, tails: Exponential, bounds: Between({ lo: 1.5, hi: 6.0 }) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.quantiles_quantile(q_ge_t_cfg), "q-ge-t-q"),
		expect_ok(Random.Advanced.Distributions.quantiles_cdf(q_ge_t_cfg), "q-ge-t-cdf"),
		1.5,
		6.0,
		True,
		u_lo,
		u_hi,
		"quantiles-log-exp-trunc",
	)

	q_ge_up_cfg = { knots: pos_knots, log_scale: True, tails: Exponential, bounds: Above(5.5) }
	check_cdf_quantile_pair(
		expect_ok(Random.Advanced.Distributions.quantiles_quantile(q_ge_up_cfg), "q-ge-up-q"),
		expect_ok(Random.Advanced.Distributions.quantiles_cdf(q_ge_up_cfg), "q-ge-up-cdf"),
		5.5,
		pos_inf,
		True,
		u_lo,
		u_hi,
		"quantiles-log-exp-upper",
	)

	Fuzz.keep
}

distribution_cdf_quantile_inversion_target : Target
distribution_cdf_quantile_inversion_target = Fuzz.target_with!({
	name: "distribution-cdf-quantile-inversion",
	examples: [
		Fuzz.example({
			name: "typical-midpoints",
			revision: "1",
			make: || {
				u1_bits: 0x4000_0000_0000_0000,
				u2_bits: 0xc000_0000_0000_0000,
				mean_raw: 0,
				std_raw: 6553,
				mu_raw: 0,
				sigma_raw: 16384,
				rate_raw: 6553,
				mode_frac_raw: 128,
				pert_lambda_raw: 153,
			},
		}),
		Fuzz.example({
			name: "extreme-u-and-skewed-modes",
			revision: "1",
			make: || {
				u1_bits: 0,
				u2_bits: U64.highest,
				mean_raw: I16.lowest,
				std_raw: U16.highest,
				mu_raw: I16.highest,
				sigma_raw: U16.highest,
				rate_raw: 0,
				mode_frac_raw: 0,
				pert_lambda_raw: 255,
			},
		}),
		Fuzz.example({
			name: "upper-mode-edge",
			revision: "2",
			make: || {
				u1_bits: 0x0000_0000_0000_1000,
				u2_bits: 0xffff_ffff_ffff_0000,
				mean_raw: I16.highest,
				std_raw: 0,
				mu_raw: I16.lowest,
				sigma_raw: 0,
				rate_raw: U16.highest,
				mode_frac_raw: 255,
				pert_lambda_raw: 99,
			},
		}),
	],
	generator: inversion_input_gen,
	test!: check_cdf_quantile_inversion!,
	show: Str.inspect,
}).with_goals(["normal mass near rejection threshold", "concentrated endpoint PERT"])

# 6. Independent lgamma log-PMF reference oracle for CountTable ---------------

CountTableInput : {
	u_bits : U64,
	lambda_raw : U16,
	disp_raw : U16,
	prob_raw : U16,
	trials : U8,
}

count_table_input_gen : Fuzz.Generator(CountTableInput)
count_table_input_gen = {
	u_bits: Fuzz.u64,
	lambda_raw: Fuzz.u16,
	disp_raw: Fuzz.u16,
	prob_raw: Fuzz.u16,
	trials: Fuzz.u8_in(1, 60),
}.Fuzz

build_ref_cdf : (U64 -> F64), U64, U64 -> { cdf : List(F64), weights : List(F64), total : F64 }
build_ref_cdf = |log_pmf, ref_lo, ref_hi| {
	count = ref_hi - ref_lo + 1
	var $log_ws = List.with_capacity(count)
	var $max_lw = -(F64.infinity)
	var $k = ref_lo
	while $k <= ref_hi {
		lw = log_pmf($k)
		$log_ws = $log_ws.append(lw)
		if lw > $max_lw {
			$max_lw = lw
		}
		$k = $k + 1
	}

	max_lw = $max_lw
	var $ws = List.with_capacity(count)
	var $total = 0.0
	for lw in $log_ws {
		w = Random.Advanced.Math.exp(lw - max_lw)
		$ws = $ws.append(w)
		$total = $total + w
	}

	total = $total
	last = count - 1
	var $cdf = List.with_capacity(count)
	var $run = 0.0
	var $i = 0.U64
	for w in $ws {
		$run = $run + w
		v = if ($i == last) 1.0 else $run / total
		$cdf = $cdf.append(if (v > 1.0) 1.0 else v)
		$i = $i + 1
	}
	{ cdf: $cdf, weights: $ws, total }
}

ref_cdf_at : List(F64), U64, U64, U64 -> F64
ref_cdf_at = |cdf, ref_lo, ref_hi, n|
	if n < ref_lo {
		0.0
	} else if n >= ref_hi {
		1.0
	} else {
		cdf.get(n - ref_lo) ?? 1.0
	}

check_count_table_against_ref : Random.Advanced.Distributions.CountTable, (U64 -> F64), U64, U64, F64, Str -> {}
check_count_table_against_ref = |table, log_pmf, min_bound, max_bound, u_fuzz, label| {
	t_len = table.len()
	t_min = table.min_value()
	t_max = table.max_value()

	if t_len < 1 {
		crash "${label}: CountTable.len() < 1"
	}
	if t_min > t_max or t_len != t_max - t_min + 1 {
		crash "${label}: inconsistent CountTable min/max/len"
	}
	if t_min < min_bound or t_max > max_bound {
		crash "${label}: CountTable support [${t_min.to_str()}, ${t_max.to_str()}] outside [${min_bound.to_str()}, ${max_bound.to_str()}]"
	}

	# Extend reference window beyond compiled support (clamped to [min_bound, max_bound])
	# so premature tail truncation would show up as CDF error.
	ref_lo = if (t_min - min_bound > 32) t_min - 32 else min_bound
	ref_hi = if (max_bound - t_max > 32) t_max + 32 else max_bound
	{ cdf: ref_cdf, weights, total } = build_ref_cdf(log_pmf, ref_lo, ref_hi)

	# Check boundary CDF values outside compiled table.
	if t_min > 0 and table.cdf_at(t_min - 1) != 0.0 {
		crash "${label}: table.cdf_at(min_value - 1) != 0.0"
	}
	if table.cdf_at(t_max) != 1.0 {
		crash "${label}: table.cdf_at(max_value) != 1.0"
	}
	if t_max < U64.highest and table.cdf_at(t_max + 1) != 1.0 {
		crash "${label}: table.cdf_at(max_value + 1) != 1.0"
	}

	# Compare table.cdf_at(n) against normalized lgamma reference CDF across the full window.
	var $n = ref_lo
	while $n <= ref_hi {
		got = table.cdf_at($n)
		ref_v = ref_cdf_at(ref_cdf, ref_lo, ref_hi, $n)
		if abs_f64(got - ref_v) > 1e-9 {
			crash "${label}: cdf_at(${$n.to_str()})=${got.to_str()} disagreed with lgamma ref=${ref_v.to_str()}"
		}
		$n = $n + 1
	}

	# Verify exact discrete quantile bracket F_ref(sample - 1) <= u < F_ref(sample)
	# across fuzzed u and forced extremes [2^-53, 1 - 2^-53].
	for u in [u_fuzz, u_min_open, u_max_open, 0.5] {
		sample = table.sample_u(u)
		if sample < t_min or sample > t_max {
			crash "${label}: sample_u(${u.to_str()})=${sample.to_str()} outside [${t_min.to_str()}, ${t_max.to_str()}]"
		}
		forced = table.generator(|p| { value: p, state: p })(u)
		if forced.value != sample or forced.state != u {
			crash "${label}: generator disagreed with sample_u"
		}
		# Bound the smaller tail directly. Absolute CDF slack would swallow
		# millions of open-grid steps. Allow the omitted mass in each tail.
		tail = if (u > 0.5) 1.0 - u else u
		tol = 1e-9 * tail + 2e-26
		i = sample - ref_lo
		lower = if u > 0.5 {
			var $survival = 0.0
			var $j = weights.len() - 1
			while $j > i {
				$survival = $survival + (weights.get($j) ?? 0.0)
				$j = $j - 1
			}
			$survival / total
		} else if i == 0 {
			0.0
		} else {
			ref_cdf.get(i - 1) ?? 0.0
		}
		upper = lower + (weights.get(i) ?? 0.0) / total
		if !(lower <= tail + tol and upper >= tail - tol) {
			crash "${label}: sample ${sample.to_str()} violates tail bracket at u=${u.to_str()}"
		}
	}
}

poisson_log_pmf : F64 -> (U64 -> F64)
poisson_log_pmf = |lambda| {
	ln_lambda = expect_ok(Random.Advanced.Math.ln(lambda), "poisson-ln-lambda")
	|k| k.to_f64() * ln_lambda - lambda - Random.Advanced.Math.lgamma((k + 1).to_f64())
}

expect {
	t = expect_ok(Random.Advanced.Distributions.poisson_table({ lambda: 1000.0 }), "Poisson tail")
	check_count_table_against_ref(t, poisson_log_pmf(1000.0), 0, U64.highest, 1.0 - 1e-12, "Poisson tail")
	p = 0.7728818515119767
	b = expect_ok(Random.Advanced.Distributions.binomial_table({ trials: 2150, probability: p }), "Binomial tail")
	check_count_table_against_ref(b, binomial_log_pmf(2150, p), 0, 2150, 7.503606394381629e-16, "Binomial tail")
	True
}

expect {
	t = expect_ok(Random.Advanced.Distributions.poisson_table({ lambda: 1.0, min: U64.highest }), "last count")
	t.len() == 1 and t.min_value() == U64.highest and t.max_value() == U64.highest and t.sample_u(0.5) == U64.highest
}

# Recover NB2 moments from the CDF, independent of the table recurrence.
# Subtracting two lgamma values is inaccurate at these large shape parameters.
expect {
	for mean in [1e6, 1e8, 1e9] {
		dispersion = 5e-10
		t = expect_ok(Random.Advanced.Distributions.neg_bin_table({ mean, dispersion }), "small-dispersion NB2")
		var $prev = 0.0
		var $offset = 0.0
		var $variance = 0.0
		for n in t.min_value()..<(t.max_value() + 1) {
			cdf = t.cdf_at(n)
			if !(cdf >= $prev and cdf <= 1.0) {
				crash "NB2 CDF out of order at ${n.to_str()}"
			}
			mass = cdf - $prev
			d = n.to_f64() - mean
			$offset = $offset + mass * d
			$variance = $variance + mass * d * d
			$prev = cdf
		}
		expected = mean + dispersion * mean * mean
		if !($prev == 1.0 and abs_f64($offset) < 1e-6 and abs_f64($variance - expected) < 1e-10 * expected) {
			crash "NB2 mean=${mean.to_str()} offset=${$offset.to_str()} variance=${$variance.to_str()} expected=${expected.to_str()}"
		}
	}
	True
}

expect {
	# On {0, 1}, P(0 | X <= 1) = (1 + a*m) / (1 + a*m + m).
	# Here 1/a overflows in the first case and a*m in the second.
	tiny = expect_ok(Random.Advanced.Distributions.neg_bin_table({ mean: 4.0, dispersion: F64.from_bits(1), max: 1 }), "NB2 tiny dispersion")
	huge = expect_ok(Random.Advanced.Distributions.neg_bin_table({ mean: 1e308, dispersion: 2.0, max: 1 }), "NB2 huge mean")
	abs_f64(tiny.cdf_at(0) - 0.2) < 1e-15 and abs_f64(huge.cdf_at(0) - 2.0 / 3.0) < 1e-15
}

expect {
	# The Poisson limit fits within the table cap. The full NB2 law does not.
	check_err(Random.Advanced.Distributions.neg_bin_table({ mean: 2e9, dispersion: 5e-10 }), |e| e == SupportTooWide, "NB2 width")
	True
}

neg_bin_log_pmf : F64, F64 -> (U64 -> F64)
neg_bin_log_pmf = |mean, dispersion| {
	r = 1.0 / dispersion
	lg_r = Random.Advanced.Math.lgamma(r)
	ln_p = expect_ok(Random.Advanced.Math.ln(r / (r + mean)), "nb-ln-p")
	ln_q = expect_ok(Random.Advanced.Math.ln(mean / (r + mean)), "nb-ln-q")
	|k| {
		kf = k.to_f64()
		Random.Advanced.Math.lgamma(kf + r) - lg_r - Random.Advanced.Math.lgamma(kf + 1.0) + r * ln_p + kf * ln_q
	}
}

binomial_log_pmf : U64, F64 -> (U64 -> F64)
binomial_log_pmf = |trials, p| {
	lg_n1 = Random.Advanced.Math.lgamma((trials + 1).to_f64())
	ln_p = expect_ok(Random.Advanced.Math.ln(p), "bin-ln-p")
	ln_q = expect_ok(Random.Advanced.Math.log1p(0.0 - p), "bin-ln-q")
	|k| {
		kf = k.to_f64()
		rem = (trials - k).to_f64()
		lg_n1 - Random.Advanced.Math.lgamma(kf + 1.0) - Random.Advanced.Math.lgamma(rem + 1.0) + kf * ln_p + rem * ln_q
	}
}

check_count_table_log_pmf : CountTableInput -> Fuzz.Outcome
check_count_table_log_pmf = |input| {
	u_fuzz = midpoint_from_u64(input.u_bits)
	lambda = 0.25 + (input.lambda_raw.to_f64() / 65535.0) * 19.75
	dispersion = 0.05 + (input.disp_raw.to_f64() / 65535.0) * 1.95
	p = 0.05 + (input.prob_raw.to_f64() / 65535.0) * 0.9
	trials = input.trials.to_u64()

	# 1. Poisson untruncated, large lambda = 1000, and zero-truncated [1, 15].
	pois_ref = poisson_log_pmf(lambda)
	pois_tbl = expect_ok(Random.Advanced.Distributions.poisson_table({ lambda: lambda }), "poisson-table")
	check_count_table_against_ref(pois_tbl, pois_ref, 0, U64.highest, u_fuzz, "poisson-untruncated")

	pois_1000_tbl = expect_ok(Random.Advanced.Distributions.poisson_table({ lambda: 1000.0 }), "poisson-1000-table")
	check_count_table_against_ref(pois_1000_tbl, poisson_log_pmf(1000.0), 0, U64.highest, u_fuzz, "poisson-1000")

	pois_zt_tbl = expect_ok(Random.Advanced.Distributions.poisson_table({ lambda, min: 1, max: 15 }), "poisson-zt-table")
	check_count_table_against_ref(pois_zt_tbl, pois_ref, 1, 15, u_fuzz, "poisson-zero-truncated")

	# 2. NegBin: dispersion = 0 exact parity with Poisson, positive dispersion untruncated & truncated.
	nb0_tbl = expect_ok(Random.Advanced.Distributions.neg_bin_table({ mean: lambda, dispersion: 0.0 }), "nb-disp-0-table")
	if nb0_tbl.min_value() != pois_tbl.min_value() or nb0_tbl.max_value() != pois_tbl.max_value() or nb0_tbl.len() != pois_tbl.len() {
		crash "neg_bin_table(dispersion: 0.0) support disagreed with poisson_table"
	}
	for u in [u_fuzz, u_min_open, u_max_open, 0.5] {
		if nb0_tbl.sample_u(u) != pois_tbl.sample_u(u) {
			crash "neg_bin_table(dispersion: 0.0).sample_u disagreed with poisson_table.sample_u"
		}
	}
	check_count_table_against_ref(nb0_tbl, pois_ref, 0, U64.highest, u_fuzz, "neg-bin-disp-0")

	nb_ref = neg_bin_log_pmf(lambda, dispersion)
	nb_tbl = expect_ok(Random.Advanced.Distributions.neg_bin_table({ mean: lambda, dispersion }), "nb-pos-table")
	check_count_table_against_ref(nb_tbl, nb_ref, 0, U64.highest, u_fuzz, "neg-bin-positive")

	nb_trunc_tbl = expect_ok(Random.Advanced.Distributions.neg_bin_table({ mean: lambda, dispersion, min: 2, max: 20 }), "nb-trunc-table")
	check_count_table_against_ref(nb_trunc_tbl, nb_ref, 2, 20, u_fuzz, "neg-bin-truncated")

	# 3. Binomial: untruncated and truncated.
	bin_ref = binomial_log_pmf(trials, p)
	bin_tbl = expect_ok(Random.Advanced.Distributions.binomial_table({ trials, probability: p }), "bin-table")
	check_count_table_against_ref(bin_tbl, bin_ref, 0, trials, u_fuzz, "binomial-untruncated")

	bin_max = if (trials > 1) trials - 1 else trials
	bin_min = if (bin_max > 0) 1.U64 else 0.U64
	bin_trunc_tbl = expect_ok(
		Random.Advanced.Distributions.binomial_table({ trials, probability: p, min: bin_min, max: bin_max }),
		"bin-trunc-table",
	)
	check_count_table_against_ref(bin_trunc_tbl, bin_ref, bin_min, bin_max, u_fuzz, "binomial-truncated")

	Fuzz.keep
}

count_table_log_pmf_oracle_target : Target
count_table_log_pmf_oracle_target = Fuzz.target_with({
	name: "count-table-log-pmf-oracle",
	examples: [
		Fuzz.example({ name: "typical-counts", revision: "1", make: || { u_bits: 0x8000_0000_0000_0000, lambda_raw: 16384, disp_raw: 16384, prob_raw: 22000, trials: 25 } }),
		Fuzz.example({ name: "low-extremes", revision: "1", make: || { u_bits: 0, lambda_raw: 0, disp_raw: 0, prob_raw: 0, trials: 1 } }),
		Fuzz.example({ name: "high-extremes", revision: "1", make: || { u_bits: U64.highest, lambda_raw: U16.highest, disp_raw: U16.highest, prob_raw: U16.highest, trials: 60 } }),
	],
	generator: count_table_input_gen,
	test: check_count_table_log_pmf,
	show: Str.inspect,
})

# 7. Caller-defined custom uniform source & state oracle ----------------------

CustomSourceInput : {
	u1_bits : U64,
	u2_bits : U64,
	mean_raw : I16,
	std_raw : U16,
	rate_raw : U16,
	lambda_raw : U16,
	trials : U8,
	prob_raw : U16,
}

custom_source_input_gen : Fuzz.Generator(CustomSourceInput)
custom_source_input_gen = {
	u1_bits: Fuzz.u64,
	u2_bits: Fuzz.u64,
	mean_raw: Fuzz.i16,
	std_raw: Fuzz.u16,
	rate_raw: Fuzz.u16,
	lambda_raw: Fuzz.u16,
	trials: Fuzz.u8_in(1, 50),
	prob_raw: Fuzz.u16,
}.Fuzz

StubState : {
	index : U64,
	values : List(F64),
}

stub_open_f64 : Random.Advanced.Distributions.Generator(StubState, F64)
stub_open_f64 = |{ index, values }| {
	len = values.len()
	u = if (len == 0) 0.5 else values.get(index % len) ?? 0.5
	{ value: u, state: { index: index + 1, values } }
}

WeylState : {
	counter : U64,
}

weyl_open_f64 : Random.Advanced.Distributions.Generator(WeylState, F64)
weyl_open_f64 = |{ counter }| {
	next = counter.plus_wrap(1)
	raw = next.times_wrap(0x9e37_79b9_7f4a_7c15)
	{ value: midpoint_from_u64(raw), state: { counter: next } }
}

check_custom_uniform_source : CustomSourceInput -> Fuzz.Outcome
check_custom_uniform_source = |input| {
	u1 = midpoint_from_u64(input.u1_bits)
	u2 = midpoint_from_u64(input.u2_bits)
	values = [u1, u2, u_min_open, u_max_open, 0.5]

	mean = input.mean_raw.to_f64() / 327.68
	std_dev = 0.25 + (input.std_raw.to_f64() / 65535.0) * 9.75
	rate = 0.1 + (input.rate_raw.to_f64() / 65535.0) * 19.9
	lambda = 0.25 + (input.lambda_raw.to_f64() / 65535.0) * 19.75
	trials = input.trials.to_u64()
	p = 0.05 + (input.prob_raw.to_f64() / 65535.0) * 0.9

	# Build generators over the custom StubState and matching direct evaluators.
	sn_gen = Random.Advanced.Distributions.standard_normal(stub_open_f64)
	sn_q = expect_ok(Random.Advanced.Distributions.normal_quantile({}), "custom-sn-q")

	norm_cfg = { mean, std_dev, bounds: Between({ lo: mean - 1.5 * std_dev, hi: mean + 1.5 * std_dev }) }
	norm_gen = expect_ok(Random.Advanced.Distributions.normal(stub_open_f64, norm_cfg), "custom-norm-gen")
	norm_q = expect_ok(Random.Advanced.Distributions.normal_quantile(norm_cfg), "custom-norm-q")

	ln_cfg = { mu: 0.25, sigma: 0.6, bounds: Between({ lo: 0.5, hi: 3.0 }) }
	ln_gen = expect_ok(Random.Advanced.Distributions.log_normal(stub_open_f64, ln_cfg), "custom-ln-gen")
	ln_q = expect_ok(Random.Advanced.Distributions.log_normal_quantile(ln_cfg), "custom-ln-q")

	se_gen = Random.Advanced.Distributions.standard_exponential(stub_open_f64)
	se_q = expect_ok(Random.Advanced.Distributions.exponential_quantile({ rate: 1.0 }), "custom-se-q")

	exp_cfg = { rate: rate }
	exp_gen = expect_ok(Random.Advanced.Distributions.exponential(stub_open_f64, exp_cfg), "custom-exp-gen")
	exp_q = expect_ok(Random.Advanced.Distributions.exponential_quantile(exp_cfg), "custom-exp-q")

	tri_cfg = { lo: mean - std_dev, hi: mean + 2.0 * std_dev, mode: mean, bounds: Unbounded }
	tri_gen = expect_ok(Random.Advanced.Distributions.triangular(stub_open_f64, tri_cfg), "custom-tri-gen")
	tri_q = expect_ok(Random.Advanced.Distributions.triangular_quantile(tri_cfg), "custom-tri-q")

	pert_trunc_cfg = {
		lo: mean - std_dev,
		mode: mean,
		hi: mean + 2.0 * std_dev,
		lambda: 4.0,
		bounds: Between({ lo: mean - 0.5 * std_dev, hi: mean + std_dev }),
	}
	pert_gen = expect_ok(Random.Advanced.Distributions.pert(stub_open_f64, pert_trunc_cfg), "custom-pert-gen")
	pert_q = expect_ok(Random.Advanced.Distributions.pert_quantile(pert_trunc_cfg), "custom-pert-q")

	q_cfg = {
		knots: [{ p: 0.1, value: 1.0 }, { p: 0.5, value: 3.0 }, { p: 0.9, value: 7.0 }],
		log_scale: True,
		tails: Exponential,
		bounds: Unbounded,
	}
	quant_gen = expect_ok(Random.Advanced.Distributions.quantiles(stub_open_f64, q_cfg), "custom-quant-gen")
	quant_q = expect_ok(Random.Advanced.Distributions.quantiles_quantile(q_cfg), "custom-quant-q")

	pois_cfg = { lambda, min: 1, max: 25 }
	pois_gen = expect_ok(Random.Advanced.Distributions.poisson(stub_open_f64, pois_cfg), "custom-pois-gen")
	pois_tbl = expect_ok(Random.Advanced.Distributions.poisson_table(pois_cfg), "custom-pois-tbl")
	pois_tbl_gen = pois_tbl.generator(stub_open_f64)

	nb_cfg = { mean: lambda, dispersion: 0.5, min: 0, max: U64.highest }
	nb_gen = expect_ok(Random.Advanced.Distributions.neg_bin(stub_open_f64, nb_cfg), "custom-nb-gen")
	nb_tbl = expect_ok(Random.Advanced.Distributions.neg_bin_table(nb_cfg), "custom-nb-tbl")
	nb_tbl_gen = nb_tbl.generator(stub_open_f64)

	bin_cfg = { trials, probability: p, min: 0, max: U64.highest }
	bin_gen = expect_ok(Random.Advanced.Distributions.binomial(stub_open_f64, bin_cfg), "custom-bin-gen")
	bin_tbl = expect_ok(Random.Advanced.Distributions.binomial_table(bin_cfg), "custom-bin-tbl")
	bin_tbl_gen = bin_tbl.generator(stub_open_f64)

	bern_gen = expect_ok(Random.Advanced.Distributions.bernoulli(stub_open_f64, p), "custom-bern-gen")
	weighted_gen = expect_ok(
		Random.Advanced.Distributions.weighted(
			stub_open_f64,
			{ weight: 1.0, generator: |s| { value: 10.U64, state: s } },
			[{ weight: 3.0, generator: |s| { value: 20.U64, state: s } }],
		),
		"custom-weighted-gen",
	)

	# Step through every value in the stub list and verify bit-for-bit identity + state progression.
	var $idx = 0.U64
	for u in values {
		st : StubState
		st = { index: $idx, values }
		next_idx = $idx + 1

		r_sn = sn_gen(st)
		if F64.to_bits(r_sn.value) != F64.to_bits(sn_q(u)) or r_sn.state.index != next_idx {
			crash "custom stub standard_normal disagreed with normal_quantile"
		}

		r_norm = norm_gen(st)
		if F64.to_bits(r_norm.value) != F64.to_bits(norm_q(u)) or r_norm.state.index != next_idx {
			crash "custom stub normal disagreed with normal_quantile"
		}

		r_ln = ln_gen(st)
		if F64.to_bits(r_ln.value) != F64.to_bits(ln_q(u)) or r_ln.state.index != next_idx {
			crash "custom stub log_normal disagreed with log_normal_quantile"
		}

		r_se = se_gen(st)
		if F64.to_bits(r_se.value) != F64.to_bits(se_q(u)) or r_se.state.index != next_idx {
			crash "custom stub standard_exponential disagreed with exponential_quantile(1.0)"
		}

		r_exp = exp_gen(st)
		if F64.to_bits(r_exp.value) != F64.to_bits(exp_q(u)) or r_exp.state.index != next_idx {
			crash "custom stub exponential disagreed with exponential_quantile"
		}

		r_tri = tri_gen(st)
		if F64.to_bits(r_tri.value) != F64.to_bits(tri_q(u)) or r_tri.state.index != next_idx {
			crash "custom stub triangular disagreed with triangular_quantile"
		}

		r_pert = pert_gen(st)
		if F64.to_bits(r_pert.value) != F64.to_bits(pert_q(u)) or r_pert.state.index != next_idx {
			crash "custom stub truncated pert disagreed with pert_quantile"
		}

		r_quant = quant_gen(st)
		if F64.to_bits(r_quant.value) != F64.to_bits(quant_q(u)) or r_quant.state.index != next_idx {
			crash "custom stub quantiles disagreed with quantiles_quantile"
		}

		r_pois = pois_gen(st)
		r_pois_t = pois_tbl_gen(st)
		if r_pois.value != pois_tbl.sample_u(u) or r_pois_t.value != r_pois.value or r_pois.state.index != next_idx {
			crash "custom stub poisson disagreed with poisson_table.sample_u"
		}

		r_nb = nb_gen(st)
		r_nb_t = nb_tbl_gen(st)
		if r_nb.value != nb_tbl.sample_u(u) or r_nb_t.value != r_nb.value or r_nb.state.index != next_idx {
			crash "custom stub neg_bin disagreed with neg_bin_table.sample_u"
		}

		r_bin = bin_gen(st)
		r_bin_t = bin_tbl_gen(st)
		if r_bin.value != bin_tbl.sample_u(u) or r_bin_t.value != r_bin.value or r_bin.state.index != next_idx {
			crash "custom stub binomial disagreed with binomial_table.sample_u"
		}

		r_bern = bern_gen(st)
		if r_bern.value != (u < p) or r_bern.state.index != next_idx {
			crash "custom stub bernoulli disagreed with u < p"
		}

		r_mix = weighted_gen(st)
		expected_mix = if (u < 0.25) 10.U64 else 20.U64
		if r_mix.value != expected_mix or r_mix.state.index != next_idx {
			crash "custom stub weighted disagreed with expected CDF threshold"
		}

		$idx = $idx + 1
	}

	# Multi-uniform samplers (gamma, beta, untruncated pert) over a counter-based custom state.
	gamma_gen = expect_ok(Random.Advanced.Distributions.gamma(weyl_open_f64, { shape: 2.5, scale: 1.5 }), "custom-gamma")
	beta_gen = expect_ok(Random.Advanced.Distributions.beta(weyl_open_f64, { alpha: 2.0, beta: 3.0 }), "custom-beta")
	pert_untrunc_gen = expect_ok(Random.Advanced.Distributions.pert(weyl_open_f64, { lo: 1.0, mode: 3.0, hi: 9.0 }), "custom-pert-untrunc")

	w0 : WeylState
	w0 = { counter: input.u1_bits }
	wg = gamma_gen(w0)
	wb = beta_gen(wg.state)
	wp = pert_untrunc_gen(wb.state)
	if !wg.value.is_finite() or wg.value < 0.0 or wg.state.counter == w0.counter {
		crash "custom WeylState gamma produced invalid value or did not advance state"
	}
	if !wb.value.is_finite() or wb.value < 0.0 or wb.value > 1.0 or wb.state.counter == wg.state.counter {
		crash "custom WeylState beta produced invalid value or did not advance state"
	}
	if !wp.value.is_finite() or wp.value < 1.0 or wp.value > 9.0 or wp.state.counter == wb.state.counter {
		crash "custom WeylState untruncated pert produced invalid value or did not advance state"
	}

	Fuzz.keep
}

custom_uniform_source_oracle_target : Target
custom_uniform_source_oracle_target = Fuzz.target_with({
	name: "custom-uniform-source-oracle",
	examples: [
		Fuzz.example({
			name: "typical-custom-stub",
			revision: "1",
			make: || {
				u1_bits: 0x3000_0000_0000_0000,
				u2_bits: 0xb000_0000_0000_0000,
				mean_raw: 0,
				std_raw: 6553,
				rate_raw: 6553,
				lambda_raw: 16384,
				trials: 20,
				prob_raw: 22000,
			},
		}),
		Fuzz.example({
			name: "boundary-custom-stub",
			revision: "1",
			make: || {
				u1_bits: 0,
				u2_bits: U64.highest,
				mean_raw: I16.lowest,
				std_raw: U16.highest,
				rate_raw: 0,
				lambda_raw: U16.highest,
				trials: 1,
				prob_raw: U16.highest,
			},
		}),
	],
	generator: custom_source_input_gen,
	test: check_custom_uniform_source,
	show: Str.inspect,
})
