# Verification

The package has no verification dependencies. Run these commands from the repository root with the pinned Roc and Python 3.10 or later.

## Pull requests

```sh
./ci/all_tests.sh
roc test package/main.roc --opt=speed --no-cache
python3 verification/mutations.py
roc fmt --check verification/oracles
roc test verification/oracles/main.roc
python3 verification/run_oracles.py
```

The example checks exercise the declared dependencies before any bundle substitution. The release workflow also checks the new published URL before proposing a pin update.

`mutations.py` first tests an unchanged temporary copy. It then restores known bugs one at a time, including the PCG phase collision, skipped singleton draw, lost NB2 variance and missing beta value immediately below one. Each change must compile and fail at least one test. A stale edit, compiler error or surviving mutation fails the check.

`run_oracles.py` builds the pinned roc-star suite with `--fuzz --debug`, requests certified Solve proofs and exhaustive model checks, then runs each fuzz target and model walk separately. The PR budget is 2,000 attempts or ten seconds per target with seed 161. The runner requires declared goals, reports accepted inputs and corpus size, and fails if fewer than half the attempts were accepted. Selected targets start with full-width raw records so mutations can reach trailing fields. Named examples still run first. Acceptance counts alone do not measure which branches were explored.

## Local campaigns and replay

```sh
# Run all targets with a longer budget per target, or select a single property.
python3 verification/run_oracles.py --seconds 60 --seed 42
python3 verification/run_oracles.py --seconds 120 --target distribution-cdf-quantile-inversion
```

The runner prints its output directory under `.roc-random-tmp/oracles/`. Extended runs keep separate corpora per target across runs. Use `--binary PATH` to reuse a matching build. Rebuild after changing the package or properties.

For a finding, use the saved `original-input.bin` with the corresponding runner and target. PR failures also upload inputs, logs and JSON reports. For example, set `input` to the saved path and run

```sh
.roc-random-tmp/oracles/suite --target=distribution-cdf-quantile-inversion show "$input"
.roc-random-tmp/oracles/suite --target=distribution-cdf-quantile-inversion replay "$input"
```

Turn the decoded case into a named `Fuzz.example` or package `expect` before fixing it. Reproduce the original failure, then rerun the test with the fix. The generated corpus is disposable.

## Cached numerical answers (local only)

```sh
roc test verification/reference/main.roc
```

[`answers.jsonl`](reference/answers.jsonl) stores one case per line. [`Answers.roc`](reference/Answers.roc) imports the file as a string and decodes each line with `Json.parse`. Neither the tests nor a normal invocation of `generate.py` recompute the answers. The vectors cover normal and log-normal truncation, triangular and exponential tails, PERT quantiles, incomplete beta and discrete CDFs. Large symmetric beta answers use high-precision integration around the median. This avoids relying on a second continued fraction where the original lost precision.

Only when intentionally changing the vectors, use a Python environment with the pinned dependencies. Review every change to existing answers before accepting the new cache.

```sh
python3 -m pip install mpmath==1.3.0 scipy==1.16.3 numpy==2.3.5
python3 verification/reference/generate.py --refresh
git diff -- verification/reference/answers.jsonl
roc test verification/reference/main.roc
```

CI leaves these reference checks, Quint, the external C/Rust comparisons, PractRand, benchmarks and extended fuzzing to local runs.

## PCG stream separation with Quint

The [Quint model](quint/pcg.qnt) follows two streams with the same seed and the same high 33 stream bits. It tracks the difference at the lowest differing offset bit and the bit above it. This projection preserves the arithmetic of the PCG state transition. For streams 0 and 2^30 it captures the entire state difference.

```sh
quint test verification/quint/pcg.qnt
quint verify verification/quint/pcg.qnt --inductive-invariant=separated
```

The tests reproduce the old collision on alternate steps. [Quint and Apalache](https://quint.sh/docs/checking-properties) check the new starting condition, preservation across a step, and the implication that the states differ. This is a proof about the model. The Python integer model and the Roc tests check actual output words. None of these establishes statistical independence, separation across groups or separation after unequal numbers of draws.

## Parallel reference campaigns

Use Python 3.11 or newer with the pinned packages above. The Python driver builds the Roc worker once with `--opt=speed`, then sends JSONL over stdin to several processes. No campaign files are tracked.

```sh
# Run the API and PCG controls, including five isolated source mutations
python3 verification/reference/fuzz.py --mutate --family contracts --family pcg --cases 200000

# Exercise all fifteen default families with a fixed seed
python3 verification/reference/fuzz.py --cases 3000000 --jobs 8 --seed 2026

# Explicitly opt into tables with up to about a million entries each
python3 verification/reference/fuzz.py --family nb2_limit --cases 32768 --seed 13921
```

Each run first injects seven wrong answers among valid cases and checks that the worker rejects empty and malformed input. `--mutate` also builds five variants of a scratch copy of the package. Each mutation must compile, finish and fail its designated case. A crash, missing result or failed build stops the campaign.

| Families | What is checked |
| --- | --- |
| `normal`, `truncated` | Conditional normal and log-normal quantiles and samplers, a bounded triangle and an exponential tail |
| `custom` | Four to ten knots, linear and log scales, both extrapolation rules and two-sided cuts. Compare the inverse, sampler and CDF with NumPy interpolation and analytic tails |
| `pert`, `endpoint` | SciPy beta inversion and closed forms for extreme endpoint modes |
| `pert_tail` | Conditional PERT quantile, sampler and CDF on shifted intervals truncated from below. SciPy evaluates the reflected beta tail at the rounded value sent to Roc |
| `beta`, `skew` | Regularized incomplete beta near the mean and with tiny shapes. mpmath resolves possible SciPy underflow |
| `poisson`, `binomial`, `nb2` | Both discrete sampling paths must return the first integer with CDF greater than the draw. The upper half uses survival probabilities |
| `nb2_limit` (opt-in) | Means from 10^5 to 10^9, dispersions from 10^-14 to 10^-9 and draws in both tails. Close crossings receive a separate PMF check |
| `contracts`, `pcg` | Exact success and error tags across 14 APIs, plus bounded PCG outputs and state advancement against a Python integer model |
| `pcg_stream` | Exact 64-bit output after skipping 0–31 words on numbered PCG streams, including high and single-bit IDs |
| `validation` | Exact tags for float bounds, weighted values and generator mixtures. Includes NaN, infinities, signed zero and invalid weight positions |

### What a passing campaign establishes

Each family samples a particular domain. For example, `pert_tail` varies the mode, support, lower cut and concentration (1 to 7). The normal family varies the draw at fixed cuts. The ordinary NB2 family uses means from 0.1 to 100 and dispersions from 0.01 to about 2.

At billion-scale NB2 shapes, SciPy alone gave two off-by-one answers. When either neighboring tail is within two parts per million of the requested probability, `nb2_limit` obtains an absolute probability mass from 80-digit log-gamma and sums the smaller tail in binary64. It refuses to cache a crossing that is still ambiguous under its rounding margin. This margin is empirical. The checked-in file includes both disagreements.

The contract families check constructor outcomes. To check the generated values, run the [direct sampling suite](sampling/README.md). It compares 33 gamma, beta and PERT parameter sets across all three algorithms against cached SciPy probabilities, including the last two representable values near one. It also injects clipped tails and skipped values to check detection.

An accurate result at a single point can still reverse order with a nearby result. Run the `distribution-cdf-quantile-inversion` property alongside differential checks to exercise ordered pairs. Keep both the exact failure and an independent reference value when reducing a regression.

### Reproduce a failure

The driver prints a run directory under `.roc-random-tmp/reference/`. Each failing batch produces a JSONL file of just the failing rows and a matching text file with original line numbers and diagnostics. An infrastructure failure saves the entire input as `*.error.jsonl`. The process exits nonzero on either kind of failure.

```sh
# Substitute the printed directory and failing filename
run=.roc-random-tmp/reference/run-...
"$run/check" --stdin < "$run/failing-shard.jsonl"
```

In PowerShell, use `Get-Content $file | & "$run/check.exe" --stdin`. With no arguments the worker checks the embedded `answers.jsonl`. A completed batch ends with `DONE rows failures`. The driver checks that footer, the failure line numbers and the exit status.

The compressed cache is keyed by generator version, family, seed, batch index and row count. Repeat the same campaign to reuse the answers, even after rebuilding the package or changing `--jobs`. Cached replay requires no scientific Python packages. Use `--binary PATH` only when you intend to reuse that particular executable. Changing the seed explores new inputs.

For a discrepancy, verify the answer using a closed form, a high-precision calculation or an independent recurrence. Prefer a property in [the correctness suite](oracles/README.md) that covers the whole regime. Keep a small representative vector in `generate.py` when useful, then refresh the checked-in JSONL.

## Layout

- [`quint/`](quint/pcg.qnt) contains the PCG state difference model.
- [`reference/`](reference/) contains the JSONL worker, retained answers and parallel campaign driver.
- [`sampling/`](sampling/README.md) compares histograms from all three algorithms against cached probabilities.
- [`oracles/`](oracles/README.md): [`roc-star`](https://github.com/lukewilliamboswell/roc-star) suite (`Fuzz`, `Model`, `Solve`, `Bench`), split into shared modules (`Correctness.roc`, `Distributions.roc`, `Math.roc`, `MathProofs.roc`, `Performance.roc`) and per-algorithm modules (`Xoshiro.roc`, `Pcg.roc`, `Philox.roc`).
- [`xoshiro/`](xoshiro/README.md): External C/Rust reference checks (`reference.c`, `rand_xoshiro`) and PractRand 0.95 test harness and logs for `Random.Advanced.Xoshiro`.

## Adding a new algorithm

1. Add the algorithm module under `package/` and expose it via `Random.Advanced` and `Random.Algorithm`.
2. Add a per-algorithm oracle module under `verification/oracles/` and include it in `verification/oracles/main.roc`.
3. Add any external reference or statistical test harness under `verification/<algorithm>/`.
