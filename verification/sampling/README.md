# Direct sampler checks

Run these local checks from the repository root. The first run needs Roc,
Python 3.11+ and the same SciPy environment as the [reference suite](../README.md).
The driver builds an optimized worker and checks 100,000 draws per case and
algorithm by default.

```sh
python3 -m pip install scipy==1.16.3 numpy==2.3.5
python3 verification/sampling/check.py
python3 verification/sampling/check.py --draws 1000000 --seed 42
```

The longer command draws 99 million values. A second seed exercises different
sequences. To reuse an existing build, add
`--binary .roc-random-tmp/sampling/worker` (append `.exe` on Windows).
Rebuild after package changes by omitting that flag.

The driver caches the cuts and probabilities in `.roc-random-tmp/sampling/`.
Replaying a cached grid needs only Python's standard library and the worker.
The cache key covers the parameter grid and quantile levels. Increment the
cache version in `answers()` when changing reference calculations.

## Coverage

The worker samples the public generators using Xoshiro, PCG and Philox.
Every draw must be finite and within the distribution's support. Only bin
counts cross the process boundary.

| Generator | Cases | What varies |
|---|---:|---|
| Gamma | 10 | Shapes below, at and above 1, tiny shapes with large scales, concentrated shapes |
| Beta | 17 | Uniform, symmetric, skewed, subnormal shapes, log-space and direct gamma ratios |
| Untruncated PERT | 6 | Endpoint and interior modes, shifted intervals, low and high concentration |

SciPy quantiles place cuts from the 0.01st to the 99.99th percentile. The
driver evaluates the expected CDF at each distinct representable cut, including
extra cuts near the endpoints. PERT uses an independently scaled beta law.
For gamma arguments too small to form by division, the driver uses the first
term of the incomplete gamma series in log space. For two subnormal beta
shapes, the limiting endpoint mixture gives the expected mass at interior cuts.

For beta near 1 the upper tail is evaluated at the rounding midpoint, using
the reflected beta distribution. For example, `Beta(2, 0.05)` should return
the float immediately below 1 about 9,124 times per million. Computing
`1 / (1 + e)` can skip that value entirely. The checks distinguish this cell
from exact ones, even when the sample mean barely changes.

## Sensitivity and limits

The driver checks each cumulative count and each individual bin against a
binomial Chernoff bound. A union bound budgets a false alarm probability of
at most one in a million per run under the independent-draw model with exact
reference probabilities. The comparisons can overlap. A deterministic PRNG
and numerical reference are approximations to that model.

Each run injects two errors into otherwise passing histograms. It clips the
top 1% where the cut is resolvable and moves the penultimate beta cell to 1
for the regression above. Each mutation must trigger a failure.

At 100,000 draws a tail of probability 0.0001 has only 10 expected samples.
Use the million-draw run to detect a missing tail that small. These marginal
checks do not prove stream independence, pointwise quantile accuracy, or
correctness at every parameter value.
