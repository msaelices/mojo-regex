"""Compare the speed of the working tree with another git revision.

    pixi run python3 benchmarks/compare_revisions.py origin/main

Where the linker puts a hot loop changes its speed by up to 30%, so an edit can
"slow down" benchmarks that do not run it. This builds each version with several
placements of the code and compares the best time of each one.

It runs the benchmarks with --dev, for about 3 minutes. Use it to find out what
a change does, not to publish numbers.
"""

import math
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

PLACEMENTS = ["200000", "200010", "200020", "200030"]
ROUNDS = 3
SHOWN_CHANGE = 0.08
ROW = re.compile(r"\|\s*(\w+)\s*\|\s*([\d.]+(?:e[+-]?\d+)?)\s*\|")


def build(source, address, output):
    subprocess.run(
        ["mojo", "build", "-I", source / "src",
         source / "benchmarks/bench_engine.mojo",
         "-Xlinker", f"--section-start=.text=0x{address}", "-o", output],
        check=True)


def main():
    revision = sys.argv[1] if len(sys.argv) > 1 else "origin/main"
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        old = tmp / "old"
        old.mkdir()
        archive = subprocess.run(
            ["git", "archive", revision, "src", "benchmarks/bench_engine.mojo"],
            check=True, stdout=subprocess.PIPE).stdout
        subprocess.run(["tar", "-x", "-C", old], input=archive, check=True)

        sources = {"old": old, "new": Path(__file__).resolve().parents[1]}
        with ThreadPoolExecutor(4) as pool:
            list(pool.map(
                lambda job: build(sources[job[0]], job[1],
                                  tmp / f"{job[0]}_{job[1]}"),
                [(name, a) for name in sources for a in PLACEMENTS]))

        best = {"old": {}, "new": {}}
        for number in range(ROUNDS):
            print(f"round {number + 1} of {ROUNDS}", flush=True)
            for address in PLACEMENTS:
                for name, times in best.items():
                    out = subprocess.run(
                        [tmp / f"{name}_{address}", "--dev"], check=True,
                        stdout=subprocess.PIPE, text=True).stdout
                    for bench, ms in ROW.findall(out):
                        times[bench] = min(float(ms),
                                           times.get(bench, math.inf))

    ratios = {bench: best["new"][bench] / ms
              for bench, ms in best["old"].items() if bench in best["new"]}
    mean = math.exp(sum(map(math.log, ratios.values())) / len(ratios))
    print(f"\n{len(ratios)} benchmarks, time against {revision}: {mean:.3f}")
    for bench, ratio in sorted(ratios.items(), key=lambda item: item[1]):
        if abs(ratio - 1) >= SHOWN_CHANGE:
            print(f"  {bench:<32} {ratio:.2f}  {best['old'][bench] * 1e6:,.1f}"
                  f" -> {best['new'][bench] * 1e6:,.1f} ns")


if __name__ == "__main__":
    main()
