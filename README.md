# (Pseudo-)Randomness for Roc

A [Roc](https://github.com/roc-lang/roc) library for deterministic pseudorandom number generation and probability distributions.

`roc-random` turns caller-supplied seeds into integers, floats, booleans, lists, shuffles, weighted choices, and common continuous and discrete distributions without performing any host effects. Because the library is pure, callers bring their own seed from whatever source their platform exposes (a clock, OS entropy, or a fixed constant for reproducible runs).

Contributions and feedback are welcome.

### Used By

- https://github.com/roc-lang/examples/blob/main/examples/RandomNumbers/main.roc
- https://github.com/lukewilliamboswell/roc-ray
- https://github.com/jared-cone/roctris

## Quick start

`Random` is the default entry point. Pass a record containing `seed` to `Random.init`. Unspecified fields use defaults: 256-bit xoshiro256++ with SplitMix64 seeding on stream `0`.

```roc
import rand.Random

# Generate integers between 25 and 75 (inclusive).
generate_a_number = Random.bounded_u32(25, 75)

# Generate a list of 10 numbers.
generate_ten_numbers = Random.list(generate_a_number, 10)

# Initialize state (defaults to xoshiro256++, stream 0).
state = Random.init({ seed: 1234 })
{ value: numbers, .. } = Random.step(state, generate_ten_numbers)
```

Override `stream` or `algorithm` in the same record when you want independent streams or a different backing PRNG:

```roc
# Independent streams from one seed
worker_a = Random.init({ seed: 1234, stream: 0 })
worker_b = Random.init({ seed: 1234, stream: 1 })

# Advance an existing state to an independent stream
next_worker = worker_a.next_stream()

# Select PCG32 or counter-based Philox-4x64-10 through the same entry point
pcg_state = Random.init({ seed: 1234, algorithm: Pcg })
philox_state = Random.init({ seed: 1234, algorithm: Philox })
```

## Non-uniform distributions

Everyday distributions live directly on `Random` with defaulted config records and construction-time validation:

```roc
latency_ms = Random.normal({ mean: 50.0, std_dev: 8.0, bounds: Above(0.0) })?
arrivals = Random.poisson({ lambda: 3.5 })?
heads = Random.binomial({ trials: 10, probability: 0.5 })?
```

Baseline distributions on `Random`:
- **Continuous**: `standard_normal`, `normal`, `log_normal`, `standard_exponential`, `exponential`, `triangular`, `gamma`, `beta`, plus `unit_open_f64` (strictly inside `[2^-53, 1 - 2^-53]`).
- **Discrete**: `bernoulli`, `geometric`, `poisson`, `binomial`.
- **Weighted selection**: `choice_weighted` / `choice_weighted_try` and the `weighted` / `weighted_try` generator mixture combinator (`O(log K)` per draw).

Specialized distributions (`pert`, `neg_bin`, `quantiles`), generic constructors parameterized over any open-interval uniform generator, compiled `CountTable`s, and direct `*_quantile` / `*_cdf` evaluators live on `Random.Advanced.Distributions`:

```roc
import rand.Random.Advanced.Distributions
import rand.Random.Advanced.Xoshiro

estimate = Distributions.pert(Xoshiro.unit_open_f64, { lo: 2.0, mode: 4.0, hi: 12.0 })?
{ value, .. } = Xoshiro.step(Xoshiro.seed(42), estimate)
```

## Examples

Runnable examples live in `examples/`:

- `simple.roc`: generate one bounded integer.
- `numbers.roc`: generate a list of bounded integers.
- `dice.roc`: roll multiple dice and sum them.
- `encounter.roc`: build a record from several generators.
- `record-builder.roc`: compose generators with Roc's record-builder syntax.
- `state-threading.roc`: chain draws with `step` and `next`.
- `variants.roc`: create independent streams with `stream` and `next_stream`.
- `color.roc`: build an RGBA record from byte generators.
- `distributions.roc`: sample from normal, Poisson, binomial, and PERT distributions.
- `advanced.roc`: use `Random.Advanced.Xoshiro` (`jump`, `long_jump`), `Random.Advanced.Pcg` (`fast_forward`, `rewind`), and `Random.Advanced.Philox` (`seek`).

## Algorithms and `Random.Advanced`

Most code only needs `import rand.Random`. Access `Random.Advanced` (or import `rand.Random.Advanced.Xoshiro`, `rand.Random.Advanced.Pcg`, `rand.Random.Advanced.Philox`, `rand.Random.Advanced.Distributions`, `rand.Random.Advanced.Math`) when you need algorithm-specific PRNG operations, zero dispatch overhead on `State`, generic or specialized distributions (`pert`, `neg_bin`, `quantiles`, compiled `CountTable`s, direct `*_quantile`/`*_cdf`), or the deterministic binary64 math helpers.

| | `Random` (default) | `Random.Advanced.Xoshiro` | `Random.Advanced.Pcg` | `Random.Advanced.Philox` |
| --- | --- | --- | --- | --- |
| Algorithm | xoshiro256++ (configurable) | xoshiro256++ | PCG RXS-M-XS 32/32 | Philox-4x64-10 |
| State size | 256 bits (default) | 256 bits | 32 bits | 128-bit key + 256-bit counter |
| Stream period | 2^256 - 1 | 2^256 - 1 | 2^32 (~4.3 billion) | 2^258 words |
| Output per step | 64 bits | 64 bits | 32 bits | 64 bits (4-word blocks) |
| Seeding | `Random.init({ seed, algorithm?, stream? })` | `seed : U64 -> State` | `seed`, `seed_variant` | `seed`, `seed_stream`, `from_key_counter` |
| Independent streams | `stream` field / `next_stream` | `jump` (2^128), `long_jump` (2^192) | `seed_variant` (2^31) | `stream` counter lane (2^64) |
| Random-access seek | — | — | `fast_forward`, `rewind` | `seek` (O(1)) |
| Reference parity | matches `Random.Advanced` when `stream: 0` | Rust [`rand_xoshiro`](https://docs.rs/rand_xoshiro) | [pcg-c](https://github.com/imneme/pcg-c) | Random123 / NumPy `Philox` |

None of these generators are cryptographically secure. Do not use them for keys, tokens, or secrets.

## Verification

External verification tooling lives under [`verification/`](verification/README.md):

- **Package tests**: `roc test package/main.roc` runs unit tests and embedded known-answer vectors for `Random.Advanced.Xoshiro`, `Random.Advanced.Pcg`, `Random.Advanced.Philox`, `Random.Advanced.Math`, `Random.Advanced.Distributions`, and `Random`.
- **Oracles (`verification/oracles/`)**: A [`roc-star`](https://github.com/lukewilliamboswell/roc-star) suite with fuzz properties, allocation checks, per-algorithm state-machine models, bitvector proofs (`Solve`), and `Bench` scaling checks. See [`verification/oracles/README.md`](verification/oracles/README.md).
- **External reference checks (`verification/xoshiro/`)**: Local scripts that diff against Vigna's C reference and Rust's `rand_xoshiro`, plus the PractRand 0.95 harness and logs. See [`verification/xoshiro/README.md`](verification/xoshiro/README.md).

## Documentation

API docs are published at [kili-ilo.github.io/roc-random](https://kili-ilo.github.io/roc-random/).

## Seeding

Because all functions in this package are pure, repeated runs with a fixed seed produce the same sequence. Pass a varying seed from your platform (such as system time or OS entropy) when you want different output on each run.
