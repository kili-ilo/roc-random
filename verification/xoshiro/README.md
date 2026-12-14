# Evidence for the `Xoshiro` generator

This folder holds the external reference-comparison and PractRand verification tools for `Random.Advanced.Xoshiro` (`package/Xoshiro.roc`), and their results. These live outside `ci/` and are run locally on demand; known-answer vectors are embedded directly in `package/Xoshiro.roc` and run under `roc test package/main.roc`.

| File | What it does |
| --- | --- |
| `reference.c` | Vigna's reference xoshiro256++ and SplitMix64 C code (public domain), plus the derived generators, printing known-answer vectors. |
| `rust-reference/` | The same raw vectors from Rust's [`rand_xoshiro`](https://docs.rs/rand_xoshiro) 0.7.0. |
| `kat.roc` | The same vectors from the Roc package. |
| `check_reference.sh` | Builds and runs all three and diffs them. Local reference verification. |
| `practrand.roc` | Streams raw generator output to stdout for PractRand. |
| `run_practrand.sh` | Builds PractRand and the stream app, then runs a test. Local only. |
| `build_practrand.sh` | Downloads (checksum-pinned) and builds PractRand 0.95. |
| `bench.roc` | Times `Xoshiro` against `Random` (PCG). |
| `results/` | PractRand logs quoted below. |

## Known-answer tests

`package/Xoshiro.roc` has `expect`s with vectors from the reference
implementations, so `roc test package/main.roc` checks them everywhere. You
can also run `check_reference.sh` locally to regenerate the vectors live and
verify that:

1. The Roc output matches the C reference for seeding, raw `u64` and `u32`,
   `jump`, `long_jump`, bounded ints (including a range that rejects about
   half of all draws), `f64` and `f32` (compared bit for bit), and `bool`.
2. The C reference matches `rand_xoshiro` for `seed_from_u64`, `next_u64`,
   `next_u32`, `jump`, and `long_jump`. The state `[1, 2, 3, 4]` vector is the
   one `rand_xoshiro` itself tests against the original C code.

Run it locally (needs a C compiler; the Rust step is skipped without cargo):

```sh
verification/xoshiro/check_reference.sh
```

## PractRand

[PractRand](https://pracrand.sourceforge.net/) 0.95, default (core) test set,
on the bytes written by the compiled Roc app, not on a C port. Roc 0.1.0-RC1,
Linux x86_64, December 2026.

| Stream | Length | Result |
| --- | --- | --- |
| `Xoshiro.seed(42)`, raw `u64` | 256 GB (2^38 bytes) | no anomalies in 369 test results |
| `Xoshiro.seed(0)` .. `seed(7)` interleaved, one `u64` from each in turn | 64 GB (2^36 bytes) | no anomalies in 340 test results |
| `Random.seed(42)` (PCG), raw `u32`, for comparison | 1 GB (2^30 bytes) | FAIL (`FPF-14+6/16:all`, p = 1-9.1e-14) |

The interleaved run checks that nearby seeds give unrelated streams, which
is what SplitMix64 seeding is for. The PCG result is expected for a generator
with 32 bits of state: its output is a permutation of all 2^32 values, so
after about 2^28 values it lacks the repeats a truly random source would show.
Full logs are in `results/`.

### Run it yourself

You need `roc`, `curl`, `unzip`, and a C++ compiler. From the repository root:

```sh
verification/xoshiro/run_practrand.sh                       # xoshiro, seed 42, 64 GB
verification/xoshiro/run_practrand.sh xoshiro 42 256GB      # the run above (about 15 minutes on 4 cores)
verification/xoshiro/run_practrand.sh interleaved 0 64GB
verification/xoshiro/run_practrand.sh pcg 42 4GB
```

From nushell, prefix with `bash` (`bash verification/xoshiro/run_practrand.sh`). The
first run downloads and builds PractRand into `.roc-random-tmp/practrand/`,
and each report is saved there too.

## Benchmarks

```sh
roc build verification/xoshiro/bench.roc --output=bench && ./bench
```

Nanoseconds per value, 10 million draws each, Roc 0.1.0-RC1 (`--opt=speed`),
Intel Xeon @ 2.30GHz:

| Generator | `Xoshiro` | `Random` (PCG) |
| --- | ---: | ---: |
| `u32` | 1.0 | 1.2 |
| `u64` | 1.0 | 2.5 |
| `bounded_u32(1, 6)` | 1.1 | 1.5 |
| `bounded_u64(0, 10^12)` | 1.1 | 2.8 |
| `f64(0, 1)` | 1.6 | 3.0 |
| `bool` | 3.2 | 1.2 |

`Xoshiro` is faster wherever 64 bits are needed, since PCG takes two steps
for those. `bool` is the outlier; it is a single step plus a compare in both
modules, so the gap looks like a code generation difference worth a look,
but it is still a few nanoseconds.
