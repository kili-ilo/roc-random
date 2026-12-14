## Internal shared combinators and numeric helpers for random generators.
##
## This module is private to the package; callers use `Random` or `Advanced`.
Core :: [].{
	Generator(state, value) : state -> Generation(state, value)

	Generation(state, value) : { value : value, state : state }

	step : state, Generator(state, value) -> Generation(state, value)
	step = |state, generate| generate(state)

	next : Generation(state, _), Generator(state, value) -> Generation(state, value)
	next = |generation, generate| generate(generation.state)

	static : value -> Generator(state, value)
	static = |value| |state| { value, state }

	map : Generator(state, a), (a -> b) -> Generator(state, b)
	map = |generator, mapper|
		|state| {
			{ value, state: next_state } = generator(state)
			{ value: mapper(value), state: next_state }
		}

	map2 : Generator(state, a), Generator(state, b), (a, b -> c) -> Generator(state, c)
	map2 = |first_generator, second_generator, combiner|
		|state| {
			{ value: first, state: state2 } = first_generator(state)
			{ value: second, state: state3 } = second_generator(state2)
			{ value: combiner(first, second), state: state3 }
		}

	chain : Generator(state, a), (a -> Generator(state, b)) -> Generator(state, b)
	chain = |first_generator, to_next|
		|state| {
			{ value, state: next_state } = first_generator(state)
			to_next(value)(next_state)
		}

	list : Generator(state, a), U64 -> Generator(state, List(a))
	list = |generator, length|
		|var $state| {
			var $result = List.with_capacity(length)
			var $remaining = length

			while $remaining > 0 {
				{ value: item, state: $state } = generator($state)
				$result = $result.append(item)
				$remaining = $remaining - 1
			}

			{ value: $result, state: $state }
		}

	shuffle_with : List(a), (state, U64 -> Generation(state, U64)) -> Generator(state, List(a))
	shuffle_with = |items, below_step|
		|var $state| {
			if (items.len() < 2) return { value: items, state: $state }

			var $items = items
			var $i = items.len() - 1
			while $i > 0 {
				{ value: choice_i, state: $state } = below_step($state, $i + 1)
				$items = match $items.swap($i, choice_i) {
					Ok(swapped) => swapped
					Err(_) => crash "Core.shuffle_with: swap index out of bounds"
				}
				$i = $i - 1
			}

			{ value: $items, state: $state }
		}

	choice_with : a, List(a), (U64 -> Generator(state, U64)) -> Generator(state, a)
	choice_with = |first, rest, below| {
		index_gen = below(1 + rest.len())

		|state| {
			{ value: choice_index, state: next_state } = index_gen(state)
			value =
				if choice_index == 0 {
					first
				} else {
					match rest.get(choice_index - 1) {
						Ok(item) => item
						Err(OutOfBounds) => crash "Core.choice_with: index out of bounds"
					}
				}
			{ value, state: next_state }
		}
	}

	choice_try_with : List(a), (U64 -> Generator(state, U64)) -> Try(Generator(state, a), [ListWasEmpty])
	choice_try_with = |items, below|
		match items {
			[] => Err(ListWasEmpty)
			[first, .. as rest] => Ok(choice_with(first, rest, below))
		}

	choice_weighted_with : (a, F64), List((a, F64)), (F64, F64 -> Generator(state, F64)), (U64 -> Generator(state, U64)) -> Generator(state, a)
	choice_weighted_with = |first, rest, make_f64, below| {
		first_weight = first.1
		if !(first_weight >= 0.0) {
			crash "choice_weighted requires non-negative weights"
		}
		var $total_weight = first_weight
		var $pos_count = if (first_weight > 0.0) 1.U64 else 0.U64

		for (_, raw_weight) in rest {
			if !(raw_weight >= 0.0) {
				crash "choice_weighted requires non-negative weights"
			}
			if raw_weight > 0.0 {
				$total_weight = $total_weight + raw_weight
				$pos_count = $pos_count + 1
			}
		}

		if $pos_count == 0 {
			return choice_with(first.0, rest.map(|(item, _)| item), below)
		}

		# Preserve the original rounding for finite sums. On overflow rescale
		# by the largest entry. If any are infinite, only those entries tie.
		rescale = !$total_weight.is_finite()
		var $scale = 1.0
		if rescale {
			$scale = first_weight
			for (_, weight) in rest {
				if weight > $scale {
					$scale = weight
				}
			}
			$total_weight = rescaled_weight(first_weight, $scale)
			$pos_count = if ($total_weight > 0.0) 1 else 0
			for (_, weight) in rest {
				w = rescaled_weight(weight, $scale)
				if w > 0.0 {
					$total_weight = $total_weight + w
					$pos_count = $pos_count + 1
				}
			}
		}
		total_weight = $total_weight
		count = $pos_count

		var $items = List.with_capacity(count)
		var $cum = List.with_capacity(count)
		var $running = 0.0

		if !rescale and count == 1 + rest.len() {
			$items = $items.append(first.0)
			$running = first_weight
			$cum = $cum.append($running / total_weight)

			for (item, raw_weight) in rest {
				$items = $items.append(item)
				$running = $running + raw_weight
				$cum = $cum.append($running / total_weight)
			}
		} else {
			w0 = if (rescale) rescaled_weight(first_weight, $scale) else first_weight
			if w0 > 0.0 {
				$items = $items.append(first.0)
				$running = w0
				$cum = $cum.append($running / total_weight)
			}

			for (item, raw_weight) in rest {
				w = if (rescale) rescaled_weight(raw_weight, $scale) else raw_weight
				if w > 0.0 {
					$items = $items.append(item)
					$running = $running + w
					$cum = $cum.append($running / total_weight)
				}
			}
		}

		$cum = $cum.set(count - 1, 1.0) ?? $cum

		items = $items
		cum = $cum
		unit_gen = make_f64(0.0, 1.0)

		|state| {
			{ value: u, state: next_state } = unit_gen(state)
			picked = upper_bound_f64(cum, u)
			value = match items.get(picked) {
				Ok(item) => item
				Err(OutOfBounds) => crash "Core.choice_weighted_with: index out of bounds"
			}
			{ value, state: next_state }
		}
	}

	choice_weighted_try_with : List((a, F64)), (F64, F64 -> Generator(state, F64)), (U64 -> Generator(state, U64)) -> Try(Generator(state, a), [ListWasEmpty])
	choice_weighted_try_with = |items, make_f64, below|
		match items {
			[] => Err(ListWasEmpty)
			[first, .. as rest] => Ok(choice_weighted_with(first, rest, make_f64, below))
		}

	sort = |x, y|
		if x <= y {
			(x, y)
		} else {
			(y, x)
		}

	scale_ratio_f32 : F32, F32, F32 -> F32
	scale_ratio_f32 = |lo, hi, ratio| {
		width = hi - lo
		result =
			if width.is_finite() {
				lo + (width * ratio)
			} else {
				half_lo = lo * 0.5
				half_width = (hi * 0.5) - half_lo
				(half_lo + (half_width * ratio)) * 2.0
			}

		if result >= hi {
			step_down_f32(hi)
		} else if result < lo {
			lo
		} else {
			result
		}
	}

	scale_ratio_f64 : F64, F64, F64 -> F64
	scale_ratio_f64 = |lo, hi, ratio| {
		width = hi - lo
		result =
			if width.is_finite() {
				lo + (width * ratio)
			} else {
				half_lo = lo * 0.5
				half_width = (hi * 0.5) - half_lo
				(half_lo + (half_width * ratio)) * 2.0
			}

		if result >= hi {
			step_down_f64(hi)
		} else if result < lo {
			lo
		} else {
			result
		}
	}

	is_valid_f32_bounds : F32, F32 -> Bool
	is_valid_f32_bounds = |lo, hi| lo.is_finite() and hi.is_finite() and lo < hi

	is_valid_f64_bounds : F64, F64 -> Bool
	is_valid_f64_bounds = |lo, hi| lo.is_finite() and hi.is_finite() and lo < hi

	step_down_f32 : F32 -> F32
	step_down_f32 = |a| {
		if a.is_nan() or a == -(F32.infinity) {
			return a
		}

		bits =
			if a.is_zero() {
				# For positive or negative zero, return the highest negative subnormal.
				0x8000_0001
			} else if a.is_positive() {
				# Positive magnitude shrinks toward 0.0; brings infinity down to highest.
				F32.to_bits(a) - 1
			} else {
				# Negative magnitude grows away from 0.0; brings lowest to -infinity.
				F32.to_bits(a) + 1
			}

		F32.from_bits(bits)
	}

	step_down_f64 : F64 -> F64
	step_down_f64 = |a| {
		if a.is_nan() or a == -(F64.infinity) {
			return a
		}

		bits =
			if a.is_zero() {
				# For positive or negative zero, return the highest negative subnormal.
				0x8000_0000_0000_0001
			} else if a.is_positive() {
				# Positive magnitude shrinks toward 0.0; brings infinity down to highest.
				F64.to_bits(a) - 1
			} else {
				# Negative magnitude grows away from 0.0; brings lowest to -infinity.
				F64.to_bits(a) + 1
			}

		F64.from_bits(bits)
	}

	## Map a raw 64-bit unsigned integer to the strictly open interval
	## `[2^-53, 1 - 2^-53]` using the top 52 bits as exact midpoints.
	##
	## Never returns `0.0` or `1.0`, and satisfies exact antithetic symmetry:
	## `1.0 - unit_open_from_u64(raw) == unit_open_from_u64(raw.bitwise_not())`.
	unit_open_from_u64 : U64 -> F64
	unit_open_from_u64 = |raw| (raw.shr_zf_wrap(12).to_f64() + 0.5) * two_pow_neg_52

	## Smallest index `i` in `cum` such that `u < cum[i]` (clamped to the last element).
	## Requires `cum` to be non-empty and monotonically non-decreasing.
	upper_bound_f64 : List(F64), F64 -> U64
	upper_bound_f64 = |cum, u| {
		var $lo = 0.U64
		var $hi = cum.len() - 1
		while $lo < $hi {
			mid = $lo + ($hi - $lo) // 2
			val = match cum.get(mid) {
				Ok(v) => v
				Err(OutOfBounds) => crash "Core.upper_bound_f64: midpoint out of bounds"
			}
			if u < val {
				$hi = mid
			} else {
				$lo = mid + 1
			}
		}
		$lo
	}

	negate_wrap_u32 : U32 -> U32
	negate_wrap_u32 = |a| a.bitwise_not().plus_wrap(1)

	negate_wrap_u64 : U64 -> U64
	negate_wrap_u64 = |a| a.bitwise_not().plus_wrap(1)
}

# 2^-52 built from its exact IEEE 754 bit pattern.
two_pow_neg_52 : F64
two_pow_neg_52 = F64.from_bits(0x3cb0_0000_0000_0000)

rescaled_weight : F64, F64 -> F64
rescaled_weight = |weight, scale| if (weight == scale) 1.0 else weight / scale

## Test exact decision boundaries without relying on a particular PRNG.
expect {
	unit = |_, _| |u| { value: u, state: u }
	below = |_| |_| crash "positive weights reached the all-zero fallback"
	equal_ok = [F64.from_bits(1), 1e-300, 1.0, 1e308, F64.highest, F64.infinity].all(
		|w| {
			g = Core.choice_weighted_with((A, w), [(Zero, 0.0), (B, w), (Zero, 0.0)], unit, below)
			g(0.0).value == A and g(Core.step_down_f64(0.5)).value == A
				and g(0.5).value == B and g(Core.step_down_f64(1.0)).value == B
		},
	)
	skew = Core.choice_weighted_with((A, 5e307), [(B, 1.5e308)], unit, below)
	infs = Core.choice_weighted_with((A, 1e308), [(B, F64.infinity), (C, F64.infinity)], unit, below)
	equal_ok and skew(0.24).value == A and skew(0.26).value == B
		and infs(0.0).value == B and infs(0.5).value == C
}

## A rounded result of negative zero must stay strictly below an upper bound of zero.
expect {
	lo32 = F32.from_bits(0x8000_0001)
	lo64 = F64.from_bits(0x8000_0000_0000_0001)
	Core.scale_ratio_f32(lo32, 0.0, 0.75) == lo32 and Core.scale_ratio_f64(lo64, 0.0, 0.75) == lo64
}

## unit_open_from_u64 stays in [2^-53, 1 - 2^-53] with exact antithetic symmetry.
expect {
	min_u = Core.unit_open_from_u64(0)
	max_u = Core.unit_open_from_u64(U64.highest)
	sample = 0x1234_5678_9abc_def0.U64

	min_u > 0.0
		and max_u < 1.0
		and min_u == F64.from_bits(0x3ca0_0000_0000_0000)
		and 1.0 - Core.unit_open_from_u64(sample) == Core.unit_open_from_u64(sample.bitwise_not())
}

## upper_bound_f64 finds the smallest index strictly above u.
expect {
	cum = [0.25, 0.75, 1.0]
	Core.upper_bound_f64(cum, 0.0) == 0
		and Core.upper_bound_f64(cum, 0.249999) == 0
		and Core.upper_bound_f64(cum, 0.25) == 1
		and Core.upper_bound_f64(cum, 0.749999) == 1
		and Core.upper_bound_f64(cum, 0.75) == 2
		and Core.upper_bound_f64(cum, 1.0) == 2
}

## step_down_f32 handles special values and shrinks finite numbers.
expect {
	actual =
		\\zero: ${Str.inspect(Core.step_down_f32(0.0) == F32.from_bits(0x8000_0001))}
		\\inf: ${Str.inspect(Core.step_down_f32(F32.infinity) == F32.highest)}
		\\neg_inf: ${Str.inspect(Core.step_down_f32(-(F32.infinity)) == -(F32.infinity))}
		\\lowest: ${Str.inspect(Core.step_down_f32(F32.lowest) == -(F32.infinity))}
		\\nan: ${Str.inspect(Core.step_down_f32(F32.nan).is_nan())}
		\\pos: ${Str.inspect(Core.step_down_f32(1.0) < 1.0)}
		\\neg: ${Str.inspect(Core.step_down_f32(-1.0) < -1.0)}

	expected =
		\\zero: True
		\\inf: True
		\\neg_inf: True
		\\lowest: True
		\\nan: True
		\\pos: True
		\\neg: True

	actual == expected
}

## step_down_f64 handles special values and shrinks finite numbers.
expect {
	actual =
		\\zero: ${Str.inspect(Core.step_down_f64(0.0) == F64.from_bits(0x8000_0000_0000_0001))}
		\\inf: ${Str.inspect(Core.step_down_f64(F64.infinity) == F64.highest)}
		\\neg_inf: ${Str.inspect(Core.step_down_f64(-(F64.infinity)) == -(F64.infinity))}
		\\lowest: ${Str.inspect(Core.step_down_f64(F64.lowest) == -(F64.infinity))}
		\\nan: ${Str.inspect(Core.step_down_f64(F64.nan).is_nan())}
		\\pos: ${Str.inspect(Core.step_down_f64(1.0) < 1.0)}
		\\neg: ${Str.inspect(Core.step_down_f64(-1.0) < -1.0)}

	expected =
		\\zero: True
		\\inf: True
		\\neg_inf: True
		\\lowest: True
		\\nan: True
		\\pos: True
		\\neg: True

	actual == expected
}

## scale_ratio_f64 handles extreme full-range finite bounds without overflowing.
expect {
	lo = -(F64.highest)
	hi = F64.highest
	v0 = Core.scale_ratio_f64(lo, hi, 0.0)
	v5 = Core.scale_ratio_f64(lo, hi, 0.5)
	v9 = Core.scale_ratio_f64(lo, hi, 1.0 - F64.from_bits(0x3ca0_0000_0000_0000))

	v0.is_finite() and v0 >= lo and v0 < hi
		and v5.is_finite() and v5 >= lo and v5 < hi
		and v9.is_finite() and v9 >= lo and v9 < hi
}
