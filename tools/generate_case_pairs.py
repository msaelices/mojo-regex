"""Write `src/regex/case_pairs.mojo` with the pairs that Python's `re` uses.

    pixi run python3 tools/generate_case_pairs.py && pixi run format
"""

import unicodedata
from pathlib import Path

import _sre
from re import _casefix


def non_ascii_pairs():
    """Characters that match each other, without those paired with ASCII."""
    pairs = []
    for c in range(128, 0x110000):
        lower = _sre.unicode_tolower(c)
        if lower != c and lower >= 128:
            pairs.append((c, lower))
    for c, others in _casefix._EXTRA_CASES.items():
        pairs += [(c, other) for other in others if 128 <= c < other]
    return sorted(pairs)


def runs_of(pairs):
    """Join the pairs at the same distance, in steps of 1 or 2."""
    runs = []
    for c, other in pairs:
        for run in runs[-3:]:
            first, last, distance, step = run
            if (
                other - c == distance
                and c - last in (1, 2)
                and step in (0, c - last)
            ):
                run[1:] = [c, distance, c - last]
                break
        else:
            runs.append([c, c, other - c, 0])
    return [(a, b, distance, step or 1) for a, b, distance, step in runs]


def main():
    lines = [
        '"""The non-ASCII characters that are the same if the case is ignored.',
        "",
        "Written by `tools/generate_case_pairs.py`, from Unicode "
        f"{unicodedata.unidata_version}.",
        '"""',
        "",
        "",
        "comptime CASE_RUNS: List[Tuple[Int, Int, Int, Int]] = [",
        *(f"    {run}," for run in runs_of(non_ascii_pairs())),
        "]",
        '"""First and last character, the distance to their pairs, and the step',
        'from one to the next."""',
    ]
    path = Path(__file__).parent.parent / "src/regex/case_pairs.mojo"
    path.write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
