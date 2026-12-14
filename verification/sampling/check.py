"""Local distribution checks for the direct gamma, beta and PERT samplers."""
import argparse
import hashlib
import itertools
import json
import math
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / ".roc-random-tmp" / "sampling"
ALGORITHMS = ("Xoshiro", "Pcg", "Philox")
PROBS = (.0001, .001, .01, .05, .1, .25, .5, .75, .9, .95, .99, .999, .9999)
# Exercise shape branches, the small-shape boost at large scale, log-space
# ratios, endpoint modes and concentration far from the default PERT lambda.
GAMMA = [
    (.001, 1.), (.001, 1e200), (.05, .01), (.5, 3.), (.999, 1.), (1., 7.),
    (1.001, 1.), (2.5, .25), (10., 1e-100), (1000., 2.),
]
BETA = [
    (.001, .001), (.01, .01), (.05, 2.), (2., .05), (.5, .5), (.5, 1.),
    (1., .5), (1., 1.), (1., 5.), (5., 1.), (2., 8.), (1000., 1000.),
    (200., .25), (.25, 200.), (1e16, 1.), (1., 1e16), (1e-310, 3e-310),
]
PERT = [
    (-3., -3., 7., 4.), (-3., 7., 7., 4.), (-3., 2., 7., 4.),
    (1., 2., 12., .125), (1., 11., 12., 20.), (100., 102., 108., 500.),
]


def cases():
    for a, scale in GAMMA:
        yield {"Gamma": {"shape": a, "scale": scale}}
    for a, b in BETA:
        yield {"Beta": {"alpha": a, "beta": b}}
    for lo, mode, hi, weight in PERT:
        yield {"Pert": {"lo": lo, "mode": mode, "hi": hi, "lambda": weight}}


def reference(law):
    from scipy import special

    kind, params = next(iter(law.items()))
    if kind == "Gamma":
        a, scale = params["shape"], params["scale"]
        cuts = {float(special.gammaincinv(a, p)) * scale for p in PROBS}
        if a < .1:
            cuts.update([1e-300, 1e-100, 1e-12])

        def probability(x):
            if x / scale < 1e-300:
                # P(a,z) = z^a / Gamma(a+1) * (1 + O(z)). Form the log
                # before division so that very small z cannot underflow.
                return math.exp(a * (math.log(x) - math.log(scale)) - special.gammaln(a + 1))
            return special.gammainc(a, x / scale)

        cuts = sorted(x for x in cuts if x >= 1e-300)
    else:
        if kind == "Beta":
            lo, hi = 0., 1.
            a, b = params["alpha"], params["beta"]
        else:
            lo, hi = params["lo"], params["hi"]
            fraction = (params["mode"] - lo) / (hi - lo)
            a = 1 + params["lambda"] * fraction
            b = 1 + params["lambda"] * (1 - fraction)
        if max(a, b) < 1e-300:
            # SciPy can return 0 throughout this range. At these cuts the
            # beta integral differs from b/(a+b) by O((a+b) * |logit(x)|),
            # far below one ulp for these comparable, subnormal shapes.
            cuts = [1e-300, .5, 1 - 2**-53]
            return {"law": law, "cuts": cuts, "cdf": [b / (a + b)] * len(cuts)}
        cuts = {float(lo + (hi - lo) * special.betaincinv(a, b, p)) for p in PROBS}
        if a < .1:
            cuts.update([1e-300, 1e-100, 1e-12])
        if b < .1 or a >= 1e16:
            cuts.update([1 - 1e-12, 1 - 2**-52, 1 - 2**-53])

        def probability(x):
            if kind == "Beta" and x >= .5:
                # Round-to-nearest assigns the next half ulp to x. Subtract
                # in the reflected tail, where that midpoint is representable.
                return 1 - special.betainc(b, a, (1 - x) - 2**-54)
            return special.betainc(a, b, (x - lo) / (hi - lo))

        cuts = sorted(x for x in cuts if lo < x < hi and x - lo >= 1e-300)

    cdf = [float(probability(x)) for x in cuts]
    if not cuts or not all(0 <= p <= 1 for p in cdf) or cdf != sorted(cdf):
        raise ValueError(f"bad reference for {law}: {cdf}")
    return {"law": law, "cuts": cuts, "cdf": cdf}


def answers():
    # Increment the version for a change in the math. Seeds, sample counts
    # and Roc implementation changes never require new SciPy evaluations.
    laws = list(cases())
    key = hashlib.sha256(json.dumps([laws, PROBS]).encode()).hexdigest()[:16]
    path = WORK / f"v1-{key}.json"
    if not path.exists():
        data = [reference(law) for law in laws]
        with tempfile.NamedTemporaryFile(mode="w", dir=WORK, delete=False) as tmp:
            json.dump(data, tmp, allow_nan=False)
        Path(tmp.name).replace(path)
    print(f"Reference {path.relative_to(ROOT)}", flush=True)
    return json.loads(path.read_text())


def discrepancy(count, n, p):
    """Binomial Chernoff exponent n * KL(count/n || p)."""
    if p == 0 or p == 1:
        return 0 if count == n * p else math.inf
    q = count / n
    return ((count * math.log(q / p) if count else 0)
            + ((n - count) * math.log((1 - q) / (1 - p)) if count < n else 0))


def errors(ref, bins, n, limit):
    if len(bins) != len(ref["cdf"]) + 1 or sum(bins) != n or min(bins) < 0:
        raise ValueError(f"invalid worker output for {ref['law']}: {bins}")
    previous = 0
    for i, (observed, p) in enumerate(zip(itertools.accumulate(bins), ref["cdf"] + [1.])):
        for label, count, expected in (("CDF", observed, p), ("bin", bins[i], p - previous)):
            if discrepancy(count, n, expected) > limit:
                x = ref["cuts"][i] if i < len(ref["cuts"]) else math.inf
                yield f"{label} ending at {x}: observed {count}, expected {n * expected:.2f}"
        previous = p


def check(binary, draws, seed):
    refs = answers()
    # Union bound over all CDF cuts and individual bins, including both tails.
    tests = len(ALGORITHMS) * sum(2 * len(ref["cuts"]) + 1 for ref in refs)
    limit = math.log(2 * tests / 1e-6)
    requests = [dict(law=r["law"], cuts=r["cuts"], draws=draws, seed=seed) for r in refs]
    result = subprocess.run([binary], input="".join(json.dumps(r) + "\n" for r in requests),
                            text=True, stdout=subprocess.PIPE, check=True)
    failures = clipped_tails = skipped_cells = 0
    outputs = zip(itertools.product(refs, ALGORITHMS), result.stdout.splitlines(), strict=True)
    for (ref, algorithm), line in outputs:
        bins = list(map(int, line.split()))
        problems = list(errors(ref, bins, draws, limit))
        if problems:
            failures += 1
            print(f"FAIL {algorithm} seed={seed} {ref['law']}: " + " | ".join(problems[:3]))
            continue
        # Clamp the upper 1% into the adjacent bin. This preserves support and
        # the draw count, and should be detectable even in a short run.
        i = min(range(len(ref["cdf"])), key=lambda j: abs(ref["cdf"][j] - .99))
        if abs(ref["cdf"][i] - .99) < 1e-8:
            clipped = bins[:i] + [sum(bins[i:])] + [0] * (len(bins) - i - 1)
            if not list(errors(ref, clipped, draws, limit)):
                raise AssertionError(f"missed clipped tail for {algorithm} {ref['law']}")
            clipped_tails += 1
        # Recreate the missing penultimate float caused by computing 1/(1+e).
        if ref["law"] == {"Beta": {"alpha": 2., "beta": .05}}:
            skipped = bins[:-2] + [0, sum(bins[-2:])]
            if not list(errors(ref, skipped, draws, limit)):
                raise AssertionError(f"missed skipped float for {algorithm}")
            skipped_cells += 1
    print(f"{len(refs)} laws x {len(ALGORITHMS)} algorithms x {draws:,} draws, "
          f"{tests:,} comparisons, {clipped_tails} clipped tails and "
          f"{skipped_cells} skipped cells detected, {failures} failures")
    if failures or not clipped_tails or skipped_cells != len(ALGORITHMS):
        raise SystemExit(1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--draws", type=int, default=100_000, help="per case and algorithm")
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--binary", type=Path, help="reuse an existing optimized worker")
    args = parser.parse_args()
    if args.draws < 10_000 or not 0 <= args.seed < 2**64:
        parser.error("provide at least 10000 draws and a U64 seed")
    WORK.mkdir(parents=True, exist_ok=True)
    binary = args.binary
    if binary is None:
        binary = WORK / ("worker.exe" if os.name == "nt" else "worker")
        subprocess.run(["roc", "build", "--opt=speed", "verification/sampling/main.roc",
                        f"--output={binary}"], cwd=ROOT, check=True)
    check(binary.resolve(), args.draws, args.seed)


if __name__ == "__main__":
    main()
