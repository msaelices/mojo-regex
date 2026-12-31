# Regex
Regular Expressions Library for Mojo

`mojo-regex` is a regex library featuring a hybrid DFA/lazy DFA engine architecture that automatically optimizes pattern matching based on complexity.

It aims to provide a similar interface as the [re](https://docs.python.org/3/library/re.html) stdlib package while leveraging Mojo's performance capabilities.

Faster than Python's C-based `re` module on all 76 shared benchmarks, and than Rust's `regex` crate on about 90%.

## Installation

1. **Install [pixi](https://pixi.sh/latest/)**

2. **Add the channel** of [Mojo Forge](https://forge.mojolang.org) to your `pixi.toml`. It has to be before `conda-forge`, where `regex` is a Python library:

    ```toml
    [workspace]
    channels = ["https://forge.mojolang.org", "https://conda.modular.com/max", "conda-forge"]
    ```

3. **Add the package** (at the top level of your project):

    ```bash
    pixi add regex
    ```

If you use `mojo-regex` from the `modular-community` channel, change to this channel and package to update: that one stopped at 0.21.0. The imports are the same.

To use a version that is not released yet, depend on the repository. Pixi builds the package, which needs its `pixi-build` preview:

```toml
[workspace]
preview = ["pixi-build"]

[dependencies]
regex = { git = "https://github.com/msaelices/mojo-regex.git", branch = "main" }
```

## Example Usage

```mojo
from regex import match_first, find_all, search, split, sub

# Basic matching
var result = match_first("hello", "hello world")
if result:
    print("Match found:", result.value().get_match_text())

# Character classes and quantifiers
result = match_first("[a-z]+\\d+", "item42")

# Find all matches
var numbers = find_all("\\d+", "Price: $123, Quantity: 456")
for number in numbers:
    print("Number:", number.get_match_text())

# Pattern substitution (re.sub equivalent)
var cleaned = sub("\\s+", " ", "hello   world")
print(cleaned)  # "hello world"

# Capture group interpolation
var formatted = sub("(\\d{3})(\\d{3})(\\d{4})", "\\1-\\2-\\3", "6502530000")
print(formatted)  # "650-253-0000"

# Splitting (re.split equivalent)
var fields = split("\\s*,\\s*", "a, b ,c,  d")
for f in fields:
    print(f)  # "a" "b" "c" "d"
```

## Compile-time patterns (experimental)

When the pattern is known at compile time, pass it as a *parameter*
instead of an argument and the regex is compiled while your program
builds. This module is experimental, and will still be in 1.0: its API can change
in a minor version.

```mojo
from regex.comptime_regex import search, match_first, find_all

var m = search["hello"](text)          # DFA built at compile time
var all = find_all["(x|y)"](text)
```

- The parser and the DFA compiler run inside Mojo's comptime
  interpreter; the automaton is embedded in the binary. Matching
  needs no runtime compilation, no pattern hashing and no cache
  lookup.
- Invalid patterns fail the *build* instead of raising at runtime.
- The compile-time envelope covers everything the DFA compiler
  accepts: literals, anchors, quantifiers, alternations, character
  classes (`[a-z]`, `[^abc]`), `\d`, `\w` with the flag `ASCII`, wildcards,
  bounded quantifiers and multi-class sequences. Anything the DFA
  rejects transparently falls back to the runtime engine with
  identical semantics.
- It does not have the linear search, so don't use it for long texts that you
  don't trust: see [Untrusted patterns and texts](#untrusted-patterns-and-texts).

See [proposals/comptime-regex.md](proposals/comptime-regex.md) for
the design and the verified envelope.

## Performance

See [benchmarks/results/comparison.md](benchmarks/results/comparison.md) for detailed results across 76 benchmarks comparing Mojo, Python, and Rust. `python3 benchmarks/compare_all.py` measures them again.

## Building and Testing

```bash
# Run tests
pixi run test

# Compare random patterns against Python's `re`
pixi run fuzz

# Run benchmarks
pixi run mojo run -I src benchmarks/bench_engine.mojo
```

## Capture groups

`captures` finds the first match with its groups, by number or by name:

```mojo
from regex import captures, sub

guard case .some(m) = captures("(?P<year>\\d{4})-(\\d{2})", "on 2026-12-29") else:
    return
print(m.get_match_text())  # 2026-12
print(m.group("year"))     # 2026
print(m.group(2))          # 12
print(m.span(2))           # (8, 10)

print(sub("(?P<year>\\d{4})-(\\d{2})", "\\2/\\g<year>", "2026-12"))  # 12/2026
```

`group()` returns an `Optional`, which is `None` for a group that took no part in the match. `groups()` and `group_dict()` return all of them. Finding the groups takes much longer than finding the match, so `search` does not do it: use it if you only need the whole match. The compile-time API does not have `captures` yet.

## More functions of `re`

The names are in snake case, as usual in Mojo: `re.fullmatch` is `full_match`, `re.finditer` is `find_iter` and `re.findall` is `find_all`.

- `full_match(pattern, text)` only matches if the pattern takes the whole text.
- `find_iter(pattern, text)` finds the matches one by one, as a `for` loop asks for them. `captures_iter` does the same with their groups. `find_all` is faster to get all of them.
- `subn` does the same as `sub`, and returns the number of replacements too.
- `escape(text)` returns a pattern that matches exactly that text.

`sub` and `subn` also take a function, which gets the `Captures` of each match:

```mojo
from regex import Captures, captures_iter, sub

def double(m: Captures) raises -> String:
    return String(2 * Int(m.get_match_text()))

def main() raises:
    print(sub("\\d+", double, "3 and 4"))  # 6 and 8

    for m in captures_iter("(?P<key>\\w+)=(\\w+)", "a=1, b=2"):
        print(m.group("key"), m.group(2))  # a 1, then b 2
```

The function can be a closure with captures, but not a `lambda`: Mojo 1.3 does not accept one here.

`CompiledRegex` has all of them as methods, except `escape`.

## Flags

They go at the start of the pattern, as in `(?i)hello`, or only for a part of it, as in `a(?i:b)c`. `(?-i:...)` turns one off, except `a`.

| Flag | Meaning |
|---|---|
| `a` | `\w`, `\W`, `\b` and `\B` only know about ASCII letters |
| `i` | Letters match in both cases |
| `m` | `^` and `$` match at the start and the end of every line |
| `s` | `.` matches a newline too |

Every function also takes them in `flags`, and so do `CompiledRegex` and the compile-time API. Join them with `|`:

```mojo
from regex import find_all, Flags, search

var m = search("hello", text, flags=.IGNORE_CASE)
var lines = find_all("^todo", text, flags=Flags.IGNORE_CASE | Flags.MULTILINE)
```

The others are `Flags.DOT_ALL` and `Flags.ASCII`. In the compile-time API it is a parameter: `search["hello", .IGNORE_CASE](text)`.

## Missing Features

Patterns using any of these raise an error instead of matching something else:

- Unicode character classes (`\p{L}`, `\p{N}`)
- Lookahead / lookbehind
- Backreferences in the pattern (`(a)\1`)
- Possessive quantifiers (`a++`)

See [docs/roadmap-1.0.md](docs/roadmap-1.0.md) for which of these gate a
stable 1.0 release and in what order they are planned.

## Differences from Python's `re`

Matching works on characters, and `\w` and `\b` know about all letters, like in
`re`:

- `\d` and `\s` only match ASCII digits and spaces, so what `\d+` matches can
  always be converted with `Int`.
- `(?i)` works with all letters, so `(?i)ñ` matches `Ñ`, but an ASCII letter only
  matches ASCII. In `re`, without its `ASCII` flag, `(?i)k` also matches the sign
  of kelvin, `(?i)s` matches `ſ`, and `(?i)i` matches `İ` and `ı`.
- Positions, such as `start_idx` and `span()`, are in bytes, as in the rest of
  Mojo's strings.
- `$` matches at the very end only, like `\Z`, not before a trailing newline.
- After an empty match, `find_all` resumes one character later. `re` first tries a
  non-empty match at the same position.
- A repeated group whose body can match nothing, like `(a?)*`, may match more
  than in `re`, which leaves the loop at the first empty repetition.

## Untrusted patterns and texts

No pattern takes exponential time, as `(a+)+$` does in engines with backtracking
such as `re`. If the attempts of a search read the same bytes too many times, it
follows all of them at once, so finding the next match takes a time proportional
to the length of the text.

These cases can still be slow:

- `find_all`, and the other functions that go over all the matches, can take
  quadratic time if each match needs to look at the rest of the text, like `a+b|a`
  in a text with only `a`. Limit the length of the text if you don't trust the
  pattern.
- The compile-time API does not have the linear search.
- The time also depends on the size of the pattern, and `a{1000}` is as big as
  1000 characters. Patterns that need more than 2 million instructions or have
  more than 1000 nested groups raise an error.
- Finding the groups of a match takes memory proportional to its length and to the
  size of the pattern.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for architecture overview, development setup, and guidelines.

## License

MIT. See [LICENSE](LICENSE).

---

[![Language](https://img.shields.io/badge/language-mojo-orange)](https://www.modular.com/mojo)
[![License](https://img.shields.io/github/license/msaelices/mojo-regex?logo=github)](https://github.com/msaelices/mojo-regex/blob/main/LICENSE)
[![Contributors Welcome](https://img.shields.io/badge/contributors-welcome!-blue)](https://github.com/msaelices/mojo-regex#contributing)
![CodeQL](https://github.com/msaelices/mojo-regex/workflows/CodeQL/badge.svg)
