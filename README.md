# (Pseudo-)Randomness for Roc

A [Roc](https://github.com/roc-lang/roc) library for deterministic pseudorandom number generation.

`roc-random` turns caller-supplied seeds into numbers, booleans, lists, shuffles, and weighted choices without performing any host effects. Because the library is pure, callers bring their own seed from whatever source their platform exposes (a clock, OS entropy, or a fixed constant for reproducible runs).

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

Override `stream` or `algorithm` in the same record when you want independent streams or PCG32:

```roc
# Independent streams from one seed
worker_a = Random.init({ seed: 1234, stream: 0 })
worker_b = Random.init({ seed: 1234, stream: 1 })

# Advance an existing state to an independent stream
next_worker = worker_a.next_stream()

# Select PCG32 through the same entry point
pcg_state = Random.init({ seed: 1234, algorithm: Pcg })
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
- `advanced.roc`: use `Advanced.Xoshiro` (`jump`, `long_jump`) and `Advanced.Pcg` (`fast_forward`, `rewind`).

## Algorithms and `Advanced`

Most code only needs `Random`. Import `rand.Advanced` (or `rand.Advanced.Xoshiro` / `rand.Advanced.Pcg`) when you need algorithm-specific operations or want to avoid the tag dispatch on `Random.State`.

| | `Random` (default) | `Advanced.Xoshiro` | `Advanced.Pcg` |
| --- | --- | --- | --- |
| Algorithm | xoshiro256++ (configurable to `Pcg`) | xoshiro256++ | PCG RXS-M-XS 32/32 |
| State size | 256 bits (default) | 256 bits | 32 bits |
| Stream period | 2^256 - 1 | 2^256 - 1 | 2^32 (~4.3 billion) |
| Output per step | 64 bits | 64 bits | 32 bits |
| Seeding | `Random.init({ seed, algorithm?, stream? })` | `seed : U64 -> State` (SplitMix64) | `seed : U32 -> State`, `seed_variant` |
| Independent streams | `stream` field / `next_stream` | `jump` (2^128), `long_jump` (2^192) | `seed_variant` (2^31 sequences) |
| Seek forward / backward | — | — | `fast_forward`, `rewind` |
| Reference parity | matches `Advanced` when `stream: 0` | Rust [`rand_xoshiro`](https://docs.rs/rand_xoshiro) | [pcg-c](https://github.com/imneme/pcg-c) |

Neither generator is cryptographically secure. Do not use them for keys, tokens, or secrets.

## Verification

External verification tooling lives under [`verification/`](verification/README.md):

- **Package tests**: `roc test package/main.roc` runs unit tests and embedded known-answer vectors for both `Advanced.Xoshiro` (Vigna's C reference and Rust's `rand_xoshiro`) and `Advanced.Pcg` (`pcg-c`), plus `Random` tests.
- **Oracles (`verification/oracles/`)**: A [`roc-star`](https://github.com/lukewilliamboswell/roc-star) suite with fuzz properties, allocation checks, per-algorithm state-machine models, bitvector proofs (`Solve`), and `Bench` scaling checks. See [`verification/oracles/README.md`](verification/oracles/README.md).
- **External reference checks (`verification/xoshiro/`)**: Local scripts that diff against Vigna's C reference and Rust's `rand_xoshiro`, plus the PractRand 0.95 harness and logs. See [`verification/xoshiro/README.md`](verification/xoshiro/README.md).

## Documentation

API docs are published at [kili-ilo.github.io/roc-random](https://kili-ilo.github.io/roc-random/).

## Seeding

Because all functions in this package are pure, repeated runs with a fixed seed produce the same sequence. Pass a varying seed from your platform (such as system time or OS entropy) when you want different output on each run.

## TODO

- Support common non-uniform distributions (Gaussian, Exponential, Poisson, etc.)
