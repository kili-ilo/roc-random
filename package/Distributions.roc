import Core
import Math

## Construct samplers from an open-interval uniform source such as
## `Random.unit_open_f64`. A custom source must return a value in
## `[2^-53, 1 - 2^-53]` and the next state.
##
## ```roc
## import rand.Random
## import rand.Random.Advanced.Distributions
##
## estimate = Distributions.pert(
##     Random.unit_open_f64,
##     { lo: 2.0, mode: 4.0, hi: 12.0 },
## )?
## sample = Random.step(Random.init({ seed: 42 }), estimate)
## ```
##
## Use a `*_cdf` function to compute a probability at a value and
## `*_quantile` to find the value at a probability. Neither consumes
## random draws. A `CountTable` supports both operations for counts.
Distributions :: [].{

	## State-threading generator shape accepted and returned by distribution
	## constructors. Structurally matches `Random.Generator` and
	## `Random.Advanced.{Xoshiro, Pcg, Philox}.Generator`.
	Generator(state, value) : state -> { value : value, state : state }

	## Compiled mode-centred CDF table for discrete count distributions
	## (`poisson_table`, `neg_bin_table`, `binomial_table`).
	CountTable :: {
		lo : U64,
		hi : U64,
		n_low : U64,
		cdf : List(F64),
	}.{

		## Find the first count with cumulative probability strictly above `u`.
		## Pass a value in `(0, 1)`. The search takes `O(log K)` time for K entries.
		##
		## ```roc
		## expect {
		##     table = Distributions.binomial_table({ trials: 10, probability: 0.5 })?
		##     table.sample_u(0.5) == 5
		## }
		## ```
		sample_u : CountTable, F64 -> U64
		sample_u = |CountTable.({ lo, hi, n_low, cdf }), u|
			clamp_u64(n_low + Core.upper_bound_f64(cdf, u), lo, hi)

		## Reuse this table for repeated draws. The generator consumes one
		## uniform value per draw and searches the table in `O(log K)` time.
		##
		## ```roc
		## table = Distributions.binomial_table({ trials: 10, probability: 0.5 })?
		## heads = table.generator(Random.unit_open_f64)
		## ```
		generator : CountTable, Generator(state, F64) -> Generator(state, U64)
		generator = |CountTable.({ lo, hi, n_low, cdf }), open_f64| {
			|state| {
				{ value: u, state: next_state } = open_f64(state)
				index = Core.upper_bound_f64(cdf, u)
				{ value: clamp_u64(n_low + index, lo, hi), state: next_state }
			}
		}

		## Tabulated CDF value `P(X <= n)` (`0.0` below support, `1.0` at or above max).
		##
		## ```roc
		## table = Distributions.binomial_table({ trials: 10, probability: 0.5 })?
		## at_most_three = table.cdf_at(3)
		## ```
		cdf_at : CountTable, U64 -> F64
		cdf_at = |CountTable.({ n_low, cdf, .. }), n|
			if n < n_low {
				0.0
			} else {
				Core.cdf_at_index(cdf, n - n_low)
			}

		## Return the lowest count retained in the table after truncation.
		##
		## ```roc
		## expect {
		##     table = Distributions.binomial_table({ trials: 10, probability: 0.5, min: 2 })?
		##     table.min_value() == 2
		## }
		## ```
		min_value : CountTable -> U64
		min_value = |CountTable.({ n_low, .. })| n_low

		## Return the highest count retained in the table after truncation.
		##
		## ```roc
		## expect {
		##     table = Distributions.binomial_table({ trials: 10, probability: 0.5, max: 8 })?
		##     table.max_value() == 8
		## }
		## ```
		max_value : CountTable -> U64
		max_value = |CountTable.({ n_low, cdf, .. })| n_low + (cdf.len() - 1)

		## Return the number of consecutive counts stored in the table.
		##
		## ```roc
		## expect {
		##     table = Distributions.binomial_table({ trials: 10, probability: 0.5 })?
		##     table.len() == 11
		## }
		## ```
		len : CountTable -> U64
		len = |CountTable.({ cdf, .. })| cdf.len()
	}

	## Optional truncation bounds for continuous distributions.
	##
	## - `Unbounded`: no truncation.
	## - `Above(lo)`: restrict samples to `[lo, +inf)`.
	## - `Below(hi)`: restrict samples to `(-inf, hi]`.
	## - `Between({ lo, hi })`: restrict samples to `[lo, hi]` with `lo < hi`.
	Bounds := [
		Unbounded,
		Above(F64),
		Below(F64),
		Between({ lo : F64, hi : F64 }),
	].{

		## Compare bounds by tag and endpoint values.
		##
		## ```roc
		## bounds : Random.Bounds
		## bounds = Above(0.0)
		## expect bounds != Unbounded
		## ```
		is_eq : _
	}

	## Parameters for `normal`.
	##
	## Defaults to the standard normal distribution (`mean: 0.0`, `std_dev: 1.0`, `bounds: Unbounded`).
	NormalConfig := {
		mean : F64 ?? 0.0,
		std_dev : F64 ?? 1.0,
		bounds : Bounds ?? Unbounded,
	}

	## Parameters for `log_normal`, where `ln(X) ~ Normal(mu, sigma^2)`.
	##
	## Defaults to `mu: 0.0`, `sigma: 1.0`, `bounds: Unbounded`.
	LogNormalConfig := {
		mu : F64 ?? 0.0,
		sigma : F64 ?? 1.0,
		bounds : Bounds ?? Unbounded,
	}

	## Parameters for `exponential`.
	##
	## Defaults to unit rate (`rate: 1.0`, mean `1.0`).
	ExponentialConfig := {
		rate : F64 ?? 1.0,
	}

	## Parameters for `triangular` on `[lo, hi]` with peak at `mode`.
	##
	## Defaults to the symmetric unit triangle (`lo: 0.0`, `hi: 1.0`, `mode: 0.5`, `bounds: Unbounded`).
	TriangularConfig := {
		lo : F64 ?? 0.0,
		hi : F64 ?? 1.0,
		mode : F64 ?? 0.5,
		bounds : Bounds ?? Unbounded,
	}

	## Parameters for `pert` (modified PERT / scaled Beta on `[lo, hi]`).
	##
	## `lambda` controls concentration around `mode` and defaults to `4.0` (standard PERT).
	PertConfig := {
		lo : F64,
		mode : F64,
		hi : F64,
		lambda : F64 ?? 4.0,
		bounds : Bounds ?? Unbounded,
	}

	## Parameters for `gamma` in shape-scale form (`mean = shape * scale`).
	##
	## `scale` defaults to `1.0`.
	GammaConfig := {
		shape : F64,
		scale : F64 ?? 1.0,
	}

	## Parameters for `beta` on `(0, 1)` with shape parameters `alpha > 0` and `beta > 0`.
	BetaConfig := {
		alpha : F64,
		beta : F64,
	}

	## Parameters for `poisson` with rate `lambda >= 0`, optionally truncated to `[min, max]`.
	##
	## `min` defaults to `0` and `max` defaults to `U64.highest`.
	PoissonConfig := {
		lambda : F64,
		min : U64 ?? 0,
		max : U64 ?? U64.highest,
	}

	## Parameters for `neg_bin` (NB2 form: `variance = mean + dispersion * mean^2`),
	## optionally truncated to `[min, max]`.
	##
	## `dispersion` defaults to `0.0` (Poisson limit). `min` defaults to `0` and
	## `max` defaults to `U64.highest`.
	NegBinConfig := {
		mean : F64,
		dispersion : F64 ?? 0.0,
		min : U64 ?? 0,
		max : U64 ?? U64.highest,
	}

	## Parameters for `binomial` with `trials` independent Bernoulli trials at success
	## probability `probability`, optionally truncated to `[min, max]`.
	##
	## `min` defaults to `0` and `max` defaults to `U64.highest`.
	BinomialConfig := {
		trials : U64,
		probability : F64,
		min : U64 ?? 0,
		max : U64 ?? U64.highest,
	}

	## Extrapolation rule outside the outer knots of `quantiles`.
	##
	## - `Linear`: constant slope extrapolation with finite support `[Q(0), Q(1)]`.
	## - `Exponential`: C1 exponential tail matching the outer segment slope.
	TailMode := [
		Linear,
		Exponential,
	].{

		## Check which tail rule a configuration uses.
		##
		## ```roc
		## config : Distributions.QuantilesConfig
		## config = { knots: [{ p: 0.25, value: 2.0 }, { p: 0.75, value: 6.0 }] }
		## expect config.tails == Linear
		## ```
		is_eq : _
	}

	## Parameters for `quantiles`.
	##
	## `knots` must contain at least two `{ p, value }` points with strictly increasing
	## `p` in `(0, 1)` and strictly increasing finite `value`s (`value > 0` when
	## `log_scale` is `True`). Defaults to `log_scale: False`, `tails: Linear`,
	## `bounds: Unbounded`.
	QuantilesConfig := {
		knots : List({ p : F64, value : F64 }),
		log_scale : Bool ?? False,
		tails : TailMode ?? Linear,
		bounds : Bounds ?? Unbounded,
	}

	# --------------------------------------------------------------------------
	# Fast standard distributions
	# --------------------------------------------------------------------------

	## Standard normal distribution `N(0, 1)` via inverse CDF (`1` uniform per sample).
	##
	## ```roc
	## noise = Distributions.standard_normal(Random.unit_open_f64)
	## ```
	standard_normal : Generator(state, F64) -> Generator(state, F64)
	standard_normal = |open_f64|
		|state| {
			{ value: u, state: next_state } = open_f64(state)
			{ value: norm_inv_clamped(u), state: next_state }
		}

	## Standard exponential distribution `Exp(1)` via inverse CDF (`-ln(1 - u)`).
	##
	## ```roc
	## wait = Distributions.standard_exponential(Random.unit_open_f64)
	## ```
	standard_exponential : Generator(state, F64) -> Generator(state, F64)
	standard_exponential = |open_f64|
		|state| {
			{ value: u, state: next_state } = open_f64(state)
			{ value: 0.0 - (Math.log1p(0.0 - clamp_open(u)) ?? 0.0), state: next_state }
		}

	# --------------------------------------------------------------------------
	# Discrete scalar distributions
	# --------------------------------------------------------------------------

	## Bernoulli trial returning `True` with probability `p` in `[0, 1]`.
	##
	## Returns `Err(InvalidProbability)` if `p` is NaN or outside `[0, 1]`.
	##
	## ```roc
	## rain = Distributions.bernoulli(Random.unit_open_f64, 0.3)?
	## ```
	bernoulli : Generator(state, F64), F64 -> Try(Generator(state, Bool), [InvalidProbability])
	bernoulli = |open_f64, probability| {
		if probability.is_nan() or probability < 0.0 or probability > 1.0 {
			return Err(InvalidProbability)
		}
		Ok(
			|state| {
				{ value: u, state: next_state } = open_f64(state)
				{ value: u < probability, state: next_state }
			},
		)
	}

	## Geometric distribution counting failures before the first success (`{0, 1, 2, ...}`).
	##
	## `P(X = k) = (1 - p)^k * p` with mean `(1 - p) / p`. Saturates at `U64.highest`
	## for extreme draws. Returns `Err(InvalidProbability)` unless `0 < p <= 1`.
	##
	## ```roc
	## retries = Distributions.geometric(Random.unit_open_f64, 0.8)?
	## ```
	geometric : Generator(state, F64), F64 -> Try(Generator(state, U64), [InvalidProbability])
	geometric = |open_f64, probability| {
		if !probability.is_finite() or probability <= 0.0 or probability > 1.0 {
			return Err(InvalidProbability)
		}
		if probability == 1.0 {
			return Ok(
				|state| {
					{ value: _, state: next_state } = open_f64(state)
					{ value: 0, state: next_state }
				},
			)
		}
		log_q = Math.log1p(0.0 - probability) ?? 0.0
		Ok(
			|state| {
				{ value: u, state: next_state } = open_f64(state)
				raw = (Math.log1p(0.0 - clamp_open(u)) ?? 0.0) / log_q
				{ value: f64_floor_to_u64(raw), state: next_state }
			},
		)
	}

	# --------------------------------------------------------------------------
	# Continuous parametric distributions & direct quantile / CDF evaluators
	# --------------------------------------------------------------------------

	## Return a function that maps a probability in `(0, 1)` to a normal quantile.
	##
	## ```roc
	## percentile = Distributions.normal_quantile({ mean: 50.0, std_dev: 8.0 })?
	## p90 = percentile(0.9)
	## ```
	normal_quantile : NormalConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	normal_quantile = |config|
		match compile_normal(config)? {
			NormalUnbounded({ mean, std_dev }) =>
				Ok(|u| normal_value(mean, std_dev, norm_inv_clamped(u)))
			NormalTruncated({ mean, std_dev, lo, hi, a, b, f_lo, s_hi, mass }) =>
				Ok(
					|u| {
						z = truncated_normal_z(u, a, b, f_lo, s_hi, mass)
						clamp_f64(normal_value(mean, std_dev, z), lo, hi)
					},
				)
		}

	## Return a function that computes `P(X <= x)` for this normal distribution.
	##
	## ```roc
	## cdf = Distributions.normal_cdf({ mean: 50.0, std_dev: 8.0 })?
	## probability = cdf(60.0)
	## ```
	normal_cdf : NormalConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	normal_cdf = |config|
		match compile_normal(config)? {
			NormalUnbounded({ mean, std_dev }) =>
				Ok(|x| Math.norm_cdf(standardize(x, mean, std_dev)))
			NormalTruncated({ mean, std_dev, lo, hi, a, mass, .. }) =>
				Ok(
					|x|
						if x.is_nan() {
							x
						} else if x <= lo {
							0.0
						} else if x >= hi {
							1.0
						} else {
							clamp_f64(Math.phi_diff(a, standardize(x, mean, std_dev)) / mass, 0.0, 1.0)
						},
				)
		}

	## Normal distribution `N(mean, std_dev^2)` with optional truncation bounds.
	##
	## Returns `Err(InvalidParams)` if `mean` is non-finite, `std_dev <= 0`, or `bounds`
	## is invalid; returns `Err(TruncationMassTooSmall)` if the truncated probability
	## mass is below `1e-12`.
	##
	## ```roc
	## latency_ms = Distributions.normal(
	##     Random.unit_open_f64,
	##     { mean: 50.0, std_dev: 8.0 },
	## )?
	## ```
	normal : Generator(state, F64), NormalConfig -> Try(Generator(state, F64), [InvalidParams, TruncationMassTooSmall])
	normal = |open_f64, config|
		match compile_normal(config)? {
			NormalUnbounded({ mean, std_dev }) =>
				Ok(
					|state| {
						{ value: u, state: next_state } = open_f64(state)
						{ value: normal_value(mean, std_dev, norm_inv_clamped(u)), state: next_state }
					},
				)
			NormalTruncated({ mean, std_dev, lo, hi, a, b, f_lo, s_hi, mass }) =>
				Ok(
					|state| {
						{ value: u, state: next_state } = open_f64(state)
						z = truncated_normal_z(u, a, b, f_lo, s_hi, mass)
						{ value: clamp_f64(normal_value(mean, std_dev, z), lo, hi), state: next_state }
					},
				)
		}

	## Return a function that maps a probability in `(0, 1)` to a log-normal quantile.
	##
	## ```roc
	## percentile = Distributions.log_normal_quantile({ mu: 2.0, sigma: 0.5 })?
	## p90 = percentile(0.9)
	## ```
	log_normal_quantile : LogNormalConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	log_normal_quantile = |config|
		match compile_log_normal(config)? {
			LogNormalUnbounded({ mu, sigma }) =>
				Ok(|u| Math.exp(mu + sigma * norm_inv_clamped(u)))
			LogNormalTruncated({ mu, sigma, lo, hi, a, b, f_lo, s_hi, mass }) =>
				Ok(
					|u| {
						z = truncated_normal_z(u, a, b, f_lo, s_hi, mass)
						clamp_f64(Math.exp(mu + sigma * z), lo, hi)
					},
				)
		}

	## Return a function that computes `P(X <= x)` for this log-normal distribution.
	##
	## ```roc
	## cdf = Distributions.log_normal_cdf({ mu: 2.0, sigma: 0.5 })?
	## probability = cdf(10.0)
	## ```
	log_normal_cdf : LogNormalConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	log_normal_cdf = |config|
		match compile_log_normal(config)? {
			LogNormalUnbounded({ mu, sigma }) =>
				Ok(
					|x|
						if x.is_nan() {
							x
						} else if !(x > 0.0) {
							0.0
						} else if !x.is_finite() {
							1.0
						} else {
							Math.norm_cdf(((Math.ln(x) ?? -(F64.infinity)) - mu) / sigma)
						},
				)
			LogNormalTruncated({ mu, sigma, lo, hi, a, mass, .. }) =>
				Ok(
					|x|
						if x.is_nan() {
							x
						} else if x <= lo {
							0.0
						} else if x >= hi {
							1.0
						} else {
							z = ((Math.ln(x) ?? -(F64.infinity)) - mu) / sigma
							clamp_f64(Math.phi_diff(a, z) / mass, 0.0, 1.0)
						},
				)
		}

	## Log-normal distribution (`ln(X) ~ N(mu, sigma^2)`) with optional truncation bounds.
	##
	## Returns `Err(InvalidParams)` if `mu` is non-finite, `sigma <= 0`, or `bounds`
	## is invalid; returns `Err(TruncationMassTooSmall)` if the truncated probability
	## mass on `(0, +inf)` intersected with `bounds` is below `1e-12`.
	##
	## ```roc
	## size = Distributions.log_normal(Random.unit_open_f64, { mu: 2.0, sigma: 0.5 })?
	## ```
	log_normal : Generator(state, F64), LogNormalConfig -> Try(Generator(state, F64), [InvalidParams, TruncationMassTooSmall])
	log_normal = |open_f64, config|
		match compile_log_normal(config)? {
			LogNormalUnbounded({ mu, sigma }) =>
				Ok(
					|state| {
						{ value: u, state: next_state } = open_f64(state)
						{ value: Math.exp(mu + sigma * norm_inv_clamped(u)), state: next_state }
					},
				)
			LogNormalTruncated({ mu, sigma, lo, hi, a, b, f_lo, s_hi, mass }) =>
				Ok(
					|state| {
						{ value: u, state: next_state } = open_f64(state)
						z = truncated_normal_z(u, a, b, f_lo, s_hi, mass)
						{ value: clamp_f64(Math.exp(mu + sigma * z), lo, hi), state: next_state }
					},
				)
		}

	## Return a function that maps a probability in `(0, 1)` to a exponential quantile.
	##
	## ```roc
	## percentile = Distributions.exponential_quantile({ rate: 0.25 })?
	## p90 = percentile(0.9)
	## ```
	exponential_quantile : ExponentialConfig -> Try((F64 -> F64), [InvalidRate])
	exponential_quantile = |{ rate }| {
		if !rate.is_finite() or !(rate > 0.0) {
			return Err(InvalidRate)
		}
		Ok(|u| (0.0 - (Math.log1p(0.0 - clamp_open(u)) ?? 0.0)) / rate)
	}

	## Return a function that computes `P(X <= x)` for this exponential distribution.
	##
	## ```roc
	## cdf = Distributions.exponential_cdf({ rate: 0.25 })?
	## probability = cdf(2.0)
	## ```
	exponential_cdf : ExponentialConfig -> Try((F64 -> F64), [InvalidRate])
	exponential_cdf = |{ rate }| {
		if !rate.is_finite() or !(rate > 0.0) {
			return Err(InvalidRate)
		}
		Ok(
			|x|
				if x.is_nan() {
					x
				} else if !(x > 0.0) {
					0.0
				} else {
					0.0 - Math.expm1(0.0 - rate * x)
				},
		)
	}

	## Exponential distribution with rate `rate > 0` (`mean = 1 / rate`).
	##
	## Returns `Err(InvalidRate)` if `rate` is non-finite or `<= 0`.
	##
	## ```roc
	## wait = Distributions.exponential(Random.unit_open_f64, { rate: 0.25 })?
	## ```
	exponential : Generator(state, F64), ExponentialConfig -> Try(Generator(state, F64), [InvalidRate])
	exponential = |open_f64, { rate }| {
		if !rate.is_finite() or !(rate > 0.0) {
			return Err(InvalidRate)
		}
		Ok(
			|state| {
				{ value: u, state: next_state } = open_f64(state)
				{ value: (0.0 - (Math.log1p(0.0 - clamp_open(u)) ?? 0.0)) / rate, state: next_state }
			},
		)
	}

	## Return a function that maps a probability in `(0, 1)` to a triangular quantile.
	##
	## ```roc
	## percentile = Distributions.triangular_quantile({ lo: 1.0, mode: 3.0, hi: 8.0 })?
	## p90 = percentile(0.9)
	## ```
	triangular_quantile : TriangularConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	triangular_quantile = |config|
		match compile_triangular_quantile(config)? {
			TriUnbounded({ lo, hi, span, fc, rc }) =>
				Ok(
					|u| {
						u0 = clamp_open(u)
						x =
							if u0 < fc {
								lo + span * sqrt_pos(u0 * fc)
							} else {
								hi - span * sqrt_pos((1.0 - u0) * rc)
							}
						clamp_f64(x, lo, hi)
					},
				)
			TriTruncated({ lo, hi, span, fc, rc, t_lo, t_hi, f_lo, s_hi, mass }) =>
				Ok(
					|u| {
						u0 = clamp_open(u)
						up = f_lo + u0 * mass
						x =
							if up < fc {
								lo + span * sqrt_pos(up * fc)
							} else {
								q = s_hi + (1.0 - u0) * mass
								hi - span * sqrt_pos(q * rc)
							}
						clamp_f64(x, t_lo, t_hi)
					},
				)
		}

	## Return a function that computes `P(X <= x)` for this triangular distribution.
	##
	## ```roc
	## cdf = Distributions.triangular_cdf({ lo: 1.0, mode: 3.0, hi: 8.0 })?
	## probability = cdf(4.0)
	## ```
	triangular_cdf : TriangularConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	triangular_cdf = |{ lo, hi, mode, bounds }| {
		if !lo.is_finite() or !hi.is_finite() or !mode.is_finite() or !(lo < hi) or mode < lo or mode > hi {
			return Err(InvalidParams)
		}
		span = hi - lo
		if !span.is_finite() {
			return Err(InvalidParams)
		}
		(b_lo, b_hi) = parse_bounds(bounds)?
		t_lo = max_f64(lo, b_lo)
		t_hi = min_f64(hi, b_hi)
		if !(t_lo < t_hi) {
			return Err(TruncationMassTooSmall)
		}
		mass = tri_mass(t_lo, t_hi, lo, hi, mode, span)
		if !(mass >= min_truncation_mass) {
			return Err(TruncationMassTooSmall)
		}
		Ok(
			|x|
				if x.is_nan() {
					x
				} else if x <= t_lo {
					0.0
				} else if x >= t_hi {
					1.0
				} else {
					clamp_f64(tri_mass(t_lo, x, lo, hi, mode, span) / mass, 0.0, 1.0)
				},
		)
	}

	## Triangular distribution on `[lo, hi]` with peak at `mode` (`lo <= mode <= hi`, `lo < hi`).
	##
	## Returns `Err(InvalidParams)` if parameters or `bounds` are invalid; returns
	## `Err(TruncationMassTooSmall)` if the surviving mass is below `1e-12`.
	##
	## ```roc
	## duration = Distributions.triangular(
	##     Random.unit_open_f64,
	##     { lo: 1.0, mode: 3.0, hi: 8.0 },
	## )?
	## ```
	triangular : Generator(state, F64), TriangularConfig -> Try(Generator(state, F64), [InvalidParams, TruncationMassTooSmall])
	triangular = |open_f64, config|
		match compile_triangular_quantile(config)? {
			TriUnbounded({ lo, hi, span, fc, rc }) =>
				Ok(
					|state| {
						{ value: u, state: next_state } = open_f64(state)
						u0 = clamp_open(u)
						x =
							if u0 < fc {
								lo + span * sqrt_pos(u0 * fc)
							} else {
								hi - span * sqrt_pos((1.0 - u0) * rc)
							}
						{ value: clamp_f64(x, lo, hi), state: next_state }
					},
				)
			TriTruncated({ lo, hi, span, fc, rc, t_lo, t_hi, f_lo, s_hi, mass }) =>
				Ok(
					|state| {
						{ value: u, state: next_state } = open_f64(state)
						u0 = clamp_open(u)
						up = f_lo + u0 * mass
						x =
							if up < fc {
								lo + span * sqrt_pos(up * fc)
							} else {
								q = s_hi + (1.0 - u0) * mass
								hi - span * sqrt_pos(q * rc)
							}
						{ value: clamp_f64(x, t_lo, t_hi), state: next_state }
					},
				)
		}

	## Return a function that maps a probability in `(0, 1)` to a pert quantile.
	##
	## ```roc
	## percentile = Distributions.pert_quantile({ lo: 2.0, mode: 4.0, hi: 12.0 })?
	## p90 = percentile(0.9)
	## ```
	pert_quantile : PertConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	pert_quantile = |config| {
		params = compile_pert_quantile(config)?
		Ok(|u| pert_quantile_at(params, u))
	}

	## Return a function that computes `P(X <= x)` for this pert distribution.
	##
	## ```roc
	## cdf = Distributions.pert_cdf({ lo: 2.0, mode: 4.0, hi: 12.0 })?
	## probability = cdf(6.0)
	## ```
	pert_cdf : PertConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	pert_cdf = |config| {
		{ lo, hi, span, t_lo, t_hi, alpha, beta_param, log_beta, f_lo, s_lo, mass, interpolation, .. } = compile_pert_quantile(config)?
		match interpolation {
			NearUniform(slope) => return Ok(
				|x| {
					t = clamp_f64((x - t_lo) / (t_hi - t_lo), 0.0, 1.0)
					t - slope * t * (1.0 - t)
				},
			)
			General => {}
		}
		Ok(
			|x|
				if x.is_nan() {
					x
				} else if x <= t_lo {
					0.0
				} else if x >= t_hi {
					1.0
				} else if f_lo > 0.5 {
					s = pert_beta_cdf((hi - x) / span, beta_param, alpha, log_beta)
					clamp_f64((s_lo - s) / mass, 0.0, 1.0)
				} else {
					f = pert_beta_cdf((x - lo) / span, alpha, beta_param, log_beta)
					clamp_f64((f - f_lo) / mass, 0.0, 1.0)
				},
		)
	}

	## Draw a value in `[lo, hi]` with the most likely value at `mode`.
	## Larger positive values of `lambda` concentrate draws near the mode.
	## It defaults to 4.
	##
	## Unbounded sampling uses a scaled beta draw. Truncation uses the
	## inverse CDF. To map a single probability to an untruncated estimate,
	## use `pert_quantile`.
	##
	## ```roc
	## hours = Distributions.pert(
	##     Random.unit_open_f64,
	##     { lo: 2.0, mode: 4.0, hi: 12.0 },
	## )?
	## ```
	pert : Generator(state, F64), PertConfig -> Try(Generator(state, F64), [InvalidParams, TruncationMassTooSmall])
	pert = |open_f64, config| {
		{ lo, mode, hi, lambda, bounds } = config
		if !lo.is_finite() or !mode.is_finite() or !hi.is_finite() or !lambda.is_finite() {
			return Err(InvalidParams)
		}
		if !(lo < hi) or mode < lo or mode > hi or !(lambda > 0.0) {
			return Err(InvalidParams)
		}
		span = hi - lo
		if !span.is_finite() {
			return Err(InvalidParams)
		}
		(b_lo, b_hi) = parse_bounds(bounds)?
		t_lo = max_f64(lo, b_lo)
		t_hi = min_f64(hi, b_hi)
		if !(t_lo < t_hi) {
			return Err(TruncationMassTooSmall)
		}
		if t_lo <= lo and t_hi >= hi {
			alpha = 1.0 + lambda * ((mode - lo) / span)
			beta_param = 1.0 + lambda * ((hi - mode) / span)
			if !alpha.is_finite() or !beta_param.is_finite() {
				return Err(InvalidParams)
			}
			if alpha == 1.0 and beta_param == 1.0 {
				return Ok(
					|state| {
						{ value: t, state: next_state } = open_f64(state)
						{ value: clamp_f64(lo + span * t, lo, hi), state: next_state }
					},
				)
			}
			d1 = alpha - (1.0 / 3.0)
			c1 = 1.0 / sqrt_pos(9.0 * d1)
			d2 = beta_param - (1.0 / 3.0)
			c2 = 1.0 / sqrt_pos(9.0 * d2)
			return Ok(
				|state| {
					{ value: t, state: next_state } = draw_beta_ge1(open_f64, state, alpha, d1, c1, beta_param, d2, c2)
					{ value: clamp_f64(lo + span * t, lo, hi), state: next_state }
				},
			)
		}
		params = compile_pert_quantile(config)?
		Ok(
			|state| {
				{ value: u, state: next_state } = open_f64(state)
				{ value: pert_quantile_at(params, u), state: next_state }
			},
		)
	}

	## Gamma distribution with `shape > 0` and `scale > 0` (`mean = shape * scale`).
	##
	## Uses Marsaglia-Tsang (2000) with the `u^(1/shape)` boost for `shape < 1`.
	## Returns `Err(InvalidParams)` if `shape` or `scale` is non-finite or `<= 0`.
	##
	## ```roc
	## amount = Distributions.gamma(Random.unit_open_f64, { shape: 2.5, scale: 4.0 })?
	## ```
	gamma : Generator(state, F64), GammaConfig -> Try(Generator(state, F64), [InvalidParams])
	gamma = |open_f64, { shape, scale }| {
		if !shape.is_finite() or !scale.is_finite() or !(shape > 0.0) or !(scale > 0.0) {
			return Err(InvalidParams)
		}
		if shape == 1.0 {
			return Ok(
				|state| {
					{ value: u, state: next_state } = open_f64(state)
					{ value: (0.0 - (Math.log1p(0.0 - clamp_open(u)) ?? 0.0)) * scale, state: next_state }
				},
			)
		}
		if shape > 1.0 {
			d = shape - (1.0 / 3.0)
			c = 1.0 / sqrt_pos(9.0 * d)
			Ok(
				|state| {
					{ value: g, state: next_state } = draw_gamma_ge1(open_f64, state, d, c)
					{ value: g * scale, state: next_state }
				},
			)
		} else {
			d = (shape + 1.0) - (1.0 / 3.0)
			c = 1.0 / sqrt_pos(9.0 * d)
			Ok(
				|state| {
					{ value: g, state: state2 } = draw_gamma_ge1(open_f64, state, d, c)
					{ value: u, state: state3 } = open_f64(state2)
					exponent = (Math.ln(clamp_open(u)) ?? 0.0) / shape
					# A subnormal boost can lose all precision before a large
					# scale brings the final result back into range.
					value = if exponent < -700.0 and scale > 1.0 {
						Math.exp(exponent + (Math.ln(scale) ?? 0.0) + (Math.ln(g) ?? -(F64.infinity)))
					} else {
						g * Math.exp(exponent) * scale
					}
					{ value, state: state3 }
				},
			)
		}
	}

	## Beta distribution on `(0, 1)` with `alpha > 0` and `beta > 0`.
	##
	## Samples via a ratio of independent Gamma draws (`g1 / (g1 + g2)`), switching to
	## log-space when either shape is `< 1` to avoid `0 / 0` underflow.
	## For extreme shapes, rounding in binary64 can produce exactly `0` or `1`.
	## Returns `Err(InvalidParams)` if `alpha` or `beta` is non-finite or `<= 0`.
	##
	## ```roc
	## click_rate = Distributions.beta(
	##     Random.unit_open_f64,
	##     { alpha: 2.0, beta: 8.0 },
	## )?
	## ```
	beta : Generator(state, F64), BetaConfig -> Try(Generator(state, F64), [InvalidParams])
	beta = |open_f64, { alpha, beta: beta_param }| {
		if !alpha.is_finite() or !beta_param.is_finite() or !(alpha > 0.0) or !(beta_param > 0.0) {
			return Err(InvalidParams)
		}
		Ok(beta_unit_gen(open_f64, alpha, beta_param))
	}

	# --------------------------------------------------------------------------
	# Discrete count distributions & compiled CountTables
	# --------------------------------------------------------------------------

	## Compile a table of event counts. With `lambda: 0.0`, the only
	## possible count is zero. A positive `min` then gives `Err(EmptySupport)`.
	##
	## ```roc
	## table = Distributions.poisson_table({ lambda: 3.5 })?
	## median = table.sample_u(0.5)
	## ```
	poisson_table : PoissonConfig -> Try(CountTable, [InvalidParams, EmptySupport, SupportTooWide])
	poisson_table = |{ lambda, min, max }| {
		if !lambda.is_finite() or lambda < 0.0 {
			return Err(InvalidParams)
		}
		if min > max {
			return Err(EmptySupport)
		}
		if lambda == 0.0 {
			if min > 0 {
				return Err(EmptySupport)
			}
			return Ok(CountTable.({ lo: 0, hi: 0, n_low: 0, cdf: [1.0] }))
		}
		if lambda >= two_pow_64 and max == U64.highest {
			return Err(SupportTooWide)
		}
		build_count_table(Poisson(lambda), min, max)
	}

	## Poisson distribution with rate `lambda >= 0`, truncated to `[min, max]`.
	##
	## Precomputes a mode-centred normalized CDF table (capped at `1_048_576` entries)
	## and samples in `O(log K)` time via binary search.
	##
	## ```roc
	## arrivals = Distributions.poisson(Random.unit_open_f64, { lambda: 3.5 })?
	## ```
	poisson : Generator(state, F64), PoissonConfig -> Try(Generator(state, U64), [InvalidParams, EmptySupport, SupportTooWide])
	poisson = |open_f64, config| Ok(poisson_table(config)?.generator(open_f64))

	## Compile a negative binomial count table. Set `dispersion` to zero
	## for the Poisson limit. With a large mean, even small positive dispersion
	## can widen the table past `1_048_576` entries and give `Err(SupportTooWide)`.
	##
	## ```roc
	## table = Distributions.neg_bin_table({ mean: 8.0, dispersion: 0.25 })?
	## median = table.sample_u(0.5)
	## ```
	neg_bin_table : NegBinConfig -> Try(CountTable, [InvalidParams, EmptySupport, SupportTooWide])
	neg_bin_table = |{ mean, dispersion, min, max }| {
		if !mean.is_finite() or !dispersion.is_finite() or !(mean > 0.0) or dispersion < 0.0 {
			return Err(InvalidParams)
		}
		if min > max {
			return Err(EmptySupport)
		}
		# The variance multiplier is 1 + dispersion * mean. Even a tiny
		# positive dispersion can matter when the mean is large.
		family = if (dispersion == 0.0) Poisson(mean) else NegBin(mean, dispersion)
		if mean >= two_pow_64 and max == U64.highest {
			return Err(SupportTooWide)
		}
		build_count_table(family, min, max)
	}

	## Count events when the variance can exceed the mean.
	## In the NB2 model, variance is `mean + dispersion * mean^2`.
	## The mean must be positive and dispersion non-negative.
	## Zero dispersion gives a Poisson distribution with the same mean.
	##
	## ```roc
	## arrivals = Distributions.neg_bin(
	##     Random.unit_open_f64,
	##     { mean: 8.0, dispersion: 0.25 },
	## )?
	## ```
	neg_bin : Generator(state, F64), NegBinConfig -> Try(Generator(state, U64), [InvalidParams, EmptySupport, SupportTooWide])
	neg_bin = |open_f64, config| Ok(neg_bin_table(config)?.generator(open_f64))

	## Compile a table of success counts. Both truncation bounds include
	## their endpoints. If no possible count remains, the constructor
	## returns `Err(EmptySupport)`.
	##
	## ```roc
	## table = Distributions.binomial_table({ trials: 10, probability: 0.5 })?
	## median = table.sample_u(0.5)
	## ```
	binomial_table : BinomialConfig -> Try(CountTable, [InvalidParams, EmptySupport, SupportTooWide])
	binomial_table = |{ trials, probability, min, max }| {
		if !probability.is_finite() or probability < 0.0 or probability > 1.0 {
			return Err(InvalidParams)
		}
		hi = min_u64(max, trials)
		if min > hi {
			return Err(EmptySupport)
		}
		if trials == 0 or probability == 0.0 {
			if min > 0 {
				return Err(EmptySupport)
			}
			return Ok(CountTable.({ lo: 0, hi: 0, n_low: 0, cdf: [1.0] }))
		}
		if probability == 1.0 {
			if trials < min or trials > hi {
				return Err(EmptySupport)
			}
			return Ok(CountTable.({ lo: trials, hi: trials, n_low: trials, cdf: [1.0] }))
		}
		odds = probability / (1.0 - probability)
		build_count_table(Binomial(trials, probability, odds), min, hi)
	}

	## Binomial distribution `Bin(trials, probability)`, truncated to `[min, max]`.
	##
	## ```roc
	## heads = Distributions.binomial(
	##     Random.unit_open_f64,
	##     { trials: 10, probability: 0.5 },
	## )?
	## ```
	binomial : Generator(state, F64), BinomialConfig -> Try(Generator(state, U64), [InvalidParams, EmptySupport, SupportTooWide])
	binomial = |open_f64, config| Ok(binomial_table(config)?.generator(open_f64))

	# --------------------------------------------------------------------------
	# Piecewise quantile interpolation
	# --------------------------------------------------------------------------

	## Return a function that maps a probability in `(0, 1)` to a custom quantile.
	##
	## ```roc
	## knots = [{ p: 0.25, value: 2.0 }, { p: 0.75, value: 6.0 }]
	## percentile = Distributions.quantiles_quantile({ knots: knots })?
	## p90 = percentile(0.9)
	## ```
	quantiles_quantile : QuantilesConfig -> Try((F64 -> F64), [InvalidKnots, InvalidParams, InfiniteTailVariance, TruncationMassTooSmall])
	quantiles_quantile = |config|
		match compile_quantiles(config)? {
			QuantilesUnbounded(table) =>
				Ok(|u| q_inv(table, clamp_open(u), 1.0 - clamp_open(u)))
			QuantilesUpperExp({ lo, hi, pm, ym, s_u_1mp, log_scale, surv_hi, mass, .. }) =>
				Ok(
					|u| {
						q = surv_hi + (1.0 - clamp_open(u)) * mass
						y_out = ym - (Math.ln(q / (1.0 - pm)) ?? 0.0) * s_u_1mp
						x_out = if (log_scale) Math.exp(y_out) else y_out
						clamp_f64(x_out, lo, hi)
					},
				)
			QuantilesTruncated({ table, lo, hi, f_lo, s_hi, mass }) =>
				Ok(
					|u| {
						u0 = clamp_open(u)
						up = f_lo + u0 * mass
						q = s_hi + (1.0 - u0) * mass
						clamp_f64(q_inv(table, up, q), lo, hi)
					},
				)
		}

	## Return a function that computes `P(X <= x)` for this custom distribution.
	##
	## ```roc
	## knots = [{ p: 0.25, value: 2.0 }, { p: 0.75, value: 6.0 }]
	## cdf = Distributions.quantiles_cdf({ knots: knots })?
	## probability = cdf(4.0)
	## ```
	quantiles_cdf : QuantilesConfig -> Try((F64 -> F64), [InvalidKnots, InvalidParams, InfiniteTailVariance, TruncationMassTooSmall])
	quantiles_cdf = |config|
		match compile_quantiles(config)? {
			QuantilesUnbounded(table) =>
				Ok(|x| if (x.is_nan()) x else q_cdf(table, x))
			QuantilesUpperExp({ lo, hi, pm, ym, s_u_1mp, log_scale, surv_lo, mass, .. }) =>
				Ok(
					|x|
						if x.is_nan() {
							x
						} else if x <= lo {
							0.0
						} else if x >= hi {
							1.0
						} else {
							y_x = if (log_scale) (Math.ln(x) ?? -(F64.infinity)) else x
							surv_x = (1.0 - pm) * Math.exp(0.0 - (y_x - ym) / s_u_1mp)
							clamp_f64((surv_lo - surv_x) / mass, 0.0, 1.0)
						},
				)
			QuantilesTruncated({ table, lo, hi, f_lo, mass, .. }) =>
				Ok(
					|x|
						if x.is_nan() {
							x
						} else if x <= lo {
							0.0
						} else if x >= hi {
							1.0
						} else {
							clamp_f64((q_cdf(table, x) - f_lo) / mass, 0.0, 1.0)
						},
				)
		}

	## Distribution defined by piecewise-linear quantile knots with linear or
	## exponential tails, optional log-scale interpolation, and optional truncation.
	##
	## ```roc
	## knots = [{ p: 0.25, value: 2.0 }, { p: 0.75, value: 6.0 }]
	## estimate = Distributions.quantiles(Random.unit_open_f64, { knots: knots })?
	## ```
	quantiles : Generator(state, F64), QuantilesConfig -> Try(Generator(state, F64), [InvalidKnots, InvalidParams, InfiniteTailVariance, TruncationMassTooSmall])
	quantiles = |open_f64, config|
		match compile_quantiles(config)? {
			QuantilesUnbounded({ knots, p1, pm, v1, vm, y1, ym, s_l, s_u, s_l_p1, s_u_1mp, log_scale, tails }) => {
				m = knots.len()
				Ok(
					|state| {
						{ value: raw_u, state: next_state } = open_f64(state)
						u = clamp_open(raw_u)
						val =
							if u < p1 {
								y =
									match tails {
										Exponential => y1 + (Math.ln(u / p1) ?? -(F64.infinity)) * s_l_p1
										Linear => y1 + (u - p1) * s_l
									}
								if (log_scale) Math.exp(y) else y
							} else if u > pm {
								y =
									match tails {
										Exponential => ym - (Math.ln((1.0 - u) / (1.0 - pm)) ?? -(F64.infinity)) * s_u_1mp
										Linear => ym + (u - pm) * s_u
									}
								if (log_scale) Math.exp(y) else y
							} else {
								var $b_lo = 0.U64
								var $b_hi = m
								while $b_lo < $b_hi {
									mid = $b_lo + ($b_hi - $b_lo) // 2
									kp = match knots.get(mid) {
										Ok(k) => k.p
										Err(OutOfBounds) => 0.0
									}
									if kp > u {
										$b_hi = mid
									} else {
										$b_lo = mid + 1
									}
								}
								raw_i = if ($b_lo == 0) 0 else $b_lo - 1
								i = if (raw_i + 2 > m) m - 2 else raw_i
								ka = match knots.get(i) {
									Ok(k) => k
									Err(OutOfBounds) => { p: p1, v: v1, y: y1 }
								}
								kb = match knots.get(i + 1) {
									Ok(k) => k
									Err(OutOfBounds) => { p: pm, v: vm, y: ym }
								}
								if u == ka.p {
									ka.v
								} else if u == kb.p {
									kb.v
								} else {
									y = interpolate_y(u, ka.p, kb.p, ka.y, kb.y)
									if (log_scale) Math.exp(y) else y
								}
							}
						{ value: val, state: next_state }
					},
				)
			}
			QuantilesUpperExp({ lo, hi, pm, ym, s_u_1mp, log_scale, surv_hi, mass, .. }) =>
				Ok(
					|state| {
						{ value: u, state: next_state } = open_f64(state)
						q = surv_hi + (1.0 - clamp_open(u)) * mass
						y_out = ym - (Math.ln(q / (1.0 - pm)) ?? 0.0) * s_u_1mp
						x_out = if (log_scale) Math.exp(y_out) else y_out
						{ value: clamp_f64(x_out, lo, hi), state: next_state }
					},
				)
			QuantilesTruncated({ table: { knots, p1, pm, v1, vm, y1, ym, s_l, s_u, s_l_p1, s_u_1mp, log_scale, tails }, lo, hi, f_lo, s_hi, mass }) => {
				m = knots.len()
				Ok(
					|state| {
						{ value: raw_u, state: next_state } = open_f64(state)
						u0 = clamp_open(raw_u)
						u = f_lo + u0 * mass
						q = s_hi + (1.0 - u0) * mass
						val =
							if u < p1 {
								y =
									match tails {
										Exponential => y1 + (Math.ln(u / p1) ?? -(F64.infinity)) * s_l_p1
										Linear => y1 + (u - p1) * s_l
									}
								if (log_scale) Math.exp(y) else y
							} else if u > pm {
								y =
									match tails {
										Exponential => ym - (Math.ln(q / (1.0 - pm)) ?? -(F64.infinity)) * s_u_1mp
										Linear => ym + (u - pm) * s_u
									}
								if (log_scale) Math.exp(y) else y
							} else {
								var $b_lo = 0.U64
								var $b_hi = m
								while $b_lo < $b_hi {
									mid = $b_lo + ($b_hi - $b_lo) // 2
									kp = match knots.get(mid) {
										Ok(k) => k.p
										Err(OutOfBounds) => 0.0
									}
									if kp > u {
										$b_hi = mid
									} else {
										$b_lo = mid + 1
									}
								}
								raw_i = if ($b_lo == 0) 0 else $b_lo - 1
								i = if (raw_i + 2 > m) m - 2 else raw_i
								ka = match knots.get(i) {
									Ok(k) => k
									Err(OutOfBounds) => { p: p1, v: v1, y: y1 }
								}
								kb = match knots.get(i + 1) {
									Ok(k) => k
									Err(OutOfBounds) => { p: pm, v: vm, y: ym }
								}
								if u == ka.p {
									ka.v
								} else if u == kb.p {
									kb.v
								} else {
									y = interpolate_y(u, ka.p, kb.p, ka.y, kb.y)
									if (log_scale) Math.exp(y) else y
								}
							}
						{ value: clamp_f64(val, lo, hi), state: next_state }
					},
				)
			}
		}

	# --------------------------------------------------------------------------
	# Weighted mixture of generators
	# --------------------------------------------------------------------------

	## Select a generator by weight in `O(log K)` time, then run it.
	## Each weight must be finite and non-negative. The sum must be
	## finite and positive. Otherwise the result is `Err(InvalidWeights)`.
	##
	## ```roc
	## short = { weight: 3.0, generator: Random.u8 }
	## long = { weight: 1.0, generator: Random.static(255.U8) }
	## sizes = Distributions.weighted(Random.unit_open_f64, short, [long])?
	## ```
	weighted : Generator(state, F64), { weight : F64, generator : Generator(state, a) }, List({ weight : F64, generator : Generator(state, a) }) -> Try(Generator(state, a), [InvalidWeights])
	weighted = |open_f64, first, rest| {
		if !first.weight.is_finite() or first.weight < 0.0 {
			return Err(InvalidWeights)
		}
		var $total = first.weight
		var $pos_count = if (first.weight > 0.0) 1.U64 else 0.U64
		for entry in rest {
			if !entry.weight.is_finite() or entry.weight < 0.0 {
				return Err(InvalidWeights)
			}
			if entry.weight > 0.0 {
				$total = $total + entry.weight
				$pos_count = $pos_count + 1
			}
		}
		if !$total.is_finite() or !($total > 0.0) or $pos_count == 0 {
			return Err(InvalidWeights)
		}

		total = $total
		pos_count = $pos_count
		var $cum = List.with_capacity(pos_count)
		var $gens = List.with_capacity(pos_count)
		var $run = 0.0
		var $seen = 0.U64

		if first.weight > 0.0 {
			$run = first.weight
			$seen = 1
			c = if ($seen == pos_count) 1.0 else min_f64($run / total, 1.0)
			$cum = $cum.append(c)
			$gens = $gens.append(first.generator)
		}

		for entry in rest {
			if entry.weight > 0.0 {
				$run = $run + entry.weight
				$seen = $seen + 1
				c = if ($seen == pos_count) 1.0 else min_f64($run / total, 1.0)
				$cum = $cum.append(c)
				$gens = $gens.append(entry.generator)
			}
		}

		cum = $cum
		match $gens {
			[] => Err(InvalidWeights)
			[.. as prefix, last] => Ok(
				|state| {
					{ value: u, state: state2 } = open_f64(state)
					gen = prefix.get(Core.upper_bound_f64(cum, u)) ?? last
					gen(state2)
				},
			)
		}
	}

	## Sample from a list of weighted generators, returning `Err(ListWasEmpty)` if the
	## list is empty or `Err(InvalidWeights)` if the weights are invalid.
	##
	## ```roc
	## entries = [
	##     { weight: 3.0, generator: Random.static(0.0) },
	##     { weight: 1.0, generator: Random.f64(1.0, 10.0)? },
	## ]
	## rain_mm = Distributions.weighted_try(Random.unit_open_f64, entries)?
	## ```
	weighted_try : Generator(state, F64), List({ weight : F64, generator : Generator(state, a) }) -> Try(Generator(state, a), [ListWasEmpty, InvalidWeights])
	weighted_try = |open_f64, entries|
		match entries {
			[] => Err(ListWasEmpty)
			[first, .. as rest] =>
				match weighted(open_f64, first, rest) {
					Ok(gen) => Ok(gen)
					Err(InvalidWeights) => Err(InvalidWeights)
				}
		}
}

# ==============================================================================
# Private constants & numeric utilities
# ==============================================================================

# 2^-53 and 1 - 2^-53: full 53-bit open-interval endpoints.
u_min : F64
u_min = F64.from_bits(0x3ca0_0000_0000_0000)

u_max : F64
u_max = 1.0 - F64.from_bits(0x3ca0_0000_0000_0000)

# Minimum surviving probability mass accepted for truncated inverse-CDF sampling.
min_truncation_mass : F64
min_truncation_mass = 1e-12

# Exact 2^64 boundary for guarding F64 -> U64 conversions.
two_pow_64 : F64
two_pow_64 = F64.from_bits(0x43f0_0000_0000_0000)

# Maximum tabulated support size for discrete count distributions.
count_cap : U64
count_cap = 1_048_576

# Keep omission below 1e-10 of the smallest open uniform, even when a
# discrete quantile sits very close to a cumulative probability boundary.
count_tail_eps : F64
count_tail_eps = 1e-26

clamp_open : F64 -> F64
clamp_open = |u|
	if u <= 0.0 {
		u_min
	} else if u > u_max {
		u_max
	} else {
		u
	}

norm_inv_clamped : F64 -> F64
norm_inv_clamped = |u| Math.norm_inv_cdf(clamp_open(u)) ?? 0.0

min_f64 : F64, F64 -> F64
min_f64 = |a, b| if (a < b) a else b

max_f64 : F64, F64 -> F64
max_f64 = |a, b| if (a > b) a else b

abs_f64 : F64 -> F64
abs_f64 = |x| if (x < 0.0) 0.0 - x else x

clamp_f64 : F64, F64, F64 -> F64
clamp_f64 = |x, lo, hi|
	if x < lo {
		lo
	} else if x > hi {
		hi
	} else {
		x
	}

min_u64 : U64, U64 -> U64
min_u64 = |a, b| if (a < b) a else b

clamp_u64 : U64, U64, U64 -> U64
clamp_u64 = |x, lo, hi|
	if x < lo {
		lo
	} else if x > hi {
		hi
	} else {
		x
	}

# Safe floor of a non-negative F64 into U64 (saturates at 0 and U64.highest).
f64_floor_to_u64 : F64 -> U64
f64_floor_to_u64 = |x|
	if !x.is_finite() {
		if (x > 0.0) U64.highest else 0
	} else if x <= 0.0 {
		0
	} else if x >= two_pow_64 {
		U64.highest
	} else {
		x.to_u64_wrap()
	}

# Hardware IEEE 754 square root for x > 0, returning 0.0 for x <= 0 or NaN.
sqrt_pos : F64 -> F64
sqrt_pos = |x| if (x > 0.0) x.sqrt() else 0.0

parse_bounds : Distributions.Bounds -> Try((F64, F64), [InvalidParams])
parse_bounds = |bounds|
	match bounds {
		Unbounded => Ok((-(F64.infinity), F64.infinity))
		Above(lo) =>
			if lo.is_nan() or lo == F64.infinity {
				Err(InvalidParams)
			} else {
				Ok((lo, F64.infinity))
			}
		Below(hi) =>
			if hi.is_nan() or hi == -(F64.infinity) {
				Err(InvalidParams)
			} else {
				Ok((-(F64.infinity), hi))
			}
		Between({ lo, hi }) =>
			if lo.is_nan() or hi.is_nan() or !(lo < hi) {
				Err(InvalidParams)
			} else {
				Ok((lo, hi))
			}
	}

# ==============================================================================
# Compiled continuous distribution parameters
# ==============================================================================

# Truncation rescales the input uniform. The resulting probability can be as
# small as 2^-53 * min_truncation_mass. Evaluate the smaller tail directly,
# even when the interval straddles zero, without reapplying the uniform clamp.
truncated_normal_z : F64, F64, F64, F64, F64, F64 -> F64
truncated_normal_z = |raw_u, a, b, f_lo, s_hi, mass| {
	u = clamp_open(raw_u)
	# When both CDF endpoints nearly coincide, invert the local density
	# expansion instead. The first correction uses phi'(a)/phi(a) = -a.
	width = b - a
	if width < 1e-7 {
		return a + width * u * (1.0 - 0.5 * a * width * (1.0 - u))
	}
	p = f_lo + u * mass
	if p <= 0.5 {
		normal_tail_quantile(p)
	} else {
		0.0 - normal_tail_quantile(s_hi + (1.0 - u) * mass)
	}
}

# The derivative of the inverse normal CDF is 1 / phi(z).
normal_tail_quantile : F64 -> F64
normal_tail_quantile = |p| {
	q = probability_anchor(p)
	z = Math.norm_inv_cdf(q) ?? 0.0
	if (p == q) z else z + (p - q) * 2.5066282746310005 * Math.exp(0.5 * z * z)
}

normal_value : F64, F64, F64 -> F64
normal_value = |mean, std_dev, z| {
	offset = std_dev * z
	if (offset.is_finite()) mean + offset else std_dev * (z + mean / std_dev)
}

standardize : F64, F64, F64 -> F64
standardize = |x, mean, std_dev| {
	delta = x - mean
	if (delta.is_finite()) delta / std_dev else x / std_dev - mean / std_dev
}

CompiledNormal : [
	NormalUnbounded({ mean : F64, std_dev : F64 }),
	NormalTruncated({ mean : F64, std_dev : F64, lo : F64, hi : F64, a : F64, b : F64, f_lo : F64, s_hi : F64, mass : F64 }),
]

compile_normal : Distributions.NormalConfig -> Try(CompiledNormal, [InvalidParams, TruncationMassTooSmall])
compile_normal = |{ mean, std_dev, bounds }| {
	if !mean.is_finite() or !std_dev.is_finite() or !(std_dev > 0.0) {
		return Err(InvalidParams)
	}
	(lo, hi) = parse_bounds(bounds)?
	if !lo.is_finite() and !hi.is_finite() {
		return Ok(NormalUnbounded({ mean, std_dev }))
	}
	a = if (lo.is_finite()) standardize(lo, mean, std_dev) else -(F64.infinity)
	b = if (hi.is_finite()) standardize(hi, mean, std_dev) else F64.infinity
	mass = Math.phi_diff(a, b)
	if !(mass >= min_truncation_mass) {
		return Err(TruncationMassTooSmall)
	}
	f_lo = Math.norm_cdf(a)
	s_hi = Math.norm_cdf(0.0 - b)
	Ok(NormalTruncated({ mean, std_dev, lo, hi, a, b, f_lo, s_hi, mass }))
}

CompiledLogNormal : [
	LogNormalUnbounded({ mu : F64, sigma : F64 }),
	LogNormalTruncated({ mu : F64, sigma : F64, lo : F64, hi : F64, a : F64, b : F64, f_lo : F64, s_hi : F64, mass : F64 }),
]

compile_log_normal : Distributions.LogNormalConfig -> Try(CompiledLogNormal, [InvalidParams, TruncationMassTooSmall])
compile_log_normal = |{ mu, sigma, bounds }| {
	if !mu.is_finite() or !sigma.is_finite() or !(sigma > 0.0) {
		return Err(InvalidParams)
	}
	(lo_raw, hi) = parse_bounds(bounds)?
	if lo_raw <= 0.0 and !hi.is_finite() {
		return Ok(LogNormalUnbounded({ mu, sigma }))
	}
	if !(hi > 0.0) {
		return Err(TruncationMassTooSmall)
	}
	lo = max_f64(lo_raw, 0.0)
	a = if (lo > 0.0) ((Math.ln(lo) ?? -(F64.infinity)) - mu) / sigma else -(F64.infinity)
	b = if (hi.is_finite()) ((Math.ln(hi) ?? -(F64.infinity)) - mu) / sigma else F64.infinity
	mass = Math.phi_diff(a, b)
	if !(mass >= min_truncation_mass) {
		return Err(TruncationMassTooSmall)
	}
	f_lo = Math.norm_cdf(a)
	s_hi = Math.norm_cdf(0.0 - b)
	Ok(LogNormalTruncated({ mu, sigma, lo, hi, a, b, f_lo, s_hi, mass }))
}

CompiledTriangular : [
	TriUnbounded({ lo : F64, hi : F64, span : F64, fc : F64, rc : F64 }),
	TriTruncated({ lo : F64, hi : F64, span : F64, fc : F64, rc : F64, t_lo : F64, t_hi : F64, f_lo : F64, s_hi : F64, mass : F64 }),
]

compile_triangular_quantile : Distributions.TriangularConfig -> Try(CompiledTriangular, [InvalidParams, TruncationMassTooSmall])
compile_triangular_quantile = |{ lo, hi, mode, bounds }| {
	if !lo.is_finite() or !hi.is_finite() or !mode.is_finite() or !(lo < hi) or mode < lo or mode > hi {
		return Err(InvalidParams)
	}
	span = hi - lo
	if !span.is_finite() {
		return Err(InvalidParams)
	}
	(b_lo, b_hi) = parse_bounds(bounds)?
	t_lo = max_f64(lo, b_lo)
	t_hi = min_f64(hi, b_hi)
	if !(t_lo < t_hi) {
		return Err(TruncationMassTooSmall)
	}
	left = mode - lo
	right = hi - mode
	fc = left / span
	rc = right / span

	if t_lo <= lo and t_hi >= hi {
		return Ok(TriUnbounded({ lo, hi, span, fc, rc }))
	}

	mass = tri_mass(t_lo, t_hi, lo, hi, mode, span)
	if !(mass >= min_truncation_mass) {
		return Err(TruncationMassTooSmall)
	}
	f_lo = tri_mass(lo, t_lo, lo, hi, mode, span)
	s_hi = tri_mass(t_hi, hi, lo, hi, mode, span)
	Ok(TriTruncated({ lo, hi, span, fc, rc, t_lo, t_hi, f_lo, s_hi, mass }))
}

CompiledPertQuantile : {
	interpolation : [NearUniform(F64), General],
	lo : F64,
	hi : F64,
	span : F64,
	alpha : F64,
	beta_param : F64,
	log_beta : F64,
	t_lo : F64,
	t_hi : F64,
	f_lo : F64,
	s_lo : F64,
	s_hi : F64,
	mass : F64,
}

compile_pert_quantile : Distributions.PertConfig -> Try(CompiledPertQuantile, [InvalidParams, TruncationMassTooSmall])
compile_pert_quantile = |{ lo, mode, hi, lambda, bounds }| {
	if !lo.is_finite() or !mode.is_finite() or !hi.is_finite() or !lambda.is_finite() {
		return Err(InvalidParams)
	}
	if !(lo < hi) or mode < lo or mode > hi or !(lambda > 0.0) {
		return Err(InvalidParams)
	}
	span = hi - lo
	if !span.is_finite() {
		return Err(InvalidParams)
	}
	(b_lo, b_hi) = parse_bounds(bounds)?
	t_lo = max_f64(lo, b_lo)
	t_hi = min_f64(hi, b_hi)
	if !(t_lo < t_hi) {
		return Err(TruncationMassTooSmall)
	}
	alpha = 1.0 + lambda * ((mode - lo) / span)
	beta_param = 1.0 + lambda * ((hi - mode) / span)
	if !alpha.is_finite() or !beta_param.is_finite() {
		return Err(InvalidParams)
	}
	log_beta = Math.lgamma(alpha) + Math.lgamma(beta_param) - Math.lgamma(alpha + beta_param)
	f_lo = pert_beta_cdf((t_lo - lo) / span, alpha, beta_param, log_beta)
	s_lo = pert_beta_cdf((hi - t_lo) / span, beta_param, alpha, log_beta)
	s_hi = pert_beta_cdf((hi - t_hi) / span, beta_param, alpha, log_beta)
	mass = if f_lo > 0.5 {
		s_lo - s_hi
	} else {
		pert_beta_cdf((t_hi - lo) / span, alpha, beta_param, log_beta) - f_lo
	}
	if !(mass >= min_truncation_mass) {
		return Err(TruncationMassTooSmall)
	}
	# For a very short interior interval, subtracting two nearly equal
	# beta CDFs loses precision. Integrate the first-order density in
	# local coordinates when both the distance ratios and their products
	# with the exponents are small enough for second-order terms < 1e-14.
	width = t_hi - t_lo
	interpolation = if width * alpha < 1e-7 * (t_lo - lo) and width * beta_param < 1e-7 * (hi - t_lo) {
		l = (alpha - 1.0) * (width / (t_lo - lo))
		r = (beta_param - 1.0) * (width / (hi - t_lo))
		NearUniform(0.5 * (l - r))
	} else {
		General
	}
	Ok({ lo, hi, span, alpha, beta_param, log_beta, t_lo, t_hi, f_lo, s_lo, s_hi, mass, interpolation })
}

# Compute nearby arguments from a shared value and a local derivative.
# Retaining 32 fraction bits keeps the step below 2^-32 of the distance
# to either endpoint. For moderate shapes the quadratic term is smaller
# than binary64 roundoff. This avoids subtracting independently rounded
# continued fractions for inputs only a few representable steps apart.
probability_anchor : F64 -> F64
probability_anchor = |x| {
	d = if (x <= 0.5) x else 1.0 - x
	if (d <= 1e-12) return x
	base = F64.from_bits(d.to_bits().bitwise_and(0xffff_ffff_fff0_0000))
	if (x <= 0.5) base else 1.0 - base
}

pert_anchor : F64, F64, F64 -> F64
pert_anchor = |x, a, b| if (a == 1.0 or b == 1.0 or a >= 16.0 or b >= 16.0) x else probability_anchor(x)

beta_pdf : F64, F64, F64, F64 -> F64
beta_pdf = |x, a, b, log_beta|
	Math.exp((a - 1.0) * (Math.ln(x) ?? -(F64.infinity)) + (b - 1.0) * (Math.log1p(0.0 - x) ?? -(F64.infinity)) - log_beta)

pert_beta_cdf : F64, F64, F64, F64 -> F64
pert_beta_cdf = |x, a, b, log_beta| {
	base = pert_anchor(x, a, b)
	p = Math.inc_beta(base, a, b)
	if (x == base) p else p + (x - base) * beta_pdf(base, a, b, log_beta)
}

pert_quantile_at : CompiledPertQuantile, F64 -> F64
pert_quantile_at = |params, raw_u| {
	{ lo, hi, span, alpha, beta_param, log_beta, t_lo, t_hi, f_lo, s_hi, mass, .. } = params
	u = clamp_open(raw_u)
	match params.interpolation {
		NearUniform(slope) => return t_lo + (t_hi - t_lo) * (u + slope * u * (1.0 - u))
		General => {}
	}
	base = pert_anchor(u, alpha, beta_param)
	p = f_lo + base * mass
	# Very close to a truncation cut, the change in the target can be
	# smaller than Newton's relative stopping tolerance.
	near_cut = (t_lo > lo and u < 1e-12) or (t_hi < hi and 1.0 - u < 1e-12)
	x = if p <= 0.5 {
		t = beta_inv_cdf(p, alpha, beta_param, log_beta, (t_lo - lo) / span, (t_hi - lo) / span, near_cut)
		dt = if (base == u) 0.0 else (u - base) * mass / beta_pdf(t, alpha, beta_param, log_beta)
		lo + span * (t + dt)
	} else {
		q = s_hi + (1.0 - base) * mass
		if alpha == 1.0 {
			# Even above the median a left mode can put x within an ulp
			# of lo. Avoid subtracting a reflected value rounded to 1.
			t = 0.0 - Math.expm1((Math.ln(q) ?? -(F64.infinity)) / beta_param)
			lo + span * t
		} else {
			s = beta_inv_cdf(q, beta_param, alpha, log_beta, (hi - t_hi) / span, (hi - t_lo) / span, near_cut)
			ds = if (base == u) 0.0 else (base - u) * mass / beta_pdf(s, beta_param, alpha, log_beta)
			hi - span * (s + ds)
		}
	}
	clamp_f64(x, t_lo, t_hi)
}

# ==============================================================================
# Triangular, Gamma, Beta & PERT internals
# ==============================================================================

# Integrate each linear piece as a trapezoid. Subtracting two CDFs close to
# 1 loses most of the significant bits for small upper-tail intervals.
tri_mass : F64, F64, F64, F64, F64, F64 -> F64
tri_mass = |a, b, lo, hi, mode, span| {
	l = min_f64(mode, b)
	r = max_f64(mode, a)
	left = if l > a {
		((l - a) / span) * ((a - lo) / (mode - lo) + (l - lo) / (mode - lo))
	} else {
		0.0
	}
	right = if r < b {
		((b - r) / span) * ((hi - b) / (hi - mode) + (hi - r) / (hi - mode))
	} else {
		0.0
	}
	left + right
}

# Draw one Marsaglia-Tsang (2000) Gamma(shape, 1.0) variate for shape >= 1.0 using precomputed (d, c).
draw_gamma_ge1 : Core.Generator(state, F64), state, F64, F64 -> { value : F64, state : state }
draw_gamma_ge1 = |open_f64, var $state, d, c| {
	var $accepted = False
	var $result = 0.0
	while !$accepted {
		{ value: u1, state: $state } = open_f64($state)
		z = norm_inv_clamped(u1)
		v0 = 1.0 + c * z
		if v0 > 0.0 {
			v = v0 * v0 * v0
			{ value: u2, state: $state } = open_f64($state)
			u = clamp_open(u2)
			z2 = z * z
			if u < 1.0 - 0.0331 * z2 * z2 {
				$result = d * v
				$accepted = True
			} else {
				ln_u = Math.ln(u) ?? -(F64.infinity)
				ln_v = Math.ln(v) ?? -(F64.infinity)
				if ln_u < 0.5 * z2 + d * (1.0 - v + ln_v) {
					$result = d * v
					$accepted = True
				}
			}
		}
	}
	{ value: $result, state: $state }
}

# Draw one Beta(alpha, beta) variate for alpha >= 1.0 and beta >= 1.0.
draw_beta_ge1 : Core.Generator(state, F64), state, F64, F64, F64, F64, F64, F64 -> { value : F64, state : state }
draw_beta_ge1 = |open_f64, state, alpha, d1, c1, beta_param, d2, c2| {
	{ value: g1, state: state2 } =
		if alpha == 1.0 {
			{ value: u, state: s } = open_f64(state)
			{ value: 0.0 - (Math.log1p(0.0 - clamp_open(u)) ?? 0.0), state: s }
		} else {
			draw_gamma_ge1(open_f64, state, d1, c1)
		}
	{ value: g2, state: state3 } =
		if beta_param == 1.0 {
			{ value: u, state: s } = open_f64(state2)
			{ value: 0.0 - (Math.log1p(0.0 - clamp_open(u)) ?? 0.0), state: s }
		} else {
			draw_gamma_ge1(open_f64, state2, d2, c2)
		}
	# Very large shapes can overflow the sum. Divide the smaller draw
	# first so a sum rounded to g1 does not force the result to one.
	sum = g1 + g2
	small = min_f64(g1, g2)
	fraction = if (sum.is_finite()) small / sum else (0.5 * small) / (0.5 * g1 + 0.5 * g2)
	value = if (g1 > g2) 1.0 - fraction else fraction
	{ value, state: state3 }
}

# Draw the log of a unit-scale Gamma variate; avoids underflow for very small shape parameters.
draw_log_gamma_unit : Core.Generator(state, F64), state, F64, F64, F64, F64 -> { value : F64, state : state }
draw_log_gamma_unit = |open_f64, state, shape, d, c, scale|
	if shape == 1.0 {
		{ value: u, state: next_state } = open_f64(state)
		e = 0.0 - (Math.log1p(0.0 - clamp_open(u)) ?? 0.0)
		{ value: Math.ln(e) ?? -(F64.infinity), state: next_state }
	} else if shape > 1.0 {
		{ value: g, state: next_state } = draw_gamma_ge1(open_f64, state, d, c)
		{ value: Math.ln(g) ?? -(F64.infinity), state: next_state }
	} else {
		{ value: g, state: state2 } = draw_gamma_ge1(open_f64, state, d, c)
		{ value: u, state: state3 } = open_f64(state2)
		log_g = Math.ln(g) ?? -(F64.infinity)
		log_u = Math.ln(clamp_open(u)) ?? -(F64.infinity)
		lg = if (scale == 1.0) log_g + log_u / shape else log_g * scale + log_u * (scale / shape)
		{ value: lg, state: state3 }
	}

# Beta(alpha, beta) on (0, 1); assumes alpha > 0, beta > 0 are finite.
beta_unit_gen : Core.Generator(state, F64), F64, F64 -> Core.Generator(state, F64)
beta_unit_gen = |open_f64, alpha, beta_param|
	if alpha == 1.0 and beta_param == 1.0 {
		open_f64
	} else if alpha >= 1.0 and beta_param >= 1.0 {
		d1 = alpha - (1.0 / 3.0)
		c1 = 1.0 / sqrt_pos(9.0 * d1)
		d2 = beta_param - (1.0 / 3.0)
		c2 = 1.0 / sqrt_pos(9.0 * d2)
		|state| draw_beta_ge1(open_f64, state, alpha, d1, c1, beta_param, d2, c2)
	} else {
		d1 = (if (alpha > 1.0) alpha else alpha + 1.0) - (1.0 / 3.0)
		c1 = 1.0 / sqrt_pos(9.0 * d1)
		d2 = (if (beta_param > 1.0) beta_param else beta_param + 1.0) - (1.0 / 3.0)
		c2 = 1.0 / sqrt_pos(9.0 * d2)
		# With two tiny shapes even log(U) / shape can overflow. Apply the same
		# scale to both logs until after subtraction to avoid (-inf) - (-inf).
		scale = if (alpha < 1e-300 and beta_param < 1e-300) 1e-100 else 1.0
		|state| {
			{ value: lg1, state: state2 } = draw_log_gamma_unit(open_f64, state, alpha, d1, c1, scale)
			{ value: lg2, state: state3 } = draw_log_gamma_unit(open_f64, state2, beta_param, d2, c2, scale)
			val =
				if lg1 >= lg2 {
					# The spacing above 1 is twice the spacing below it.
					# Taking the reciprocal of 1 + e skips the cell just below 1.
					e = Math.exp((lg2 - lg1) / scale)
					1.0 - e / (1.0 + e)
				} else {
					e = Math.exp((lg1 - lg2) / scale)
					e / (1.0 + e)
				}
			{ value: val, state: state3 }
		}
	}

# Safeguarded Newton-bisection inverse of I_x(a, b) = target on [x_lo, x_hi] subset [0, 1].
beta_inv_cdf : F64, F64, F64, F64, F64, F64, Bool -> F64
beta_inv_cdf = |target, a, b, log_beta, x_lo, x_hi, near_cut| {
	# Endpoint modes have exact inverse formulas. Use expm1 for a left mode.
	if a == 1.0 {
		return 0.0 - Math.expm1((Math.log1p(0.0 - target) ?? -(F64.infinity)) / b)
	}
	if b == 1.0 {
		return Math.exp((Math.ln(target) ?? -(F64.infinity)) / a)
	}
	if near_cut {
		# A fixed bisection tree sends ordered targets to ordered leaves.
		# Non-negative F64 bit patterns are ordered, so even a subnormal
		# endpoint takes at most 62 steps to reach adjacent values.
		# A bound equal to the endpoint can yield negative zero.
		var $left = if (x_lo == 0.0) 0.U64 else x_lo.to_bits()
		var $right = x_hi.to_bits()
		while $right > $left + 1 {
			mid = $left + ($right - $left) // 2
			if Math.inc_beta(F64.from_bits(mid), a, b) < target {
				$left = mid
			} else {
				$right = mid
			}
		}
		return F64.from_bits($right)
	}
	var $lo = x_lo
	var $hi = x_hi
	var $x = 0.5 * (x_lo + x_hi)
	var $iter = 0.U64
	var $done = False
	# Keep Newton iterates inside a shrinking bracket. Absolute probability
	# errors as small as 1e-15 can overwhelm the entire requested tail.
	while !$done and $iter < 160 {
		fx = Math.inc_beta($x, a, b) - target
		if fx < 0.0 {
			$lo = $x
		} else {
			$hi = $x
		}
		mid = 0.5 * ($lo + $hi)
		if mid == $lo or mid == $hi or abs_f64(fx) <= 1e-14 * target {
			$done = True
		} else {
			pdf = beta_pdf($x, a, b, log_beta)
			$x =
				if pdf > 0.0 and pdf.is_finite() {
					cand = $x - fx / pdf
					# Give Newton a chance to converge before forcing bracket
					# reductions. At least 74 bisections remain for slow tails.
					if (cand > $lo and cand < $hi and ($iter < 12 or $iter % 2 == 0)) cand else mid
				} else {
					mid
				}
		}
		$iter = $iter + 1
	}
	clamp_f64($x, x_lo, x_hi)
}

# ==============================================================================
# Discrete count table internals (Poisson, NegBin, Binomial)
# ==============================================================================

CountFamily : [
	Poisson(F64),
	NegBin(F64, F64),
	Binomial(U64, F64, F64),
]

# P(n + 1) / P(n); caller guarantees n < hi (and n < trials for Binomial).
count_ratio : CountFamily, U64 -> F64
count_ratio = |family, n|
	match family {
		Poisson(lambda) => lambda / (n + 1).to_f64()
		NegBin(m, a) =>
			if a <= 1.0 {
				# Scale by a to avoid overflow in 1/a. The first factor is
				# at most one, even for the largest finite mean.
				(1.0 + a * n.to_f64()) / (n + 1).to_f64() * (m / (1.0 + a * m))
			} else {
				# For a > 1 use the reciprocal to avoid overflow in a*m or a*n.
				r = 1.0 / a
				(n.to_f64() + r) / (n + 1).to_f64() * (m / (r + m))
			}
		Binomial(trials, _, odds) => (trials - n).to_f64() / (n + 1).to_f64() * odds
	}

# Upper bound on P(k + 1) / P(k) for all k >= n (geometric tail bound).
count_ratio_bound : CountFamily, U64 -> F64
count_ratio_bound = |family, n|
	match family {
		Poisson(_) => count_ratio(family, n)
		NegBin(m, a) => if (a <= 1.0) count_ratio(family, n) else m / (1.0 / a + m)
		Binomial(_, _, _) => count_ratio(family, n)
	}

count_mode : CountFamily -> U64
count_mode = |family|
	match family {
		Poisson(lambda) => f64_floor_to_u64(lambda)
		NegBin(m, a) => if (a < 1.0) f64_floor_to_u64(m * (1.0 - a)) else 0
		Binomial(trials, p, _) => min_u64(trials, f64_floor_to_u64(trials.to_f64() * p + p))
	}

# Mode-centred ratio recurrence normalized CDF over [lo, hi], capped at count_cap.
build_count_table : CountFamily, U64, U64 -> Try(Distributions.CountTable, [SupportTooWide])
build_count_table = |family, lo, hi| {
	start = clamp_u64(count_mode(family), lo, hi)
	var $sum = 1.0

	# At a central mode the 1e-26 tail cutoff is roughly 11 standard
	# deviations away for large, nearly normal counts. Reserve space only
	# as a hint. The ratio bounds below still decide where to stop, and
	# a table truncated to one tail can be much narrower.
	reserve = if start == lo or start == hi {
		0.U64
	} else {
		variance = match family {
			Poisson(lambda) => lambda
			NegBin(m, a) => m * (1.0 + a * m)
			Binomial(trials, p, _) => trials.to_f64() * p * (1.0 - p)
		}
		min_u64(count_cap // 2, f64_floor_to_u64(11.0 * sqrt_pos(variance)))
	}

	# Upward walk from start toward hi.
	var $ups = List.with_capacity(min_u64(reserve, hi - start))
	var $w = 1.0
	var $n = start
	var $go = True
	while $go {
		if $n >= hi {
			$go = False
		} else {
			rb = count_ratio_bound(family, $n)
			if rb < 1.0 and $w * rb / (1.0 - rb) <= count_tail_eps * $sum {
				$go = False
			} else {
				$w = $w * count_ratio(family, $n)
				if !($w > 0.0) {
					$go = False
				} else {
					$n = $n + 1
					$ups = $ups.append($w)
					$sum = $sum + $w
					if 1 + $ups.len() > count_cap {
						return Err(SupportTooWide)
					}
				}
			}
		}
	}

	# Downward walk from start toward lo (only runs when start > lo, where log-concave).
	var $downs = List.with_capacity(min_u64(reserve, start - lo))
	$w = 1.0
	$n = start
	$go = True
	while $go {
		if $n <= lo {
			$go = False
		} else {
			r_prev = count_ratio(family, $n - 1)
			if !(r_prev > 0.0) {
				$go = False
			} else {
				rd = 1.0 / r_prev
				if rd < 1.0 and $w * rd / (1.0 - rd) <= count_tail_eps * $sum {
					$go = False
				} else {
					$w = $w * rd
					if !($w > 0.0) {
						$go = False
					} else {
						$n = $n - 1
						$downs = $downs.append($w)
						$sum = $sum + $w
						if 1 + $ups.len() + $downs.len() > count_cap {
							return Err(SupportTooWide)
						}
					}
				}
			}
		}
	}

	downs_len = $downs.len()
	ups_len = $ups.len()
	n_low = start - downs_len
	count = downs_len + 1 + ups_len
	last = count - 1

	var $total = 0.0
	var $d = downs_len
	while $d > 0 {
		$d = $d - 1
		$total = $total + ($downs.get($d) ?? 0.0)
	}
	$total = $total + 1.0
	for x in $ups {
		$total = $total + x
	}
	total = $total

	var $cdf = List.with_capacity(count)
	var $run = 0.0
	var $i = 0.U64
	$d = downs_len
	while $d > 0 {
		$d = $d - 1
		$run = $run + ($downs.get($d) ?? 0.0)
		$cdf = $cdf.append(if ($i == last) 1.0 else min_f64($run / total, 1.0))
		$i = $i + 1
	}
	$run = $run + 1.0
	$cdf = $cdf.append(if ($i == last) 1.0 else min_f64($run / total, 1.0))
	$i = $i + 1
	for x in $ups {
		$run = $run + x
		$cdf = $cdf.append(if ($i == last) 1.0 else min_f64($run / total, 1.0))
		$i = $i + 1
	}

	# The forward sum loses the last several upper-tail masses. Rebuild
	# those thresholds from the right, keeping one table and one search.
	# For binary64 u the strict test u < F is exact if the threshold is
	# the smallest representable number >= F. In [0.5,1], 1 - rounded
	# is exact and tells us when 1 - survival rounded down.
	var $right = ups_len
	var $tail = 0.0
	while $right > 0 {
		$right = $right - 1
		$tail = $tail + ($ups.get($right) ?? 0.0)
		survival = $tail / total
		if survival > 0.5 {
			break
		}
		rounded = 1.0 - survival
		threshold = if (1.0 - rounded > survival) F64.from_bits(rounded.to_bits() + 1) else rounded
		$cdf = match $cdf.set(downs_len + $right, threshold) {
			Ok(next) => next
			Err(OutOfBounds) => return Err(SupportTooWide)
		}
	}

	Ok(Distributions.CountTable.({ lo, hi, n_low, cdf: $cdf }))
}

CompiledQuantiles : [
	QuantilesUnbounded(QuantileTable),
	QuantilesUpperExp(
		{
			lo : F64,
			hi : F64,
			pm : F64,
			ym : F64,
			s_u_1mp : F64,
			log_scale : Bool,
			surv_lo : F64,
			surv_hi : F64,
			mass : F64,
		},
	),
	QuantilesTruncated(
		{
			table : QuantileTable,
			lo : F64,
			hi : F64,
			f_lo : F64,
			s_hi : F64,
			mass : F64,
		},
	),
]

compile_quantiles : Distributions.QuantilesConfig -> Try(CompiledQuantiles, [InvalidKnots, InvalidParams, InfiniteTailVariance, TruncationMassTooSmall])
compile_quantiles = |{ knots, log_scale, tails, bounds }| {
	m = knots.len()
	if m < 2 {
		return Err(InvalidKnots)
	}
	var $compiled = List.with_capacity(m)
	var $prev_p = 0.0
	var $prev_v = 0.0
	var $i = 0.U64
	for knot in knots {
		p = knot.p
		v = knot.value
		if !p.is_finite() or !(p > 0.0) or !(p < 1.0) or ($i > 0 and !(p > $prev_p)) {
			return Err(InvalidKnots)
		}
		if !v.is_finite() or (log_scale and !(v > 0.0)) or ($i > 0 and !(v > $prev_v)) {
			return Err(InvalidKnots)
		}
		y = if (log_scale) (Math.ln(v) ?? -(F64.infinity)) else v
		if !y.is_finite() {
			return Err(InvalidKnots)
		}
		$compiled = $compiled.append({ p, v, y })
		$prev_p = p
		$prev_v = v
		$i = $i + 1
	}

	k0 = $compiled.get(0) ?? { p: 0.5, v: 0.0, y: 0.0 }
	k1 = $compiled.get(1) ?? { p: 0.5, v: 0.0, y: 0.0 }
	km1 = $compiled.get(m - 2) ?? { p: 0.5, v: 0.0, y: 0.0 }
	km = $compiled.get(m - 1) ?? { p: 0.5, v: 0.0, y: 0.0 }

	p1 = k0.p
	v1 = k0.v
	y1 = k0.y
	pm = km.p
	vm = km.v
	ym = km.y

	s_l = (k1.y - y1) / (k1.p - p1)
	s_u = (ym - km1.y) / (pm - km1.p)
	if !(s_l > 0.0) or !(s_u > 0.0) or !s_l.is_finite() or !s_u.is_finite() {
		return Err(InvalidKnots)
	}
	s_l_p1 = s_l * p1
	s_u_1mp = s_u * (1.0 - pm)

	(lo_raw, hi) = parse_bounds(bounds)?
	if log_scale and tails == Exponential and !hi.is_finite() {
		lam_u = 1.0 / s_u_1mp
		if !(lam_u > 2.0) {
			return Err(InfiniteTailVariance)
		}
	}

	table : QuantileTable
	table = {
		knots: $compiled,
		p1,
		pm,
		v1,
		vm,
		y1,
		ym,
		s_l,
		s_u,
		s_l_p1,
		s_u_1mp,
		log_scale,
		tails,
	}

	if !lo_raw.is_finite() and !hi.is_finite() {
		return Ok(QuantilesUnbounded(table))
	}

	if log_scale and !(hi > 0.0) {
		return Err(TruncationMassTooSmall)
	}
	lo = if (log_scale) max_f64(lo_raw, 0.0) else lo_raw
	if tails == Exponential and lo >= vm {
		surv_lo =
			if lo == vm {
				1.0 - pm
			} else {
				y_lo = if (log_scale) (Math.ln(lo) ?? -(F64.infinity)) else lo
				(1.0 - pm) * Math.exp(0.0 - (y_lo - ym) / s_u_1mp)
			}
		surv_hi =
			if !hi.is_finite() {
				0.0
			} else {
				y_hi = if (log_scale) (Math.ln(hi) ?? -(F64.infinity)) else hi
				(1.0 - pm) * Math.exp(0.0 - (y_hi - ym) / s_u_1mp)
			}
		mass = surv_lo - surv_hi
		if !(mass >= min_truncation_mass) {
			return Err(TruncationMassTooSmall)
		}
		Ok(QuantilesUpperExp({ lo, hi, pm, ym, s_u_1mp, log_scale, surv_lo, surv_hi, mass }))
	} else {
		f_lo = q_cdf(table, lo)
		f_hi = q_cdf(table, hi)
		mass = f_hi - f_lo
		if !(mass >= min_truncation_mass) {
			return Err(TruncationMassTooSmall)
		}
		# An interval crossing the last knot can still reach far into the
		# exponential tail, where 1 - F(hi) may have rounded to zero.
		s_hi = if tails == Exponential and hi > vm {
			y_hi = if (log_scale) (Math.ln(hi) ?? F64.infinity) else hi
			(1.0 - pm) * Math.exp(0.0 - (y_hi - ym) / s_u_1mp)
		} else {
			1.0 - f_hi
		}
		Ok(QuantilesTruncated({ table, lo, hi, f_lo, s_hi, mass }))
	}
}

# ==============================================================================
# Quantiles internals
# ==============================================================================

QuantileKnot : {
	p : F64,
	v : F64,
	y : F64,
}

QuantileTable : {
	knots : List(QuantileKnot),
	p1 : F64,
	pm : F64,
	v1 : F64,
	vm : F64,
	y1 : F64,
	ym : F64,
	s_l : F64,
	s_u : F64,
	s_l_p1 : F64,
	s_u_1mp : F64,
	log_scale : Bool,
	tails : Distributions.TailMode,
}

q_inv : QuantileTable, F64, F64 -> F64
q_inv = |t, u, q| {
	{ knots, p1, pm, v1, vm, y1, ym, s_l, s_u, s_l_p1, s_u_1mp, log_scale, tails } = t
	if u < p1 {
		y =
			match tails {
				Exponential => y1 + (Math.ln(u / p1) ?? -(F64.infinity)) * s_l_p1
				Linear => y1 + (u - p1) * s_l
			}
		if (log_scale) Math.exp(y) else y
	} else if u > pm {
		y =
			match tails {
				Exponential => ym - (Math.ln(q / (1.0 - pm)) ?? -(F64.infinity)) * s_u_1mp
				Linear => ym + (u - pm) * s_u
			}
		if (log_scale) Math.exp(y) else y
	} else {
		m = knots.len()
		var $b_lo = 0.U64
		var $b_hi = m
		while $b_lo < $b_hi {
			mid = $b_lo + ($b_hi - $b_lo) // 2
			kp = match knots.get(mid) {
				Ok(k) => k.p
				Err(OutOfBounds) => 0.0
			}
			if kp > u {
				$b_hi = mid
			} else {
				$b_lo = mid + 1
			}
		}
		raw_i = if ($b_lo == 0) 0 else $b_lo - 1
		i = if (raw_i + 2 > m) m - 2 else raw_i
		ka = match knots.get(i) {
			Ok(k) => k
			Err(OutOfBounds) => { p: p1, v: v1, y: y1 }
		}
		kb = match knots.get(i + 1) {
			Ok(k) => k
			Err(OutOfBounds) => { p: pm, v: vm, y: ym }
		}
		if u == ka.p {
			ka.v
		} else if u == kb.p {
			kb.v
		} else {
			y = interpolate_y(u, ka.p, kb.p, ka.y, kb.y)
			if (log_scale) Math.exp(y) else y
		}
	}
}

interpolate_y : F64, F64, F64, F64, F64 -> F64
interpolate_y = |u, pa, pb, ya, yb| {
	width = yb - ya
	if width.is_finite() {
		ya + (u - pa) * width / (pb - pa)
	} else {
		ya * ((pb - u) / (pb - pa)) + yb * ((u - pa) / (pb - pa))
	}
}

q_cdf : QuantileTable, F64 -> F64
q_cdf = |t, x| {
	if x.is_nan() or x == -(F64.infinity) {
		return 0.0
	}
	if t.log_scale and !(x > 0.0) {
		return 0.0
	}
	if !x.is_finite() {
		return 1.0
	}
	{ knots, p1, pm, v1, vm, y1, ym, s_l, s_u, s_l_p1, s_u_1mp, log_scale, tails } = t

	if x == v1 {
		p1
	} else if x == vm {
		pm
	} else if x < v1 {
		y = if (log_scale) (Math.ln(x) ?? -(F64.infinity)) else x
		match tails {
			Exponential => p1 * Math.exp((y - y1) / s_l_p1)
			Linear => max_f64(p1 + (y - y1) / s_l, 0.0)
		}
	} else if x > vm {
		y = if (log_scale) (Math.ln(x) ?? -(F64.infinity)) else x
		match tails {
			Exponential => 1.0 - (1.0 - pm) * Math.exp(0.0 - (y - ym) / s_u_1mp)
			Linear => min_f64(pm + (y - ym) / s_u, 1.0)
		}
	} else {
		m = knots.len()
		var $b_lo = 0.U64
		var $b_hi = m
		while $b_lo < $b_hi {
			mid = $b_lo + ($b_hi - $b_lo) // 2
			kv = match knots.get(mid) {
				Ok(k) => k.v
				Err(OutOfBounds) => 0.0
			}
			if kv > x {
				$b_hi = mid
			} else {
				$b_lo = mid + 1
			}
		}
		raw_i = if ($b_lo == 0) 0 else $b_lo - 1
		i = if (raw_i + 2 > m) m - 2 else raw_i
		ka = match knots.get(i) {
			Ok(k) => k
			Err(OutOfBounds) => { p: p1, v: v1, y: y1 }
		}
		kb = match knots.get(i + 1) {
			Ok(k) => k
			Err(OutOfBounds) => { p: pm, v: vm, y: ym }
		}
		if x == ka.v {
			ka.p
		} else if x == kb.v {
			kb.p
		} else {
			y = if (log_scale) (Math.ln(x) ?? -(F64.infinity)) else x
			width = kb.y - ka.y
			scale = if (width.is_finite()) 1.0 else 0.5
			clamp_f64(ka.p + (kb.p - ka.p) * (scale * y - scale * ka.y) / (scale * kb.y - scale * ka.y), ka.p, kb.p)
		}
	}
}

# ==============================================================================
# Unit tests
# ==============================================================================

test_open_f64 : Core.Generator(U64, F64)
test_open_f64 = |state| {
	next = state.plus_wrap(0x9e37_79b9_7f4a_7c15)
	z1 = next.bitwise_xor(next.shr_zf_wrap(30)).times_wrap(0xbf58_476d_1ce4_e5b9)
	z2 = z1.bitwise_xor(z1.shr_zf_wrap(27)).times_wrap(0x94d0_49bb_1331_11eb)
	raw = z2.bitwise_xor(z2.shr_zf_wrap(31))
	{ value: Core.unit_open_from_u64(raw), state: next }
}

fixed_open : F64 -> Core.Generator(U64, F64)
fixed_open = |u| |state| { value: u, state: state.plus_wrap(1) }

sample_mean_f64 : Core.Generator(U64, F64), U64, U64 -> F64
sample_mean_f64 = |gen, seed, count| {
	var $state = seed
	var $sum = 0.0
	var $i = 0.U64
	while $i < count {
		{ value, state: $state } = gen($state)
		$sum = $sum + value
		$i = $i + 1
	}
	$sum / count.to_f64()
}

sample_mean_u64 : Core.Generator(U64, U64), U64, U64 -> F64
sample_mean_u64 = |gen, seed, count| {
	var $state = seed
	var $sum = 0.0
	var $i = 0.U64
	while $i < count {
		{ value, state: $state } = gen($state)
		$sum = $sum + value.to_f64()
		$i = $i + 1
	}
	$sum / count.to_f64()
}

## sqrt_pos matches exact values across normal, subnormal, and non-positive magnitudes.
expect {
	d2 = abs_f64(sqrt_pos(2.0) - 1.4142135623730951)
	d9 = abs_f64(sqrt_pos(9.0) - 3.0)
	sub = F64.from_bits(0x0000_0000_0000_0004)
	dsub = abs_f64(sqrt_pos(sub) * sqrt_pos(sub) - sub)
	d2 < 1e-15
		and d9 < 1e-15
		and dsub < 1e-320
		and sqrt_pos(0.0) == 0.0
		and sqrt_pos(-1.0) == 0.0
		and sqrt_pos(F64.nan) == 0.0
		and sqrt_pos(F64.infinity) == F64.infinity
}

## standard_normal and standard_exponential match median and antithetic symmetry.
expect {
	z_mid = Distributions.standard_normal(fixed_open(0.5))(0).value
	z_lo = Distributions.standard_normal(fixed_open(0.25))(0).value
	z_hi = Distributions.standard_normal(fixed_open(0.75))(0).value
	e_mid = Distributions.standard_exponential(fixed_open(0.5))(0).value
	abs_f64(z_mid) < 1e-15
		and abs_f64(z_lo + z_hi) < 1e-15
		and abs_f64(e_mid - 0.6931471805599453) < 1e-14
}

## bernoulli and geometric validate probabilities and handle boundary cases.
expect {
	bad_b = Distributions.bernoulli(test_open_f64, -0.1).is_err()
		and Distributions.bernoulli(test_open_f64, 1.1).is_err()
		and Distributions.bernoulli(test_open_f64, F64.nan).is_err()
	bad_g = Distributions.geometric(test_open_f64, 0.0).is_err()
		and Distributions.geometric(test_open_f64, 1.5).is_err()
		and Distributions.geometric(test_open_f64, F64.nan).is_err()

	b0 = match Distributions.bernoulli(test_open_f64, 0.0) {
		Ok(gen) => Core.list(gen, 50)(1).value.all(|v| !v)
		Err(_) => False
	}
	b1 = match Distributions.bernoulli(test_open_f64, 1.0) {
		Ok(gen) => Core.list(gen, 50)(1).value.all(|v| v)
		Err(_) => False
	}
	g1 = match Distributions.geometric(test_open_f64, 1.0) {
		Ok(gen) => Core.list(gen, 20)(1).value.all(|v| v == 0)
		Err(_) => False
	}
	g_mean = match Distributions.geometric(test_open_f64, 0.25) {
		Ok(gen) => abs_f64(sample_mean_u64(gen, 42, 4_000) - 3.0) < 0.25
		Err(_) => False
	}

	bad_b and bad_g and b0 and b1 and g1 and g_mean
}

## exponential validates rates and matches theoretical mean 1 / rate.
expect {
	bad = Distributions.exponential(test_open_f64, { rate: 0.0 }).is_err()
		and Distributions.exponential(test_open_f64, { rate: -2.0 }).is_err()
		and Distributions.exponential(test_open_f64, { rate: F64.nan }).is_err()
		and Distributions.exponential(test_open_f64, { rate: F64.infinity }).is_err()
	ok = match Distributions.exponential(test_open_f64, { rate: 2.5 }) {
		Ok(gen) => abs_f64(sample_mean_f64(gen, 5, 4_000) - 0.4) < 0.04
		Err(_) => False
	}
	bad and ok
}

## Truncating at seven standard deviations leaves about 1.28e-12 probability.
## The rescaled tail may be smaller than the smallest input uniform.
expect {
	upper = Distributions.normal_quantile({ bounds: Above(7.0) })?
	lower = Distributions.normal_quantile({ bounds: Below(-7.0) })?
	p = Distributions.normal_cdf({ bounds: Above(7.0) })?
	log_q = Distributions.log_normal_quantile({ bounds: Above(Math.exp(7.0)) })?
	g = Distributions.normal(fixed_open(0.99999), { bounds: Above(7.0) })?
	lg = Distributions.log_normal(fixed_open(0.99999), { bounds: Above(Math.exp(7.0)) })?
	x = upper(0.99999)
	upper(0.99995) < x and abs_f64(p(x) - 0.99999) < 1e-13
		and lower(0.00001) < lower(0.00005)
		and log_q(0.99995) < log_q(0.99999)
		and g(0).value == x and lg(0).value == log_q(0.99999)
}

## A truncated right triangle has Q(u) = 1 - (1 - lo) * sqrt(1 - u).
expect {
	q = Distributions.triangular_quantile({ mode: 0.0, bounds: Above(0.999998) })?
	p = Distributions.triangular_cdf({ mode: 0.0, bounds: Above(0.999998) })?
	g = Distributions.triangular(fixed_open(0.999999), { mode: 0.0, bounds: Above(0.999998) })?
	abs_f64(q(0.999999) - 0.999999998) < 2e-16
		and g(0).value == q(0.999999)
		and abs_f64(p(0.9999985857864376) - 0.5) < 1e-9
}

## Memorylessness gives Q(u) = 27 - log(1-u) above the last knot.
expect {
	knots = [{ p: 0.25, value: 0.0 }, { p: 0.75, value: 2.0 }]
	q = Distributions.quantiles_quantile({ knots, tails: Exponential, bounds: Above(27.0) })?
	g = Distributions.quantiles(fixed_open(0.999999), { knots, tails: Exponential, bounds: Above(27.0) })?
	q(0.99999) < q(0.999999) and abs_f64(q(0.999999) - 40.81551055793552) < 1e-10
		and g(0).value == q(0.999999)
}

## For mode = hi the PERT CDF is x^(lambda+1). Also exercise the iterative
## solver with the polynomial CDF of Beta(2, 2) at the smallest uniform.
expect {
	standard = Distributions.pert_quantile({ lo: 0.0, mode: 1.0, hi: 1.0 })?
	sharp = Distributions.pert_quantile({ lo: 0.0, mode: 1.0, hi: 1.0, lambda: 100.0 })?
	symmetric = Distributions.pert_quantile({ lo: 0.0, mode: 0.5, hi: 1.0, lambda: 2.0 })?
	x = symmetric(u_min)
	abs_f64(standard(u_min) - 0.0006442909720570775) < 1e-16
		and abs_f64(sharp(u_min) - 0.6950783550384143) < 1e-14
		and abs_f64(x * x * (3.0 - 2.0 * x) - u_min) < 1e-12 * u_min
}

## Extreme beta shapes can overflow the sum of gamma draws or both log draws.
expect {
	huge = Distributions.beta(test_open_f64, { alpha: 1e308, beta: 1e308 })?
	tiny = Distributions.beta(test_open_f64, { alpha: 1e-310, beta: 1e-310 })?
	Core.list(huge, 8)(42).value.all(|x| x == 0.5)
		and Core.list(tiny, 32)(42).value.all(|x| x >= 0.0 and x <= 1.0)
}

## normal and log_normal respect truncation bounds, upper-tail accuracy, and error cases.
expect {
	n_ok = match Distributions.normal(test_open_f64, { mean: 10.0, std_dev: 2.0, bounds: Between({ lo: 18.0, hi: 20.0 }) }) {
		Ok(gen) => Core.list(gen, 100)(7).value.all(|x| x >= 18.0 and x <= 20.0)
		Err(_) => False
	}
	n_tiny = match Distributions.normal(test_open_f64, { bounds: Above(10.0) }) {
		Err(TruncationMassTooSmall) => True
		_ => False
	}
	n_bad_bounds = match Distributions.normal(test_open_f64, { bounds: Between({ lo: 5.0, hi: 5.0 }) }) {
		Err(InvalidParams) => True
		_ => False
	}
	ln_ok = match Distributions.log_normal(test_open_f64, { mu: 1.0, sigma: 0.5, bounds: Between({ lo: 2.0, hi: 5.0 }) }) {
		Ok(gen) => Core.list(gen, 100)(9).value.all(|x| x >= 2.0 and x <= 5.0)
		Err(_) => False
	}
	ln_zero = match Distributions.log_normal(test_open_f64, { bounds: Below(0.0) }) {
		Err(TruncationMassTooSmall) => True
		_ => False
	}
	n_ok and n_tiny and n_bad_bounds and ln_ok and ln_zero
}

## triangular and pert handle right-triangle modes, truncation, and sample means.
expect {
	tri_mean = match Distributions.triangular(test_open_f64, { lo: 0.0, hi: 6.0, mode: 0.0 }) {
		Ok(gen) => abs_f64(sample_mean_f64(gen, 11, 4_000) - 2.0) < 0.15
		Err(_) => False
	}
	tri_trunc = match Distributions.triangular(test_open_f64, { lo: 0.0, hi: 10.0, mode: 3.0, bounds: Between({ lo: 7.0, hi: 9.0 }) }) {
		Ok(gen) => Core.list(gen, 100)(13).value.all(|x| x >= 7.0 and x <= 9.0)
		Err(_) => False
	}
	pert_mean = match Distributions.pert(test_open_f64, { lo: 10.0, mode: 12.0, hi: 26.0 }) {
		Ok(gen) => abs_f64(sample_mean_f64(gen, 17, 4_000) - 14.0) < 0.25
		Err(_) => False
	}
	pert_trunc_upper = match Distributions.pert(test_open_f64, { lo: 0.0, mode: 2.0, hi: 10.0, bounds: Between({ lo: 6.0, hi: 9.0 }) }) {
		Ok(gen) => Core.list(gen, 50)(19).value.all(|x| x >= 6.0 and x <= 9.0)
		Err(_) => False
	}
	pert_trunc_lower = match Distributions.pert(test_open_f64, { lo: 0.0, mode: 5.0, hi: 10.0, bounds: Below(5.0) }) {
		Ok(gen) => Core.list(gen, 50)(21).value.all(|x| x >= 0.0 and x <= 5.0)
		Err(_) => False
	}
	tri_mean and tri_trunc and pert_mean and pert_trunc_upper and pert_trunc_lower
}

## gamma and beta match theoretical means across shape < 1 and shape >= 1.
expect {
	g_small = match Distributions.gamma(test_open_f64, { shape: 0.5, scale: 2.0 }) {
		Ok(gen) => abs_f64(sample_mean_f64(gen, 23, 4_000) - 1.0) < 0.15
		Err(_) => False
	}
	g_large = match Distributions.gamma(test_open_f64, { shape: 5.0, scale: 3.0 }) {
		Ok(gen) => abs_f64(sample_mean_f64(gen, 29, 4_000) - 15.0) < 0.4
		Err(_) => False
	}
	b_tiny = match Distributions.beta(test_open_f64, { alpha: 0.01, beta: 0.01 }) {
		Ok(gen) => Core.list(gen, 100)(31).value.all(|x| x.is_finite() and x >= 0.0 and x <= 1.0)
		Err(_) => False
	}
	b_mean = match Distributions.beta(test_open_f64, { alpha: 2.0, beta: 5.0 }) {
		Ok(gen) => abs_f64(sample_mean_f64(gen, 37, 4_000) - (2.0 / 7.0)) < 0.03
		Err(_) => False
	}
	g_small and g_large and b_tiny and b_mean
}

## poisson, neg_bin, and binomial match means, truncation, and boundary edge cases.
expect {
	p_zero = match Distributions.poisson(test_open_f64, { lambda: 0.0 }) {
		Ok(gen) => Core.list(gen, 20)(1).value.all(|x| x == 0)
		Err(_) => False
	}
	p_zero_empty = match Distributions.poisson(test_open_f64, { lambda: 0.0, min: 1 }) {
		Err(EmptySupport) => True
		_ => False
	}
	p_large = match Distributions.poisson(test_open_f64, { lambda: 1_000.0 }) {
		Ok(gen) => abs_f64(sample_mean_u64(gen, 41, 2_000) - 1_000.0) < 5.0
		Err(_) => False
	}
	nb_pois = match Distributions.neg_bin(test_open_f64, { mean: 4.0, dispersion: 0.0, min: 1, max: 10 }) {
		Ok(gen) => Core.list(gen, 100)(43).value.all(|x| x >= 1 and x <= 10)
		Err(_) => False
	}
	nb_over = match Distributions.neg_bin(test_open_f64, { mean: 6.0, dispersion: 0.5 }) {
		Ok(gen) => abs_f64(sample_mean_u64(gen, 47, 4_000) - 6.0) < 0.4
		Err(_) => False
	}
	bin_edges =
		match (
			Distributions.binomial(test_open_f64, { trials: 0, probability: 0.5 }),
			Distributions.binomial(test_open_f64, { trials: 5, probability: 0.0 }),
			Distributions.binomial(test_open_f64, { trials: 5, probability: 1.0 }),
			Distributions.binomial(test_open_f64, { trials: 5, probability: 1.0, max: 4 }),
		) {
			(Ok(g0), Ok(gp0), Ok(gp1), Err(EmptySupport)) =>
				g0(1).value == 0 and gp0(1).value == 0 and gp1(1).value == 5
			_ => False
		}
	p_wide = match Distributions.poisson(test_open_f64, { lambda: 1e20 }) {
		Err(SupportTooWide) => True
		_ => False
	}
	p_single = match Distributions.poisson(test_open_f64, { lambda: 5.0, min: 3, max: 3 }) {
		Ok(gen) => Core.list(gen, 20)(2).value.all(|x| x == 3)
		Err(_) => False
	}
	bin_mean = match Distributions.binomial(test_open_f64, { trials: 20, probability: 0.3 }) {
		Ok(gen) => abs_f64(sample_mean_u64(gen, 53, 4_000) - 6.0) < 0.2
		Err(_) => False
	}
	p_zero and p_zero_empty and p_large and p_wide and p_single and nb_pois and nb_over and bin_edges and bin_mean
}

## quantiles supports linear/log scales, linear/exponential tails, Pareto check, and exact knot bounds.
expect {
	knots = [
		{ p: 0.1, value: 180.0 },
		{ p: 0.5, value: 420.0 },
		{ p: 0.9, value: 900.0 },
	]
	q_exact = match Distributions.quantiles(fixed_open(0.5), { knots, log_scale: True, tails: Exponential }) {
		Ok(gen) => gen(0).value == 420.0
		Err(_) => False
	}
	q_bound_on_knot = match Distributions.quantiles(test_open_f64, { knots, log_scale: True, tails: Exponential, bounds: Between({ lo: 180.0, hi: 900.0 }) }) {
		Ok(gen) => Core.list(gen, 100)(59).value.all(|x| x >= 180.0 and x <= 900.0)
		Err(_) => False
	}
	q_neg_linear = match Distributions.quantiles(
		fixed_open(0.5),
		{
			knots: [{ p: 0.1, value: -10.0 }, { p: 0.5, value: 0.0 }, { p: 0.9, value: 10.0 }],
			log_scale: False,
			tails: Linear,
		},
	) {
		Ok(gen) => gen(0).value == 0.0
		Err(_) => False
	}
	q_above_knot = match Distributions.quantiles(test_open_f64, { knots, log_scale: True, tails: Exponential, bounds: Above(900.0) }) {
		Ok(gen) => Core.list(gen, 100)(63).value.all(|x| x >= 900.0)
		Err(_) => False
	}
	q_inf_var = match Distributions.quantiles(
		test_open_f64,
		{
			knots: [{ p: 0.5, value: 1.0 }, { p: 0.9, value: 100.0 }],
			log_scale: True,
			tails: Exponential,
		},
	) {
		Err(InfiniteTailVariance) => True
		_ => False
	}
	q_exact and q_bound_on_knot and q_above_knot and q_neg_linear and q_inf_var
}

## weighted and weighted_try skip zero weights and reject empty or invalid weight lists.
expect {
	w_empty : Try(Core.Generator(U64, U8), [ListWasEmpty, InvalidWeights])
	w_empty = Distributions.weighted_try(test_open_f64, [])
	w_neg = Distributions.weighted(
		test_open_f64,
		{ weight: -1.0, generator: Core.static(1.U8) },
		[{ weight: 2.0, generator: Core.static(2.U8) }],
	)
	w_zero = Distributions.weighted(
		test_open_f64,
		{ weight: 0.0, generator: Core.static(1.U8) },
		[{ weight: 0.0, generator: Core.static(2.U8) }],
	)
	w_ok = match Distributions.weighted(
		test_open_f64,
		{ weight: 0.0, generator: Core.static(1.U8) },
		[
			{ weight: 1.0, generator: Core.static(2.U8) },
			{ weight: 3.0, generator: Core.static(3.U8) },
		],
	) {
		Ok(gen) => {
			samples = Core.list(gen, 200)(61).value
			samples.all(|v| v == 2 or v == 3) and samples.any(|v| v == 2) and samples.any(|v| v == 3)
		}
		Err(_) => False
	}
	w_empty.is_err() and w_neg.is_err() and w_zero.is_err() and w_ok
}

## flattened generators match direct quantile / sample_u evaluators bit-for-bit.
expect {
	us = [0.01, 0.25, 0.5, 0.75, 0.99]
	knots = [
		{ p: 0.1, value: 180.0 },
		{ p: 0.5, value: 420.0 },
		{ p: 0.9, value: 900.0 },
	]
	norm_match = match (
		Distributions.normal_quantile({ mean: 10.0, std_dev: 2.0, bounds: Between({ lo: 14.0, hi: 20.0 }) }),
		Distributions.normal_quantile({ mean: 10.0, std_dev: 2.0, bounds: Below(12.0) }),
	) {
		(Ok(q1), Ok(q2)) =>
			us.all(
				|u|
					match (
						Distributions.normal(fixed_open(u), { mean: 10.0, std_dev: 2.0, bounds: Between({ lo: 14.0, hi: 20.0 }) }),
						Distributions.normal(fixed_open(u), { mean: 10.0, std_dev: 2.0, bounds: Below(12.0) }),
					) {
						(Ok(g1), Ok(g2)) => g1(0).value == q1(u) and g2(0).value == q2(u)
						_ => False
					},
			)
		_ => False
	}
	tri_match = match Distributions.triangular_quantile({ lo: 0.0, hi: 10.0, mode: 3.0, bounds: Between({ lo: 7.0, hi: 9.0 }) }) {
		Ok(q) =>
			us.all(
				|u|
					match Distributions.triangular(fixed_open(u), { lo: 0.0, hi: 10.0, mode: 3.0, bounds: Between({ lo: 7.0, hi: 9.0 }) }) {
						Ok(g) => g(0).value == q(u)
						Err(_) => False
					},
			)
		Err(_) => False
	}
	q_match = match (
		Distributions.quantiles_quantile({ knots, log_scale: True, tails: Exponential }),
		Distributions.quantiles_quantile({ knots, log_scale: True, tails: Exponential, bounds: Above(900.0) }),
		Distributions.quantiles_quantile({ knots, log_scale: True, tails: Exponential, bounds: Between({ lo: 180.0, hi: 900.0 }) }),
	) {
		(Ok(q1), Ok(q2), Ok(q3)) =>
			us.all(
				|u|
					match (
						Distributions.quantiles(fixed_open(u), { knots, log_scale: True, tails: Exponential }),
						Distributions.quantiles(fixed_open(u), { knots, log_scale: True, tails: Exponential, bounds: Above(900.0) }),
						Distributions.quantiles(fixed_open(u), { knots, log_scale: True, tails: Exponential, bounds: Between({ lo: 180.0, hi: 900.0 }) }),
					) {
						(Ok(g1), Ok(g2), Ok(g3)) =>
							g1(0).value == q1(u) and g2(0).value == q2(u) and g3(0).value == q3(u)
						_ => False
					},
			)
		_ => False
	}
	table_match = match Distributions.poisson_table({ lambda: 12.0 }) {
		Ok(tbl) =>
			us.all(|u| tbl.generator(fixed_open(u))(0).value == tbl.sample_u(u))
		Err(_) => False
	}
	norm_match and tri_match and q_match and table_match
}
