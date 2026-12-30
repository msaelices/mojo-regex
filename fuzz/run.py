"""Differential fuzzing of mojo-regex against Python's `re`.

    pixi run fuzz                       # what CI runs
    pixi run fuzz --seed 7 --cases 50000

`re` runs with its `ASCII` flag, as here `\\d` and `\\s` are ASCII, except for `\\w`,
`\\b` and to ignore the case. Exits with 1 if any case differs, crashes or hangs,
printing the shortest ones.
"""

import _sre
import argparse
import functools
import os
import random
import re
import select
import subprocess
import sys
import tempfile
import warnings
from concurrent.futures import ThreadPoolExecutor
from re import _casefix, _compiler, _constants as sre, _parser

HANG_SECONDS = 5.0
ATOMS = ["ñ", "Ñ", "ς", "ⱥ", "€", r"\xf1", r"\361", "a", "b", "ab", "abc", "c", "1", "-", r"\.", "@", "}", ",", r"\n",
         r"\t", r"\x41", r"\[", r"\\", r"\u0061", r"\u00f1", r"\061", r"\142",
         r"\0"]
CLASSES = [r"\d", r"\w", r"\s", ".", "[a-z]", "[A-Z]", "[0-9]", "[a-zA-Z]",
           "[a-zA-Z0-9]", "[abc]", "[^abc]", "[^0-9]", "[a-c1]",
           "[a-zA-Z0-9._%+-]", r"[\d-]", r"[^\d]", r"[\w.]", r"[\s,]", "[]a]",
           "[^]a]", "[a|b]", "[(]", "[a^]", r"[\^]", r"[\n-]", "[.]",
           r"\D", r"\W", r"\S", r"[\D]", r"[^\W]", r"[^\S\n]", r"[\Wa-c]",
           r"[^\Da]", r"[\s\S]", r"[^\d\D]", r"[\S-]",
           r"[\141-\143]", r"[\u0061-c]", r"[^\61]",
           "[ñ€]", "[a-zñ]", "[^ñ]", "[^ñ€a]", "[a-ñ]", "[à-ÿ]", "[ñ-€]",
           "[^ñ-€]", "[€-😀b]", r"[^\n-😀]", r"[\Wñ]", r"[^\Wñ]", r"[\w€]",
           r"\w", r"\W", r"[\w-]", r"[^\w.]", r"[\w\d@]", r"[\W\da]", r"[^\w\s]",
           r"[\w\W]", r"[^\w€-😀]", r"[^\W\d_]", r"[\WA-c]", r"[\w·-»]",
           "[À-Þ]", "[^É]", "[α-ω]", "[Σa]",
           r"[\xf1\351-]", r"[^\ue000-\U0010ffff]", "[ñ-ñ-]"]
QUANTIFIERS = ["*", "+", "?", "{2}", "{1,3}", "{2,}", "{,2}",
               "*?", "+?", "??", "{2}?", "{1,3}?", "{2,}?", "{,2}?"]
BOUNDARIES = [r"\b", r"\b", r"\B", "(?m:^)", "(?m:$)"]
FLAGS = ["(?a)", "(?a)", "(?ia)", "(?i)", "(?m)", "(?s)", "(?im)", "(?is)", "(?ms)", "(?i)(?ms)"]
FLAG_GROUPS = ["(?a:%s)", "(?a-i:%s)", "(?i:%s)", "(?-i:%s)", "(?s:%s)", "(?i-s:%s)", "(?m-i:%s)"]
FLAGS_AT_START = r"(?:\(\?[aims]+\))*"
TEXT = ["a", "b", "c", "ab", "abc", "1", "23", "-", ".", "@", " ", ":", "?", "Z", "A", "B", "C",
        "x", "ñ", "ñ", "Ñ", "é", "É", "σ", "Σ", "中", "ª", "»", "\u0301", "𝐀", "٣", "Ⱥ", "€", "😀", "\0", "\n", "\t", "[", "]", "\\", "^", "|", "(", ",", "}"]


def other_cases():
    """The non-ASCII characters that `re` matches with each one, without its
    `ASCII` flag."""
    cases = {}
    for c in range(128, 0x110000):
        lower = _sre.unicode_tolower(c)
        for other in (lower, *_casefix._EXTRA_CASES.get(lower, ())):
            if c != other >= 128:
                cases.setdefault(c, set()).add(other)
                cases.setdefault(other, set()).add(c)
    for c in cases:
        pending = [c]
        while pending:
            new = cases[pending.pop()] - cases[c] - {c}
            cases[c] |= new
            pending += new
    return cases


OTHER_CASES = other_cases()


ASCII_CATEGORIES = {
    sre.CATEGORY_DIGIT: [(48, 57)],
    sre.CATEGORY_NOT_DIGIT: [(0, 47), (58, 0x10FFFF)],
    sre.CATEGORY_SPACE: [(9, 13), (32, 32)],
    sre.CATEGORY_NOT_SPACE: [(0, 8), (14, 31), (33, 0x10FFFF)],
}
WORDS = (sre.CATEGORY_WORD, sre.CATEGORY_NOT_WORD)


def with_unicode_words(state, op, value, flags):
    """Return a `\\b`, or a class with `\\w`, without the `ASCII` flag. The rest
    of the class stays the same."""
    if op is sre.IN:
        members = []
        for kind, member in value:
            if kind is sre.CATEGORY and member not in WORDS:
                members += [(sre.RANGE, r) for r in ASCII_CATEGORIES[member]]
            else:
                members.append((kind, member))
            if flags & re.IGNORECASE and kind in (sre.LITERAL, sre.RANGE):
                lo, hi = member if kind is sre.RANGE else (member, member)
                members += [(sre.LITERAL, c ^ 32)
                            for c in range(lo, min(hi, 127) + 1)
                            if chr(c).isalpha()]
        value = members
    body = _parser.SubPattern(state, [(op, value)])
    return sre.SUBPATTERN, (None, re.UNICODE, re.IGNORECASE, body)


def follow_ours(tree, flags, is_ascii):
    """Change a parsed pattern, which has the `ASCII` flag, to do the same as
    ours: `\\w` and `\\b` with all letters unless `is_ascii`, and those that are
    the same if the case is ignored."""
    for i, (op, value) in enumerate(tree):
        if op is sre.SUBPATTERN:
            _, added, removed, body = value
            follow_ours(body, (flags | added) & ~removed,
                        is_ascii or added & re.ASCII)
        elif op is sre.BRANCH:
            for body in value[1]:
                follow_ours(body, flags, is_ascii)
        elif op in (sre.MAX_REPEAT, sre.MIN_REPEAT):
            follow_ours(value[2], flags, is_ascii)
        elif op is sre.AT and not is_ascii and value in (
                sre.AT_BOUNDARY, sre.AT_NON_BOUNDARY):
            tree[i] = with_unicode_words(tree.state, op, value, flags)
        elif op is sre.IN:
            if flags & re.IGNORECASE:
                add_cases_to_class(value)
            if not is_ascii and any(member in WORDS for kind, member in value
                                    if kind is sre.CATEGORY):
                tree[i] = with_unicode_words(tree.state, op, value, flags)
        elif not flags & re.IGNORECASE:
            continue
        elif op in (sre.LITERAL, sre.NOT_LITERAL) and value in OTHER_CASES:
            members = [(sre.LITERAL, c) for c in (value, *OTHER_CASES[value])]
            if op is sre.NOT_LITERAL:
                members.insert(0, (sre.NEGATE, None))
            tree[i] = (sre.IN, members)


def add_cases_to_class(members):
    added = set()
    for kind, member in members:
        if kind is sre.LITERAL:
            added |= OTHER_CASES.get(member, set())
        elif kind is sre.RANGE:
            for c in OTHER_CASES:
                if member[0] <= c <= member[1]:
                    added |= OTHER_CASES[c]
    members += [(sre.LITERAL, c) for c in sorted(added)]


@functools.lru_cache(1000)
def compile_re(pattern):
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        tree = _parser.parse(pattern, re.ASCII)
        is_ascii = "a" in re.match(FLAGS_AT_START, pattern)[0]
        follow_ours(tree, tree.state.flags, is_ascii)
        # Without this, an empty `(?=)`, `search` looks for the first character
        # with the flags of all the pattern, even if its group has others
        nothing = _parser.SubPattern(tree.state, [])
        tree.insert(0, (sre.ASSERT, (1, nothing)))
        return _compiler.compile(tree, tree.state.flags)


def gen_atom(rng, depth):
    roll = rng.random()
    if depth and roll < 0.25:
        if rng.random() < 0.2:
            return rng.choice(FLAG_GROUPS) % gen_alternation(rng, depth - 1)
        group = rng.choice(["(%s)", "(%s)", "(?P<NAME>%s)", "(?:%s)", "(?:%s)"])
        group = group.replace("NAME", "g%08d" % rng.randrange(10**8))
        return group % gen_alternation(rng, depth - 1)
    return rng.choice(ATOMS if roll < 0.65 else CLASSES)


def gen_sequence(rng, depth):
    parts = []
    for _ in range(rng.randint(1, 4)):
        atom = gen_atom(rng, depth)
        parts.append(atom)
        if rng.random() < 0.03:
            parts.append("(?#a|b)")
        # `re` has its own rule to leave a loop whose body matched nothing
        body = re.sub(r"\\(.)", lambda m: "" if m[1] in "bB" else m[0], atom)
        nullable = atom[0] == "(" and compile_re(body).match("") is not None
        if rng.random() < 0.3 and not nullable:
            parts.append(rng.choice(QUANTIFIERS))
        if rng.random() < 0.06:
            # They take no quantifier
            parts.insert(rng.choice([0, len(parts)]), rng.choice(BOUNDARIES))
    return "".join(parts)


def gen_alternation(rng, depth):
    count = rng.choice([1, 1, 1, 2, 3])
    return "|".join(gen_sequence(rng, depth) for _ in range(count))


def gen_cases(seed, count):
    rng = random.Random(seed)
    cases = []
    while len(cases) < count:
        roll = rng.random()
        is_run = 0.2 <= roll < 0.25
        if roll < 0.05:
            literal = "".join(rng.choices(["a", "b", "1", r"\n"], k=2))
            pattern = rng.choice([".*%s", "%s.*", ".*?%s", "%s.*?"]) % literal
        elif roll < 0.15:
            # Bounded runs around a separator, like phone numbers
            pattern = "".join(
                rng.choice(["[a-z]", r"\d", "[ab]", "a"])
                + rng.choice(["", "{2}", "{1,2}", "+", "+?", "{1,2}?"])
                + rng.choice(["-", "", "1"])
                for _ in range(3)
            )
        elif roll < 0.2:
            # Long runs, which have their own search
            pattern = (
                rng.choice(["", "", r"\b", "(?m:^)"])
                + rng.choice(["%s", "%s", "(%s)", "(?:%s)"])
                % (rng.choice(["[a-z]", r"\w", r"[\w-]", "[ab]", "[a-zñ]", "[^a]"])
                   + rng.choice(["{5}", "{5,7}", "{6,}", "{5,7}?", "{4,}"]))
                + rng.choice(["", "", "-", r"\d", "[ab]{2}", "$", r"\b"])
            )
        elif is_run:
            pattern = (rng.choice(CLASSES) + rng.choice(["", "+", "+", "{2,}"])
                       + rng.choice(["", "", "@", "a"]))
        else:
            pattern = gen_alternation(rng, 2)
        if rng.random() < 0.12:
            pattern = rng.choice(["^", r"\A"]) + pattern
        if rng.random() < 0.12:
            pattern += rng.choice(["$", r"\Z"])
        if rng.random() < 0.2:
            pattern = rng.choice(FLAGS) + pattern
        for _ in range(2):
            # `\B` does not match an empty text in `re` before Python 3.14
            shortest = 1 if r"\B" in pattern else 0
            pieces = TEXT if rng.random() < 0.8 else ["ab", "abc", "1", "ñ", "-"]
            text = "".join(rng.choice(pieces)
                           for _ in range(rng.randint(shortest, 14)))
            if is_run:
                # Longer than several SIMD vectors. Python would take too long
                # with other patterns
                text = (text + rng.choice(["", " ", "@", ":"])) * 9
            cases.append((pattern, text))
    return cases[:count]


def expected(pattern, text):
    """What the driver prints if it agrees with `re`.

    Two differences are intended: `$` only matches at the very end, like
    `\\Z`, and after an empty match the search resumes one character later.
    """
    flags = re.match(FLAGS_AT_START, pattern)[0]
    if pattern.endswith("$") and "m" not in flags:
        pattern = pattern[:-1] + r"\Z"
    compiled = compile_re(pattern)
    # The driver gives positions in bytes
    offsets = [len(text[:i].encode()) for i in range(len(text) + 1)] + [-1]

    def span(found, group=0):
        return "%d,%d" % tuple(offsets[i] for i in found.span(group))

    spans = []
    replaced = ""
    copied = 0
    pos = 0
    while pos <= len(text):
        found = compiled.search(text, pos)
        if not found:
            break
        spans.append(span(found))
        if compiled.groups:
            replaced += text[copied : found.start()]
            replaced += "<" + (found.group(1) or "") + ">"
            copied = found.end()
        pos = found.end() + (found.end() == found.start())
    out = "S" + (spans[0] if spans else "") + " F"
    out += "".join(span + ";" for span in spans)
    if compiled.fullmatch(text):
        out += " U%d" % offsets[-2]
    first = compiled.match(text)
    if first:
        out += " M%d" % offsets[first.end()]
    if compiled.groups:
        found = compiled.search(text)
        if found:
            out += " C" + "".join(span(found, i) + ";"
                                  for i in range(compiled.groups + 1))
            out += "".join(
                "%s=%d;" % (name, -1 if value is None else len(value.encode()))
                for name, value in found.groupdict().items())
        replaced += text[copied:]
        out += " G" + "".join("%d." % b for b in replaced.encode())
    return out


def run_slice(driver, cases, path):
    with open(path, "w") as f:
        for pattern, text in cases:
            f.write(f"{pattern.encode().hex()}\t{text.encode().hex()}"
                    f"\t{compile_re(pattern).groups}\n")
    results = {}
    start = 0
    while start < len(cases):
        proc = subprocess.Popen([driver, path, str(start)],
                                stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL)
        pending = b""
        verdict = "CRASH"
        while True:
            ready, _, _ = select.select([proc.stdout], [], [], HANG_SECONDS)
            if not ready:
                verdict = "HANG"
                proc.kill()
                break
            data = os.read(proc.stdout.fileno(), 65536)
            if not data:
                break
            *lines, pending = (pending + data).split(b"\n")
            for line in lines:
                index, _, value = line.partition(b"\t")
                results[int(index)] = value.decode("utf-8", "replace")
                start = int(index) + 1
        proc.stdout.close()
        proc.wait()
        if start < len(cases):
            results[start] = verdict
            start += 1
    return [results[i] for i in range(len(cases))]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("driver")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--cases", type=int, default=20000)
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--show", type=int, default=20)
    args = parser.parse_args()

    cases = gen_cases(args.seed, args.cases)
    slices = [cases[i :: args.jobs] for i in range(args.jobs)]
    with tempfile.TemporaryDirectory() as tmp:
        with ThreadPoolExecutor(args.jobs) as pool:
            outputs = list(pool.map(
                lambda i: run_slice(args.driver, slices[i], f"{tmp}/{i}"),
                range(args.jobs)))

    failures = []
    for chunk, results in zip(slices, outputs):
        for (pattern, text), actual in zip(chunk, results):
            wanted = expected(pattern, text)
            if actual != wanted:
                failures.append((pattern, text, wanted, actual))
    failures.sort(key=lambda f: (len(f[0]), len(f[1])))
    seen = set()
    for pattern, text, wanted, actual in failures:
        if pattern in seen or len(seen) >= args.show:
            continue
        seen.add(pattern)
        print(f"{pattern!r} on {text!r}\n  re:   {wanted}\n  mojo: {actual}")
    print(f"seed {args.seed}: {len(failures)} of {len(cases)} cases differ "
          f"({sum(f[3] == 'CRASH' for f in failures)} crashes, "
          f"{sum(f[3] == 'HANG' for f in failures)} hangs)")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
