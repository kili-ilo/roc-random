"""Run the proof and model suite plus a bounded campaign for every fuzz target."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / ".roc-random-tmp" / "oracles"


def positive(value):
    if int(value) <= 0:
        raise argparse.ArgumentTypeError("expected a positive integer")
    return int(value)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, help="reuse an existing --fuzz --debug build")
    parser.add_argument("--seconds", type=positive, help="local extended exploration, per target")
    parser.add_argument("--target", help="run only this fuzz target")
    parser.add_argument("--seed", type=positive, default=161)
    args = parser.parse_args()

    WORK.mkdir(parents=True, exist_ok=True)
    binary = args.binary.resolve() if args.binary else WORK / ("suite.exe" if os.name == "nt" else "suite")
    if not args.binary:
        subprocess.run([os.environ.get("ROC", "roc"), "build", "--fuzz", "--debug",
                        "verification/oracles/main.roc", f"--output={binary}"], cwd=ROOT, check=True)

    # In the pinned roc-star runner, only fuzz targets (including model
    # walks) have no tab-separated discipline after their name.
    listing = subprocess.check_output([binary, "--list-targets"], text=True, cwd=WORK)
    targets = [line for line in listing.splitlines() if line and "\t" not in line]
    if not targets or (args.target and args.target not in targets):
        parser.error(f"expected a fuzz target from {targets}")
    run = Path(tempfile.mkdtemp(dir=WORK, prefix="run-"))
    print(f"Reports: {run}", flush=True)
    failed = []
    if not args.target:
        status = subprocess.run([binary, "suite", "--only=solve,model", "--certify",
                                 "--timeout=600", "--db=proofs.sqlite", "--agent"], cwd=run)
        if status.returncode:
            failed.append("proofs/models")

    budget = [f"--time={args.seconds}"] if args.seconds else ["--runs=2000", "--time=10"]
    for name in [args.target] if args.target else targets:
        # Do not mix input encodings from unrelated properties. Only longer
        # local campaigns accumulate corpus entries across runs.
        corpus = (WORK if args.seconds else run) / "corpus" / name
        corpus.mkdir(parents=True, exist_ok=True)
        before = len(list(corpus.iterdir()))
        options = []
        if name in ("float-half-open-bounds", "distribution-cdf-quantile-inversion",
                    "bounded-integers", "philox-block-differential",
                    "math-normal-special-differential", "count-table-log-pmf-oracle"):
            # The bounded integer record needs 68 bytes and Philox needs 49.
            # Seed every field before mutation. Short inputs silently leave
            # trailing fields at their defaults. Named examples replay separately.
            width = 80 if name in ("bounded-integers", "philox-block-differential") else 40
            options.append(f"--max-input-size={max(64, width)}")
            for byte in (0, 99, 255):
                (corpus / f"raw-{byte}").write_bytes(bytes([byte]) * width)
            (corpus / "raw-distinct").write_bytes(bytes(range(width)))
        status = subprocess.run([binary, f"--target={name}", "run", corpus, *budget, *options,
                                 f"--seed={args.seed}", f"--report-dir={name}"], cwd=run)
        if status.returncode:
            failed.append(name)
            continue
        report = json.loads((run / name / "report.json").read_text(encoding="utf-8"))
        stats = report["exploration"]
        tried, accepted = stats["attempted"], stats["accepted"]
        print(f"{name}: accepted {accepted}/{tried}, corpus {before} -> {len(list(corpus.iterdir()))}",
              flush=True)
        # A campaign that exercised almost no inputs is not a passing check.
        if (stats["status"] != "passed" or not accepted or accepted * 2 < tried
                or report["goals"]["unreached"]):
            failed.append(name)
    if failed:
        raise SystemExit(f"Failed: {', '.join(failed)}. See {run}")


if __name__ == "__main__":
    main()
