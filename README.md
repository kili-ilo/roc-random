# (Pseudo-)Randomness for Roc

A [Roc](https://github.com/roc-lang/roc) 🦅 library for 🎲 number generation (and more!)

This library aims to provide the Roc ecosystem with all of the
general-purpose pure functions that app/package developers need
to manipulate raw randomness into useful inputs for anything -
from fuzz tests to simulations to video games.
With no side effects (like reading from a clock or sensor),
this library processes your own noise sample(s) ("seed(s)")
into your desired shapes, distributions, and sequences.

If you're an app developer who's unsure how to get a varying seed,
see what you can sense using the effects provided by your chosen Roc platform.
`Time.now!`? `Mouse.coordinates!`? `CPU.temperature!`? `Your.choice!`

Contributions & feedback are very welcome!

### Used By

- 🦅 https://github.com/roc-lang/examples/blob/main/examples/RandomNumbers/main.roc
- 👾 https://github.com/lukewilliamboswell/roc-ray
- 🧱 https://github.com/jared-cone/roctris
- 💞 Add your platform, library, or app here!

## Examples

See the `examples/*.roc` files for complete runnable examples:

- `simple.roc` generates one bounded number.
- `numbers.roc` generates a list of bounded numbers.
- `dice.roc` rolls multiple dice and derives a total.
- `encounter.roc` composes several generators into a record.
- `record-builder.roc` uses Roc's record builder syntax for applicative generator composition.
- `state-threading.roc` uses `step` and `next` to draw several values in order.
- `variants.roc` uses `seed_variant` to make independent streams.
- `color.roc` builds a color record from several byte generators.
- `xoshiro.roc` uses the `Xoshiro` generator, including `jump` for independent streams.

Here is a minimal preview:

### Print a list of 10 random numbers in the range 25-75 inclusive

```roc
# Create a generator for numbers between 25-75 (inclusive).
generate_a_number = Random.bounded_u32(25, 75)

# Create a generator for lists of 10 numbers.
generate_ten_numbers = Random.list(generate_a_number, 10)

# Initialise "randomness". (Bring Your Own source of noise.)
{ value: numbers, .. } = Random.step(Random.seed(1234), generate_ten_numbers)

Stdout.line!(Str.join_with(numbers.map(U32.to_str), "\n"))
```

## Choosing a generator

The package has two modules with the same API: `Random` and `Xoshiro`.
Both give you `Generator`s, `step`/`next`, `map`/`map2`/`chain`, the
record builder, bounded integers, floats, `bool`, `list`, `shuffle`, and
`choice`. To switch, change `Random.` to `Xoshiro.`:

```roc
import rand.Xoshiro

dice = Xoshiro.list(Xoshiro.bounded_u8(1, 6), 5)
{ value: rolls, .. } = Xoshiro.step(Xoshiro.seed(1234), dice)
```

| | `Random` | `Xoshiro` |
| --- | --- | --- |
| Algorithm | PCG RXS-M-XS 32/32 | xoshiro256++ |
| State | 32 bits | 256 bits |
| Period of one stream | 2^32 (about 4.3 billion values) | 2^256 - 1 |
| Output per step | 32 bits | 64 bits |
| Seed | `U32` | `U64` (expanded with SplitMix64) |
| Independent streams | `seed_variant` (2^31 sequences) | `jump`, `long_jump` (2^128 streams) |
| Step backward | `rewind` | no |
| Matches | [pcg-c](https://github.com/imneme/pcg-c) | Rust's [`rand_xoshiro`](https://docs.rs/rand_xoshiro) `seed_from_u64` |

Use `Xoshiro` when you need many values (more than a few hundred million
from one seed), 64-bit numbers, or several independent streams, for
example in simulations, Monte Carlo methods, or property testing.
`Random` is fine for games and small jobs, and is the one to use if you
need `rewind`.

`Xoshiro` is checked against the reference C implementation and Rust's
`rand_xoshiro` in CI, and its Roc output passes PractRand. See
[`ci/xoshiro/README.md`](ci/xoshiro/README.md) for the evidence and how to
rerun it. Neither generator is suitable for cryptography.

## Documentation

See [the library documentation site](https://kili-ilo.github.io/roc-random/)
for more info about its API.

## Goals

- An external API that is similar to that of
  [Elm's `Random` library](https://github.com/elm/random)
- An internal implementation that is similar to that of
  [Rust's `Rand` library](https://github.com/rust-random/rand)
- Compatible with every Roc platform
  (though some platforms may provide poor/constant [seeding](#seeding))
- Provides a variety of ergonomic abstractions

## Seeding

In order to receive a different sequence of outputs from this library between executions of your application, your Roc platform of choice must provide a random/pseudorandom/varying seed.

Otherwise, your pure functions will be responsible for providing `Random`'s pure functions with a constant seed that will merely choose which predictable sequence you'll receive.

## TODO

- Support common non-uniform distributions (Gaussian, etc.)
