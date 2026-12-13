# Oracles (`roc-star`)

This directory contains a [`roc-star`](https://github.com/lukewilliamboswell/roc-star) verification and benchmark suite for `roc-random`. It imports `../../package/main.roc` as a standalone development app; the shipped package does not depend on `roc-star`.

## Modules

| Module | Scope | Checks |
| --- | --- | --- |
| `Correctness.roc` | Shared (`Fuzz`, `Star`) | Bounded integer range, symmetry, and degenerate-bound invariants for `U8`..`I64` across all algorithms; strict `[lo, hi)` float bounds (`F32`/`F64`, including 1-ULP and full-finite spans); Fisher-Yates shuffle multiset preservation and zero-leak check; combinator laws (`static`, `map`, record builder, `chain`, `step`/`next`); `choice` and weighted-choice zero-weight exclusion; front-door vs `Advanced` bit-exact parity, stream independence, and zero-allocation scalar draws. |
| `Xoshiro.roc` | `Advanced.Xoshiro` (`Model`, `Solve`) | Exhaustive BFS and fuzz-walk model checking `step`/`jump`/`long_jump` commutativity and `Random.State.next_stream` equivalence; bitvector proofs that `rotl` 23/41 and 45/19 are bijections over all 2^64 inputs. |
| `Pcg.roc` | `Advanced.Pcg` (`Model`, `Solve`) | Exhaustive BFS and fuzz-walk model checking `step`/`fast_forward`/`rewind` group action; bitvector proofs of the PCG odd-increment invariant (all 2^32 sequence IDs) and wrapping rewind negation inverse (all 2^32 deltas). |
| `MathProofs.roc` | Shared (`Solve`) | Bitvector proofs of bounded `U32` offset overflow safety and unbiased rejection threshold divisibility. |
| `Performance.roc` | Shared and per-algorithm (`Bench`) | `max_growth: Linear` workloads for `Random.list` (`u64`, `bounded_u64`, `f64`, `Pcg`), `Random.shuffle`, `Advanced.Xoshiro`, `Advanced.Pcg`, and multi-stream `Random.init`; fixed scenarios for `bool` and `next_stream`. |

## Running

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
