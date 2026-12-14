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
## - `norm_inv_cdf`: standard normal quantile (Acklam rational approximation
##   plus one Halley step) with exact odd symmetry around `0.5`.
## - `lgamma`: `ln Gamma(x)` via Lanczos (`g = 7, n = 9`) with recurrence for
##   `x < 0.5`.
## - `inc_beta`: regularised incomplete beta `I_x(a, b)` via modified Lentz
##   continued fraction.
Math :: [].{

	## Natural logarithm `ln(x)`.
	##
	## Returns `Err(DomainError)` for `x <= 0.0` or `NaN`, and `Ok(+infinity)`
	## for `+infinity`. Handles subnormal inputs with error `< 1 ulp` on
	## `[1e-300, 1e300]`.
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
	phi_diff : F64, F64 -> F64
	phi_diff = |a, b| {
		if a.is_nan() or b.is_nan() {
			F64.nan
		} else if !(b > a) {
			0.0
		} else if a > 0.0 {
			Math.norm_cdf(0.0 - a) - Math.norm_cdf(0.0 - b)
		} else {
			Math.norm_cdf(b) - Math.norm_cdf(a)
		}
	}

	## Standard normal quantile `Phi^-1(u)` for `u` in `(0.0, 1.0)`.
	##
	## Uses Acklam's rational approximation refined by one Halley step against
	## `norm_cdf`. Evaluates the upper half by reflecting `1.0 - u`, giving
	## exact odd symmetry `norm_inv_cdf(1.0 - u) == -norm_inv_cdf(u)` whenever
	## `1.0 - u` is exact (including down to `2^-53`). Returns `Err(DomainError)`
	## for `u <= 0.0`, `u >= 1.0`, or `NaN`.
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
			a = lanczos_coefs.fold(
				(0.99999999999980993, 1.0),
				|(acc, i), coef| (acc + coef / (y + i), i + 1.0),
			).0
			t = y + 7.5
			0.9189385332046727 + (y + 0.5) * ln_pos(t) - t + ln_pos(a)
		}
	}

	## Regularised incomplete beta function `I_x(a, b)` for `a > 0.0, b > 0.0`.
	##
	## Evaluates via the modified Lentz continued fraction, using
	## `I_x(a, b) = 1 - I_{1-x}(b, a)` when `x >= (a + 1) / (a + b + 2)`.
	## Clamps `x <= 0.0` to `0.0` and `x >= 1.0` to `1.0`; returns `NaN` if
	## any argument is `NaN` or if `a <= 0.0` or `b <= 0.0`.
	inc_beta : F64, F64, F64 -> F64
	inc_beta = |x, a, b| {
		if x.is_nan() or a.is_nan() or b.is_nan() or !(a > 0.0) or !(b > 0.0) {
			F64.nan
		} else if x <= 0.0 {
			0.0
		} else if x >= 1.0 {
			1.0
		} else {
			lbt =
				Math.lgamma(a + b)
					- Math.lgamma(a)
					- Math.lgamma(b)
					+ a * ln_pos(x)
					+ b * log1p_valid(0.0 - x)
			bt = Math.exp(lbt)
			if x < (a + 1.0) / (a + b + 2.0) {
				bt * beta_cf_impl(x, a, b) / a
			} else {
				1.0 - bt * beta_cf_impl(1.0 - x, b, a) / b
			}
		}
	}
}

# Floating-point internals -----------------------------------------------------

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

two_pow_52 : F64
two_pow_52 = 4503599627370496.0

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
		s = x / (2.0 + x)
		z = s * s
		w = z * z
		t1 = w * (lg2 + w * (lg4 + w * lg6))
		t2 = z * (lg1 + w * (lg3 + w * (lg5 + w * lg7)))
		r = t2 + t1
		hfsq = 0.5 * x * x
		x - (hfsq - s * (hfsq + r))
	} else if x >= two_pow_53 {
		ln_pos(x)
	} else {
		u = 1.0 + x
		c = if (x >= 1.0) 1.0 - (u - x) else x - (u - 1.0)
		ln_pos(u) + c / u
	}
}

# Correctly rounded `sqrt(x)` for finite `x > 0`.
# Writes `x = M * 2^E` (`M` in `[2^52, 2^54)`, `E` even), takes `N = M * 2^52`,
# and finds the 53-bit `R = round(sqrt(N))` via float Newton seed plus exact
# integer fix-up.
sqrt_pos : F64 -> F64
sqrt_pos = |x| {
	b = x.to_bits()
	ef = b.shr_zf_wrap(52).bitwise_and(0x7FF)
	frac = b.bitwise_and(0x000F_FFFF_FFFF_FFFF)
	(m1, e1) = if ef == 0 {
		shift = frac.count_leading_zero_bits() - 11
		(frac.shl_wrap(shift), -1074.I64 - shift.to_i64())
	} else {
		(frac.bitwise_or(0x0010_0000_0000_0000), ef.to_i64_wrap() - 1075)
	}
	(m, e) = if (e1.bitwise_and(1) != 0) (m1.shl_wrap(1), e1 - 1) else (m1, e1)
	mf = m.to_f64() * 2.220446049250313e-16
	var $y = (1.0 + mf) * 0.5
	var $i = 0.U8
	while $i < 6 {
		$y = 0.5 * ($y + mf / $y)
		$i = $i + 1
	}
	n = m.to_u128().shl_wrap(52)
	var $r = ($y * two_pow_52).to_u64_wrap().to_u128()
	while $r * $r > n {
		$r = $r - 1
	}
	while ($r + 1) * ($r + 1) <= n {
		$r = $r + 1
	}
	r_rounded = if (n - $r * $r > $r) $r + 1 else $r
	f0 = (e - 52) // 2
	(rr, f) = if (r_rounded == 0x0020_0000_0000_0000) (0x0010_0000_0000_0000.U128, f0 + 1) else (r_rounded, f0)
	F64.from_bits((f + 52 + 1023).to_u64_wrap().shl_wrap(52).bitwise_or(rr.to_u64_wrap().bitwise_and(0x000F_FFFF_FFFF_FFFF)))
}

# Normal distribution internals ------------------------------------------------

ln_sqrt_2pi : F64
ln_sqrt_2pi = 0.9189385332046728

sqrt_2pi : F64
sqrt_2pi = 2.5066282746310002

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

acklam_a1 : F64
acklam_a1 = -3.969683028665376e+01

acklam_a2 : F64
acklam_a2 = 2.209460984245205e+02

acklam_a3 : F64
acklam_a3 = -2.759285104469687e+02

acklam_a4 : F64
acklam_a4 = 1.383577518672690e+02

acklam_a5 : F64
acklam_a5 = -3.066479806614716e+01

acklam_a6 : F64
acklam_a6 = 2.506628277459239e+00

acklam_b1 : F64
acklam_b1 = -5.447609879822406e+01

acklam_b2 : F64
acklam_b2 = 1.615858368580409e+02

acklam_b3 : F64
acklam_b3 = -1.556989798598866e+02

acklam_b4 : F64
acklam_b4 = 6.680131188771972e+01

acklam_b5 : F64
acklam_b5 = -1.328068155288572e+01

acklam_c1 : F64
acklam_c1 = -7.784894002430293e-03

acklam_c2 : F64
acklam_c2 = -3.223964580411365e-01

acklam_c3 : F64
acklam_c3 = -2.400758277161838e+00

acklam_c4 : F64
acklam_c4 = -2.549732539343734e+00

acklam_c5 : F64
acklam_c5 = 4.374664141464968e+00

acklam_c6 : F64
acklam_c6 = 2.938163982698783e+00

acklam_d1 : F64
acklam_d1 = 7.784695709041462e-03

acklam_d2 : F64
acklam_d2 = 3.224671290700398e-01

acklam_d3 : F64
acklam_d3 = 2.445134137142996e+00

acklam_d4 : F64
acklam_d4 = 3.754408661907416e+00

# `Phi^-1(p)` for `p` in `(0, 0.5]`: Acklam rational approximation plus one
# Halley refinement step.
norm_inv_lower : F64 -> F64
norm_inv_lower = |p| {
	x0 = if p < 0.02425 {
		q = sqrt_pos(-2.0 * ln_pos(p))
		(((((acklam_c1 * q + acklam_c2) * q + acklam_c3) * q + acklam_c4) * q + acklam_c5) * q + acklam_c6)
			/ ((((acklam_d1 * q + acklam_d2) * q + acklam_d3) * q + acklam_d4) * q + 1.0)
	} else {
		q = p - 0.5
		r = q * q
		(((((acklam_a1 * r + acklam_a2) * r + acklam_a3) * r + acklam_a4) * r + acklam_a5) * r + acklam_a6) * q
			/ (((((acklam_b1 * r + acklam_b2) * r + acklam_b3) * r + acklam_b4) * r + acklam_b5) * r + 1.0)
	}
	e = Math.norm_cdf(x0) - p
	w = e * sqrt_2pi * Math.exp(0.5 * x0 * x0)
	x0 - w / (1.0 + 0.5 * x0 * w)
}

# Special-function internals ---------------------------------------------------

lanczos_coefs : List(F64)
lanczos_coefs = [
	676.5203681218851,
	-1259.1392167224028,
	771.32342877765313,
	-176.61502916214059,
	12.507343278686905,
	-0.13857109526572012,
	9.9843695780195716e-6,
	1.5056327351493116e-7,
]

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
		aa = $m * (b - $m) * x / ((qam + m2) * (a + m2))
		d1 = 1.0 + aa * $d
		$d = 1.0 / (if (abs_f64(d1) < tiny) tiny else d1)
		c1 = 1.0 + aa / $c
		$c = if (abs_f64(c1) < tiny) tiny else c1
		$h = $h * $d * $c
		aa2 = 0.0 - (a + $m) * (qab + $m) * x / ((a + m2) * (qap + m2))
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
