"""Refresh the checked-in, local-only numerical oracle. Normal runs use Roc alone."""
import argparse
import json
from pathlib import Path
import tempfile


def rows(name, fields, values):
    for row in values:
        yield json.dumps({name: dict(zip(fields, row, strict=True))}, allow_nan=False)


def generate():
    import mpmath as mp
    from scipy import special, stats

    mp.mp.dps = 80

    # Convert binary64 inputs exactly before doing conditional probability math.
    u_min = 2.0**-53
    probes = [u_min, 1e-12, 1e-5, 0.1, 0.5, 0.99995, 0.99999, 0.999999, 1 - u_min]
    def phi(x):
        return mp.erfc(-mp.mpf(x) / mp.sqrt(2)) / 2

    def normal(lo, hi, u):
        p = phi(lo) + mp.mpf(u) * (phi(hi) - phi(lo))
        return mp.sqrt(2) * mp.erfinv(2 * p - 1)

    yield from rows("Normal", ("u", "upper", "lower", "mixed", "log_upper"), (
        (u, float(normal(7, mp.inf, u)), float(normal(-mp.inf, -7, u)), float(normal(-1, 10, u)),
         float(mp.exp(normal(7, mp.inf, u)))) for u in probes
    ))
    yield from rows("Truncated", ("u", "triangle", "exponential"), (
        (u, float(1 - (1 - mp.mpf(0.999998)) * mp.sqrt(1 - mp.mpf(u))),
         float(27 - mp.log1p(-mp.mpf(u)))) for u in probes
    ))

    # Beta parameters for PERT on [0, 1]. Include skewed and symmetric cases.
    yield from rows("Pert", ("mode", "lambda", "u", "x"), (
        (mode, lam, u, float(special.betaincinv(1 + mode * lam, 1 + (1 - mode) * lam, u)))
        for mode, lam in [(0.0, 4.0), (1.0, 4.0), (1.0, 100.0), (0.5, 6.0), (0.25, 8.0)]
        for u in probes
    ))
    yield from rows("Pert", ("mode", "lambda", "u", "x"), (
        (0.0, 1e18, u, float(-mp.expm1(mp.log1p(-mp.mpf(u)) / (10**18 + 1))))
        for u in (0.5, 0.51)
    ))

    def symmetric_beta(a, x):
        # Near the mean integrate the density directly. Huge, close shape
        # parameters are difficult even for continued-fraction references.
        a = mp.mpf(a)
        scale = mp.exp(mp.loggamma(2*a) - 2*mp.loggamma(a) - (a-1)*mp.log(4))
        mass = mp.quad(lambda t: mp.power(1-4*t*t, a-1), [0, mp.mpf(x) - mp.mpf("0.5")])
        return float(mp.mpf("0.5") + scale * mass)

    beta = [(a, a, x, symmetric_beta(a, x)) for a in (1e8, 1e11, 1e12)
            for x in (0.4999999, 0.5, 0.5000001)]
    beta.extend((a, b, x, float(mp.betainc(a, b, 0, x, regularized=True)))
                for a, b in [(0.125, 0.25), (6.0, 3.5), (100.0, 250.0)]
                for x in (1e-5, 0.25, 0.5, 0.99999))
    # Cross both the large-shape switch and the skewed-tail fraction switch.
    beta.extend((a, b, x, float(special.betainc(a, b, x)))
                for a, b, x in [
                    (99999.0, 120000.0, 0.454), (100000.0, 120000.0, 0.454),
                    (100001.0, 120000.0, 0.454), (2.5, 1e6, 2e-6),
                    (2.5, 1e6, 5e-6), (1e6, 2.5, 0.999995),
                ])
    beta.extend((a, b, x, float(mp.betainc(a, b, 0, x, regularized=True)))
                for a, b, x in [(10000., 1e-12, .99999), (64., 2.0**-52, 1 - 1/512)])
    yield from rows("IncBeta", ("a", "b", "x", "p"), beta)

    # NB2 with mean 8 and dispersion 0.25 has n=4, p=1/3.
    for name, dist, points in [
        ("Poisson", stats.poisson(1000), [800, 900, 999, 1000, 1100]),
        ("Binomial", stats.binom(200, 0.125), [0, 5, 24, 25, 50]),
        ("NegBin", stats.nbinom(4, 1/3), [0, 1, 5, 15, 40]),
    ]:
        yield from rows(name, ("n", "p"), ((n, float(dist.cdf(n))) for n in points))

    # Verify both sides of the strict crossing in high precision before
    # retaining a discrete counterexample. A rounded CDF can already be 1.
    u = 1 - u_min
    tail = 1 - mp.mpf(u)
    def poisson_sf(k):
        return mp.gammainc(k + 1, 0, 1000, regularized=True)

    assert poisson_sf(1270) < tail <= poisson_sf(1269)
    yield from rows("PoissonQ", ("lambda", "u", "n"), [(1000., u, 1270)])
    n = int(mp.floor(mp.log(tail) / mp.log(mp.mpf(1000) / 1001)))
    yield from rows("NegBinQ", ("mean", "dispersion", "u", "n"), [(1000., 1., u, n)])
    p, u = 0.7728818515119767, 7.503606394381629e-16

    def binomial_cdf(k):
        return mp.betainc(2150-k, k+1, 0, 1-mp.mpf(p), regularized=True)

    assert binomial_cdf(1500) <= u < binomial_cdf(1501)
    yield from rows("BinomialQ", ("trials", "probability", "u", "n"), [(2150, p, u, 1501)])

    # Invert the test direction at adjacent representable x values. Use
    # high precision for both integrals, including the normalization.
    for lo, mode, hi, lam, cut, xs in [
        (-30.576383817449646, -25.692467589479858, -6.156802677600709, 1., -14.703656076547835,
         [-12.610534876685554, -12.610534876685552]),
        (-28.56883185891544, -24.840008329503675, -9.924714211856617, 1 + 156 / 255 * 5,
         -16.450155388327204, [-15.687012300473677, -15.687012300473675]),
    ]:
        span = mp.mpf(hi) - lo
        a = 1 + lam * (mp.mpf(mode) - lo) / span
        b = 1 + lam * (mp.mpf(hi) - mode) / span
        retained = mp.betainc(b, a, 0, (mp.mpf(hi) - cut) / span)
        for x in xs:
            p = float(1 - mp.betainc(b, a, 0, (mp.mpf(hi) - x) / span) / retained)
            yield from rows("PertTail", ("lo", "mode", "hi", "lambda", "cut", "u", "x", "p"),
                            [(lo, mode, hi, lam, cut, p, x, p)])

    from controls import contract, VALIDATION
    for api in VALIDATION:
        for value in (float("nan"), float("inf"), -1., -0., 1.):
            yield json.dumps(contract(api, value), allow_nan=False)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--refresh", action="store_true", help="recompute and replace answers.jsonl")
    output = Path(__file__).with_name("answers.jsonl")
    if not parser.parse_args().refresh:
        if not output.is_file():
            raise SystemExit("Missing answers.jsonl. Restore it from git or use --refresh.")
        print(f"Reusing {output}. Run roc test verification/reference/main.roc")
    else:
        data = "\n".join(generate()) + "\n"
        with tempfile.NamedTemporaryFile(dir=output.parent, delete=False) as tmp:
            tmp.write(data.encode("utf-8"))
        Path(tmp.name).replace(output)
