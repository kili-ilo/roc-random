// Compare two PCG streams at the lowest bit k where their offsets differ.
// Variables are differences divided by 2^k, projected modulo 4. This is
// exact for addition and multiplication by constants, since the lower k
// bits agree, and k <= 30 so 32-bit wraparound drops a multiple of 2^(k+2).
module pcg {
  var delta: int
  var incDelta: int

  pure def update(d, inc) = (747796405 * d + inc) % 4

  // The first update is from zero, then the seed is added, then a
  // second update takes place. XOR with the same seed and group mask
  // preserves the difference at bit k. The common base ID cancels.
  // Modulo 4 the odd offset difference is 1 or 3. Applying a common
  // XOR mask can change its sign, so allow either sign (3 == -1 mod 4).
  action start(phaseMultiplier, offsetDelta, sign) = {
    val seedDelta = (sign * phaseMultiplier * offsetDelta) % 4
    val inc = (2 * offsetDelta) % 4
    all {
      incDelta' = inc,
      delta' = update(update(0, inc) + seedDelta, inc),
    }
  }
  action init = {
    nondet diff = Set(1, 3).oneOf()
    nondet sign = Set(1, 3).oneOf()
    start(2654435769, diff, sign)
  }
  action step = all {
    delta' = update(delta, incDelta),
    incDelta' = incDelta,
  }

  val separated = incDelta == 2 and delta.in(Set(1, 3))
  invariant distinct = delta != 0

  // For streams 0 and 2^30, the two bits capture the entire difference.
  // The old mapping starts equal, diverges, then repeats the same word.
  run oldMappingTest = start(0, 1, 1)
    .then(all { assert(delta == 0), step })
    .then(all { assert(delta == 2), step })
    .then(all { assert(delta == 0), step })
  run alignedTest = start(2654435769, 1, 1)
    .then(all { assert(delta == 1), step })
    .then(all { assert(delta == 3), step })
    .then(all { assert(delta == 1), step })
}
