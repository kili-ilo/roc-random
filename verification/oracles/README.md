# Oracles (`roc-star`)

This directory contains a [`roc-star`](https://github.com/lukewilliamboswell/roc-star) verification and benchmark suite for `roc-random`. It imports `../../package/main.roc` as a standalone development app; the shipped package does not depend on `roc-star`.

## Modules

The numerical and stream checks below run entirely in Roc. Use the [local reference campaigns](../README.md#parallel-reference-campaigns) for independent Python calculations.

- **Bounded PCG** compares the output and final state with raw draws over intervals that reject up to half the words.
- **Discrete inverses** check both sampling paths against normalized log-PMF weights. For upper-tail draws the oracle sums from the right and compares against `1 - u`.
- **PERT and incomplete beta** use the endpoint log-survival identity and an integer-shape recurrence. These checks can detect a defect shared by a CDF and its inverse.
- **Performance** measures table construction separately from sampling. The truncated PERT workload times repeated inverse-CDF calls.

| Module | Scope | Checks |
| --- | --- | --- |
| `Correctness.roc` | Shared (`Fuzz`, `Star`) | Bounded integer range, symmetry, and degenerate-bound invariants for `U8`..`I64` across `Xoshiro`, `Pcg`, and `Philox`; strict `[lo, hi)` float bounds (`F32`/`F64`, including 1-ULP and full-finite spans); Fisher-Yates shuffle multiset preservation and zero-leak check; combinator laws (`static`, `map`, record builder, `chain`, `step`/`next`); `choice` and weighted-choice zero-weight exclusion; scale invariance across finite and overflowing totals and infinite ties. Check related stream IDs in each algorithm's supported domain, stream-zero parity, Philox numbering and zero-allocation scalar draws. |
| `Distributions.roc` | `Random` and `Random.Advanced.Distributions` (`Fuzz`, `Star`) | `unit_open_f64` bounds `[2^-53, 1 - 2^-53]` and `floor(u * n) < n` across all three algorithms; baseline `Random` and `Random.Advanced.Distributions` (`pert`, `neg_bin`, `quantiles`) continuous/discrete bounds, pathwise monotonicity, `NegBin(m, 0) == Poisson(m)` parity, error rejection, zero-allocation scalar and pre-built-table draws, and zero leaks; `Random` vs `Random.Advanced.Distributions` + `Random.Advanced.{Xoshiro, Pcg, Philox}` bit-exact parity and 4,000-draw CLT sample-mean checks within 6 standard errors; `distribution-cdf-quantile-inversion` checking tail-scaled probability error with a rounding allowance, strict monotonicity at separated probes, conditional survival probabilities, endpoint PERT power laws and Normal antithetic symmetry across fuzzed and extreme midpoints (`2^-53`..`1 - 2^-53`); `count-table-log-pmf-oracle` checking `poisson_table` (including `lambda = 1000` and zero-truncated support), `neg_bin_table`, and `binomial_table` against an independent `Random.Advanced.Math.lgamma` log-PMF reference (`cdf_at`, discrete quantile brackets on `sample_u`, and support bounds); `custom-uniform-source-oracle` verifying caller-defined custom states match `*_quantile` and `CountTable.sample_u` bit for bit. |
| `Math.roc` | `Random.Advanced.Math` (`Fuzz`) | Differential and algebraic checks for `ln`, `exp`, `expm1`, `log1p`, `norm_cdf`, `phi_diff`, `norm_inv_cdf`, `lgamma`, and `inc_beta`: round-trip and homomorphism identities, Taylor series comparisons near zero, exact `norm_inv_cdf` odd symmetry on uniform midpoints, log-tail round trips down to `2^-1000`, gamma recurrence and incomplete beta symmetry across shape scales. |
| `Xoshiro.roc` | `Random.Advanced.Xoshiro` (`Model`, `Solve`) | Exhaustive BFS and fuzz-walk model checking `step`/`jump`/`long_jump` commutativity and `Random.State.next_stream` equivalence; bitvector proofs that `rotl` 23/41 and 45/19 are bijections over all 2^64 inputs. A separate proof verifies the stream-zero swap assuming distinct mixer outputs. |
| `Pcg.roc` | `Random.Advanced.Pcg` (`Model`, `Solve`) | Exhaustive BFS and fuzz-walk model checking `step`/`fast_forward`/`rewind` group action; bitvector proofs of the PCG odd-increment invariant (all 2^32 sequence IDs), index recovery within each 2^31-stream group and wrapping rewind negation inverse (all 2^32 deltas). |
| `Philox.roc` | `Random.Advanced.Philox` (`Fuzz`, `Model`, `Solve`) | Differential check of `Random.Advanced.Philox.block` against a 32-bit-limb schoolbook `mulhilo` reference with Random123 known-answer vectors and single-bit flip sensitivity; exhaustive BFS and fuzz-walk model checking `step`/`seek`/`next_stream` across 4-word block boundaries; bitvector proof that both 64-bit Weyl key-schedule steps are bijective. |
| `MathProofs.roc` | Shared (`Solve`) | Bitvector proofs of bounded `U32` offset overflow safety, unbiased rejection threshold divisibility, `unit_open_f64` 52-bit complement symmetry, and overflow-safe binary-search midpoints. |
| `Performance.roc` | Shared and per-algorithm (`Bench`) | `max_growth: Linear` workloads for `Random.list` (`u64`, `bounded_u64`, `f64`, `Pcg`, `Philox`, `normal`, `exponential`, `triangular`, `gamma`, `poisson`, `binomial`), `Random.Advanced.Distributions.quantiles` over `Random.unit_open_f64`, `Random.Advanced.Distributions.normal` over `Random.Advanced.Xoshiro.unit_open_f64`, `Random.shuffle`, `Random.choice_weighted` scaling by category count (`K = 16..4096`), `Random.Advanced.{Xoshiro, Pcg, Philox}`, and multi-stream `Random.init`; fixed scenarios for `bool` and `next_stream`. |

## Running

See the [verification guide](../README.md) for the bounded PR run, local extended campaigns and saved input replay. The commands below invoke the individual tools.

Requires [Roc 0.1.0](https://github.com/roc-lang/roc/releases/tag/0.1.0).

```sh
# Run embedded model and proof expects:
roc test verification/oracles/main.roc

# Build the suite with debug info (for Bench, Profile, Solve, Model, and Fuzz example checks):
roc build --debug verification/oracles/main.roc --output=.roc-random-tmp/roc-random-oracles

# List targets:
./.roc-random-tmp/roc-random-oracles --list-targets

# Run all checks into a SQLite report:
./.roc-random-tmp/roc-random-oracles suite --db=.roc-random-tmp/oracles.sqlite

# Run benchmarks only (enforcing max_growth: Linear):
./.roc-random-tmp/roc-random-oracles bench

# Inspect the report in a browser:
./.roc-random-tmp/roc-random-oracles serve .roc-random-tmp/oracles.sqlite
```

For coverage-guided fuzz exploration (`run`) and worst-case cost search (`explore`), build with `--fuzz`:

```sh
roc build --fuzz --debug verification/oracles/main.roc --output=.roc-random-tmp/roc-random-oracles-fuzz
./.roc-random-tmp/roc-random-oracles-fuzz --target=float-half-open-bounds run --time=30
```
