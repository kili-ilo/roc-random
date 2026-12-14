"""Local parallel differential testing. Cached replay needs only Python and the Roc worker."""
import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import gzip
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

import controls
from generate import custom_quantiles, nb2_crossing, rows

ROOT = Path(__file__).resolve().parents[2]
WORK = ROOT / ".roc-random-tmp" / "reference"
# Increment when the sampling scheme or reference math changes. Package and
# compiler edits must reuse the same independent answers.
CACHE = WORK / "v1"
SHARD = 16384
FAMILIES = ("normal", "truncated", "pert", "endpoint", "beta", "skew", "poisson", "binomial", "nb2",
            "contracts", "pcg", "validation", "pert_tail", "pcg_stream", "custom")
# A single large table can contain nearly a million entries. Keep these in
# separately selectable small batches, outside the default million-row runs.
LARGE = "nb2_limit"


def beta_cdf(a, b, x):
    import numpy as np
    from scipy import special as sp

    p = sp.betainc(a, b, x)
    # SciPy sometimes returns 0 even when the result rounds to a nonzero
    # subnormal. Bound the integral by replacing (1-t)^(b-1) on [0,x]
    # with its maximum. Values below exp(-746) round to zero in binary64.
    tiny = np.flatnonzero(p < 1e-300)
    aa, bb, xx = a[tiny], b[tiny], x[tiny]
    upper = (aa * np.log(xx) - np.log(aa) - sp.betaln(aa, bb)
             + np.maximum(0, (bb - 1) * np.log1p(-xx)))
    uncertain = tiny[upper >= -746]
    if uncertain.size:
        import mpmath
        mp = mpmath.mp.clone()  # independent precision for each worker thread
        mp.dps = 80
        for i in uncertain:
            p[i] = float(mp.betainc(float(a[i]), float(b[i]), 0, float(x[i]), regularized=True))
    return p


def count_quantiles(family, rng, u):
    """First integer k with CDF(k) > u. Compare SF(k) < 1-u in the upper tail."""
    import numpy as np
    from scipy import special as sp

    size = len(u)
    if family == "poisson":
        lam = 10 ** rng.uniform(-1, 3.5, size)
        tag, fields, params = "PoissonQ", ("lambda",), (lam,)

        def above(k):
            return np.where(u < .5, sp.gammaincc(k + 1, lam) > u,
                            sp.gammainc(k + 1, lam) < 1 - u)
    elif family == "binomial":
        trials = rng.integers(2, 4097, size)
        p = rng.uniform(.001, .999, size)
        tag, fields, params = "BinomialQ", ("trials", "probability"), (trials, p)

        def above(k):
            # The beta identity only applies below the top of the support.
            b = np.maximum(1, trials - k)
            return (k >= trials) | np.where(u < .5, sp.betaincc(k + 1, b, p) > u,
                                            sp.betainc(k + 1, b, p) < 1 - u)
    elif family == LARGE:
        mean = 10 ** rng.uniform(5, 9, size)
        dispersion = 10 ** rng.uniform(-14, -9, size)
        dispersion[::4] = 5e-10
        dispersion[1::4] = np.nextafter(1e-9, 0.)
        dispersion[2::4] = 1e-9
        r = 1 / dispersion
        # Form the smaller probability directly. 1 - 1/(1 + mean*d)
        # can lose several significant digits when d is small.
        z = mean * dispersion / (1 + mean * dispersion)
        tag, fields, params = "NegBinQ", ("mean", "dispersion"), (mean, dispersion)

        def above(k):
            return np.where(u < .5, sp.betaincc(k + 1, r, z) > u,
                            sp.betainc(k + 1, r, z) < 1 - u)
    else:
        mean = 10 ** rng.uniform(-1, 2, size)
        dispersion = 10 ** rng.uniform(-2, .3, size)
        r, p = 1 / dispersion, 1 / (1 + mean * dispersion)
        tag, fields, params = "NegBinQ", ("mean", "dispersion"), (mean, dispersion)

        def above(k):
            return np.where(u < .5, sp.betainc(r, k + 1, p) > u,
                            sp.betaincc(r, k + 1, p) < 1 - u)

    lo = np.full(size, -1, dtype=np.int64)
    hi = np.full(size, 2**31 if family == LARGE else 65536, dtype=np.int64)
    if not above(hi).all():
        raise ValueError("reference search needs a larger upper bound")
    while (hi - lo > 1).any():
        k = (lo + hi) // 2
        # Finished lanes may have lo == -1, which is outside the beta identity.
        high = above(np.maximum(k, 0))
        active = hi - lo > 1
        hi = np.where(active & high, k, hi)
        lo = np.where(active & ~high, k, lo)
    if family == LARGE:
        # SciPy can err by a few parts in 10^7 at billion-scale shapes.
        # Check both neighbors before accepting a discrete crossing.
        target = np.minimum(u, 1-u)
        near = np.zeros(size, dtype=bool)
        for k in (lo, hi):
            tail = np.where(u < .5, sp.betaincc(k + 1, r, z), sp.betainc(k + 1, r, z))
            if not np.isfinite(tail).all():
                raise ValueError("nonfinite NB2 tail")
            near |= np.abs(tail - target) < 2e-6 * target
        for i in np.flatnonzero(near):
            hi[i] = nb2_crossing(float(mean[i]), float(dispersion[i]), float(u[i]), int(hi[i]))
    return tag, fields + ("u", "n"), (*params, u, hi)


def generate_shard(family, seed, index, size):
    if family in ("contracts", "pcg", "validation", "pcg_stream"):
        return controls.encode(controls.generated(family, seed, index, size))
    if family == "custom":
        return controls.encode(custom_quantiles(seed, index, size))

    import numpy as np
    from scipy import special as sp

    family_id = 100 if family == LARGE else FAMILIES.index(family)
    rng = np.random.default_rng([seed, family_id, index])
    # Mix ordinary probabilities and both tails, including the last open draw.
    u = rng.uniform(2.0**-53, 1, size)
    tails = 10 ** rng.uniform(-15.9, -2, size)
    u[1::3] = tails[1::3]
    u[2::3] = 1 - tails[2::3]
    if family == "normal":
        upper = -sp.ndtri(sp.ndtr(-7.) * (1 - u))
        lower = sp.ndtri(sp.ndtr(-7.) * u)
        mixed = -sp.ndtri(sp.ndtr(-10.) + (1 - u) * (sp.ndtr(1.) - sp.ndtr(-10.)))
        tag, fields = "Normal", ("u", "upper", "lower", "mixed", "log_upper")
        columns = (u, upper, lower, mixed, np.exp(upper))
    elif family == "truncated":
        tag, fields = "Truncated", ("u", "triangle", "exponential")
        columns = (u, 1 - (1 - .999998) * np.sqrt(1 - u), 27 - np.log1p(-u))
    elif family == "pert_tail":
        # Evaluate the reflected beta tail directly. Evaluate the CDF at
        # the rounded x sent to Roc, which can differ from the input u.
        lo = rng.uniform(-50, 25, size)
        hi = lo + rng.uniform(1, 30, size)
        mode = lo + rng.uniform(.05, .95, size) * (hi - lo)
        cut = lo + rng.uniform(.5, .85, size) * (hi - lo)
        lam = rng.uniform(1, 7, size)
        a = 1 + lam * ((mode - lo) / (hi - lo))
        b = 1 + lam * ((hi - mode) / (hi - lo))
        retained = sp.betainc(b, a, (hi - cut) / (hi - lo))
        x = np.clip(hi - (hi - lo) * sp.betaincinv(b, a, (1 - u) * retained), cut, hi)
        p = 1 - sp.betainc(b, a, (hi - x) / (hi - lo)) / retained
        tag, fields = "PertTail", ("lo", "mode", "hi", "lambda", "cut", "u", "x", "p")
        columns = (lo, mode, hi, lam, cut, u, x, p)
    elif family in ("pert", "endpoint"):
        tag, fields = "Pert", ("mode", "lambda", "u", "x")
        if family == "endpoint":
            mode = rng.integers(0, 2, size).astype(float)
            lam = 10 ** rng.uniform(0, 18, size)
            x = np.where(mode == 0, -np.expm1(np.log1p(-u) / (1 + lam)),
                         np.exp(np.log(u) / (1 + lam)))
        else:
            mode = rng.random(size)
            lam = 10 ** rng.uniform(-1, 3, size)
            x = sp.betaincinv(1 + mode * lam, 1 + (1 - mode) * lam, u)
        columns = (mode, lam, u, x)
    elif family in ("beta", "skew"):
        tag, fields = "IncBeta", ("a", "b", "x", "p")
        if family == "skew":
            a = 10 ** rng.uniform(0, 4, size)
            b = 10 ** rng.uniform(-16, -4, size)
            x = 1 - 10 ** rng.uniform(-12, -2, size)
        else:
            a, b = 10 ** rng.uniform(-2, 4, (2, size))
            mu = a / (a + b)
            width = np.sqrt(mu * (1 - mu) / (a + b + 1))
            near = mu + rng.uniform(-3, 3, size) * width
            x = np.where((near > 0) & (near < 1), near, u)
        columns = (a, b, x, beta_cdf(a, b, x))
    else:
        tag, fields, columns = count_quantiles(family, rng, u)
    # Convert NumPy scalars (especially U64 counts) to ordinary JSON numbers.
    values = zip(*(col.tolist() for col in columns), strict=True)
    return ("\n".join(rows(tag, fields, values)) + "\n").encode()


def load_shard(key, family, seed, index, size):
    path = CACHE / (key + ".jsonl.gz")
    if path.exists():
        return gzip.decompress(path.read_bytes()), True
    data = generate_shard(family, seed, index, size)
    with tempfile.NamedTemporaryFile(dir=CACHE, delete=False) as tmp:
        tmp.write(gzip.compress(data, compresslevel=1, mtime=0))
    Path(tmp.name).replace(path)
    return data, False


def run_shard(binary, directory, seed, timeout, task):
    family, index, size = task
    # Keep earlier SciPy-only beta shards intact.
    version = "-mp" if family in ("beta", "skew", LARGE) else ""
    key = f"{family}{version}-{seed}-{index}-{size}"
    data, cached = load_shard(key, family, seed, index, size)
    source = data.splitlines()
    try:
        if len(source) != size:
            raise ValueError("wrong number of cached rows")
        failures = controls.execute(binary, data, size, timeout)
    except (ValueError, subprocess.TimeoutExpired, OSError) as exc:
        path = directory / (key + ".error.jsonl")
        path.write_bytes(data)
        raise RuntimeError(f"worker failed on {path}: {exc}") from exc

    if failures:
        (directory / (key + ".jsonl")).write_bytes(
            b"".join(source[n - 1] + b"\n" for n, _ in failures))
        (directory / (key + ".txt")).write_text(
            "".join(f"{n} {detail}\n" for n, detail in failures), encoding="utf-8")
    return family, size, len(failures), cached


def positive(s):
    if int(s) < 1:
        raise argparse.ArgumentTypeError("must be positive")
    return int(s)


def build(root, directory, no_cache=False):
    binary = directory / ("check.exe" if os.name == "nt" else "check")
    cmd = [os.environ.get("ROC", "roc"), "build", "--opt=speed",
           "verification/reference/main.roc", f"--output={binary}"]
    if no_cache:
        cmd.append("--no-cache")
    subprocess.run(cmd, cwd=root, check=True, timeout=120)
    return binary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cases", type=positive, default=10000, help="total across selected families")
    parser.add_argument("--jobs", type=positive, default=min(8, os.cpu_count() or 1))
    parser.add_argument("--seed", type=positive, default=161)
    parser.add_argument("--family", choices=(*FAMILIES, LARGE), action="append",
                        help="repeat to select several. nb2_limit is opt-in due to table size")
    parser.add_argument("--binary", type=Path, help="reuse a previously built worker")
    parser.add_argument("--timeout", type=positive, default=120, help="seconds per worker batch")
    parser.add_argument("--mutate", action="store_true", help="also build and verify isolated package mutations")
    args = parser.parse_args()
    if args.mutate and args.binary:
        parser.error("--mutate requires rebuilding the worker from this checkout")
    families = list(dict.fromkeys(args.family or FAMILIES))
    CACHE.mkdir(parents=True, exist_ok=True)
    directory = Path(tempfile.mkdtemp(prefix="run-", dir=WORK))
    binary = args.binary.resolve() if args.binary else build(ROOT, directory)
    controls.preflight(binary, args.timeout)
    if args.mutate:
        controls.mutations(ROOT, directory, binary, build, args.timeout)

    tasks = []
    count, extra = divmod(args.cases, len(families))
    for i, family in enumerate(families):
        n = count + (i < extra)
        batch = 64 if family == LARGE else SHARD
        tasks.extend((family, j // batch, min(batch, n - j)) for j in range(0, n, batch))
    print(f"Seed {args.seed}, {len(tasks)} shards, up to {args.jobs} workers. Reports in {directory}", flush=True)
    checked, failed = Counter(), Counter()
    reused = 0
    start = time.perf_counter()
    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        def run(task):
            return run_shard(binary, directory, args.seed, args.timeout, task)
        for i, (family, size, mismatches, cached) in enumerate(pool.map(run, tasks), 1):
            checked[family] += size
            failed[family] += mismatches
            reused += size if cached else 0
            if i % 20 == 0:
                print(f"Completed {i}/{len(tasks)} shards", flush=True)
    elapsed = time.perf_counter() - start
    for family in checked:
        print(f"{family:10} {failed[family]:>8,} mismatches / {checked[family]:>10,} cases")
    print(f"{checked.total():,} cases ({reused:,} cached), {failed.total():,} mismatches "
          f"in {elapsed:.2f}s ({checked.total()/elapsed:,.0f} cases/s)")
    (directory / "summary.json").write_text(json.dumps(dict(
        seed=args.seed, checked=checked, failed=failed, cached=reused, seconds=elapsed
    ), indent=2) + "\n", encoding="utf-8")
    return int(bool(failed.total()))


if __name__ == "__main__":
    raise SystemExit(main())
