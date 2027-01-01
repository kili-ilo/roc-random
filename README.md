# roc-random

Generate repeatable random values in [Roc](https://github.com/roc-lang/roc). Use a fixed seed to replay a simulation, or supply a new one from your platform's clock or OS entropy.

[API reference](https://kili-ilo.github.io/roc-random/) · [Examples](#examples) · [Verification guide](verification/README.md)

## Quick start

From the repository root, run `roc examples/simple.roc`. It prints `Random number is 63` every time.

To try a second draw, save this as `rolls.roc` next to the `package` directory and run `roc rolls.roc`.

```roc
app [main!] {
    rand: "package/main.roc",
    roc: "0.1.0",
}

import rand.Random

main! = |_args| {
    die = Random.bounded_u8(1, 6)
    state = Random.init({ seed: 1234 })

    first = Random.step(state, die)
    second = Random.next(first, die)
    echo!("Rolled ${first.value.to_str()} and ${second.value.to_str()}\n")
    Ok({})
}
```

A generator describes what to draw. `step` runs it and returns `{ value, state }`. Pass that result to `next` to keep drawing. Reusing the original state repeats the first roll.

For a handful of dice, pass `Random.list(die, 5)` to `step`. Integer bounds include both ends. Float bounds include the lower end and exclude the upper end.

## Simple interface

`Random.Simple` takes care of more of the work in exchange for less control. Each method returns the value and the next `Simple` as a tuple, so you can keep drawing with `var`.

```roc
import rand.Random.Simple

party = |seed_num| {
    var $rng = Simple.seed(seed_num)
    (roll, $rng) = $rng.int(1, 6)
    (leader, $rng) = $rng.choice(["Ada", "Bo", "Cy"])?
    (scouts, $rng) = $rng.sample(["Dee", "Eli", "Fay"], 2)?
    (weather, _) = $rng.uniform(0.0, 1.0)?
    Ok({ roll, leader, scouts, weather })
}
```

| Method | Returns |
| --- | --- |
| `int(lo, hi)` | An `I64` between the bounds, including both ends |
| `float()` | An `F64` in `[0, 1)` |
| `uniform(lo, hi)` | An `F64` in `[lo, hi)`, or `Err(NonFiniteBounds)` or `Err(EmptyRange)` |
| `bool()` | `True` or `False` |
| `normal(mean, std_dev)` | An `F64`, or `Err(InvalidParams)` |
| `choice(items)` | One item, or `Err(ListWasEmpty)` |
| `sample(items, count)` | `count` items without replacement, or `Err(NotEnoughItems)` |
| `shuffle(items)` | A shuffled copy |
| `draw(generator)` | A value from any `Random` generator |

`Simple.seed` uses xoshiro256++ on stream 0, so it gives the same values as `Random.init({ seed })`. `int` and `uniform` accept bounds in either order. Only methods whose arguments can be invalid return `Try`. To pick an algorithm or stream, wrap a state with `Simple.from_state(Random.init({ seed: 42, algorithm: Philox }))`. Call `to_state()` to go back to the full API. See [simple-interface.roc](examples/simple-interface.roc).

## Distributions

Build the generator once and reuse it. Constructors check their arguments up front. Inside a function that returns `Try`, use `?` to pass errors back to the caller.

```roc
latency_ms = Random.normal({ mean: 50.0, std_dev: 8.0, bounds: Above(0.0) })?
arrivals = Random.poisson({ lambda: 3.5 })?
sample = Random.step(Random.init({ seed: 42 }), { latency_ms, arrivals }.Random)
```

| What you need | Use on `Random` |
| --- | --- |
| A uniform float in `[lo, hi)` | `f32(lo, hi)?`, `f64(lo, hi)?` |
| A probability strictly between 0 and 1 | `unit_open_f64` |
| A measurement around a mean | `normal`, `standard_normal` |
| A positive measurement with a long right tail | `log_normal` |
| A waiting time | `exponential`, `standard_exponential`, `gamma` |
| A bounded estimate or a proportion | `triangular`, `beta` |
| A yes/no trial or the number of failures before success | `bernoulli`, `geometric` |
| A count of events or successes | `poisson`, `binomial` |

For `f32` and `f64`, NaN or infinite bounds give `Err(NonFiniteBounds)`. Equal or reversed bounds give `Err(EmptyRange)`.

### Weighted choices

`choice_weighted` selects a **value**. `weighted` selects a **generator** and then runs it.

```roc
weather = Random.choice_weighted(("Dry", 3.0), [("Wet", 1.0)])?

rain_mm = Random.weighted(
    { weight: 3.0, generator: Random.static(0.0) },
    [{ weight: 1.0, generator: Random.f64(1.0, 10.0)? }],
)?
```

Weights are relative. Both constructors check them once, before the first draw.

- `choice_weighted` reports the first invalid weight as `Err(NegativeWeight(index))` or `Err(NaNWeight(index))`, counting from zero. All-zero weights give a uniform choice. Positive infinities share the draw equally.
- `weighted` requires finite, non-negative weights with a positive finite sum. Otherwise it returns `Err(InvalidWeights)`.

For a list that might be empty, use `choice_weighted_try` or `weighted_try`. Both return `Err(ListWasEmpty)` on an empty list.

### Percentiles and custom distributions

Import `rand.Random.Advanced.Distributions` to calculate a probability or percentile without drawing a sample. It also provides PERT, negative binomial and custom quantile distributions.

```roc
import rand.Random.Advanced.Distributions

percentile = Distributions.pert_quantile({ lo: 2.0, mode: 4.0, hi: 12.0 })?
budget_hours = percentile(0.9)
```

For repeated draws, pass `Random.unit_open_f64` or your own uniform generator to `Distributions.pert`. See [distributions.roc](examples/distributions.roc) for a working example.

For negative binomial counts, the variance is `mean + dispersion * mean²`. Only zero dispersion selects Poisson. At a mean of one billion, even a dispersion of `5e-10` increases the variance by 50%. Count tables return `Err(SupportTooWide)` if they need more than 1,048,576 entries.

## Algorithms and streams

`Random.init({ seed: 42 })` uses Xoshiro on stream `0`. Set `algorithm` to switch generators. Set `stream` to give each worker a reproducible starting point.

```roc
worker_a = Random.init({ seed: 42, algorithm: Philox, stream: 0 })
worker_b = Random.init({ seed: 42, algorithm: Philox, stream: 1 })
```

| Algorithm | When to use it | How streams work |
| --- | --- | --- |
| `Xoshiro` (default) | General use, 64-bit draws | IDs give distinct starting states at a fixed seed. Use successive `next_stream()` jumps for a fixed spacing of 2^128 steps. |
| `Philox` | Parallel work or random access | Each ID selects a block of 2^194 words. `worker_a.next_stream()` above starts at `worker_b`, so assign each ID only once. |
| `Pcg` | Replay a 32-bit PCG sequence | Uses the low 32 seed bits. IDs below 2^31 select distinct variants and starting positions. Draws can still be correlated. |

For a fixed algorithm, stream `0` matches its `Random.Advanced` seed constructor. These generators are unsuitable for cryptographic keys, tokens or secrets.

**Replaying older runs.** Pin the package version along with the seed, algorithm and stream. This revision can change nonzero PCG streams and some beta, PERT and negative binomial samples. Choosing a single zero-weight item now consumes one `u64` draw. Explicit `Pcg.seed_variant` sequences are unchanged.

### Direct access with `Random.Advanced`

Import only the module you need. For example, `import rand.Random.Advanced.Philox` lets you call `Philox.seed(42).seek(1000)` to skip 1,000 words.

| Module | Operations |
| --- | --- |
| `Xoshiro` | Split xoshiro256++ sequences with `jump` and `long_jump` |
| `Pcg` | Select a PCG variant, advance or rewind by a number of 32-bit steps |
| `Philox` | Seek within Philox-4x64-10 or evaluate a block at a given key and counter |
| `Distributions` | Compile count tables, use custom uniform sources, evaluate CDFs and quantiles |
| `Math` | Evaluate deterministic binary64 functions such as `norm_cdf` and `inc_beta` |

## Examples

Run any file with `roc examples/<name>.roc`. The examples use the local package until the release workflow updates their bundle URLs.

| Task | Examples |
| --- | --- |
| Draw integers and roll dice | [One number](examples/simple.roc), [a list](examples/numbers.roc), [dice](examples/dice.roc) |
| Build records | [RGBA color](examples/color.roc), [encounter](examples/encounter.roc), [record builder](examples/record-builder.roc) |
| Draw with less ceremony | [`Random.Simple`](examples/simple-interface.roc) |
| Reuse the state and split streams | [Consecutive draws](examples/state-threading.roc), [numbered streams and jumps](examples/variants.roc) |
| Sample distributions | [Normal, Poisson, binomial and PERT](examples/distributions.roc) |
| Jump, rewind and seek | [Algorithm-specific operations](examples/advanced.roc) |

## Verification

| Local task | Command |
| --- | --- |
| Run the package tests | `roc test package/main.roc` |
| Replay cached SciPy and mpmath answers without Python | `roc test verification/reference/main.roc` |
| Run a [parallel reference campaign](verification/README.md#parallel-reference-campaigns) | `python3 verification/reference/fuzz.py --cases 1000000` |
| Check [gamma, beta and PERT samples](verification/sampling/README.md) against SciPy | `python3 verification/sampling/check.py` |
| Preview the API reference | `roc docs package/main.roc --serve` |

See the [verification guide](verification/README.md) for CI checks, [correctness and performance oracles](verification/oracles/README.md) and [external generator comparisons](verification/xoshiro/README.md).

## Used by

[Roc random numbers example](https://github.com/roc-lang/examples/blob/main/examples/RandomNumbers/main.roc) · [roc-ray](https://github.com/lukewilliamboswell/roc-ray) · [roctris](https://github.com/jared-cone/roctris)
