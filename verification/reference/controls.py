"""Deterministic API contracts, PCG model and local detection controls."""
import json
import math
from pathlib import Path
import random
import shutil
import subprocess
import tempfile

APIS = ("bernoulli", "geometric", "exponential", "normal", "normal_above", "gamma", "beta",
        "poisson", "poisson_above_zero", "binomial", "neg_bin", "ln", "log1p", "norm_inv_cdf")
VALIDATION = ("f32", "f64", "choice_weighted", "choice_weighted_try", "weighted")
BOUNDARIES = (math.nan, math.inf, -math.inf, -1., -.0, 0., 1., math.nextafter(1., 0.),
              math.nextafter(1., 2.), -1e-30, 1e-30, 7., 8.)


def expected(api, x):
    """Public parameter domains, including distinct error tags at valid empty supports."""
    if api in ("f32", "f64"):
        if not math.isfinite(x):
            return "NonFiniteBounds"
        return "Ok" if x > 0 else "EmptyRange"
    if api in ("choice_weighted", "choice_weighted_try"):
        index = 0 if api == "choice_weighted" else 1
        if math.isnan(x):
            return f"NaNWeight({index})"
        return f"NegativeWeight({index})" if x < 0 else "Ok"
    if api == "weighted":
        return "Ok" if math.isfinite(x) and x > 0 else "InvalidWeights"
    if api == "bernoulli":
        return "Ok" if 0 <= x <= 1 else "InvalidProbability"
    if api == "geometric":
        return "Ok" if 0 < x <= 1 else "InvalidProbability"
    if api in ("exponential", "normal", "gamma", "beta"):
        if math.isfinite(x) and x > 0:
            return "Ok"
        return "InvalidRate" if api == "exponential" else "InvalidParams"
    if api == "normal_above":
        if math.isnan(x) or x == math.inf:
            return "InvalidParams"
        return "Ok" if math.erfc(x / math.sqrt(2)) / 2 >= 1e-12 else "TruncationMassTooSmall"
    if api in ("poisson", "poisson_above_zero"):
        if not math.isfinite(x) or x < 0:
            return "InvalidParams"
        if x >= 2**64:
            return "SupportTooWide"
        return "EmptySupport" if x == 0 and api == "poisson_above_zero" else "Ok"
    if api == "binomial":
        return "Ok" if 0 <= x <= 1 else "InvalidParams"
    if api == "neg_bin":
        return "Ok" if math.isfinite(x) and x >= 0 else "InvalidParams"
    if api == "ln":
        return "Ok" if x > 0 else "DomainError"
    if api == "log1p":
        return "Ok" if x > -1 else "DomainError"
    if api == "norm_inv_cdf":
        return "Ok" if 0 < x < 1 else "DomainError"
    raise ValueError(api)


def contract(api, x):
    return {"Contract": {"api": api, "input": str(x), "expected": expected(api, x)}}


def pcg_words(seed, inc):
    """Model PCG RXS-M-XS with unbounded integer arithmetic and explicit masks."""
    mask, mul = 2**32 - 1, 747796405
    state = ((seed + inc) * mul + inc) & mask
    while True:
        mixed = ((state ^ (state >> (4 + (state >> 28)))) * 277803737) & mask
        yield mixed ^ (mixed >> 22)
        state = (state * mul + inc) & mask


def pcg_stream(seed, stream, skip):
    group, slot = divmod(stream, 2**31)
    mixed = ((group ^ (group >> 30)) * 0xbf58476d1ce4e5b9) % 2**64
    mixed = ((mixed ^ (mixed >> 27)) * 0x94d049bb133111eb) % 2**64
    mixed ^= mixed >> 31
    offset = (slot ^ mixed) % 2**31
    phase = group if group < 2**32 else mixed >> 32
    words = pcg_words(seed ^ phase ^ (offset * 0x9e3779b9), (2891336453 + 2 * offset) % 2**32)
    for _ in range(skip):
        next(words)
    value = (next(words) << 32) | next(words)
    return {"PcgStream": dict(seed=seed, stream=stream, skip=skip, value=value)}


def pcg(seed, bits, hi):
    words = pcg_words(seed, 2891336453)
    steps = 0
    width = hi + 1
    while True:
        word = 0
        for _ in range(bits // 32):
            word = (word << 32) | next(words)
            steps += 1
        if word >= (1 << bits) % width:
            return {"PcgBound": dict(seed=seed, bits=bits, hi=hi, value=word % width, steps=steps)}


def generated(family, seed, index, size):
    rng = random.Random(f"{family}-{seed}-{index}")
    for i in range(size):
        if family in ("contracts", "validation"):
            apis = APIS if family == "contracts" else VALIDATION
            api = apis[i % len(apis)]
            j = i // len(apis)
            if index == 0 and j < len(BOUNDARIES):
                x = BOUNDARIES[j]
            elif api == "normal_above":
                x = rng.uniform(6, 9)
            else:
                x = rng.choice((-1., 0., 1.)) + rng.choice((-1., 1.)) * 10 ** rng.uniform(-14, 1)
            yield contract(api, x)
        elif family == "pcg_stream":
            # Alternate the primary worker domain, high groups and single-bit IDs.
            stream = (rng.getrandbits(31), rng.getrandbits(63), rng.getrandbits(64),
                      1 << ((i // 4) % 64))[i % 4]
            yield pcg_stream(rng.getrandbits(64), stream, rng.randrange(32))
        else:
            bits = 32 if i % 2 == 0 else 64
            # Half the draws use widths that reject almost half the raw words.
            hi = 1 << (bits - 1) if i % 4 < 2 else rng.getrandbits(bits)
            yield pcg(rng.getrandbits(32), bits, hi)


def encode(cases):
    return b"".join(json.dumps(c, allow_nan=False).encode() + b"\n" for c in cases)


def execute(binary, data, size, timeout):
    proc = subprocess.run([binary, "--stdin"], input=data, capture_output=True, timeout=timeout)
    output = proc.stdout.decode().splitlines()
    failures = []
    last = 0
    for line in output[:-1]:
        label, number, detail = line.split(" ", 2)
        number = int(number)
        if label != "FAIL" or not last < number <= size:
            raise ValueError(f"bad failure record {line!r}")
        failures.append((number, detail))
        last = number
    if (not output or output[-1] != f"DONE {size} {len(failures)}"
            or proc.returncode != int(bool(failures))):
        raise ValueError(f"worker exited {proc.returncode}, footer {output[-1:]}, "
                         f"stderr {proc.stderr[:500]!r}")
    return failures


def preflight(binary, timeout):
    # Wrong value, wrong error tag, unexpected success and unexpected rejection.
    # A passing control after the bad rows checks continued processing.
    good = contract("exponential", 1.)
    repeated = pcg_stream(42, 0, 0)
    repeated["PcgStream"]["stream"] = 2**30
    knots = [dict(p=.25, value=1.), dict(p=.75, value=2.)]
    cases = [good, {"IncBeta": dict(a=2., b=2., x=.5, p=.25)},
             {"Contract": dict(api="poisson_above_zero", input="0", expected="InvalidParams")},
             {"Contract": dict(api="normal", input="1", expected="InvalidParams")},
             {"Contract": dict(api="geometric", input="0", expected="Ok")},
             repeated,
             {"Custom": dict(knots=knots, log_scale=True, exponential=False,
                             bounded=False, u=.5, x=1.5)},  # arithmetic instead of geometric mean
             {"NegBinQ": dict(mean=754501377.9823375, dispersion=5e-10,
                              u=.032209961478658504, n=754441766)},  # original SciPy crossing
             good,
             contract("poisson", float(2**64)), contract("poisson_above_zero", 0.),
             contract("normal_above", 8.), contract("ln", math.nan), contract("bernoulli", 0.),
             contract("geometric", 1.), contract("exponential", -math.inf)]
    bad = execute(binary, encode(cases), len(cases), timeout)
    if [(n, detail.split("(")[0]) for n, detail in bad] != [
            (2, "Mismatch"), (3, "WrongOutcome"), (4, "WrongOutcome"), (5, "WrongOutcome"),
            (6, "StreamMismatch"), (7, "Mismatch"), (8, "CountMismatch")]:
        raise RuntimeError(f"intentional failures not detected correctly: {bad}")
    for data, reason in [(b"", b"EmptyInput"), (encode([good]) + b"bad\n", b"InvalidRow(2,")]:
        p = subprocess.run([binary, "--stdin"], input=data, capture_output=True, timeout=timeout)
        if p.returncode != 1 or reason not in p.stderr or b"DONE " in p.stdout:
            raise RuntimeError(f"expected {reason!r} for invalid input, got {p!r}")
    print("Preflight detected seven intentional mismatches and rejected empty and malformed input.",
          flush=True)


def mutations(root, directory, binary, build, timeout):
    """Each scratch build must compile and fail exactly its designated control."""
    def rejection(bits):
        for seed in range(100):
            row = pcg(seed, bits, 1 << (bits - 1))
            if row["PcgBound"]["steps"] > bits // 32:
                return row
        raise ValueError("no PCG rejection control found")

    changes = [
        ("Distributions", "probability <= 0.0 or probability > 1.0",
         "probability < 0.0 or probability > 1.0", contract("geometric", 0.), "WrongOutcome"),
        ("Distributions", "if lambda == 0.0 {\n\t\t\tif min > 0 {\n\t\t\t\treturn Err(EmptySupport)",
         "if lambda == 0.0 {\n\t\t\tif min > 0 {\n\t\t\t\treturn Err(InvalidParams)",
         contract("poisson_above_zero", 0.), "WrongOutcome"),
        ("Math", "Math.exp(a * ln_pos(x))", "Math.exp(2.0 * a * ln_pos(x))",
         {"IncBeta": dict(a=2., b=1., x=.5, p=.25)}, "Mismatch"),
    ]
    for bits in (32, 64):
        prefix = f"Pcg.u{bits}($state)\n\t\tif x >= threshold"
        changes.append(("Pcg", prefix, prefix + " or x < threshold", rejection(bits), "BoundedMismatch"))

    data = encode(c[3] for c in changes)
    if execute(binary, data, len(changes), timeout):
        raise RuntimeError("Mutation controls must pass on the original worker")
    with tempfile.TemporaryDirectory(dir=directory) as tmp:
        scratch = Path(tmp)
        shutil.copytree(root / "package", scratch / "package")
        ref = scratch / "verification" / "reference"
        ref.mkdir(parents=True)
        for name in ("main.roc", "Answers.roc", "answers.jsonl"):
            shutil.copyfile(root / "verification" / "reference" / name, ref / name)
        for index, (module, old, new, case, expected_tag) in enumerate(changes, 1):
            source = scratch / "package" / (module + ".roc")
            text = source.read_text(encoding="utf-8")
            if text.count(old) != 1:
                raise RuntimeError(f"stale mutation in {module}: {old}")
            source.write_text(text.replace(old, new), encoding="utf-8")
            worker = build(scratch, scratch, no_cache=True)
            failures = execute(worker, data, len(changes), timeout)
            source.write_text(text, encoding="utf-8")
            if len(failures) != 1 or failures[0][0] != index or not failures[0][1].startswith(expected_tag + "("):
                raise RuntimeError(f"mutation of {module} did not fail as intended: {failures}")
            print(f"Detected {module} mutation for {case}", flush=True)
