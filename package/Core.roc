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

	shuffle_with : List(a), (U64 -> Generator(state, U64)) -> Generator(state, List(a))
	shuffle_with = |items, below|
		|var $state| {
			if (items.len() < 2) return { value: items, state: $state }

			var $items = items
			for i in (1..<items.len()).iter_rev() {
				{ value: choice_i, state: $state } = below(i + 1)($state)
				$items = match $items.swap(i, choice_i) {
					Ok(swapped) => swapped
					Err(_) => crash "Core.shuffle_with: swap index out of bounds"
				}
			}

			{ value: $items, state: $state }
		}

	choice_with : a, List(a), (U64 -> Generator(state, U64)) -> Generator(state, a)
	choice_with = |first, rest, below| {
		num_choices = 1 + rest.len()

		below(num_choices)
			|> map(
				|choice_index| {
					if choice_index == 0 {
						first
					} else {
						match rest.get(choice_index - 1) {
							Ok(item) => item
							Err(OutOfBounds) => crash "Core.choice_with: index out of bounds"
						}
					}
				},
			)
	}

	choice_try_with : List(a), (U64 -> Generator(state, U64)) -> Try(Generator(state, a), [ListWasEmpty])
	choice_try_with = |items, below|
		match items {
			[] => Err(ListWasEmpty)
			[first, .. as rest] => Ok(choice_with(first, rest, below))
		}

	choice_weighted_with : (a, F64), List((a, F64)), (F64, F64 -> Generator(state, F64)), (U64 -> Generator(state, U64)) -> Generator(state, a)
	choice_weighted_with = |first, rest, make_f64, below| {
		validate_weight = |weight| {
			expect weight.is_finite() and weight >= 0.0
			if (weight.is_finite() and weight > 0.0) weight else 0.0
		}

		var $cleaned = List.with_capacity(1 + rest.len())
		var $total_weight = 0.0
		var $last_positive = first.0

		first_weight = validate_weight(first.1)
		$cleaned = $cleaned.append((first.0, first_weight))
		$total_weight = first_weight
		if first_weight > 0.0 {
			$last_positive = first.0
		}

		for (item, raw_weight) in rest {
			weight = validate_weight(raw_weight)
			$cleaned = $cleaned.append((item, weight))
			$total_weight = $total_weight + weight
			if weight > 0.0 {
				$last_positive = item
			}
		}

		if !($total_weight.is_finite() and $total_weight > 0.0) {
			return choice_with(first.0, rest.map(|(item, _)| item), below)
		}

		cleaned = $cleaned
		last_positive = $last_positive

		make_f64(0.0, $total_weight)
			|> map(
				|rand| {
					var $cumulative_sum = 0.0

					for (item, weight) in cleaned {
						$cumulative_sum = $cumulative_sum + weight
						if (rand < $cumulative_sum) return item
					}

					# We can only get here due to floating-point rounding error.
					last_positive
				},
			)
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
				0x8000_0000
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
				0x8000_0000_0000_0000
			} else if a.is_positive() {
				# Positive magnitude shrinks toward 0.0; brings infinity down to highest.
				F64.to_bits(a) - 1
			} else {
				# Negative magnitude grows away from 0.0; brings lowest to -infinity.
				F64.to_bits(a) + 1
			}

		F64.from_bits(bits)
	}

	negate_wrap_u32 : U32 -> U32
	negate_wrap_u32 = |a| a.bitwise_not().plus_wrap(1)

	negate_wrap_u64 : U64 -> U64
	negate_wrap_u64 = |a| a.bitwise_not().plus_wrap(1)
}

## step_down_f32 handles special values and shrinks finite numbers.
expect {
	actual =
		\\zero: ${Str.inspect(Core.step_down_f32(0.0) == F32.from_bits(0x8000_0000))}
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
		\\zero: ${Str.inspect(Core.step_down_f64(0.0) == F64.from_bits(0x8000_0000_0000_0000))}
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
