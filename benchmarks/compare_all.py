#!/usr/bin/env python3
"""Measure Mojo, Python and Rust on the same cases and write comparison.md.

Usage, from the root of the repository, with `cargo` and `pixi` in the PATH:

    python3 benchmarks/compare_all.py

It takes about 16 minutes. The languages take turns for ROUNDS rounds, and each
benchmark keeps its best one. A laptop that gets hot slows down for some
seconds, by up to 3 times, so there is also a pause before each run.
"""

import json
import math
import os
import platform
import re
import statistics
import subprocess
import sys
import tempfile
import time
import tomllib
from pathlib import Path

ROUNDS = 5
COOLING_SECONDS = 20
RESULTS = Path("benchmarks/results")
PYTHON_BENCH = "benchmarks/python/bench_engine.py"
# Closer than this counts as equal
EQUAL = 1.05


def run(*command, **kwargs):
    return subprocess.run(
        command, check=True, stdout=subprocess.PIPE, text=True, **kwargs
    ).stdout


def table_times(output):
    """Read the `| name | milliseconds | iterations |` rows, in ns."""
    rows = re.findall(r"^\| (\w+) +\| +([\d.e-]+) +\|", output, re.M)
    return {name: float(ms) * 1e6 for name, ms in rows}


def measure():
    """Return the median time in ns of each benchmark, per language."""
    with tempfile.TemporaryDirectory() as tmp:
        cases, mojo, rust_out = f"{tmp}/cases", f"{tmp}/mojo", f"{tmp}/rust"
        run(sys.executable, PYTHON_BENCH, f"--dump-cases={cases}")
        run("pixi", "run", "mojo", "build", "-I", "src",
            "benchmarks/bench_engine.mojo", "-o", mojo)  # fmt: skip
        env = os.environ | {"RUSTFLAGS": "-C target-cpu=native"}
        rust = ["cargo", "run", "--release", "--quiet", "--manifest-path",
                "benchmarks/rust/Cargo.toml", "--", cases, rust_out]  # fmt: skip
        run("cargo", "build", *rust[2:6], env=env)

        rounds = {"Python": [], "Mojo": [], "Rust": []}
        for i in range(ROUNDS):
            print(f"round {i + 1} of {ROUNDS}", flush=True)
            time.sleep(COOLING_SECONDS)
            rounds["Mojo"].append(table_times(run(mojo)))
            time.sleep(COOLING_SECONDS)
            rounds["Python"].append(table_times(run(sys.executable, PYTHON_BENCH)))
            time.sleep(COOLING_SECONDS)
            run(*rust, env=env)
            timings = json.loads(Path(rust_out).read_text())["results"]
            rounds["Rust"].append({n: t["time_ns"] for n, t in timings.items()})
    return {
        language: {n: min(r[n] for r in runs) for n in runs[0]}
        for language, runs in rounds.items()
    }


def show_time(ns):
    for unit, size in (("ms", 1e6), ("us", 1e3)):
        if ns >= size:
            return f"{ns / size:.3f} {unit}"
    return f"{ns:.3f} ns"


def show_ratio(ratio):
    if 1 / EQUAL < ratio < EQUAL:
        return "~equal"
    if ratio > 1:
        return f"**{ratio:.1f}x faster**"
    return f"{1 / ratio:.1f}x slower"


def report(times):
    version = tomllib.loads(Path("pixi.toml").read_text())["package"]["version"]
    mojo = run("pixi", "run", "mojo", "--version").split()[1]
    lock = Path("benchmarks/rust/Cargo.lock").read_text()
    crate = re.search(r'name = "regex"\nversion = "(.+)"', lock)[1]
    names = sorted(set.intersection(*(set(t) for t in times.values())))

    lines = [
        "# Benchmark Results",
        "",
        "Written by `benchmarks/compare_all.py`.",
        "",
        f"- **Mojo**: mojo-regex {version}, Mojo {mojo}",
        f"- **Python**: CPython {platform.python_version()}, `re` module",
        f"- **Rust**: `regex` {crate}, `--release` with `-C target-cpu=native`",
        "- **Methodology**: compiled regex, 500ms per benchmark, best of"
        f" {ROUNDS} alternating rounds. The three run the same operation,"
        " pattern and text, and get the same number of matches.",
        "- `\\w` knows about all letters in the three. `\\d` is ASCII in Mojo, but not in"
        " `re` and `regex`, which run with their defaults. With ASCII classes Rust is"
        " faster at both.",
        "",
        "## Aggregate",
        "",
    ]
    for other in ("Python", "Rust"):
        ratios = [times[other][n] / times["Mojo"][n] for n in names]
        faster = sum(r >= EQUAL for r in ratios)
        slower = sum(r <= 1 / EQUAL for r in ratios)
        mean = math.exp(statistics.fmean(map(math.log, ratios)))
        lines.append(
            f"- **Mojo vs {other}** ({len(names)} benchmarks): faster in"
            f" {faster} ({faster / len(names):.0%}), slower in {slower}, equal"
            f" in {len(names) - faster - slower}. Geometric mean **{mean:.2f}x**."
        )
    lines += [
        "",
        "## Full comparison",
        "",
        "| Benchmark | Python | Mojo | Rust | Mojo vs Python | Mojo vs Rust |",
        "|---|---|---|---|---|---|",
    ]
    for n in names:
        python, mojo, rust = (times[x][n] for x in ("Python", "Mojo", "Rust"))
        lines.append(
            f"| {n} | {show_time(python)} | {show_time(mojo)} |"
            f" {show_time(rust)} | {show_ratio(python / mojo)} |"
            f" {show_ratio(rust / mojo)} |"
        )
    return "\n".join(lines) + "\n"


def main():
    times = measure()
    for language, results in times.items():
        data = {
            "engine": language.lower(),
            "results": {
                n: {"time_ns": t, "time_ms": t / 1e6} for n, t in results.items()
            },
        }
        path = RESULTS / f"{language.lower()}_results.json"
        path.write_text(json.dumps(data, indent=2) + "\n")
    (RESULTS / "comparison.md").write_text(report(times))
    print(report(times).split("## Full")[0])


if __name__ == "__main__":
    main()
