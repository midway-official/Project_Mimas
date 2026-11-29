"""Measure per-input IPC for 20 pairs of palindromic and non-palindromic primes."""
import argparse
import csv
from math import isqrt
import os
from pathlib import Path
from statistics import mean
import subprocess
from tempfile import TemporaryDirectory

from assemble_mips import parse
from profile_pipeline import ROOT, compute_windows, read_trace


# For each of bases 2, 8, 10 and 16, take five quartile endpoints of the
# remaining palindromic primes >= 256. Pair each with the nearest unused
# prime >= 256 that is non-palindromic in all four bases (ties round down).
PAIRS = (
    (257, 263), (313, 311), (337, 331), (349, 347), (1301, 1303),
    (2393, 2389), (3373, 3371), (4079, 4073), (5113, 5107), (6761, 6763),
    (12421, 12413), (14891, 14887), (17377, 17383), (17971, 17977),
    (24029, 24023), (28807, 28813), (31727, 31729), (32183, 32189),
    (32423, 32429), (39293, 39301),
)


def reference_mask(value):
    assert 2 <= value <= 65535 and all(value % d for d in range(2, isqrt(value) + 1))
    digits = [format(value, fmt) for fmt in ("b", "o", "d", "x")]
    return sum(bit for bit, s in zip((8, 4, 2, 1), digits) if s == s[::-1])


def measure(value, mask, model, events, labels):
    run = subprocess.run([model, "--profile", str(value), f"+pipeline={events}"],
                         cwd=ROOT, check=True, stdout=subprocess.PIPE, text=True)
    output = run.stdout.splitlines()
    for state in ("cold", "warm"):
        assert f"{state} input={value} result=0x{mask:x}" in output, run.stdout
    assert "SoC cases passed: 2" in output, run.stdout
    windows = list(compute_windows(read_trace(events, {}), labels))
    assert len(windows) == 2, (model, value)
    return windows


def write_csv(path, records):
    with path.open("w", newline="") as out:
        writer = csv.DictWriter(out, fieldnames=list(records[0]))
        writer.writeheader()
        writer.writerows(records)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", nargs=2, action="append", metavar=("NAME", "EXECUTABLE"),
                        help="repeat to compare several SoC models on identical inputs")
    parser.add_argument("--out", type=Path, default=ROOT / "build/palprime40")
    args = parser.parse_args()
    models = args.model or [("static", ROOT / "build/soc_sim/Vsoc_sim_top")]
    if len({name for name, _ in models}) != len(models):
        parser.error("model names must be unique")
    os.environ.pop("LD_LIBRARY_PATH", None)
    _, labels = parse(ROOT / "firmware/palprime.s")
    records = []
    assert len(PAIRS) == 20 and len({n for pair in PAIRS for n in pair}) == 40
    with TemporaryDirectory(prefix="palprime40-") as tmp:
        for pair in PAIRS:
            for group, value in zip(("palprime", "nonpal_prime"), pair):
                mask = reference_mask(value)
                assert bool(mask) == (group == "palprime"), value
                reference_pcs = None
                for name, path in models:
                    windows = measure(value, mask, Path(path).resolve(), Path(tmp) / "trace", labels)
                    for state, rows in zip(("first", "warm"), windows):
                        pcs = [r["pc"] for r in rows]
                        if reference_pcs is None:
                            reference_pcs = pcs
                        assert pcs == reference_pcs, (value, name, state)
                        cycles = rows[-1]["retire"] - rows[0]["dispatch"] + 1
                        records.append(dict(input=value, group=group, mask=f"0x{mask:x}",
                                            model=name, cache=state, retired=len(rows),
                                            cycles=cycles, ipc=len(rows) / cycles))

    summaries = []
    for name, _ in models:
        for state in ("first", "warm"):
            runs = [r for r in records if r["model"] == name and r["cache"] == state]
            for group in ("all", "palprime", "nonpal_prime"):
                subset = [r for r in runs if group == "all" or r["group"] == group]
                lowest = min(subset, key=lambda r: r["ipc"])
                highest = max(subset, key=lambda r: r["ipc"])
                summaries.append(dict(model=name, cache=state, group=group, inputs=len(subset),
                                      mean_ipc=mean(r["ipc"] for r in subset),
                                      min_ipc=lowest["ipc"], min_input=lowest["input"],
                                      max_ipc=highest["ipc"], max_input=highest["input"]))
    args.out.mkdir(parents=True, exist_ok=True)
    write_csv(args.out / "measurements.csv", records)
    write_csv(args.out / "averages.csv", summaries)
    for row in summaries:
        if row["group"] == "all":
            print(f"{row['model']} {row['cache']}: {row['inputs']} inputs, "
                  f"min IPC {row['min_ipc']:.6f} (input {row['min_input']}), "
                  f"max IPC {row['max_ipc']:.6f} (input {row['max_input']}), "
                  f"mean IPC {row['mean_ipc']:.6f}")


if __name__ == "__main__":
    main()
