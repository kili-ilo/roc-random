import star.Solve
import star.Target

## Shared cross-algorithm arithmetic bitvector proofs (`Solve`).
MathProofs :: [].{
	all : List(Target)
	all = [
		bounded_u32_offset_safety_target,
		rejection_threshold_unbiased_target,
	]
}

## For all 32-bit bounds `lo <= hi` (with span < 2^32 - 1) and any `offset` in
## `[0, hi - lo + 1)`, `lo + offset` never overflows and stays in `[lo, hi]`.
bounded_u32_offset_safety_target : Target
bounded_u32_offset_safety_target = Solve.prove_when_target({
	name: "proof-bounded-u32-offset-safety",
	vars: { lo: Solve.u32, hi: Solve.u32, offset: Solve.u32 }.Solve,
	given: |{ lo, hi, offset }| {
		max_u32 = Solve.Uint.of_width(U32.highest.to_u64(), 32)
		span = hi.minus_wrap(lo)
		range = span.plus_wrap(Solve.Uint.of_width(1, 32))
		Solve.all([
			lo.lte(hi),
			span.lt(max_u32),
			offset.lt(range),
		])
	},
	claim: |{ lo, hi, offset }| {
		val = lo.plus_wrap(offset)
		Solve.all([
			lo.plus_overflows(offset).not(),
			lo.lte(val),
			val.lte(hi),
		])
	},
})

## For all non-zero 16-bit ranges, the rejection threshold `(-range) % range`
## is strictly less than `range` and leaves an accepted region `[threshold, 2^16)`
## whose size is an exact multiple of `range` (zero modulo bias).
rejection_threshold_unbiased_target : Target
rejection_threshold_unbiased_target = Solve.prove_when_target({
	name: "proof-rejection-threshold-unbiased",
	vars: Solve.u16,
	given: |range| range.gt(Solve.Uint.of_width(0, 16)),
	claim: |range| {
		zero = Solve.Uint.of_width(0, 16)
		one = Solve.Uint.of_width(1, 16)
		neg_range = range.bitwise_not().plus_wrap(one)
		threshold = neg_range.rem_by(range)
		accepted_minus_range = neg_range.minus_wrap(threshold)
		Solve.all([
			threshold.lt(range),
			accepted_minus_range.rem_by(range).eq(zero),
		])
	},
})
