import rand.Random
import star.Fuzz
import star.Target

## Differential and algebraic fuzz oracles for `Random.Advanced.Math` deterministic binary64 functions.
Math :: [].{
	all : List(Target)
	all = [
		exp_ln_differential_target,
		normal_special_differential_target,
	]
}

# Helpers ----------------------------------------------------------------------

abs_f64 : F64 -> F64
abs_f64 = |x| if (x < 0.0) 0.0 - x else x

max_f64 : F64, F64 -> F64
max_f64 = |a, b| if (a > b) a else b

expect_ok : Try(F64, [DomainError]), Str -> F64
expect_ok = |res, label|
	match res {
		Ok(v) => v
		Err(DomainError) => crash "${label}: expected Ok, got Err(DomainError)"
	}

expect_domain_err : Try(F64, [DomainError]), Str -> {}
expect_domain_err = |res, label|
	match res {
		Ok(_) => crash "${label}: expected Err(DomainError), got Ok"
		Err(DomainError) => {}
	}

# Independent 16-term Taylor series for exp(x) - 1, accurate for |x| <= 0.1.
taylor_expm1 : F64 -> F64
taylor_expm1 = |x| {
	var $term = x
	var $sum = x
	var $k = 2.U64
	while $k <= 16 {
		$term = $term * x / $k.to_f64()
		$sum = $sum + $term
		$k = $k + 1
	}
	$sum
}

# Independent 28-term Mercator series for ln(1 + x), accurate for |x| <= 0.1.
taylor_log1p : F64 -> F64
taylor_log1p = |x| {
	var $pow = x
	var $sum = x
	var $k = 2.U64
	while $k <= 28 {
		$pow = $pow * (0.0 - x)
		$sum = $sum + $pow / $k.to_f64()
		$k = $k + 1
	}
	$sum
}

# Independent Maclaurin series for standard normal CDF Phi(x) on |x| <= 3.0.
taylor_norm_cdf : F64 -> F64
taylor_norm_cdf = |x| {
	inv_sqrt_2pi = 0.39894228040143267794
	x2 = x * x
	var $term = x
	var $sum = x
	var $k = 1.U64
	while $k <= 36 {
		$term = $term * (0.0 - 0.5) * x2 / $k.to_f64()
		$sum = $sum + $term / (2 * $k + 1).to_f64()
		$k = $k + 1
	}
	0.5 + inv_sqrt_2pi * $sum
}

# 1. exp / ln / expm1 / log1p differential & algebraic identities --------------

ExpLnInput : {
	y_raw : I16,
	small_raw : I16,
	pos_a_raw : U16,
	pos_b_raw : U16,
}

exp_ln_input_gen : Fuzz.Generator(ExpLnInput)
exp_ln_input_gen = {
	y_raw: Fuzz.i16,
	small_raw: Fuzz.i16,
	pos_a_raw: Fuzz.u16,
	pos_b_raw: Fuzz.u16,
}.Fuzz

check_exp_ln : ExpLnInput -> Fuzz.Outcome
check_exp_ln = |input| {
	# y in [-640, 640], avoiding overflow/underflow
	y = input.y_raw.to_f64() / 51.2
	x = Random.Advanced.Math.exp(y)
	if !x.is_finite() or !(x > 0.0) {
		crash "exp(${y.to_str()}) was not finite and positive"
	}

	# ln(exp(y)) == y
	y_rt = expect_ok(Random.Advanced.Math.ln(x), "ln(exp(y))")
	if abs_f64(y_rt - y) > 1e-12 * max_f64(1.0, abs_f64(y)) {
		crash "ln(exp(y)) round-trip drift: y=${y.to_str()}, got=${y_rt.to_str()}"
	}

	# exp(ln(x)) == x
	x_rt = Random.Advanced.Math.exp(y_rt)
	if abs_f64(x_rt - x) > 1e-13 * x {
		crash "exp(ln(x)) round-trip drift: x=${x.to_str()}, got=${x_rt.to_str()}"
	}

	# Homomorphisms: ln(a * b) == ln(a) + ln(b) and exp(a + b) == exp(a) * exp(b)
	a = 0.01 + (input.pos_a_raw.to_f64() / 65535.0) * 100.0
	b = 0.01 + (input.pos_b_raw.to_f64() / 65535.0) * 100.0
	ln_ab = expect_ok(Random.Advanced.Math.ln(a * b), "ln(a*b)")
	ln_a = expect_ok(Random.Advanced.Math.ln(a), "ln(a)")
	ln_b = expect_ok(Random.Advanced.Math.ln(b), "ln(b)")
	if abs_f64(ln_ab - (ln_a + ln_b)) > 1e-13 * max_f64(1.0, abs_f64(ln_ab)) {
		crash "ln(a * b) disagreed with ln(a) + ln(b)"
	}

	ea_arg = (input.pos_a_raw.to_f64() / 65535.0 - 0.5) * 20.0
	eb_arg = (input.pos_b_raw.to_f64() / 65535.0 - 0.5) * 20.0
	exp_sum = Random.Advanced.Math.exp(ea_arg + eb_arg)
	exp_prod = Random.Advanced.Math.exp(ea_arg) * Random.Advanced.Math.exp(eb_arg)
	if abs_f64(exp_sum - exp_prod) > 1e-13 * exp_sum {
		crash "exp(a + b) disagreed with exp(a) * exp(b)"
	}

	# Small-argument differential checks against Taylor series: |s| <= 0.1
	s = input.small_raw.to_f64() / 327680.0
	em1 = Random.Advanced.Math.expm1(s)
	em1_ref = taylor_expm1(s)
	if abs_f64(em1 - em1_ref) > 1e-14 * max_f64(abs_f64(s), 1e-15) {
		crash "expm1 disagreed with Taylor series at s=${s.to_str()}"
	}

	l1p = expect_ok(Random.Advanced.Math.log1p(s), "log1p(s)")
	l1p_ref = taylor_log1p(s)
	if abs_f64(l1p - l1p_ref) > 1e-14 * max_f64(abs_f64(s), 1e-15) {
		crash "log1p disagreed with Taylor series at s=${s.to_str()}"
	}

	# Tiny-argument cancellation resistance (1e-12) and inverse identity
	tiny = 1e-12 * (if (input.small_raw < 0) -1.0 else 1.0)
	tiny_em1 = Random.Advanced.Math.expm1(tiny)
	tiny_rt = expect_ok(Random.Advanced.Math.log1p(tiny_em1), "log1p(expm1(tiny))")
	if abs_f64(tiny_rt - tiny) > 1e-24 {
		crash "log1p(expm1(tiny)) suffered cancellation"
	}

	# Moderate log1p vs ln(1 + x) and expm1 vs exp(x) - 1
	mod_x = 0.5 + (input.pos_a_raw.to_f64() / 65535.0) * 20.0
	l1p_mod = expect_ok(Random.Advanced.Math.log1p(mod_x), "log1p(mod)")
	ln_mod = expect_ok(Random.Advanced.Math.ln(1.0 + mod_x), "ln(1+mod)")
	if abs_f64(l1p_mod - ln_mod) > 1e-13 * max_f64(1.0, abs_f64(ln_mod)) {
		crash "log1p disagreed with ln(1 + x) on moderate x"
	}

	em1_mod = Random.Advanced.Math.expm1(mod_x)
	exp_mod_m1 = Random.Advanced.Math.exp(mod_x) - 1.0
	if abs_f64(em1_mod - exp_mod_m1) > 1e-13 * max_f64(1.0, abs_f64(exp_mod_m1)) {
		crash "expm1 disagreed with exp(x) - 1 on moderate x"
	}

	# Domain errors
	expect_domain_err(Random.Advanced.Math.ln(0.0), "ln(0)")
	expect_domain_err(Random.Advanced.Math.ln(-1.0), "ln(-1)")
	expect_domain_err(Random.Advanced.Math.ln(F64.nan), "ln(NaN)")
	expect_domain_err(Random.Advanced.Math.log1p(-1.0), "log1p(-1)")
	expect_domain_err(Random.Advanced.Math.log1p(-2.0), "log1p(-2)")
	expect_domain_err(Random.Advanced.Math.log1p(F64.nan), "log1p(NaN)")

	Fuzz.keep
}

exp_ln_differential_target : Target
exp_ln_differential_target = Fuzz.target_with({
	name: "math-exp-ln-differential",
	examples: [
		Fuzz.example({ name: "zeros", revision: "1", make: || { y_raw: 0, small_raw: 0, pos_a_raw: 0, pos_b_raw: 0 } }),
		Fuzz.example({ name: "extremes-pos", revision: "1", make: || { y_raw: I16.highest, small_raw: I16.highest, pos_a_raw: U16.highest, pos_b_raw: U16.highest } }),
		Fuzz.example({ name: "extremes-neg", revision: "1", make: || { y_raw: I16.lowest, small_raw: I16.lowest, pos_a_raw: 12345, pos_b_raw: 54321 } }),
	],
	generator: exp_ln_input_gen,
	test: check_exp_ln,
	show: Str.inspect,
})

# 2. norm_cdf / phi_diff / norm_inv_cdf / lgamma / inc_beta differential -------

SpecialInput : {
	z_raw : I16,
	u_bits : U64,
	g_raw : U16,
	x_raw : U16,
	a_raw : U8,
	b_raw : U8,
}

special_input_gen : Fuzz.Generator(SpecialInput)
special_input_gen = {
	z_raw: Fuzz.i16,
	u_bits: Fuzz.u64,
	g_raw: Fuzz.u16,
	x_raw: Fuzz.u16,
	a_raw: Fuzz.u8,
	b_raw: Fuzz.u8,
}.Fuzz

two_pow_neg_52 : F64
two_pow_neg_52 = F64.from_bits(0x3cb0_0000_0000_0000)

two_pow_neg_53 : F64
two_pow_neg_53 = F64.from_bits(0x3ca0_0000_0000_0000)

# For integer m, start at I_x(1,b) and advance the first shape with
# the beta recurrence. No log-gamma or continued fraction is involved.
check_skewed_beta : U64, U64 -> {}
check_skewed_beta = |m, exponent| {
	b = F64.from_bits((1023 - exponent).shl_wrap(52))
	x = 1.0 - 0.125 / m.to_f64()
	log_tail = b * expect_ok(Random.Advanced.Math.log1p(0.0 - x), "beta log tail")
	var $ref = 0.0 - Random.Advanced.Math.expm1(log_tail)
	var $term = Random.Advanced.Math.exp(log_tail)
	for i in 1.U64..<m {
		$term = $term * x * (b + (i - 1).to_f64()) / i.to_f64()
		$ref = $ref - $term
	}
	got = Random.Advanced.Math.inc_beta(x, m.to_f64(), b)
	if !(got > 0.0 and got <= 1.0 and abs_f64(got - $ref) <= 2e-11 * $ref) {
		crash "skewed inc_beta: m=${m.to_str()}, b=${b.to_str()}, got ${got.to_str()} vs ${$ref.to_str()}"
	}
}

expect {
	check_skewed_beta(64, 52)
	True
}

check_normal_special : SpecialInput -> Fuzz.Outcome
check_normal_special = |input| {
	check_skewed_beta(2 + input.a_raw.to_u64() % 63, 12 + input.b_raw.to_u64() % 49)
	# norm_cdf vs Maclaurin series on [-3.0, 3.0]
	z = input.z_raw.to_f64() / 10923.0
	cdf_z = Random.Advanced.Math.norm_cdf(z)
	cdf_ref = taylor_norm_cdf(z)
	if abs_f64(cdf_z - cdf_ref) > 1e-13 {
		crash "norm_cdf disagreed with Maclaurin series at z=${z.to_str()}"
	}

	# Symmetry Phi(z) + Phi(-z) == 1 and monotonicity
	cdf_neg = Random.Advanced.Math.norm_cdf(0.0 - z)
	if abs_f64((cdf_z + cdf_neg) - 1.0) > 1e-14 {
		crash "norm_cdf symmetry violated at z=${z.to_str()}"
	}
	if Random.Advanced.Math.norm_cdf(z + 0.25) < cdf_z {
		crash "norm_cdf violated monotonicity"
	}

	# phi_diff symmetry, reflection accuracy in upper tail, and additivity
	a_pt = z
	m_pt = z + 0.5
	b_pt = z + 1.25
	if Random.Advanced.Math.phi_diff(b_pt, a_pt) != 0.0 or Random.Advanced.Math.phi_diff(a_pt, a_pt) != 0.0 {
		crash "phi_diff did not return 0.0 for b <= a"
	}
	# Intervals crossing zero use different rounded complements when
	# reflected. A few units of roundoff are possible in the subtraction.
	d_ab = Random.Advanced.Math.phi_diff(a_pt, b_pt)
	reflected = Random.Advanced.Math.phi_diff(0.0 - b_pt, 0.0 - a_pt)
	if !(abs_f64(d_ab - reflected) <= 4.0 * two_pow_neg_52) {
		crash "phi_diff violated reflection symmetry"
	}
	d_split = Random.Advanced.Math.phi_diff(a_pt, m_pt) + Random.Advanced.Math.phi_diff(m_pt, b_pt)
	if abs_f64(d_ab - d_split) > 1e-13 {
		crash "phi_diff violated additivity"
	}

	# norm_inv_cdf odd symmetry and round-trip on exact midpoints (including 2^-53)
	u = (input.u_bits.shr_zf_wrap(12).to_f64() + 0.5) * two_pow_neg_52
	u_comp = 1.0 - u
	q_u = expect_ok(Random.Advanced.Math.norm_inv_cdf(u), "norm_inv_cdf(u)")
	q_comp = expect_ok(Random.Advanced.Math.norm_inv_cdf(u_comp), "norm_inv_cdf(1-u)")
	if F64.to_bits(q_comp) != F64.to_bits(0.0 - q_u) {
		crash "norm_inv_cdf violated exact odd symmetry at u=${u.to_str()}"
	}

	# Round-trip accuracy down to u = 2^-53
	for extreme_u in [u, two_pow_neg_53, 1.0 - two_pow_neg_53] {
		qz = expect_ok(Random.Advanced.Math.norm_inv_cdf(extreme_u), "norm_inv_cdf(extreme_u)")
		if extreme_u <= 0.5 {
			rt = Random.Advanced.Math.norm_cdf(qz)
			if abs_f64(rt - extreme_u) > 1e-11 * extreme_u {
				crash "norm_cdf(norm_inv_cdf(u)) lower-tail round-trip error at u=${extreme_u.to_str()}"
			}
		} else {
			rt_tail = Random.Advanced.Math.norm_cdf(0.0 - qz)
			tail_u = 1.0 - extreme_u
			if abs_f64(rt_tail - tail_u) > 1e-11 * tail_u {
				crash "norm_cdf(-norm_inv_cdf(u)) upper-tail round-trip error at u=${extreme_u.to_str()}"
			}
		}
	}

	# Rescaled probabilities need not be on the raw uniform grid. Probe
	# powers of two down to 2^-1000 and measure the error in log space.
	exponent = 1 + input.g_raw.to_u64() % 1000
	small = F64.from_bits((1023 - exponent).shl_wrap(52))
	tail_z = expect_ok(Random.Advanced.Math.norm_inv_cdf(small), "log-tail quantile")
	log_mass = expect_ok(Random.Advanced.Math.ln(Random.Advanced.Math.norm_cdf(tail_z)), "log-tail mass")
	if !(abs_f64(log_mass + exponent.to_f64() * 0.6931471805599453) < 1e-10) {
		crash "log-tail round trip failed for exponent ${exponent.to_str()}"
	}

	expect_domain_err(Random.Advanced.Math.norm_inv_cdf(0.0), "norm_inv_cdf(0)")
	expect_domain_err(Random.Advanced.Math.norm_inv_cdf(1.0), "norm_inv_cdf(1)")
	expect_domain_err(Random.Advanced.Math.norm_inv_cdf(F64.nan), "norm_inv_cdf(NaN)")

	# lgamma functional recurrence: lgamma(g + 1) == lgamma(g) + ln(g)
	g = 0.05 + (input.g_raw.to_f64() / 65535.0) * 49.95
	lg_g = Random.Advanced.Math.lgamma(g)
	lg_g1 = Random.Advanced.Math.lgamma(g + 1.0)
	ln_g = expect_ok(Random.Advanced.Math.ln(g), "ln(g)")
	if abs_f64(lg_g1 - (lg_g + ln_g)) > 1e-12 * max_f64(1.0, abs_f64(lg_g1)) {
		crash "lgamma recurrence failed at g=${g.to_str()}"
	}

	# inc_beta bounds, symmetry I_x(a, b) + I_{1-x}(b, a) == 1, closed forms, monotonicity
	x = 0.001 + (input.x_raw.to_f64() / 65535.0) * 0.998
	a = 0.25 + (input.a_raw.to_f64() / 255.0) * 9.75
	b = 0.25 + (input.b_raw.to_f64() / 255.0) * 9.75
	ib = Random.Advanced.Math.inc_beta(x, a, b)
	ib_sym = Random.Advanced.Math.inc_beta(1.0 - x, b, a)
	if !ib.is_finite() or ib < 0.0 or ib > 1.0 {
		crash "inc_beta out of [0, 1]"
	}
	if !(abs_f64((ib + ib_sym) - 1.0) <= 1e-11) {
		crash "inc_beta symmetry violated"
	}
	if Random.Advanced.Math.inc_beta(x + 0.0005, a, b) < ib {
		crash "inc_beta violated monotonicity"
	}
	if abs_f64(Random.Advanced.Math.inc_beta(x, 1.0, 1.0) - x) > 1e-12 {
		crash "inc_beta(x, 1, 1) != x"
	}
	if abs_f64(Random.Advanced.Math.inc_beta(x, 2.0, 1.0) - x * x) > 1e-12 {
		crash "inc_beta(x, 2, 1) != x^2"
	}
	if abs_f64(Random.Advanced.Math.inc_beta(x, 2.0, 2.0) - (3.0 * x * x - 2.0 * x * x * x)) > 1e-12 {
		crash "inc_beta(x, 2, 2) != 3x^2 - 2x^3"
	}
	if Random.Advanced.Math.inc_beta(0.0, a, b) != 0.0 or Random.Advanced.Math.inc_beta(1.0, a, b) != 1.0 {
		crash "inc_beta endpoint clamping failed"
	}

	# Correlated shapes target the switch between the two continued
	# fractions. Probe across powers of two, within one standard deviation
	# of the median where rounding the probability to 0 or 1 would be wrong.
	shape = F64.from_bits((1023 + input.a_raw.to_u64() % 41).shl_wrap(52))
	delta = 0.25 / shape.sqrt()
	left = Random.Advanced.Math.inc_beta(0.5 - delta, shape, shape)
	mid = Random.Advanced.Math.inc_beta(0.5, shape, shape)
	right = Random.Advanced.Math.inc_beta(0.5 + delta, shape, shape)
	if !(0.0 < left and left < mid and mid < right and right < 1.0 and abs_f64(mid - 0.5) <= 1e-10) {
		crash "inc_beta near the median failed for equal shapes ${shape.to_str()}"
	}

	Fuzz.keep
}

normal_special_differential_target : Target
normal_special_differential_target = Fuzz.target_with({
	name: "math-normal-special-differential",
	examples: [
		Fuzz.example({ name: "log-tail", revision: "1", make: || { z_raw: 0, u_bits: 0, g_raw: 999, x_raw: 0, a_raw: 0, b_raw: 0 } }),
		Fuzz.example({ name: "phi-diff-cross-zero", revision: "1", make: || { z_raw: -8902, u_bits: 0, g_raw: 0, x_raw: 0, a_raw: 0, b_raw: 0 } }),
		Fuzz.example({ name: "large-symmetric-beta", revision: "1", make: || { z_raw: 0, u_bits: 0, g_raw: 0, x_raw: 32768, a_raw: 40, b_raw: 40 } }),
		Fuzz.example({ name: "midpoint", revision: "1", make: || { z_raw: 0, u_bits: 0x8000_0000_0000_0000, g_raw: 0, x_raw: 32768, a_raw: 64, b_raw: 128 } }),
		Fuzz.example({ name: "lower-extreme-u", revision: "1", make: || { z_raw: I16.lowest, u_bits: 0, g_raw: 100, x_raw: 0, a_raw: 0, b_raw: 255 } }),
		Fuzz.example({ name: "upper-extreme-u", revision: "1", make: || { z_raw: I16.highest, u_bits: U64.highest, g_raw: U16.highest, x_raw: U16.highest, a_raw: 255, b_raw: 0 } }),
	],
	generator: special_input_gen,
	test: check_normal_special,
	show: Str.inspect,
})

## Boundary values, NaN propagation, upper-tail phi_diff, and exact lgamma reference values.
expect {
	ln_120 = expect_ok(Random.Advanced.Math.ln(120.0), "ln(120)")
	Random.Advanced.Math.exp(F64.nan).is_nan()
		and Random.Advanced.Math.expm1(F64.nan).is_nan()
		and Random.Advanced.Math.exp(-(F64.infinity)) == 0.0
		and Random.Advanced.Math.expm1(-100.0) == -1.0
		and Random.Advanced.Math.phi_diff(4.0, 5.0) > 0.0
		and abs_f64(Random.Advanced.Math.lgamma(0.5) - 0.5723649429247001) <= 1e-13
		and abs_f64(Random.Advanced.Math.lgamma(1.0)) <= 1e-13
		and abs_f64(Random.Advanced.Math.lgamma(6.0) - ln_120) <= 1e-13
}
