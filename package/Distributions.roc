import Core
import Math

## Generic probability distributions, compiled count tables, and direct CDF /
## quantile evaluators.
##
## Exposed as `Random.Advanced.Distributions`. Everyday distributions are available
## directly on `Random` with no extra wiring. Use `Random.Advanced.Distributions` when
## you want:
##
## - Any distribution parameterized over your own open-interval uniform source
##   in `[2^-53, 1 - 2^-53]` (such as `Random.Advanced.Xoshiro.unit_open_f64`,
##   `Random.Advanced.Philox.unit_open_f64`, `Random.unit_open_f64`, or a custom
##   quasi-random sequence).
## - Specialized statistical distributions (`pert`, `neg_bin`, `quantiles`).
## - Compiled `CountTable`s and direct `*_quantile` / `*_cdf` evaluators for
##   deterministic quantile evaluation, antithetic variates, or CDF inspection.
##
## ```roc
## import rand.Random.Advanced.Distributions
## import rand.Random.Advanced.Xoshiro
##
## est = Distributions.pert(Xoshiro.unit_open_f64, { lo: 2.0, mode: 4.0, hi: 12.0 })?
## { value, .. } = Xoshiro.step(Xoshiro.seed(42), est)
##
## q = Distributions.normal_quantile({ mean: 10.0, std_dev: 2.0 })?
## median = q(0.5)
## ```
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

		## Sample a count from an open-interval uniform `u` in `(0, 1)` in `O(log K)` time.
		sample_u : CountTable, F64 -> U64
		sample_u = |CountTable.({ lo, hi, n_low, cdf }), u|
			clamp_u64(n_low + Core.upper_bound_f64(cdf, u), lo, hi)

		## Build a `Generator` sampling from this table using `open_f64`.
		generator : CountTable, Generator(state, F64) -> Generator(state, U64)
		generator = |table, open_f64|
			Core.map(open_f64, |u| table.sample_u(u))

		## Tabulated CDF value `P(X <= n)` (`0.0` below support, `1.0` at or above max).
		cdf_at : CountTable, U64 -> F64
		cdf_at = |CountTable.({ n_low, cdf, .. }), n|
			if n < n_low {
				0.0
			} else {
				match cdf.get(n - n_low) {
					Ok(v) => v
					Err(OutOfBounds) => 1.0
				}
			}

		## Lowest integer present in the compiled table.
		min_value : CountTable -> U64
		min_value = |CountTable.({ n_low, .. })| n_low

		## Highest integer present in the compiled table.
		max_value : CountTable -> U64
		max_value = |CountTable.({ n_low, cdf, .. })| n_low + cdf.len() - 1

		## Number of tabulated support points.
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
	standard_normal : Generator(state, F64) -> Generator(state, F64)
	standard_normal = |open_f64|
		Core.map(open_f64, |u| norm_inv_clamped(u))

	## Standard exponential distribution `Exp(1)` via inverse CDF (`-ln(1 - u)`).
	standard_exponential : Generator(state, F64) -> Generator(state, F64)
	standard_exponential = |open_f64|
		Core.map(open_f64, |u| 0.0 - (Math.log1p(0.0 - clamp_open(u)) ?? 0.0))

	# --------------------------------------------------------------------------
	# Discrete scalar distributions
	# --------------------------------------------------------------------------

	## Bernoulli trial returning `True` with probability `p` in `[0, 1]`.
	##
	## Returns `Err(InvalidProbability)` if `p` is NaN or outside `[0, 1]`.
	bernoulli : Generator(state, F64), F64 -> Try(Generator(state, Bool), [InvalidProbability])
	bernoulli = |open_f64, probability| {
		if probability.is_nan() or probability < 0.0 or probability > 1.0 {
			return Err(InvalidProbability)
		}
		Ok(Core.map(open_f64, |u| u < probability))
	}

	## Geometric distribution counting failures before the first success (`{0, 1, 2, ...}`).
	##
	## `P(X = k) = (1 - p)^k * p` with mean `(1 - p) / p`. Saturates at `U64.highest`
	## for extreme draws. Returns `Err(InvalidProbability)` unless `0 < p <= 1`.
	geometric : Generator(state, F64), F64 -> Try(Generator(state, U64), [InvalidProbability])
	geometric = |open_f64, probability| {
		if !probability.is_finite() or probability <= 0.0 or probability > 1.0 {
			return Err(InvalidProbability)
		}
		if probability == 1.0 {
			return Ok(Core.map(open_f64, |_| 0))
		}
		log_q = Math.log1p(0.0 - probability) ?? 0.0
		Ok(
			Core.map(
				open_f64,
				|u| {
					raw = (Math.log1p(0.0 - clamp_open(u)) ?? 0.0) / log_q
					f64_floor_to_u64(raw)
				},
			),
		)
	}

	# --------------------------------------------------------------------------
	# Continuous parametric distributions & direct quantile / CDF evaluators
	# --------------------------------------------------------------------------

	## Direct inverse CDF `Q(u)` for `NormalConfig` over `u` in `(0, 1)`.
	normal_quantile : NormalConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	normal_quantile = |{ mean, std_dev, bounds }| {
		if !mean.is_finite() or !std_dev.is_finite() or !(std_dev > 0.0) {
			return Err(InvalidParams)
		}
		(lo, hi) = parse_bounds(bounds)?
		if !lo.is_finite() and !hi.is_finite() {
			return Ok(|u| mean + std_dev * norm_inv_clamped(u))
		}
		a = if (lo.is_finite()) (lo - mean) / std_dev else -(F64.infinity)
		b = if (hi.is_finite()) (hi - mean) / std_dev else F64.infinity
		mass = Math.phi_diff(a, b)
		if !(mass >= min_truncation_mass) {
			return Err(TruncationMassTooSmall)
		}
		if a > 0.0 {
			tail_lo = if (b.is_finite()) Math.norm_cdf(0.0 - b) else 0.0
			Ok(
				|u| {
					q = clamp_open(tail_lo + (1.0 - clamp_open(u)) * mass)
					z = 0.0 - norm_inv_clamped(q)
					clamp_f64(mean + std_dev * z, lo, hi)
				},
			)
		} else {
			f_lo = if (a.is_finite()) Math.norm_cdf(a) else 0.0
			Ok(
				|u| {
					up = clamp_open(f_lo + clamp_open(u) * mass)
					z = norm_inv_clamped(up)
					clamp_f64(mean + std_dev * z, lo, hi)
				},
			)
		}
	}

	## Direct CDF `F(x)` for `NormalConfig` (handles truncation via `Math.phi_diff`).
	normal_cdf : NormalConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	normal_cdf = |{ mean, std_dev, bounds }| {
		if !mean.is_finite() or !std_dev.is_finite() or !(std_dev > 0.0) {
			return Err(InvalidParams)
		}
		(lo, hi) = parse_bounds(bounds)?
		if !lo.is_finite() and !hi.is_finite() {
			return Ok(|x| Math.norm_cdf((x - mean) / std_dev))
		}
		a = if (lo.is_finite()) (lo - mean) / std_dev else -(F64.infinity)
		b = if (hi.is_finite()) (hi - mean) / std_dev else F64.infinity
		mass = Math.phi_diff(a, b)
		if !(mass >= min_truncation_mass) {
			return Err(TruncationMassTooSmall)
		}
		Ok(
			|x|
				if x.is_nan() {
					x
				} else if x <= lo {
					0.0
				} else if x >= hi {
					1.0
				} else {
					clamp_f64(Math.phi_diff(a, (x - mean) / std_dev) / mass, 0.0, 1.0)
				},
		)
	}

	## Normal distribution `N(mean, std_dev^2)` with optional truncation bounds.
	##
	## Returns `Err(InvalidParams)` if `mean` is non-finite, `std_dev <= 0`, or `bounds`
	## is invalid; returns `Err(TruncationMassTooSmall)` if the truncated probability
	## mass is below `1e-12`.
	normal : Generator(state, F64), NormalConfig -> Try(Generator(state, F64), [InvalidParams, TruncationMassTooSmall])
	normal = |open_f64, config| Ok(Core.map(open_f64, normal_quantile(config)?))

	## Direct inverse CDF `Q(u)` for `LogNormalConfig` over `u` in `(0, 1)`.
	log_normal_quantile : LogNormalConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	log_normal_quantile = |{ mu, sigma, bounds }| {
		if !mu.is_finite() or !sigma.is_finite() or !(sigma > 0.0) {
			return Err(InvalidParams)
		}
		(lo_raw, hi) = parse_bounds(bounds)?
		if lo_raw <= 0.0 and !hi.is_finite() {
			return Ok(|u| Math.exp(mu + sigma * norm_inv_clamped(u)))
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
		if a > 0.0 {
			tail_lo = if (b.is_finite()) Math.norm_cdf(0.0 - b) else 0.0
			Ok(
				|u| {
					q = clamp_open(tail_lo + (1.0 - clamp_open(u)) * mass)
					z = 0.0 - norm_inv_clamped(q)
					clamp_f64(Math.exp(mu + sigma * z), lo, hi)
				},
			)
		} else {
			f_lo = if (a.is_finite()) Math.norm_cdf(a) else 0.0
			Ok(
				|u| {
					up = clamp_open(f_lo + clamp_open(u) * mass)
					z = norm_inv_clamped(up)
					clamp_f64(Math.exp(mu + sigma * z), lo, hi)
				},
			)
		}
	}

	## Direct CDF `F(x)` for `LogNormalConfig`.
	log_normal_cdf : LogNormalConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	log_normal_cdf = |{ mu, sigma, bounds }| {
		if !mu.is_finite() or !sigma.is_finite() or !(sigma > 0.0) {
			return Err(InvalidParams)
		}
		(lo_raw, hi) = parse_bounds(bounds)?
		if lo_raw <= 0.0 and !hi.is_finite() {
			return Ok(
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
	log_normal : Generator(state, F64), LogNormalConfig -> Try(Generator(state, F64), [InvalidParams, TruncationMassTooSmall])
	log_normal = |open_f64, config| Ok(Core.map(open_f64, log_normal_quantile(config)?))

	## Direct inverse CDF `Q(u)` for `ExponentialConfig` over `u` in `(0, 1)`.
	exponential_quantile : ExponentialConfig -> Try((F64 -> F64), [InvalidRate])
	exponential_quantile = |{ rate }| {
		if !rate.is_finite() or !(rate > 0.0) {
			return Err(InvalidRate)
		}
		Ok(|u| (0.0 - (Math.log1p(0.0 - clamp_open(u)) ?? 0.0)) / rate)
	}

	## Direct CDF `F(x)` for `ExponentialConfig` (`-expm1(-rate * x)` for `x > 0`).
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
	exponential : Generator(state, F64), ExponentialConfig -> Try(Generator(state, F64), [InvalidRate])
	exponential = |open_f64, config| Ok(Core.map(open_f64, exponential_quantile(config)?))

	## Direct inverse CDF `Q(u)` for `TriangularConfig` over `u` in `(0, 1)`.
	triangular_quantile : TriangularConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	triangular_quantile = |{ lo, hi, mode, bounds }| {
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
			return Ok(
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
		}

		if t_lo >= mode and right > 0.0 {
			s_lo = ((hi - t_lo) / span) * ((hi - t_lo) / right)
			s_hi = ((hi - t_hi) / span) * ((hi - t_hi) / right)
			mass = s_lo - s_hi
			if !(mass >= min_truncation_mass) {
				return Err(TruncationMassTooSmall)
			}
			Ok(
				|u| {
					q = clamp_open(s_hi + (1.0 - clamp_open(u)) * mass)
					clamp_f64(hi - span * sqrt_pos(q * rc), t_lo, t_hi)
				},
			)
		} else {
			f_lo = tri_cdf(t_lo, lo, hi, mode, span, left, right, fc)
			f_hi = tri_cdf(t_hi, lo, hi, mode, span, left, right, fc)
			mass = f_hi - f_lo
			if !(mass >= min_truncation_mass) {
				return Err(TruncationMassTooSmall)
			}
			Ok(
				|u| {
					up = clamp_open(f_lo + clamp_open(u) * mass)
					x =
						if up < fc {
							lo + span * sqrt_pos(up * fc)
						} else {
							hi - span * sqrt_pos((1.0 - up) * rc)
						}
					clamp_f64(x, t_lo, t_hi)
				},
			)
		}
	}

	## Direct CDF `F(x)` for `TriangularConfig`.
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
		left = mode - lo
		right = hi - mode
		fc = left / span
		if t_lo <= lo and t_hi >= hi {
			return Ok(|x| if (x.is_nan()) x else tri_cdf(x, lo, hi, mode, span, left, right, fc))
		}
		f_lo = tri_cdf(t_lo, lo, hi, mode, span, left, right, fc)
		f_hi = tri_cdf(t_hi, lo, hi, mode, span, left, right, fc)
		mass = f_hi - f_lo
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
					clamp_f64((tri_cdf(x, lo, hi, mode, span, left, right, fc) - f_lo) / mass, 0.0, 1.0)
				},
		)
	}

	## Triangular distribution on `[lo, hi]` with peak at `mode` (`lo <= mode <= hi`, `lo < hi`).
	##
	## Returns `Err(InvalidParams)` if parameters or `bounds` are invalid; returns
	## `Err(TruncationMassTooSmall)` if the surviving mass is below `1e-12`.
	triangular : Generator(state, F64), TriangularConfig -> Try(Generator(state, F64), [InvalidParams, TruncationMassTooSmall])
	triangular = |open_f64, config| Ok(Core.map(open_f64, triangular_quantile(config)?))

	## Direct monotone inverse CDF `Q(u)` for `PertConfig` over `u` in `(0, 1)`.
	pert_quantile : PertConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	pert_quantile = |{ lo, mode, hi, lambda, bounds }| {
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
		u_lo = clamp_f64((t_lo - lo) / span, 0.0, 1.0)
		u_hi = clamp_f64((t_hi - lo) / span, 0.0, 1.0)
		log_beta = Math.lgamma(alpha) + Math.lgamma(beta_param) - Math.lgamma(alpha + beta_param)
		split = (alpha + 1.0) / (alpha + beta_param + 2.0)

		if u_lo > split {
			s_lo = 1.0 - u_hi
			s_hi = 1.0 - u_lo
			tail_lo = Math.inc_beta(s_lo, beta_param, alpha)
			tail_hi = Math.inc_beta(s_hi, beta_param, alpha)
			mass = tail_hi - tail_lo
			if !(mass >= min_truncation_mass) {
				return Err(TruncationMassTooSmall)
			}
			Ok(
				|u| {
					target = clamp_open(tail_lo + (1.0 - clamp_open(u)) * mass)
					s = beta_inv_cdf(target, beta_param, alpha, log_beta, s_lo, s_hi)
					clamp_f64(hi - span * s, t_lo, t_hi)
				},
			)
		} else {
			f_lo = Math.inc_beta(u_lo, alpha, beta_param)
			f_hi = Math.inc_beta(u_hi, alpha, beta_param)
			mass = f_hi - f_lo
			if !(mass >= min_truncation_mass) {
				return Err(TruncationMassTooSmall)
			}
			Ok(
				|u| {
					target = clamp_open(f_lo + clamp_open(u) * mass)
					t = beta_inv_cdf(target, alpha, beta_param, log_beta, u_lo, u_hi)
					clamp_f64(lo + span * t, t_lo, t_hi)
				},
			)
		}
	}

	## Direct CDF `F(x)` for `PertConfig`.
	pert_cdf : PertConfig -> Try((F64 -> F64), [InvalidParams, TruncationMassTooSmall])
	pert_cdf = |{ lo, mode, hi, lambda, bounds }| {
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
		u_lo = clamp_f64((t_lo - lo) / span, 0.0, 1.0)
		u_hi = clamp_f64((t_hi - lo) / span, 0.0, 1.0)
		split = (alpha + 1.0) / (alpha + beta_param + 2.0)

		if u_lo > split {
			tail_lo = Math.inc_beta(1.0 - u_hi, beta_param, alpha)
			tail_hi = Math.inc_beta(1.0 - u_lo, beta_param, alpha)
			mass = tail_hi - tail_lo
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
						u = clamp_f64((x - lo) / span, 0.0, 1.0)
						tail_x = Math.inc_beta(1.0 - u, beta_param, alpha)
						clamp_f64((tail_hi - tail_x) / mass, 0.0, 1.0)
					},
			)
		} else {
			f_lo = Math.inc_beta(u_lo, alpha, beta_param)
			f_hi = Math.inc_beta(u_hi, alpha, beta_param)
			mass = f_hi - f_lo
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
						u = clamp_f64((x - lo) / span, 0.0, 1.0)
						clamp_f64((Math.inc_beta(u, alpha, beta_param) - f_lo) / mass, 0.0, 1.0)
					},
			)
		}
	}

	## Modified PERT distribution on `[lo, hi]` with peak `mode` and shape `lambda > 0`.
	##
	## Untruncated PERT samples via a scaled Beta draw; truncated PERT inverts the
	## regularized incomplete beta CDF over `[lo, hi]` intersected with `bounds`.
	## Use `pert_quantile` when you need a 1-uniform monotone inverse CDF for
	## untruncated PERT as well.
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
			return Ok(
				Core.map(
					beta_unit_gen(open_f64, alpha, beta_param),
					|t| clamp_f64(lo + span * t, lo, hi),
				),
			)
		}
		Ok(Core.map(open_f64, pert_quantile(config)?))
	}

	## Gamma distribution with `shape > 0` and `scale > 0` (`mean = shape * scale`).
	##
	## Uses Marsaglia-Tsang (2000) with the `u^(1/shape)` boost for `shape < 1`.
	## Returns `Err(InvalidParams)` if `shape` or `scale` is non-finite or `<= 0`.
	gamma : Generator(state, F64), GammaConfig -> Try(Generator(state, F64), [InvalidParams])
	gamma = |open_f64, { shape, scale }| {
		if !shape.is_finite() or !scale.is_finite() or !(shape > 0.0) or !(scale > 0.0) {
			return Err(InvalidParams)
		}
		if shape == 1.0 {
			return Ok(Core.map(open_f64, |u| (0.0 - (Math.log1p(0.0 - clamp_open(u)) ?? 0.0)) * scale))
		}
		if shape > 1.0 {
			Ok(Core.map(gamma_ge1(open_f64, shape), |g| g * scale))
		} else {
			boost_gen = gamma_ge1(open_f64, shape + 1.0)
			Ok(
				|state| {
					{ value: g, state: state2 } = boost_gen(state)
					{ value: u, state: state3 } = open_f64(state2)
					factor = Math.exp((Math.ln(clamp_open(u)) ?? 0.0) / shape)
					{ value: g * factor * scale, state: state3 }
				},
			)
		}
	}

	## Beta distribution on `(0, 1)` with `alpha > 0` and `beta > 0`.
	##
	## Samples via a ratio of independent Gamma draws (`g1 / (g1 + g2)`), switching to
	## log-space when either shape is `< 1` to avoid `0 / 0` underflow.
	## Returns `Err(InvalidParams)` if `alpha` or `beta` is non-finite or `<= 0`.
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

	## Compile a mode-centred CDF `CountTable` for `PoissonConfig`.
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
	poisson : Generator(state, F64), PoissonConfig -> Try(Generator(state, U64), [InvalidParams, EmptySupport, SupportTooWide])
	poisson = |open_f64, config| Ok(poisson_table(config)?.generator(open_f64))

	## Compile a mode-centred CDF `CountTable` for `NegBinConfig`.
	neg_bin_table : NegBinConfig -> Try(CountTable, [InvalidParams, EmptySupport, SupportTooWide])
	neg_bin_table = |{ mean, dispersion, min, max }| {
		if !mean.is_finite() or !dispersion.is_finite() or !(mean > 0.0) or dispersion < 0.0 {
			return Err(InvalidParams)
		}
		if min > max {
			return Err(EmptySupport)
		}
		family = if (dispersion < 1e-9) Poisson(mean) else NegBin(mean, dispersion)
		if mean >= two_pow_64 and max == U64.highest {
			return Err(SupportTooWide)
		}
		build_count_table(family, min, max)
	}

	## Negative binomial distribution (NB2: `variance = mean + dispersion * mean^2`),
	## truncated to `[min, max]`.
	##
	## `dispersion < 1e-9` collapses to `poisson` with `lambda = mean`.
	neg_bin : Generator(state, F64), NegBinConfig -> Try(Generator(state, U64), [InvalidParams, EmptySupport, SupportTooWide])
	neg_bin = |open_f64, config| Ok(neg_bin_table(config)?.generator(open_f64))

	## Compile a mode-centred CDF `CountTable` for `BinomialConfig`.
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
	binomial : Generator(state, F64), BinomialConfig -> Try(Generator(state, U64), [InvalidParams, EmptySupport, SupportTooWide])
	binomial = |open_f64, config| Ok(binomial_table(config)?.generator(open_f64))

	# --------------------------------------------------------------------------
	# Piecewise quantile interpolation
	# --------------------------------------------------------------------------

	## Direct inverse CDF `Q(u)` for `QuantilesConfig` over `u` in `(0, 1)`.
	quantiles_quantile : QuantilesConfig -> Try((F64 -> F64), [InvalidKnots, InvalidParams, InfiniteTailVariance, TruncationMassTooSmall])
	quantiles_quantile = |config| {
		{ table, lo, hi, pm, ym, vm, tail_scale, upper_exp } = compile_quantiles(config)?
		if !lo.is_finite() and !hi.is_finite() {
			return Ok(|u| q_inv(table, clamp_open(u)))
		}
		if upper_exp {
			surv_lo =
				if lo == vm {
					1.0 - pm
				} else {
					y_lo = if (table.log_scale) (Math.ln(lo) ?? -(F64.infinity)) else lo
					(1.0 - pm) * Math.exp(0.0 - (y_lo - ym) / tail_scale)
				}
			surv_hi =
				if !hi.is_finite() {
					0.0
				} else {
					y_hi = if (table.log_scale) (Math.ln(hi) ?? -(F64.infinity)) else hi
					(1.0 - pm) * Math.exp(0.0 - (y_hi - ym) / tail_scale)
				}
			mass = surv_lo - surv_hi
			if !(mass >= min_truncation_mass) {
				return Err(TruncationMassTooSmall)
			}
			Ok(
				|u| {
					q = clamp_open(surv_hi + (1.0 - clamp_open(u)) * mass)
					y_out = ym - (Math.ln(q / (1.0 - pm)) ?? 0.0) * tail_scale
					x_out = if (table.log_scale) Math.exp(y_out) else y_out
					clamp_f64(x_out, lo, hi)
				},
			)
		} else {
			f_lo = q_cdf(table, lo)
			f_hi = q_cdf(table, hi)
			mass = f_hi - f_lo
			if !(mass >= min_truncation_mass) {
				return Err(TruncationMassTooSmall)
			}
			Ok(
				|u| {
					up = clamp_open(f_lo + clamp_open(u) * mass)
					clamp_f64(q_inv(table, up), lo, hi)
				},
			)
		}
	}

	## Direct CDF `F(x)` for `QuantilesConfig`.
	quantiles_cdf : QuantilesConfig -> Try((F64 -> F64), [InvalidKnots, InvalidParams, InfiniteTailVariance, TruncationMassTooSmall])
	quantiles_cdf = |config| {
		{ table, lo, hi, pm, ym, vm, tail_scale, upper_exp } = compile_quantiles(config)?
		if !lo.is_finite() and !hi.is_finite() {
			return Ok(|x| if (x.is_nan()) x else q_cdf(table, x))
		}
		if upper_exp {
			surv_lo =
				if lo == vm {
					1.0 - pm
				} else {
					y_lo = if (table.log_scale) (Math.ln(lo) ?? -(F64.infinity)) else lo
					(1.0 - pm) * Math.exp(0.0 - (y_lo - ym) / tail_scale)
				}
			surv_hi =
				if !hi.is_finite() {
					0.0
				} else {
					y_hi = if (table.log_scale) (Math.ln(hi) ?? -(F64.infinity)) else hi
					(1.0 - pm) * Math.exp(0.0 - (y_hi - ym) / tail_scale)
				}
			mass = surv_lo - surv_hi
			if !(mass >= min_truncation_mass) {
				return Err(TruncationMassTooSmall)
			}
			Ok(
				|x|
					if x.is_nan() {
						x
					} else if x <= lo {
						0.0
					} else if x >= hi {
						1.0
					} else {
						y_x = if (table.log_scale) (Math.ln(x) ?? -(F64.infinity)) else x
						surv_x = (1.0 - pm) * Math.exp(0.0 - (y_x - ym) / tail_scale)
						clamp_f64((surv_lo - surv_x) / mass, 0.0, 1.0)
					},
			)
		} else {
			f_lo = q_cdf(table, lo)
			f_hi = q_cdf(table, hi)
			mass = f_hi - f_lo
			if !(mass >= min_truncation_mass) {
				return Err(TruncationMassTooSmall)
			}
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
	}

	## Distribution defined by piecewise-linear quantile knots with linear or
	## exponential tails, optional log-scale interpolation, and optional truncation.
	quantiles : Generator(state, F64), QuantilesConfig -> Try(Generator(state, F64), [InvalidKnots, InvalidParams, InfiniteTailVariance, TruncationMassTooSmall])
	quantiles = |open_f64, config| Ok(Core.map(open_f64, quantiles_quantile(config)?))

	# --------------------------------------------------------------------------
	# Weighted mixture of generators
	# --------------------------------------------------------------------------

	## Sample from a non-empty weighted mixture of generators in `O(log K)` time.
	##
	## Zero-weight entries are never selected. Returns `Err(InvalidWeights)` if any
	## weight is negative or non-finite, or if the total weight is not finite and `> 0`.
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
		gens = $gens

		Ok(
			|state| {
				{ value: u, state: state2 } = open_f64(state)
				idx = Core.upper_bound_f64(cum, u)
				match gens.get(idx) {
					Ok(gen) => gen(state2)
					Err(OutOfBounds) => crash "Distributions.weighted: index out of bounds"
				}
			},
		)
	}

	## Sample from a list of weighted generators, returning `Err(ListWasEmpty)` if the
	## list is empty or `Err(InvalidWeights)` if the weights are invalid.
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

# Smallest normal positive F64 (2^-1022) and scaling factors for subnormal sqrt.
two_pow_neg_1022 : F64
two_pow_neg_1022 = F64.from_bits(0x0010_0000_0000_0000)

two_pow_54 : F64
two_pow_54 = F64.from_bits(0x4350_0000_0000_0000)

two_pow_neg_27 : F64
two_pow_neg_27 = F64.from_bits(0x3e40_0000_0000_0000)

# Maximum tabulated support size for discrete count distributions.
count_cap : U64
count_cap = 1_048_576

# Geometric tail cut-off relative to tabulated mass (far below 2^-53).
count_tail_eps : F64
count_tail_eps = 1e-20

clamp_open : F64 -> F64
clamp_open = |u|
	if u < u_min {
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

# Accurate square root for finite x >= 0 via bit-level initial guess + 6 Newton steps.
sqrt_pos : F64 -> F64
sqrt_pos = |x| {
	if !(x > 0.0) {
		return 0.0
	}
	if !x.is_finite() {
		return F64.infinity
	}
	(scaled, post_scale) =
		if x < two_pow_neg_1022 {
			(x * two_pow_54, two_pow_neg_27)
		} else {
			(x, 1.0)
		}
	bits = F64.to_bits(scaled)
	var $y = F64.from_bits(bits.shr_zf_wrap(1).plus_wrap(0x1ff8_0000_0000_0000))
	$y = 0.5 * ($y + scaled / $y)
	$y = 0.5 * ($y + scaled / $y)
	$y = 0.5 * ($y + scaled / $y)
	$y = 0.5 * ($y + scaled / $y)
	$y = 0.5 * ($y + scaled / $y)
	$y = 0.5 * ($y + scaled / $y)
	$y * post_scale
}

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

reverse_f64 : List(F64) -> List(F64)
reverse_f64 = |xs| {
	var $out = List.with_capacity(xs.len())
	var $i = xs.len()
	while $i > 0 {
		$i = $i - 1
		$out = $out.append(xs.get($i) ?? 0.0)
	}
	$out
}

# ==============================================================================
# Triangular, Gamma, Beta & PERT internals
# ==============================================================================

tri_cdf : F64, F64, F64, F64, F64, F64, F64, F64 -> F64
tri_cdf = |x, lo, hi, mode, span, left, right, fc|
	if x <= lo {
		0.0
	} else if x >= hi {
		1.0
	} else if x < mode {
		d = x - lo
		(d / span) * (d / left)
	} else if x == mode {
		fc
	} else {
		d = hi - x
		1.0 - (d / span) * (d / right)
	}

# Marsaglia-Tsang (2000) Gamma(shape, 1.0) for shape >= 1.0.
gamma_ge1 : Core.Generator(state, F64), F64 -> Core.Generator(state, F64)
gamma_ge1 = |open_f64, shape| {
	d = shape - (1.0 / 3.0)
	c = 1.0 / sqrt_pos(9.0 * d)
	|var $state| {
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
}

# Log of a unit-scale Gamma draw; avoids underflow for very small shape parameters.
log_gamma_unit : Core.Generator(state, F64), F64 -> Core.Generator(state, F64)
log_gamma_unit = |open_f64, shape|
	if shape == 1.0 {
		Core.map(
			open_f64,
			|u| {
				e = 0.0 - (Math.log1p(0.0 - clamp_open(u)) ?? 0.0)
				Math.ln(e) ?? -(F64.infinity)
			},
		)
	} else if shape > 1.0 {
		Core.map(gamma_ge1(open_f64, shape), |g| Math.ln(g) ?? -(F64.infinity))
	} else {
		boost_gen = gamma_ge1(open_f64, shape + 1.0)
		|state| {
			{ value: g, state: state2 } = boost_gen(state)
			{ value: u, state: state3 } = open_f64(state2)
			lg = (Math.ln(g) ?? -(F64.infinity)) + (Math.ln(clamp_open(u)) ?? -(F64.infinity)) / shape
			{ value: lg, state: state3 }
		}
	}

# Beta(alpha, beta) on (0, 1); assumes alpha > 0, beta > 0 are finite.
beta_unit_gen : Core.Generator(state, F64), F64, F64 -> Core.Generator(state, F64)
beta_unit_gen = |open_f64, alpha, beta_param|
	if alpha == 1.0 and beta_param == 1.0 {
		open_f64
	} else if alpha >= 1.0 and beta_param >= 1.0 {
		g1_gen = if (alpha == 1.0) Distributions.standard_exponential(open_f64) else gamma_ge1(open_f64, alpha)
		g2_gen = if (beta_param == 1.0) Distributions.standard_exponential(open_f64) else gamma_ge1(open_f64, beta_param)
		|state| {
			{ value: g1, state: state2 } = g1_gen(state)
			{ value: g2, state: state3 } = g2_gen(state2)
			{ value: g1 / (g1 + g2), state: state3 }
		}
	} else {
		lg1_gen = log_gamma_unit(open_f64, alpha)
		lg2_gen = log_gamma_unit(open_f64, beta_param)
		|state| {
			{ value: lg1, state: state2 } = lg1_gen(state)
			{ value: lg2, state: state3 } = lg2_gen(state2)
			val =
				if lg1 >= lg2 {
					1.0 / (1.0 + Math.exp(lg2 - lg1))
				} else {
					e = Math.exp(lg1 - lg2)
					e / (1.0 + e)
				}
			{ value: val, state: state3 }
		}
	}

# Safeguarded Newton-bisection inverse of I_x(a, b) = target on [x_lo, x_hi] subset [0, 1].
beta_inv_cdf : F64, F64, F64, F64, F64, F64 -> F64
beta_inv_cdf = |target, a, b, log_beta, x_lo, x_hi| {
	var $lo = x_lo
	var $hi = x_hi
	var $x = 0.5 * (x_lo + x_hi)
	var $iter = 0.U64
	var $done = False
	while !$done and $iter < 64 {
		fx = Math.inc_beta($x, a, b) - target
		if fx < 0.0 {
			$lo = $x
		} else {
			$hi = $x
		}
		if ($hi - $lo) <= 1e-15 * max_f64(1.0, $x) or abs_f64(fx) <= 1e-15 {
			$done = True
		} else {
			log_pdf =
				(a - 1.0) * (Math.ln($x) ?? -(F64.infinity))
					+ (b - 1.0) * (Math.log1p(0.0 - $x) ?? -(F64.infinity))
					- log_beta
			pdf = Math.exp(log_pdf)
			$x =
				if pdf > 0.0 and pdf.is_finite() {
					cand = $x - fx / pdf
					if (cand > $lo and cand < $hi) cand else 0.5 * ($lo + $hi)
				} else {
					0.5 * ($lo + $hi)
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
		NegBin(m, a) => {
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
		NegBin(m, a) => {
			r = 1.0 / a
			if (r >= 1.0) count_ratio(family, n) else m / (r + m)
		}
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

	# Upward walk from start toward hi.
	var $ups = []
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
	var $downs = []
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

	n_low = start - $downs.len()
	weights = reverse_f64($downs).append(1.0).concat($ups)
	total = weights.fold(0.0, |acc, x| acc + x)
	last = weights.len() - 1
	var $cdf = List.with_capacity(weights.len())
	var $run = 0.0
	var $i = 0.U64
	for x in weights {
		$run = $run + x
		$cdf = $cdf.append(if ($i == last) 1.0 else min_f64($run / total, 1.0))
		$i = $i + 1
	}

	Ok(Distributions.CountTable.({ lo, hi, n_low, cdf: $cdf }))
}

CompiledQuantiles : {
	table : QuantileTable,
	lo : F64,
	hi : F64,
	pm : F64,
	ym : F64,
	vm : F64,
	tail_scale : F64,
	upper_exp : Bool,
}

compile_quantiles : Distributions.QuantilesConfig -> Try(CompiledQuantiles, [InvalidKnots, InvalidParams, InfiniteTailVariance, TruncationMassTooSmall])
compile_quantiles = |{ knots, log_scale, tails, bounds }| {
	m = knots.len()
	if m < 2 {
		return Err(InvalidKnots)
	}
	var $ps = List.with_capacity(m)
	var $vs = List.with_capacity(m)
	var $ys = List.with_capacity(m)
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
		$ps = $ps.append(p)
		$vs = $vs.append(v)
		$ys = $ys.append(y)
		$prev_p = p
		$prev_v = v
		$i = $i + 1
	}

	p1 = $ps.first() ?? 0.5
	p2 = $ps.get(1) ?? 0.5
	y1 = $ys.first() ?? 0.0
	y2 = $ys.get(1) ?? 0.0
	pm = $ps.last() ?? 0.5
	pm1 = $ps.get(m - 2) ?? 0.5
	ym = $ys.last() ?? 0.0
	ym1 = $ys.get(m - 2) ?? 0.0

	s_l = (y2 - y1) / (p2 - p1)
	s_u = (ym - ym1) / (pm - pm1)
	if !(s_l > 0.0) or !(s_u > 0.0) or !s_l.is_finite() or !s_u.is_finite() {
		return Err(InvalidKnots)
	}

	(lo_raw, hi) = parse_bounds(bounds)?
	if log_scale and tails == Exponential and !hi.is_finite() {
		lam_u = 1.0 / (s_u * (1.0 - pm))
		if !(lam_u > 2.0) {
			return Err(InfiniteTailVariance)
		}
	}

	table : QuantileTable
	table = { p: $ps, v: $vs, y: $ys, log_scale, tails, s_l, s_u }

	if !lo_raw.is_finite() and !hi.is_finite() {
		return Ok({
			table,
			lo: lo_raw,
			hi,
			pm,
			ym,
			vm: $vs.last() ?? 0.0,
			tail_scale: s_u * (1.0 - pm),
			upper_exp: False,
		})
	}

	if log_scale and !(hi > 0.0) {
		return Err(TruncationMassTooSmall)
	}
	lo = if (log_scale) max_f64(lo_raw, 0.0) else lo_raw
	vm = $vs.last() ?? 0.0
	Ok({
		table,
		lo,
		hi,
		pm,
		ym,
		vm,
		tail_scale: s_u * (1.0 - pm),
		upper_exp: tails == Exponential and lo >= vm,
	})
}

# ==============================================================================
# Quantiles internals
# ==============================================================================

QuantileTable : {
	p : List(F64),
	v : List(F64),
	y : List(F64),
	log_scale : Bool,
	tails : Distributions.TailMode,
	s_l : F64,
	s_u : F64,
}

# First index k with xs[k] > val (or xs.len() when none).
first_greater : List(F64), F64 -> U64
first_greater = |xs, val| {
	var $lo = 0.U64
	var $hi = xs.len()
	while $lo < $hi {
		mid = $lo + ($hi - $lo) // 2
		if (xs.get(mid) ?? 0.0) > val {
			$hi = mid
		} else {
			$lo = mid + 1
		}
	}
	$lo
}

# Segment index i in [0, m - 2] with xs[i] <= val <= xs[i + 1].
segment_of : List(F64), F64 -> U64
segment_of = |xs, val| {
	m = xs.len()
	k = first_greater(xs, val)
	i = if (k == 0) 0 else k - 1
	if (i + 2 > m) m - 2 else i
}

q_inv : QuantileTable, F64 -> F64
q_inv = |t, u| {
	p1 = t.p.first() ?? 0.5
	pm = t.p.last() ?? 0.5
	v1 = t.v.first() ?? 0.0
	vm = t.v.last() ?? 0.0
	y1 = t.y.first() ?? 0.0
	ym = t.y.last() ?? 0.0
	if u < p1 {
		y =
			match t.tails {
				Exponential => y1 + (Math.ln(u / p1) ?? -(F64.infinity)) * (t.s_l * p1)
				Linear => y1 + (u - p1) * t.s_l
			}
		if (t.log_scale) Math.exp(y) else y
	} else if u > pm {
		y =
			match t.tails {
				Exponential => ym - (Math.ln((1.0 - u) / (1.0 - pm)) ?? -(F64.infinity)) * (t.s_u * (1.0 - pm))
				Linear => ym + (u - pm) * t.s_u
			}
		if (t.log_scale) Math.exp(y) else y
	} else {
		i = segment_of(t.p, u)
		pa = t.p.get(i) ?? p1
		pb = t.p.get(i + 1) ?? pm
		if u == pa {
			t.v.get(i) ?? v1
		} else if u == pb {
			t.v.get(i + 1) ?? vm
		} else {
			ya = t.y.get(i) ?? y1
			yb = t.y.get(i + 1) ?? ym
			y = ya + (u - pa) * (yb - ya) / (pb - pa)
			if (t.log_scale) Math.exp(y) else y
		}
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
	p1 = t.p.first() ?? 0.5
	pm = t.p.last() ?? 0.5
	v1 = t.v.first() ?? 0.0
	vm = t.v.last() ?? 0.0
	y1 = t.y.first() ?? 0.0
	ym = t.y.last() ?? 0.0

	if x == v1 {
		p1
	} else if x == vm {
		pm
	} else if x < v1 {
		y = if (t.log_scale) (Math.ln(x) ?? -(F64.infinity)) else x
		match t.tails {
			Exponential => p1 * Math.exp((y - y1) / (t.s_l * p1))
			Linear => max_f64(p1 + (y - y1) / t.s_l, 0.0)
		}
	} else if x > vm {
		y = if (t.log_scale) (Math.ln(x) ?? -(F64.infinity)) else x
		match t.tails {
			Exponential => 1.0 - (1.0 - pm) * Math.exp(0.0 - (y - ym) / (t.s_u * (1.0 - pm)))
			Linear => min_f64(pm + (y - ym) / t.s_u, 1.0)
		}
	} else {
		i = segment_of(t.v, x)
		va = t.v.get(i) ?? v1
		vb = t.v.get(i + 1) ?? vm
		pa = t.p.get(i) ?? p1
		pb = t.p.get(i + 1) ?? pm
		if x == va {
			pa
		} else if x == vb {
			pb
		} else {
			y = if (t.log_scale) (Math.ln(x) ?? -(F64.infinity)) else x
			ya = t.y.get(i) ?? y1
			yb = t.y.get(i + 1) ?? ym
			clamp_f64(pa + (pb - pa) * (y - ya) / (yb - ya), pa, pb)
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

## sqrt_pos matches exact values across normal and subnormal magnitudes.
expect {
	d2 = abs_f64(sqrt_pos(2.0) - 1.4142135623730951)
	d9 = abs_f64(sqrt_pos(9.0) - 3.0)
	sub = F64.from_bits(0x0000_0000_0000_0004)
	dsub = abs_f64(sqrt_pos(sub) * sqrt_pos(sub) - sub)
	d2 < 1e-15 and d9 < 1e-15 and dsub < 1e-320 and sqrt_pos(0.0) == 0.0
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
