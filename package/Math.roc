## Deterministic IEEE 754 binary64 elementary and special functions.
##
## Exposed as `Random.Advanced.Math` and used by the package's distribution samplers.
## Every function is implemented in Roc with fixed polynomial coefficients and
## fixed range reductions so outputs match bit for bit across platforms without
## depending on host `libm`.
##
## ```roc
## import rand.Random.Advanced.Math
##
## y = Math.ln(2.0)?
## z = Math.norm_inv_cdf(0.975)?
## mass = Math.phi_diff(1.0, 2.0)
## ```
##
## - `ln`, `exp`: fdlibm range reduction and minimax kernels (`< 1 ulp`).
## - `expm1`, `log1p`: cancellation-free `e^x - 1` and `ln(1 + x)` near zero.
## - `norm_cdf`, `phi_diff`: standard normal CDF and reflection-safe tail
##   differences (Marsaglia Mills-ratio Taylor series and Laplace continued
##   fraction).
## - `norm_inv_cdf`: standard normal quantile (Wichura AS 241 rational
##   approximation) with exact odd symmetry around `0.5`.
## - `lgamma`: `ln Gamma(x)` via Lanczos (`g = 7, n = 9`) with recurrence for
##   `x < 0.5`.
## - `inc_beta`: regularised incomplete beta `I_x(a, b)` via modified Lentz
##   continued fraction and standardized quadrature for large shapes.
Math :: [].{

	## Natural logarithm `ln(x)`.
	##
	## Returns `Err(DomainError)` for `x <= 0.0` or `NaN`, and `Ok(+infinity)`
	## for `+infinity`. Handles subnormal inputs with error `< 1 ulp` on
	## `[1e-300, 1e300]`.
	##
	## ```roc
	## log_scale = Math.ln(2.0)?
	## ```
	ln : F64 -> Try(F64, [DomainError])
	ln = |x| {
		if x.is_nan() or !(x > 0.0) {
			Err(DomainError)
		} else if x.is_infinite() {
			Ok(F64.infinity)
		} else {
			Ok(ln_pos(x))
		}
	}

	## Exponential function `e^x`.
	##
	## Propagates `NaN`, underflows to `0.0` below `-745.1332191019412`, and
	## overflows to `+infinity` above `709.782712893384`. Error `< 1 ulp`.
	##
	## ```roc
	## scale = Math.exp(0.5)
	## ```
	exp : F64 -> F64
	exp = |x| {
		if x.is_nan() {
			x
		} else if x > exp_overflow {
			F64.infinity
		} else if x < exp_underflow {
			0.0
		} else if abs_f64(x) < 3.725290298461914e-9 {
			1.0 + x
		} else {
			exp_core(x)
		}
	}

	## `e^x - 1` without catastrophic cancellation for small `|x|`.
	##
	## ```roc
	## growth = Math.expm1(1e-12)
	## ```
	expm1 : F64 -> F64
	expm1 = |x| {
		if x.is_nan() {
			x
		} else if abs_f64(x) < half_ln2 {
			t = x * x
			c = x - t * (exp_p1 + t * (exp_p2 + t * (exp_p3 + t * (exp_p4 + t * exp_p5))))
			x + (x * c) / (2.0 - c)
		} else if x > exp_overflow {
			F64.infinity
		} else if x < -40.0 {
			-1.0
		} else {
			Math.exp(x) - 1.0
		}
	}

	## `ln(1 + x)` without catastrophic cancellation for small `|x|`.
	##
	## Returns `Err(DomainError)` for `x <= -1.0` or `NaN`, and `Ok(+infinity)`
	## for `+infinity`.
	##
	## ```roc
	## log_survival = Math.log1p(-1e-12)?
	## ```
	log1p : F64 -> Try(F64, [DomainError])
	log1p = |x| {
		if x.is_nan() or !(x > -1.0) {
			Err(DomainError)
		} else if x.is_infinite() {
			Ok(F64.infinity)
		} else {
			Ok(log1p_valid(x))
		}
	}

	## Standard normal cumulative distribution function `Phi(x)`.
	##
	## Accurate to roughly `1e-15` absolute everywhere and `1e-14` relative in
	## the lower tail. Returns `0.0` at `-infinity`, `1.0` at `+infinity`, and
	## propagates `NaN`.
	##
	## ```roc
	## below_cutoff = Math.norm_cdf(1.96)
	## ```
	norm_cdf : F64 -> F64
	norm_cdf = |x| {
		if x.is_nan() {
			x
		} else if x <= 0.0 {
			upper_tail(0.0 - x)
		} else {
			1.0 - upper_tail(x)
		}
	}

	## Standard normal probability mass `Phi(b) - Phi(a)`.
	##
	## Reflects to `Phi(-a) - Phi(-b)` when `a > 0.0` to avoid upper-tail
	## cancellation near `1.0`. Returns `0.0` when `b <= a` and propagates `NaN`.
	##
	## ```roc
	## within_two_std_devs = Math.phi_diff(-2.0, 2.0)
	## ```
	phi_diff : F64, F64 -> F64
	phi_diff = |a, b| {
		if a.is_nan() or b.is_nan() {
			F64.nan
		} else if !(b > a) {
			0.0
		} else if b - a < 0.0001 and abs_f64(a) < 40.0 {
			# Integrate a short interval about its midpoint to avoid subtracting
			# near-equal CDFs. Include the second and fourth derivatives.
			d = b - a
			mid = 0.5 * (a + b)
			m2 = mid * mid
			d2 = d * d
			correction = (m2 - 1.0) / 24.0 + d2 * (m2 * m2 - 6.0 * m2 + 3.0) / 1920.0
			d * Math.exp(-0.5 * m2 - ln_sqrt_2pi) * (1.0 + d2 * correction)
		} else if a > 0.0 {
			Math.norm_cdf(0.0 - a) - Math.norm_cdf(0.0 - b)
		} else {
			Math.norm_cdf(b) - Math.norm_cdf(a)
		}
	}

	## Standard normal quantile `Phi^-1(u)` for `u` in `(0.0, 1.0)`.
	##
	## Uses Wichura's Algorithm AS 241 (`PPND16`) full-precision rational
	## approximation. Evaluates the upper half by reflecting `1.0 - u`, giving
	## exact odd symmetry `norm_inv_cdf(1.0 - u) == -norm_inv_cdf(u)` whenever
	## `1.0 - u` is exact (including down to `2^-53`). Returns `Err(DomainError)`
	## for `u <= 0.0`, `u >= 1.0`, or `NaN`.
	##
	## ```roc
	## cutoff = Math.norm_inv_cdf(0.975)?
	## ```
	norm_inv_cdf : F64 -> Try(F64, [DomainError])
	norm_inv_cdf = |u| {
		if !(u > 0.0 and u < 1.0) {
			Err(DomainError)
		} else if u == 0.5 {
			Ok(0.0)
		} else if u > 0.5 {
			Ok(0.0 - norm_inv_lower(1.0 - u))
		} else {
			Ok(norm_inv_lower(u))
		}
	}

	## Natural logarithm of the gamma function `ln Gamma(x)` for `x > 0.0`.
	##
	## Uses the Lanczos approximation (`g = 7, n = 9`) with recurrence
	## `ln Gamma(x) = ln Gamma(x + 1) - ln(x)` for `x < 0.5`. Returns
	## `+infinity` for `x <= 0.0` or `+infinity`, and propagates `NaN`.
	##
	## ```roc
	## log_factorial_10 = Math.lgamma(11.0)
	## ```
	lgamma : F64 -> F64
	lgamma = |x| {
		if x.is_nan() {
			x
		} else if !(x > 0.0) or x.is_infinite() {
			F64.infinity
		} else if x < 0.5 {
			Math.lgamma(x + 1.0) - ln_pos(x)
		} else {
			y = x - 1.0
			a =
				0.99999999999980993
					+ 676.5203681218851 / (y + 1.0)
					- 1259.1392167224028 / (y + 2.0)
					+ 771.32342877765313 / (y + 3.0)
					- 176.61502916214059 / (y + 4.0)
					+ 12.507343278686905 / (y + 5.0)
					- 0.13857109526572012 / (y + 6.0)
					+ 9.9843695780195716e-6 / (y + 7.0)
					+ 1.5056327351493116e-7 / (y + 8.0)
			t = y + 7.5
			0.9189385332046727 + (y + 0.5) * ln_pos(t) - t + ln_pos(a)
		}
	}

	## Evaluate the beta CDF `I_x(a, b)`. Both shapes must be positive.
	## Non-positive shapes or any NaN input give NaN. For valid shapes,
	## `x <= 0` gives zero and `x >= 1` gives one.
	##
	## The implementation uses a continued fraction for ordinary inputs,
	## a series for small shapes and quadrature for two large shapes.
	## Log-gamma ratios avoid subtracting nearly equal large values.
	##
	## ```roc
	## below_half = Math.inc_beta(0.5, 2.0, 5.0)
	## ```
	inc_beta : F64, F64, F64 -> F64
	inc_beta = |x, a, b| {
		if x.is_nan() or a.is_nan() or b.is_nan() or !(a > 0.0) or !(b > 0.0) {
			F64.nan
		} else if x <= 0.0 {
			0.0
		} else if x >= 1.0 {
			1.0
		} else if (x == 0.5 and a == b) or (a == 1.0 and b == 1.0) {
			x
		} else if b == 1.0 {
			Math.exp(a * ln_pos(x))
		} else if a == 1.0 {
			0.0 - Math.expm1(b * log1p_valid(0.0 - x))
		} else if b < 0.01 and x >= (a + 1.0) / (a + b + 2.0) {
			0.0 - Math.expm1(beta_small_log(1.0 - x, b, a))
		} else if a < 0.01 and x < (a + 1.0) / (a + b + 2.0) {
			Math.exp(beta_small_log(x, a, b))
		} else if a > 1.0 and b > 1.0 and a < 16.0 and b < 16.0 and (if (x <= 0.5) b else a) <= 2.0 {
			# The integrated binomial series has only negative corrections
			# here. Each is at most half its predecessor on the nearer side.
			# This avoids accumulated rounding in the continued fraction.
			(c, d, t) = if (x <= 0.5) (a, b, x) else (b, a, 1.0 - x)
			base = Math.lgamma(c + d) - Math.lgamma(d) - Math.lgamma(c + 1.0)
			log_tail = beta_series_log(t, c, d, base)
			if (x <= 0.5) Math.exp(log_tail) else 0.0 - Math.expm1(log_tail)
		} else if a >= 1e5 and b >= 1e5 {
			beta_large(x, a, b)
		} else if b >= 1e5 {
			beta_skewed(x, a, b, False)
		} else if a >= 1e5 {
			beta_skewed(1.0 - x, b, a, True)
		} else {
			# Absorb division by the leading shape into Gamma(shape+1).
			# Otherwise the prefactor can underflow before division.
			lower = x < (a + 1.0) / (a + b + 2.0)
			(c, d, t) = if (lower) (a, b, x) else (b, a, 1.0 - x)
			log_scale = beta_log_scale(x, a, b, c, d)
			fraction = beta_cf_impl(t, c, d)
			tail = if (log_scale < -680.0) Math.exp(log_scale + ln_pos(fraction)) else Math.exp(log_scale) * fraction
			if (lower) tail else 1.0 - tail
		}
	}
}

# Floating-point internals -----------------------------------------------------

# Stirling correction for z >= 16, through 1/z^9.
stirling_correction : F64 -> F64
stirling_correction = |z| {
	t = 1.0 / (z * z)
	(1.0 / 12.0 + t * (-1.0 / 360.0 + t * (1.0 / 1260.0 + t * (-1.0 / 1680.0 + t / 1188.0)))) / z
}

# log Gamma(z + h) - log Gamma(z), even when z + h rounds to z.
# Shift both arguments together, then difference Stirling's expansion
# term by term. This path is for small h relative to the larger argument.
log_gamma_delta : F64, F64 -> F64
log_gamma_delta = |var $z, h| {
	var $shift = 0.0
	while $z < 16.0 {
		ratio = h / $z
		$shift = $shift - (if (ratio.is_finite()) log1p_valid(ratio) else ln_pos(h) - ln_pos($z))
		$z = $z + 1.0
	}
	z = $z
	r = log1p_valid(h / z)
	main = h * (ln_pos(z) - 1.0) + (z + h - 0.5) * r
	# (z+h)^(-k) - z^(-k) = z^(-k) * expm1(-k*r).
	t = 1.0 / (z * z)
	diff = Math.expm1(0.0 - r) / 12.0
		+ t * (0.0 - Math.expm1(-3.0 * r) / 360.0
			+ t * (Math.expm1(-5.0 * r) / 1260.0 - t * Math.expm1(-7.0 * r) / 1680.0))
	$shift + main + diff / z
}

# For tiny a the lower CDF may round to 1. Integrate the binomial
# expansion of (1-t)^(b-1), keeping the leading 1 out of the sum.
# Here x < (1+a)/(2+a+b), so b*x <= 1.01 and x < 0.51.
beta_small_log : F64, F64, F64 -> F64
beta_small_log = |x, a, b| beta_series_log(x, a, b, log_gamma_delta(b, a) - log_gamma_delta(1.0, a))

beta_series_log : F64, F64, F64, F64 -> F64
beta_series_log = |x, a, b, base| {
	var $term = a * (1.0 - b) * x / (a + 1.0)
	var $sum = $term
	var $i = 2.0
	while $i <= 64.0 and abs_f64($term) > 1e-16 * a {
		$term = $term * (($i - b) * x / $i) * ((a + $i - 1.0) / (a + $i))
		$sum = $sum + $term
		$i = $i + 1.0
	}
	base + a * ln_pos(x) + log1p_valid($sum)
}

# log(x^a (1-x)^b / (c B(a,b))). Near the mean, cancel both linear
# terms algebraically instead of subtracting logs of order n log(n).
beta_log_scale : F64, F64, F64, F64, F64 -> F64
beta_log_scale = |x, a, b, c, d| {
	n = a + b
	if a >= 16.0 and b >= 16.0 {
		delta = b * x - a * (1.0 - x)
		power = if abs_f64(delta) < 0.25 * a and abs_f64(delta) < 0.25 * b {
			0.0 - a * log_remainder(delta / a) - b * log_remainder(0.0 - delta / b)
		} else {
			a * ln_pos(x * (n / a)) + b * ln_pos((1.0 - x) * (n / b))
		}
		return power + 0.5 * ln_pos(d / (c * n)) - ln_sqrt_2pi
			+ stirling_correction(n) - stirling_correction(a) - stirling_correction(b)
	}
	base = if d >= 16.0 {
		log_gamma_delta(d, c) - Math.lgamma(c + 1.0)
	} else if c >= 16.0 {
		log_gamma_delta(c, d) - Math.lgamma(d) - ln_pos(c)
	} else {
		Math.lgamma(n) - Math.lgamma(d) - Math.lgamma(c + 1.0)
	}
	base + a * ln_pos(x) + b * log1p_valid(0.0 - x)
}

abs_f64 : F64 -> F64
abs_f64 = |x| F64.from_bits(x.to_bits().bitwise_and(0x7FFF_FFFF_FFFF_FFFF))

# `2^k` for `k` in `[-1022, 1023]`.
pow2 : I64 -> F64
pow2 = |k| F64.from_bits((k + 1023).to_u64_wrap().shl_wrap(52))

# `y * 2^k` with at most one rounding (subnormal results round once).
scalbn : F64, I64 -> F64
scalbn = |y, k| {
	if k > 1023 {
		y * pow2(1023) * pow2(k - 1023)
	} else if k < -1022 {
		(y * pow2(k + 1000)) * pow2(-1000)
	} else {
		y * pow2(k)
	}
}

# Round half away from zero to `I64` (`|x| < 2^62`).
round_half_away_i64 : F64 -> I64
round_half_away_i64 = |x| if (x >= 0.0) (x + 0.5).to_i64_wrap() else 0 - (0.5 - x).to_i64_wrap()

two_pow_53 : F64
two_pow_53 = 9007199254740992.0

ln2_hi : F64
ln2_hi = 6.93147180369123816490e-01

ln2_lo : F64
ln2_lo = 1.90821492927058770002e-10

inv_ln2 : F64
inv_ln2 = 1.44269504088896338700e+00

half_ln2 : F64
half_ln2 = 0.34657359027997264

sqrt2 : F64
sqrt2 = 1.4142135623730951

# Bounds for the reduced fdlibm `log1p` polynomial domain `[sqrt(2)/2 - 1, sqrt(2) - 1]`.
log1p_lo : F64
log1p_lo = -0.2928932188134525

log1p_hi : F64
log1p_hi = 0.4142135623730951

exp_overflow : F64
exp_overflow = 7.09782712893383973096e+02

exp_underflow : F64
exp_underflow = -7.45133219101941108420e+02

exp_p1 : F64
exp_p1 = 1.66666666666666019037e-01

exp_p2 : F64
exp_p2 = -2.77777777770155933842e-03

exp_p3 : F64
exp_p3 = 6.61375632143793436117e-05

exp_p4 : F64
exp_p4 = -1.65339022054652515390e-06

exp_p5 : F64
exp_p5 = 4.13813679705723846039e-08

lg1 : F64
lg1 = 6.666666666666735130e-01

lg2 : F64
lg2 = 3.999999999940941908e-01

lg3 : F64
lg3 = 2.857142874366239149e-01

lg4 : F64
lg4 = 2.222219843214978396e-01

lg5 : F64
lg5 = 1.818357216161805012e-01

lg6 : F64
lg6 = 1.531383769920937332e-01

lg7 : F64
lg7 = 1.479819860511658591e-01

# `exp` for finite `x` in `[exp_underflow, exp_overflow]`: `x = k*ln2 + r`,
# `|r| <= ln2/2`, `e^r = 1 + r + r*c/(2 - c)` with degree-5 minimax `c` (fdlibm).
exp_core : F64 -> F64
exp_core = |x| {
	k = round_half_away_i64(x * inv_ln2)
	kf = k.to_f64()
	hi = x - kf * ln2_hi
	lo = kf * ln2_lo
	r = hi - lo
	t = r * r
	c = r - t * (exp_p1 + t * (exp_p2 + t * (exp_p3 + t * (exp_p4 + t * exp_p5))))
	y = 1.0 - ((lo - (r * c) / (2.0 - c)) - hi)
	scalbn(y, k)
}

# `ln` for finite `x > 0`: `x = 2^k * (1 + f)` with `sqrt(2)/2 < 1 + f <= sqrt(2)`,
# `s = f / (2 + f)`, degree-14 minimax in `s` (fdlibm).
ln_pos : F64 -> F64
ln_pos = |x0| {
	(x, k0) = if (x0.to_bits().shr_zf_wrap(52) == 0) (x0 * 18014398509481984.0, -54.I64) else (x0, 0.I64)
	b = x.to_bits()
	e = b.shr_zf_wrap(52).bitwise_and(0x7FF).to_i64_wrap() - 1023
	m0 = F64.from_bits(b.bitwise_and(0x000F_FFFF_FFFF_FFFF).bitwise_or(0x3FF0_0000_0000_0000))
	(m, k) = if (m0 > sqrt2) (m0 * 0.5, k0 + e + 1) else (m0, k0 + e)
	f = m - 1.0
	s = f / (2.0 + f)
	z = s * s
	w = z * z
	t1 = w * (lg2 + w * (lg4 + w * lg6))
	t2 = z * (lg1 + w * (lg3 + w * (lg5 + w * lg7)))
	r = t2 + t1
	hfsq = 0.5 * f * f
	dk = k.to_f64()
	dk * ln2_hi - ((hfsq - (s * (hfsq + r) + dk * ln2_lo)) - f)
}

# `ln(1 + x)` for finite `x > -1.0`.
# Inside `[sqrt(2)/2 - 1, sqrt(2) - 1]`, evaluates the fdlibm polynomial directly
# in `f = x` without forming `1.0 + x`. Outside that band, uses compensated
# `u = 1.0 + x` with exact rounding residual `c` so `ln(1 + x) = ln(u) + c / u`.
log1p_valid : F64 -> F64
log1p_valid = |x| {
	if x >= log1p_lo and x <= log1p_hi {
		x - log_remainder(x)
	} else if x >= two_pow_53 {
		ln_pos(x)
	} else {
		u = 1.0 + x
		c = if (x >= 1.0) 1.0 - (u - x) else x - (u - 1.0)
		ln_pos(u) + c / u
	}
}

# Normal distribution internals ------------------------------------------------

ln_sqrt_2pi : F64
ln_sqrt_2pi = 0.9189385332046728

# Upper tail `Q(t) = 1 - Phi(t)` for `t >= 0` as Mills ratio `R(t) * phi(t)`.
upper_tail : F64 -> F64
upper_tail = |t| {
	if t > 38.5 {
		0.0
	} else {
		ratio = if (t < 3.0) mills_series(t) else mills_cf(t, if (t < 5.0) 80 else 32)
		ratio * Math.exp(-0.5 * t * t - ln_sqrt_2pi)
	}
}

# Mills ratio by Taylor expansion about `z` in `{0, 2}` (Marsaglia 2004),
# using `R' = z*R - 1` with tabulated `R(0) = sqrt(pi/2)` and `R(2)`.
mills_series : F64 -> F64
mills_series = |t| {
	(a0, z) = if (t < 1.0) (1.25331413731550025, 0.0) else (0.421369229288054473, 2.0)
	h = t - z
	var $a = a0
	var $b = z * a0 - 1.0
	var $pwr = 1.0
	var $s = $a + h * $b
	var $i = 2.0
	var $done = False
	while !$done and $i < 200.0 {
		$a = ($a + z * $b) / $i
		$b = ($b + z * $a) / ($i + 1.0)
		$pwr = $pwr * h * h
		prev = $s
		$s = $s + $pwr * ($a + h * $b)
		if $s == prev {
			$done = True
		}
		$i = $i + 2.0
	}
	$s
}

# Mills ratio by the Laplace continued fraction `1 / (t + 1 / (t + 2 / ...))`,
# evaluated backwards over a fixed number of terms.
mills_cf : F64, U64 -> F64
mills_cf = |t, terms| {
	var $acc = 0.0
	var $k = terms
	while $k > 0 {
		$acc = $k.to_f64() / (t + $acc)
		$k = $k - 1
	}
	1.0 / (t + $acc)
}

as241_a0 : F64
as241_a0 = 3.3871328727963666080e0

as241_a1 : F64
as241_a1 = 1.3314166789178437745e2

as241_a2 : F64
as241_a2 = 1.9715909503065514427e3

as241_a3 : F64
as241_a3 = 1.3731693765509461125e4

as241_a4 : F64
as241_a4 = 4.5921953931549871457e4

as241_a5 : F64
as241_a5 = 6.7265770927008700853e4

as241_a6 : F64
as241_a6 = 3.3430575583588128105e4

as241_a7 : F64
as241_a7 = 2.5090809287301226727e3

as241_b1 : F64
as241_b1 = 4.2313330701600911252e1

as241_b2 : F64
as241_b2 = 6.8718700749205790830e2

as241_b3 : F64
as241_b3 = 5.3941960214247511077e3

as241_b4 : F64
as241_b4 = 2.1213794301586595867e4

as241_b5 : F64
as241_b5 = 3.9307895800092710610e4

as241_b6 : F64
as241_b6 = 2.8729085735721942674e4

as241_b7 : F64
as241_b7 = 5.2264952788528545610e3

as241_c0 : F64
as241_c0 = 1.42343711074968357734e0

as241_c1 : F64
as241_c1 = 4.63033784615654529590e0

as241_c2 : F64
as241_c2 = 5.76949722146069140550e0

as241_c3 : F64
as241_c3 = 3.64784832476320460504e0

as241_c4 : F64
as241_c4 = 1.27045825245236838258e0

as241_c5 : F64
as241_c5 = 2.41780725177450611770e-1

as241_c6 : F64
as241_c6 = 2.27238449892691845833e-2

as241_c7 : F64
as241_c7 = 7.74545014278341407640e-4

as241_d1 : F64
as241_d1 = 2.05319162663775882187e0

as241_d2 : F64
as241_d2 = 1.67638483018380384940e0

as241_d3 : F64
as241_d3 = 6.89767334985100004550e-1

as241_d4 : F64
as241_d4 = 1.48103976427480074590e-1

as241_d5 : F64
as241_d5 = 1.51986665636164571966e-2

as241_d6 : F64
as241_d6 = 5.47593808499534494600e-4

as241_d7 : F64
as241_d7 = 1.05075007164441684324e-9

as241_e0 : F64
as241_e0 = 6.65790464350110377720e0

as241_e1 : F64
as241_e1 = 5.46378491116411436990e0

as241_e2 : F64
as241_e2 = 1.78482653991729133580e0

as241_e3 : F64
as241_e3 = 2.96560571828504891230e-1

as241_e4 : F64
as241_e4 = 2.65321895265761230930e-2

as241_e5 : F64
as241_e5 = 1.24266094738807843860e-3

as241_e6 : F64
as241_e6 = 2.71155556874348757815e-5

as241_e7 : F64
as241_e7 = 2.01033439929228813265e-7

as241_f1 : F64
as241_f1 = 5.99832206555887937690e-1

as241_f2 : F64
as241_f2 = 1.36929880922735805310e-1

as241_f3 : F64
as241_f3 = 1.48753612908506148525e-2

as241_f4 : F64
as241_f4 = 7.86869131145613259100e-4

as241_f5 : F64
as241_f5 = 1.84631831751005468180e-5

as241_f6 : F64
as241_f6 = 1.42151175831644588870e-7

as241_f7 : F64
as241_f7 = 2.04426310338993978564e-15

# `Phi^-1(p)` for `p` in `(0, 0.5]`: Wichura Algorithm AS 241 (`PPND16`,
# Applied Statistics 1988, 37(3):477-484), evaluated via even-odd Horner.
norm_inv_lower : F64 -> F64
norm_inv_lower = |p| {
	if p >= 0.075 {
		q = p - 0.5
		r = 0.180625 - q * q
		r2 = r * r
		num = (((as241_a6 * r2 + as241_a4) * r2 + as241_a2) * r2 + as241_a0)
			+ r * (((as241_a7 * r2 + as241_a5) * r2 + as241_a3) * r2 + as241_a1)
		den = (((as241_b6 * r2 + as241_b4) * r2 + as241_b2) * r2 + 1.0)
			+ r * (((as241_b7 * r2 + as241_b5) * r2 + as241_b3) * r2 + as241_b1)
		q * num / den
	} else {
		r = (0.0 - ln_pos(p)).sqrt()
		if r <= 5.0 {
			s = r - 1.6
			s2 = s * s
			num = (((as241_c6 * s2 + as241_c4) * s2 + as241_c2) * s2 + as241_c0)
				+ s * (((as241_c7 * s2 + as241_c5) * s2 + as241_c3) * s2 + as241_c1)
			den = (((as241_d6 * s2 + as241_d4) * s2 + as241_d2) * s2 + 1.0)
				+ s * (((as241_d7 * s2 + as241_d5) * s2 + as241_d3) * s2 + as241_d1)
			0.0 - num / den
		} else {
			s = r - 5.0
			s2 = s * s
			num = (((as241_e6 * s2 + as241_e4) * s2 + as241_e2) * s2 + as241_e0)
				+ s * (((as241_e7 * s2 + as241_e5) * s2 + as241_e3) * s2 + as241_e1)
			den = (((as241_f6 * s2 + as241_f4) * s2 + as241_f2) * s2 + 1.0)
				+ s * (((as241_f7 * s2 + as241_f5) * s2 + as241_f3) * s2 + as241_f1)
			0.0 - num / den
		}
	}
}

# Special-function internals ---------------------------------------------------

# x - log(1+x) in the reduced domain of log1p_valid. The standardized
# integration below stays within this domain since |x| < 0.14.
log_remainder : F64 -> F64
log_remainder = |x| {
	s = x / (2.0 + x)
	z = s * s
	w = z * z
	r = w * (lg2 + w * (lg4 + w * lg6)) + z * (lg1 + w * (lg3 + w * (lg5 + w * lg7)))
	hfsq = 0.5 * x * x
	hfsq - s * (hfsq + r)
}

# Set n = a+b, k = sqrt(ab/n), x = (a + k*z)/n. The beta density
# in z is nearly standard normal. Its two linear log terms cancel exactly.
beta_density_z : F64, F64, F64, F64, F64 -> F64
beta_density_z = |z, a, b, k, log_norm| {
	l = z * (k / a)
	r = 0.0 - z * (k / b)
	Math.exp(log_norm - a * log_remainder(l) - b * log_remainder(r)) / ((1.0 + l) * (1.0 + r))
}

beta_large : F64, F64, F64 -> F64
beta_large = |x, a, b| {
	k = (if (a <= b) a / (1.0 + a / b) else b / (1.0 + b / a)).sqrt()
	z = if (a == b) (2.0 * x - 1.0) * (a / k) else (b * x - a * (1.0 - x)) / k
	# Stirling's leading correction. The omitted 1/(360 a^3) term is
	# below 3e-18 at the minimum shape handled here.
	log_norm = (1.0 / (a + b) - 1.0 / a - 1.0 / b) / 12.0 - ln_sqrt_2pi
	# Integrate away from the mean in the requested tail using eight-point
	# Gauss-Legendre panels. Shorter steps follow the steeper density there.
	dir = if (z < 0.0) -1.0 else 1.0
	var $t = abs_f64(z)
	var $sum = 0.0
	var $done = False
	while !$done and $t < 42.0 {
		h = if ($t < 2.0) 0.5 else 1.0 / $t
		mid = dir * ($t + h)
		var $panel = 0.0
		for (node, weight) in [
			(0.1834346424956498, 0.362683783378362),
			(0.525532409916329, 0.31370664587788727),
			(0.7966664774136267, 0.22238103445337448),
			(0.9602898564975363, 0.10122853629037626),
		] {
			below = beta_density_z(mid - h * node, a, b, k, log_norm)
			above = beta_density_z(mid + h * node, a, b, k, log_norm)
			$panel = $panel + weight * (below + above)
		}
		$sum = $sum + h * $panel
		$done = h * $panel <= 1e-16 * $sum
		$t = $t + 2.0 * h
	}
	if (z < 0.0) $sum else 1.0 - $sum
}

# Here a < 1e5 <= b. Evaluate log Gamma(b+a) - log Gamma(b) by differencing
# Stirling's formula analytically. The two individual values may be infinite.
beta_skewed : F64, F64, F64, Bool -> F64
beta_skewed = |x, a, b, reflect| {
	if x >= 1.0 {
		return if (reflect) 0.0 else 1.0
	}
	n = a + b
	log_scale =
		a * ln_pos(b * x) - Math.lgamma(a + 1.0)
			+ (n - 0.5) * log1p_valid(a / b) - a
			+ b * log1p_valid(0.0 - x) - (a / b) / (12.0 * n)
	scale = Math.exp(log_scale)
	if x < (a + 1.0) / (n + 2.0) {
		p = scale * beta_cf_impl(x, a, b)
		if (reflect) 1.0 - p else p
	} else {
		q = if (scale == 0.0) 0.0 else scale * a / beta_upper_denominator(x, a, b)
		if (reflect) q else 1.0 - q
	}
}

# Lentz's fraction for the reflected tail usually starts with
# 1 - (a + b)*(1 - x)/(b + 1), which can round to zero for tiny x.
# Contract each pair of terms and scale denominator i by b + 2i. This
# keeps the leading subtraction in terms of (a + b)*x even at 1e-308.
beta_upper_denominator : F64, F64, F64 -> F64
beta_upper_denominator = |x, a, b| {
	n = a + b
	var $h = (n * x + (1.0 - a)) * (b / (b + 1.0))
	var $c = $h
	var $d = 0.0
	var $i = 1.0
	while $i <= 3000.0 {
		i = $i
		w = b + 2.0 * i
		l = ((b + i - 1.0) / (w - 1.0)) * (1.0 - x)
		r = ((n + i - 1.0) / (w - 1.0)) * (1.0 - x)
		num = l * r * i * (a - i)
		diag =
			((b + i) / (w + 1.0)) * ((n + i) * x)
				+ (2.0 * i + 1.0 - a) * (b / (w + 1.0))
				+ (3.0 * i + 2.0 - a) * (i / (w + 1.0))
				+ i * (a - i) * (1.0 - x) / (w - 1.0)
		$d = 1.0 / (diag + num * $d)
		$c = diag + num / $c
		change = $d * $c
		$h = $h * change
		if abs_f64(change - 1.0) < 3e-16 {
			return $h
		}
		$i = i + 1.0
	}
	$h
}

# Modified Lentz continued fraction for the incomplete beta function.
beta_cf_impl : F64, F64, F64 -> F64
beta_cf_impl = |x, a, b| {
	tiny = 1.0e-300
	qab = a + b
	qap = a + 1.0
	qam = a - 1.0
	d00 = 1.0 - qab * x / qap
	d0 = if (abs_f64(d00) < tiny) tiny else d00
	var $c = 1.0
	var $d = 1.0 / d0
	var $h = $d
	var $m = 1.0
	var $done = False
	while !$done and $m <= 3000.0 {
		m2 = 2.0 * $m
		aa = $m * ((b - $m) * x) / ((qam + m2) * (a + m2))
		d1 = 1.0 + aa * $d
		$d = 1.0 / (if (abs_f64(d1) < tiny) tiny else d1)
		c1 = 1.0 + aa / $c
		$c = if (abs_f64(c1) < tiny) tiny else c1
		$h = $h * $d * $c
		aa2 = 0.0 - (a + $m) * ((qab + $m) * x) / ((a + m2) * (qap + m2))
		d2 = 1.0 + aa2 * $d
		$d = 1.0 / (if (abs_f64(d2) < tiny) tiny else d2)
		c2 = 1.0 + aa2 / $c
		$c = if (abs_f64(c2) < tiny) tiny else c2
		del = $d * $c
		$h = $h * del
		if abs_f64(del - 1.0) < 3.0e-16 {
			$done = True
		}
		$m = $m + 1.0
	}
	$h
}

# Tests ------------------------------------------------------------------------

rel_err : F64, F64 -> F64
rel_err = |got, want| if (want == 0.0) abs_f64(got) else abs_f64(got - want) / abs_f64(want)

## ln matches binary64 reference values across [1e-300, 1e300] and subnormals.
expect {
	smallest_subnormal = F64.from_bits(1)
	largest_subnormal = F64.from_bits(0x000F_FFFF_FFFF_FFFF)
	smallest_normal = F64.from_bits(0x0010_0000_0000_0000)
	spot_ok = [
		(1e-300, -690.7755278982137),
		(1e-10, -23.025850929940457),
		(0.5, -0.6931471805599453),
		(2.0, 0.6931471805599453),
		(10.0, 2.302585092994046),
		(1e300, 690.7755278982137),
		(smallest_subnormal, -744.4400719213812),
		(largest_subnormal, -708.3964185322641),
		(smallest_normal, -708.3964185322641),
		(F64.highest, 709.782712893384),
	].all(|(x, want)| rel_err(Math.ln(x) ?? F64.nan, want) < 1e-15)

	spot_ok and Math.ln(1.0) == Ok(0.0)
}

## ln handles domain errors and +infinity.
expect {
	Math.ln(0.0) == Err(DomainError)
		and Math.ln(-0.0) == Err(DomainError)
		and Math.ln(-1.0) == Err(DomainError)
		and Math.ln(-(F64.infinity)) == Err(DomainError)
		and Math.ln(F64.nan) == Err(DomainError)
		and Math.ln(F64.infinity) == Ok(F64.infinity)
}

## exp matches binary64 reference values and handles underflow, overflow, and NaN.
expect {
	spot_ok = [
		(-700.0, 9.85967654375977e-305),
		(-20.0, 2.061153622438558e-09),
		(-1.0, 0.36787944117144233),
		(1e-5, 1.00001000005),
		(1.0, 2.718281828459045),
		(20.0, 485165195.4097903),
		(700.0, 1.0142320547350045e+304),
	].all(|(x, want)| rel_err(Math.exp(x), want) < 1e-15)

	spot_ok
		and Math.exp(0.0) == 1.0
		and Math.exp(-745.0) > 0.0
		and Math.exp(-746.0) == 0.0
		and Math.exp(-(F64.infinity)) == 0.0
		and Math.exp(710.0) == F64.infinity
		and Math.exp(F64.infinity) == F64.infinity
		and Math.exp(F64.nan).is_nan()
}

## exp and ln round-trip accurately across wide positive ranges.
expect {
	[1e-300, 1e-50, 0.123456789, 1.0, 3.141592653589793, 1e50, 1e300].all(
		|x| rel_err(Math.exp(Math.ln(x) ?? F64.nan), x) < 1e-13,
	)
}

## expm1 avoids cancellation near zero and matches exp - 1 elsewhere.
expect {
	spot_ok = [
		(-1.0, -0.6321205588285577),
		(-1e-5, -9.999950000166668e-06),
		(1e-12, 1.0000000000005e-12),
		(0.3, 0.3498588075760031),
		(5.0, 147.4131591025766),
	].all(|(x, want)| rel_err(Math.expm1(x), want) < 1e-15)

	spot_ok
		and Math.expm1(0.0) == 0.0
		and abs_f64(Math.expm1(1e-15) / 1e-15 - 1.0) < 1e-14
		and Math.expm1(-100.0) == -1.0
		and Math.expm1(-(F64.infinity)) == -1.0
		and Math.expm1(F64.infinity) == F64.infinity
		and Math.expm1(F64.nan).is_nan()
}

## log1p avoids cancellation near zero, matches ln(1 + x), and checks domain.
expect {
	spot_ok = [
		(-0.999999, -13.815510557935518),
		(-0.5, -0.6931471805599453),
		(-0.35, -0.4307829160924542),
		(-1e-12, -1.0000000000005e-12),
		(1e-15, 9.999999999999997e-16),
		(1e-12, 9.999999999995e-13),
		(1e-5, 9.99995000033333e-06),
		(0.3, 0.262364264467491),
		(0.5, 0.4054651081081644),
		(10.0, 2.3978952727983707),
		(1e300, 690.7755278982137),
	].all(|(x, want)| rel_err(Math.log1p(x) ?? F64.nan, want) < 1e-15)

	spot_ok
		and Math.log1p(0.0) == Ok(0.0)
		and Math.log1p(-1.0) == Err(DomainError)
		and Math.log1p(-2.0) == Err(DomainError)
		and Math.log1p(-(F64.infinity)) == Err(DomainError)
		and Math.log1p(F64.nan) == Err(DomainError)
		and Math.log1p(F64.infinity) == Ok(F64.infinity)
}

## norm_cdf matches reference values across body, tails, and special values.
expect {
	spot_ok = [
		(-8.0, 6.220960574271819e-16),
		(-5.0, 2.8665157187919455e-07),
		(-3.0, 0.0013498980316300959),
		(-1.96, 0.024997895148220435),
		(-1.0, 0.15865525393145707),
		(0.0, 0.5),
		(1.0, 0.8413447460685428),
		(3.0, 0.9986501019683699),
	].all(|(x, want)| rel_err(Math.norm_cdf(x), want) < 1e-13)

	spot_ok
		and Math.norm_cdf(-(F64.infinity)) == 0.0
		and Math.norm_cdf(F64.infinity) == 1.0
		and Math.norm_cdf(F64.nan).is_nan()
}

## phi_diff preserves upper-tail accuracy by reflection and handles edge cases.
expect {
	upper = Math.phi_diff(6.0, 7.0)
	lower = Math.phi_diff(-7.0, -6.0)
	# Phi(7) - Phi(6) = Q(6) - Q(7) ~= 9.86587645037694e-10 - 1.279812543885835e-12
	want = 9.853078324938082e-10

	upper == lower
		and rel_err(upper, want) < 1e-12
		and Math.phi_diff(2.0, 2.0) == 0.0
		and Math.phi_diff(3.0, 1.0) == 0.0
		and Math.phi_diff(-(F64.infinity), F64.infinity) == 1.0
		and Math.phi_diff(F64.nan, 1.0).is_nan()
		and Math.phi_diff(0.0, F64.nan).is_nan()
}

## norm_inv_cdf has exact odd symmetry down to 2^-53, round-trips, and rejects invalid inputs.
expect {
	two_pow_neg53 = F64.from_bits(0x3ca0_0000_0000_0000)
	exact_sym_points = [
		two_pow_neg53,
		3.0 * two_pow_neg53,
		pow2(-40),
		pow2(-20),
		pow2(-10),
		0.015625,
		0.25,
		0.5,
	]
	sym_ok = exact_sym_points.all(
		|u| {
			lo = Math.norm_inv_cdf(u) ?? F64.nan
			hi = Math.norm_inv_cdf(1.0 - u) ?? F64.nan
			lo + hi == 0.0 and abs_f64(Math.norm_cdf(lo) - u) < 1e-13
		},
	)
	roundtrip_ok = [1e-12, 1e-6, 0.01, 0.02425, 0.1, 0.75, 0.9999].all(
		|u| {
			z = Math.norm_inv_cdf(u) ?? F64.nan
			abs_f64(Math.norm_cdf(z) - u) < 1e-13
		},
	)

	sym_ok
		and roundtrip_ok
		and Math.norm_inv_cdf(0.5) == Ok(0.0)
		and abs_f64((Math.norm_inv_cdf(0.975) ?? F64.nan) - 1.959963984540054) < 1e-14
		and Math.norm_inv_cdf(two_pow_neg53) == Ok(-8.209536151601387)
		and Math.norm_inv_cdf(1.0 - two_pow_neg53) == Ok(8.209536151601387)
		and Math.norm_inv_cdf(0.0) == Err(DomainError)
		and Math.norm_inv_cdf(1.0) == Err(DomainError)
		and Math.norm_inv_cdf(-0.5) == Err(DomainError)
		and Math.norm_inv_cdf(1.5) == Err(DomainError)
		and Math.norm_inv_cdf(F64.nan) == Err(DomainError)
}

## norm_inv_cdf matches reference values across all three AS 241 regions and is strictly monotonic.
expect {
	two_pow_neg53 = F64.from_bits(0x3ca0_0000_0000_0000)
	spot_ok = [
		(0.25, -0.6744897501960817),
		(0.075, -1.439531470938456),
		(0.07499, -1.4396021182393162),
		(0.025, -1.9599639845400543),
		(1e-6, -4.753424308822899),
		(1e-10, -6.361340902404057),
		(1.38e-11, -6.658838502850766),
		(1e-12, -7.034483825301132),
		(1e-100, -21.273453560965326),
		(1e-300, -37.0470962993612),
	].all(|(u, want)| rel_err(Math.norm_inv_cdf(u) ?? F64.nan, want) < 1e-15)

	tail_rel_ok = [two_pow_neg53, 1e-12, 1.38e-11, 1.4e-11, 1e-10, 1e-6, 0.025, 0.07499, 0.075, 0.25].all(
		|u| {
			z = Math.norm_inv_cdf(u) ?? F64.nan
			abs_f64(Math.norm_cdf(z) - u) <= 1e-11 * u
		},
	)

	grid = [
		1e-300,
		1e-100,
		two_pow_neg53,
		1e-12,
		1.38e-11,
		1.4e-11,
		1e-10,
		1e-6,
		0.01,
		0.025,
		0.07499,
		0.075,
		0.07501,
		0.25,
		0.5,
		0.75,
		0.92499,
		0.925,
		0.975,
		1.0 - two_pow_neg53,
	]
	var $mono_ok = True
	var $prev = -(F64.infinity)
	for u in grid {
		z = Math.norm_inv_cdf(u) ?? F64.nan
		if !(z > $prev) {
			$mono_ok = False
		}
		$prev = z
	}

	spot_ok and tail_rel_ok and $mono_ok
}

## lgamma matches factorial values, Gamma(1/2) = sqrt(pi), and recurrence below 0.5.
expect {
	# ln(sqrt(pi)) = 0.5723649429247001, ln(Gamma(0.25)) = 1.2880225246980773
	abs_f64(Math.lgamma(1.0)) < 1e-14
		and abs_f64(Math.lgamma(2.0)) < 1e-14
		and abs_f64(Math.lgamma(5.0) - (Math.ln(24.0) ?? F64.nan)) < 1e-13
		and rel_err(Math.lgamma(0.5), 0.5723649429247001) < 1e-14
		and rel_err(Math.lgamma(0.25), 1.2880225246980773) < 1e-14
		and Math.lgamma(0.0) == F64.infinity
		and Math.lgamma(F64.infinity) == F64.infinity
		and Math.lgamma(F64.nan).is_nan()
}

## Short normal intervals retain the mass predicted by the density at zero.
expect abs_f64(Math.phi_diff(0.0, 1e-11) - 3.989422804014327e-12) < 1e-26

## I(0.5, a, a) = 0.5. Check the neighbourhood as well as the exact identity.
expect {
	[1e5, 1e8, 1e11, 1e12].all(
		|a| {
			d = 0.25 / a.sqrt()
			left = Math.inc_beta(0.5 - d, a, a)
			right = Math.inc_beta(0.5 + d, a, a)
			Math.inc_beta(0.5, a, a) == 0.5
				and left > 0.23 and left < 0.25
				and abs_f64(left + right - 1.0) < 1e-9
		},
	)
}

## Beta(2, b) has survival (1 + bx)*(1 - x)^b, even where 1 - x rounds to 1.
expect {
	b = 1e308
	[1e-308, 5e-308].all(
		|x| abs_f64(Math.inc_beta(x, 2.0, b) - (1.0 - (1.0 + b * x) * Math.exp(0.0 - b * x))) < 1e-13,
	) and Math.inc_beta(0.5, b, 2.0) == 0.0
}

## For equal subnormal shapes the mass is split equally between the endpoints.
expect {
	tiny = F64.from_bits(1)
	abs_f64(Math.inc_beta(0.25, tiny, tiny) - 0.5) < 1e-12
		and abs_f64(Math.inc_beta(0.75, tiny, tiny) - 0.5) < 1e-12
}

## inc_beta matches closed-form beta CDF values and reflection symmetry I_x(a, b) + I_{1-x}(b, a) = 1.
expect {
	# I_x(2, 2) = 3*x^2 - 2*x^3; I_x(a, 1) = x^a; I_x(1, b) = 1 - (1 - x)^b.
	x = 0.3
	beta_2_2 = 3.0 * x * x - 2.0 * x * x * x
	sym_sum = Math.inc_beta(0.35, 2.5, 4.0) + Math.inc_beta(0.65, 4.0, 2.5)

	abs_f64(Math.inc_beta(0.5, 2.0, 2.0) - 0.5) < 1e-14
		and abs_f64(Math.inc_beta(x, 2.0, 2.0) - beta_2_2) < 1e-14
		and abs_f64(Math.inc_beta(0.4, 3.0, 1.0) - 0.064) < 1e-14
		and abs_f64(Math.inc_beta(0.4, 1.0, 3.0) - (1.0 - 0.216)) < 1e-14
		and abs_f64(sym_sum - 1.0) < 1e-14
		and Math.inc_beta(0.0, 2.0, 3.0) == 0.0
		and Math.inc_beta(-0.5, 2.0, 3.0) == 0.0
		and Math.inc_beta(1.0, 2.0, 3.0) == 1.0
		and Math.inc_beta(1.5, 2.0, 3.0) == 1.0
		and Math.inc_beta(0.5, 0.0, 2.0).is_nan()
		and Math.inc_beta(F64.nan, 2.0, 3.0).is_nan()
}
