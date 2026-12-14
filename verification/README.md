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

`mutations.py` first tests an unchanged temporary copy. Seven changes target the stream collision guard, a PCG stream bit, overflowing weights, the index and tag of a weight error, a binary search boundary and a rescaled normal tail. Four more restore numerical errors in the discrete tail sum, the omitted mass cutoff, the PERT inverse and incomplete beta. Each change must compile and fail at least one test. A stale edit, compiler error or surviving mutation fails the check.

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

CI leaves these reference checks, the external C/Rust comparisons, PractRand, benchmarks and extended fuzzing to local runs.

## Parallel reference campaigns

Use Python 3.11 or newer with the pinned packages above. The Python driver builds the Roc worker once with `--opt=speed`, then sends JSONL over stdin to several processes. No campaign files are tracked.

```sh
# Run the API and PCG controls, including five isolated source mutations
python3 verification/reference/fuzz.py --mutate --family contracts --family pcg --cases 200000

# Exercise all thirteen families with a fixed seed
python3 verification/reference/fuzz.py --cases 2600000 --jobs 8 --seed 2026

# Focus on a single distribution
python3 verification/reference/fuzz.py --family nb2 --cases 100000 --seed 42
```

Each run first injects four wrong answers among valid cases and checks that the worker rejects empty and malformed input. `--mutate` also builds five variants of a scratch copy of the package. Each mutation must compile, finish and fail its designated case. A crash, missing result or failed build stops the campaign.

| Families | What is checked |
| --- | --- |
| `normal`, `truncated` | Conditional normal and log-normal quantiles and samplers, a bounded triangle and an exponential tail |
| `pert`, `endpoint` | SciPy beta inversion and closed forms for extreme endpoint modes |
| `pert_tail` | Conditional PERT quantile, sampler and CDF on shifted intervals truncated from below. SciPy evaluates the reflected beta tail at the rounded value sent to Roc |
| `beta`, `skew` | Regularized incomplete beta near the mean and with tiny shapes. mpmath resolves possible SciPy underflow |
| `poisson`, `binomial`, `nb2` | Both discrete sampling paths must return the first integer with CDF greater than the draw. The upper half uses survival probabilities |
| `contracts`, `pcg` | Exact success and error tags across 14 APIs, plus bounded PCG outputs and state advancement against a Python integer model |
| `validation` | Exact tags for float bounds, weighted values and generator mixtures. Includes NaN, infinities, signed zero and invalid weight positions |

### What a passing campaign establishes

Each family samples a particular domain. For example, `pert_tail` varies the mode, support, lower cut and concentration (1 to 7). The normal family varies the draw at fixed cuts. The NB2 family uses means from 0.1 to 100 and dispersions from 0.01 to about 2. The differential checks do not establish accuracy for arbitrarily large counts, near-zero dispersions or every truncation interval.

The contract families check whether construction succeeds and which error is returned. They do not check the law of the generated values. In particular, gamma and beta sampling rely on separate moment and support checks. Likewise, the Python PCG model covers bounded draws, while separate known-answer vectors and models cover Xoshiro and Philox.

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

- [`oracles/`](oracles/README.md): [`roc-star`](https://github.com/lukewilliamboswell/roc-star) suite (`Fuzz`, `Model`, `Solve`, `Bench`), split into shared modules (`Correctness.roc`, `Distributions.roc`, `Math.roc`, `MathProofs.roc`, `Performance.roc`) and per-algorithm modules (`Xoshiro.roc`, `Pcg.roc`, `Philox.roc`).
- [`xoshiro/`](xoshiro/README.md): External C/Rust reference checks (`reference.c`, `rand_xoshiro`) and PractRand 0.95 test harness and logs for `Random.Advanced.Xoshiro`.

## Adding a new algorithm

1. Add the algorithm module under `package/` and expose it via `Random.Advanced` and `Random.Algorithm`.
2. Add a per-algorithm oracle module under `verification/oracles/` and include it in `verification/oracles/main.roc`.
3. Add any external reference or statistical test harness under `verification/<algorithm>/`.
