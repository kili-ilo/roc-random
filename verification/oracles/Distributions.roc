import rand.Advanced
import rand.Random
import star.Fuzz
import star.Star
import star.Target

## Non-uniform distribution correctness, monotonicity, error validation,
## allocation, leak, parity, and CLT moment oracles.
Distributions :: [].{
	all : List(Target)
	all = [
		unit_open_f64_invariants_target,
		continuous_distributions_target,
		discrete_distributions_target,
		distribution_moments_and_parity_target,
	]
}

# Helpers ----------------------------------------------------------------------

u_min_open : F64
u_min_open = F64.from_bits(0x3ca0_0000_0000_0000)

u_max_open : F64
u_max_open = 1.0 - F64.from_bits(0x3ca0_0000_0000_0000)

abs_f64 : F64 -> F64
abs_f64 = |x| if (x < 0.0) 0.0 - x else x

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
	tri_mode = tri_lo + (tri_hi - tri_lo) * (input.mode_frac_raw.to_f64() / 255.0)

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
	pert_gen = expect_ok(Random.pert({ lo: tri_lo, mode: tri_mode, hi: tri_hi, lambda: 4.0 }), "pert")
	pert_trunc = expect_ok(
		Random.pert({ lo: tri_lo, mode: tri_mode, hi: tri_hi, lambda: 4.0, bounds: Between({ lo: tri_t_lo, hi: tri_t_hi }) }),
		"pert-between",
	)
	gamma_small_gen = expect_ok(Random.gamma({ shape: shape_small, scale: gamma_scale }), "gamma-small")
	gamma_large_gen = expect_ok(Random.gamma({ shape: shape_large, scale: gamma_scale }), "gamma-large")
	beta_gen = expect_ok(Random.beta({ alpha, beta: beta_param }), "beta")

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

			q_lin_lin = expect_ok(Random.quantiles({ knots: lin_knots, log_scale: False, tails: Linear }), "q-lin-lin")
			q_lin_exp = expect_ok(Random.quantiles({ knots: lin_knots, log_scale: False, tails: Exponential }), "q-lin-exp")
			q_lin_trunc = expect_ok(
				Random.quantiles({ knots: lin_knots, log_scale: False, tails: Exponential, bounds: Between({ lo: -5.0, hi: 15.0 }) }),
				"q-lin-trunc",
			)
			q_log_lin = expect_ok(Random.quantiles({ knots: pos_knots, log_scale: True, tails: Linear }), "q-log-lin")
			q_log_exp = expect_ok(Random.quantiles({ knots: pos_knots, log_scale: True, tails: Exponential }), "q-log-exp")
			q_log_trunc = expect_ok(
				Random.quantiles({ knots: pos_knots, log_scale: True, tails: Exponential, bounds: Between({ lo: 1.5, hi: 6.0 }) }),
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
	check_err(Random.pert({ lo: 1.0, mode: 2.0, hi: 3.0, lambda: 0.0 }), |e| e == InvalidParams, "pert lambda=0")
	check_err(Random.pert({ lo: 3.0, mode: 2.0, hi: 1.0 }), |e| e == InvalidParams, "pert lo>hi")
	check_err(Random.pert({ lo: 0.0, mode: 0.5, hi: 1.0, bounds: Above(2.0) }), |e| e == TruncationMassTooSmall, "pert empty bounds")
	check_err(Random.gamma({ shape: 0.0 }), |e| e == InvalidParams, "gamma shape=0")
	check_err(Random.gamma({ shape: 2.0, scale: -1.0 }), |e| e == InvalidParams, "gamma scale<0")
	check_err(Random.beta({ alpha: 0.0, beta: 1.0 }), |e| e == InvalidParams, "beta alpha=0")
	check_err(Random.beta({ alpha: 1.0, beta: -1.0 }), |e| e == InvalidParams, "beta beta<0")
	check_err(Random.quantiles({ knots: [{ p: 0.5, value: 1.0 }] }), |e| e == InvalidKnots, "quantiles 1 knot")
	check_err(
		Random.quantiles({ knots: [{ p: 0.5, value: 1.0 }, { p: 0.5, value: 2.0 }] }),
		|e| e == InvalidKnots,
		"quantiles duplicate p",
	)
	check_err(
		Random.quantiles({ knots: [{ p: 0.1, value: 1.0 }, { p: 0.9, value: 100.0 }], log_scale: True, tails: Exponential }),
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

			nb_zero_disp = expect_ok(Random.neg_bin({ mean: lambda, dispersion: 0.0 }), "neg_bin-disp-0")
			nb_pos = expect_ok(Random.neg_bin({ mean: lambda, dispersion }), "neg_bin-pos")
			nb_trunc = expect_ok(Random.neg_bin({ mean: lambda, dispersion, min: 2, max: 20 }), "neg_bin-trunc")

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
	nb_pre = expect_ok(Random.neg_bin({ mean: lambda, dispersion }), "neg_bin-pre")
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
	check_err(Random.geometric(0.0), |e| e == InvalidProbability, "geometric p=0")
	check_err(Random.geometric(1.5), |e| e == InvalidProbability, "geometric p>1")
	check_err(Random.poisson({ lambda: -1.0 }), |e| e == InvalidParams, "poisson lambda<0")
	check_err(Random.poisson({ lambda: 3.0, min: 5, max: 4 }), |e| e == EmptySupport, "poisson min>max")
	check_err(Random.poisson({ lambda: 0.0, min: 1 }), |e| e == EmptySupport, "poisson lambda=0 min=1")
	check_err(Random.neg_bin({ mean: 0.0 }), |e| e == InvalidParams, "neg_bin mean=0")
	check_err(Random.neg_bin({ mean: 5.0, dispersion: -0.1 }), |e| e == InvalidParams, "neg_bin dispersion<0")
	check_err(Random.neg_bin({ mean: 5.0, min: 6, max: 2 }), |e| e == EmptySupport, "neg_bin min>max")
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
	ax = Advanced.Xoshiro.seed(input.seed)
	ax_pois = expect_ok(Advanced.Xoshiro.poisson({ lambda: 6.5 }), "ax-pois")
	ax_tri = expect_ok(Advanced.Xoshiro.triangular({ lo: 0.0, hi: 10.0, mode: 2.0 }), "ax-tri")
	ax_mix = expect_ok(
		Advanced.Xoshiro.weighted(
			{ weight: 1.0, generator: Advanced.Xoshiro.static(10.U64) },
			[{ weight: 3.0, generator: Advanced.Xoshiro.static(20.U64) }],
		),
		"ax-mix",
	)
	if F64.to_bits(Random.step(rx, Random.standard_normal).value) != F64.to_bits(Advanced.Xoshiro.step(ax, Advanced.Xoshiro.standard_normal).value) {
		crash "Random Xoshiro standard_normal disagreed with Advanced.Xoshiro"
	}
	if Random.step(rx, r_pois).value != Advanced.Xoshiro.step(ax, ax_pois).value {
		crash "Random Xoshiro poisson disagreed with Advanced.Xoshiro"
	}
	if F64.to_bits(Random.step(rx, r_tri).value) != F64.to_bits(Advanced.Xoshiro.step(ax, ax_tri).value) {
		crash "Random Xoshiro triangular disagreed with Advanced.Xoshiro"
	}
	if Random.step(rx, r_mix).value != Advanced.Xoshiro.step(ax, ax_mix).value {
		crash "Random Xoshiro weighted disagreed with Advanced.Xoshiro"
	}

	# Pcg parity
	rp = Random.init({ seed: input.seed, algorithm: Pcg })
	ap = Advanced.Pcg.seed(input.seed.to_u32_wrap())
	ap_pois = expect_ok(Advanced.Pcg.poisson({ lambda: 6.5 }), "ap-pois")
	ap_tri = expect_ok(Advanced.Pcg.triangular({ lo: 0.0, hi: 10.0, mode: 2.0 }), "ap-tri")
	ap_mix = expect_ok(
		Advanced.Pcg.weighted(
			{ weight: 1.0, generator: Advanced.Pcg.static(10.U64) },
			[{ weight: 3.0, generator: Advanced.Pcg.static(20.U64) }],
		),
		"ap-mix",
	)
	if F64.to_bits(Random.step(rp, Random.standard_normal).value) != F64.to_bits(Advanced.Pcg.step(ap, Advanced.Pcg.standard_normal).value) {
		crash "Random Pcg standard_normal disagreed with Advanced.Pcg"
	}
	if Random.step(rp, r_pois).value != Advanced.Pcg.step(ap, ap_pois).value {
		crash "Random Pcg poisson disagreed with Advanced.Pcg"
	}
	if F64.to_bits(Random.step(rp, r_tri).value) != F64.to_bits(Advanced.Pcg.step(ap, ap_tri).value) {
		crash "Random Pcg triangular disagreed with Advanced.Pcg"
	}
	if Random.step(rp, r_mix).value != Advanced.Pcg.step(ap, ap_mix).value {
		crash "Random Pcg weighted disagreed with Advanced.Pcg"
	}

	# Philox parity
	rph = Random.init({ seed: input.seed, algorithm: Philox })
	aph = Advanced.Philox.seed(input.seed)
	aph_pois = expect_ok(Advanced.Philox.poisson({ lambda: 6.5 }), "aph-pois")
	aph_tri = expect_ok(Advanced.Philox.triangular({ lo: 0.0, hi: 10.0, mode: 2.0 }), "aph-tri")
	aph_mix = expect_ok(
		Advanced.Philox.weighted(
			{ weight: 1.0, generator: Advanced.Philox.static(10.U64) },
			[{ weight: 3.0, generator: Advanced.Philox.static(20.U64) }],
		),
		"aph-mix",
	)
	if F64.to_bits(Random.step(rph, Random.standard_normal).value) != F64.to_bits(Advanced.Philox.step(aph, Advanced.Philox.standard_normal).value) {
		crash "Random Philox standard_normal disagreed with Advanced.Philox"
	}
	if Random.step(rph, r_pois).value != Advanced.Philox.step(aph, aph_pois).value {
		crash "Random Philox poisson disagreed with Advanced.Philox"
	}
	if F64.to_bits(Random.step(rph, r_tri).value) != F64.to_bits(Advanced.Philox.step(aph, aph_tri).value) {
		crash "Random Philox triangular disagreed with Advanced.Philox"
	}
	if Random.step(rph, r_mix).value != Advanced.Philox.step(aph, aph_mix).value {
		crash "Random Philox weighted disagreed with Advanced.Philox"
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
