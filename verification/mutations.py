"""Verify that the package and oracle tests detect regressions in scratch copies."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
ROC = os.environ.get("ROC", "roc")

# Use exact, unique edits so a refactor cannot silently disable a check.
MUTATIONS = [
    ("Random", "if (mixed == seed)", "if (mixed == seed and stream == 0)"),
    ("Random", "group = stream.shr_zf_wrap(31)", "group = stream.shr_zf_wrap(32)"),
    ("Random", "phase.bitwise_xor(offset.times_wrap(0x9e37_79b9))", "phase"),
    ("Random", "Core.choice_weighted_with(first, rest, half_open_f64, below_u64)",
     "Core.choice_weighted_with(first, rest, half_open_f64, |n| if (n == 1) Random.static(0) else below_u64(n))"),
    ("Core", "rescale = !$total_weight.is_finite()", "rescale = False"),
    ("Core", "Err(NegativeWeight(index))", "Err(NegativeWeight(0))"),
    ("Core", "Err(NaNWeight(index))", "Err(NegativeWeight(index))"),
    ("Core", "if u < val {", "if u <= val {"),
    ("Distributions", "Math.norm_inv_cdf(q) ?? 0.0", "Math.norm_inv_cdf(max_f64(q, u_min)) ?? 0.0"),
]

# Restore specific numerical failure mechanisms. These run the small Roc
# properties only. No SciPy data, external references or campaigns are needed.
ORACLE_MUTATIONS = [
    ("Distributions", "1.0 - e / (1.0 + e)", "1.0 / (1.0 + e)"),
    ("Distributions", "if (dispersion == 0.0) Poisson(mean)", "if (dispersion < 1e-9) Poisson(mean)"),
    ("Distributions", "var $right = ups_len", "var $right = 0.U64"),
    ("Distributions", "count_tail_eps = 1e-26", "count_tail_eps = 1e-20"),
    ("Distributions", "0.0 - Math.expm1((Math.ln(q) ?? -(F64.infinity)) / beta_param)",
     "1.0 - Math.exp((Math.ln(q) ?? -(F64.infinity)) / beta_param)"),
    ("Math", "0.0 - Math.expm1(beta_small_log(1.0 - x, b, a))",
     "1.0 - Math.exp(beta_small_log(1.0 - x, b, a))"),
]


def run(package):
    return subprocess.run([ROC, "test", "main.roc", "--no-cache"], cwd=package,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          encoding="utf-8", errors="replace", timeout=60)


def check(package, suite, mutations):
    baseline = run(suite)
    if baseline.returncode:
        raise SystemExit(f"Baseline must pass first.\n{baseline.stdout}")
    for module, old, new in mutations:
        source = package / f"{module}.roc"
        text = source.read_text(encoding="utf-8")
        if text.count(old) != 1:
            raise SystemExit(f"Update stale mutation in {module}: {old}")
        try:
            source.write_text(text.replace(old, new), encoding="utf-8")
            result = run(suite)
        finally:
            source.write_text(text, encoding="utf-8")
        # A compilation error, timeout or broken runner is not a detection.
        if (not result.returncode or not re.search(r"\b[1-9]\d* failed\b", result.stdout)
                or not re.search(r"\b0 compiler errors\b", result.stdout)):
            raise SystemExit(f"Mutation not detected cleanly in {module}: {new}\n{result.stdout}")
        print(f"Detected {module}: {new}", flush=True)


def main():
    tmp = ROOT / ".roc-random-tmp"
    tmp.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=tmp, prefix="mutations-") as work:
        package = shutil.copytree(ROOT / "package", Path(work) / "package")
        oracles = Path(work) / "verification" / "oracles"
        shutil.copytree(ROOT / "verification" / "oracles", oracles)
        check(package, package, MUTATIONS)
        check(package, oracles, ORACLE_MUTATIONS)


if __name__ == "__main__":
    main()
