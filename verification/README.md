# Verification

This directory holds verification tooling that sits outside `package/` (so the published package has zero extra dependencies) and outside `ci/` (so PR checks stay fast).

## Layout

- [`oracles/`](oracles/README.md): [`roc-star`](https://github.com/lukewilliamboswell/roc-star) suite (`Fuzz`, `Model`, `Solve`, `Bench`), split into shared modules (`Correctness.roc`, `Distributions.roc`, `Math.roc`, `MathProofs.roc`, `Performance.roc`) and per-algorithm modules (`Xoshiro.roc`, `Pcg.roc`, `Philox.roc`).
- [`xoshiro/`](xoshiro/README.md): External C/Rust reference checks (`reference.c`, `rand_xoshiro`) and PractRand 0.95 test harness and logs for `Random.Advanced.Xoshiro`.

## Adding a new algorithm

1. Add the algorithm module under `package/` and expose it via `Random.Advanced` and `Random.Algorithm`.
2. Add a per-algorithm oracle module under `verification/oracles/` and include it in `verification/oracles/main.roc`.
3. Add any external reference or statistical test harness under `verification/<algorithm>/`.
