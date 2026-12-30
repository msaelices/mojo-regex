"""Count the heap allocations of each function. Only for Linux.

    pixi run allocations                   # how many per call
    pixi run allocations compile_simple    # and the lines they come from
"""

import collections
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).parent
CASES = ["compile_simple", "compile_words", "search", "match_first", "full_match", "find_all",
         "find_iter", "captures", "captures_iter", "split", "sub_literal", "sub_group",
         "sub_date", "escape"]


def run(out, case, calls, **env):
    env = dict(os.environ, LD_LIBRARY_PATH=out, LD_PRELOAD=f"{out}/liballocs.so", **env)
    return subprocess.run([f"{out}/cases", case, str(calls)], env=env, check=True,
                          stderr=subprocess.PIPE, text=True).stderr.splitlines()


def source_lines(binary, addresses):
    """The lines of `src/regex` of each address, with the inlined calls."""
    found = subprocess.run(["addr2line", "-i", "-a", "-e", binary], check=True, text=True,
                           input="\n".join("0x" + a for a in addresses), capture_output=True)
    lines = {}
    for line in found.stdout.splitlines():
        if line.startswith("0x"):
            current = lines[f"{int(line, 16):x}"] = []
        elif match := re.search(r"src/regex/(\S+:\d+)", line):
            current.append(match[1])
    return lines


def main():
    with tempfile.TemporaryDirectory() as out:
        subprocess.run(["cc", "-O2", "-shared", "-fPIC", HERE / "counter.c", "-ldl",
                        "-o", f"{out}/liballocs.so"], check=True)
        subprocess.run(["mojo", "build", "-g1", "-I", HERE.parent.parent / "src",
                        HERE / "cases.mojo", "-Xlinker", f"-L{out}", "-Xlinker", "-lallocs",
                        "-o", f"{out}/cases"], check=True)
        for case in sys.argv[1:] or CASES:
            _, count, size = run(out, case, 100)[-1].split()
            print(f"{case:15} {int(count) / 100:6.0f} allocations {int(size) / 100:8.0f} bytes")
        for case in sys.argv[1:]:
            allocs = [line.split()[1:] for line in run(out, case, 1, ALLOC_TRACE="1")
                      if line.startswith("ALLOC")]
            lines = source_lines(f"{out}/cases", sorted({a for _, *stack in allocs for a in stack}))
            origins = collections.Counter()
            sizes = collections.Counter()
            for size, *stack in allocs:
                origin = " < ".join([line for a in stack for line in lines.get(a, [])][:3])
                origins[origin] += 1
                sizes[origin] += int(size)
            print(f"\n{case}")
            for origin, count in origins.most_common():
                print(f"{count:5} {sizes[origin]:8} bytes  {origin}")


if __name__ == "__main__":
    main()
