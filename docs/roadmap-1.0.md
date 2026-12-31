# Road to 1.0

## What 1.0 means here

`1.0.0` is a **commitment to a stable public API under SemVer**: after it, any
breaking change costs a major version. It is not a statement about engine
quality, and it is not tied to the version of the Mojo compiler.

The library stays on `0.x` because it still lacks features that users of `re`
expect, and some of them will shape the API. Freezing now would lock in an
incomplete API or force a fast 2.0.

What a freeze would lock:

- Everything that `regex` exports.
- `compile_regex` and `CompiledRegex`, in `regex.matcher`.
- `Match`, `MatchList`, `Captures` and the iterators.
- What a pattern means. Changing the result of a valid pattern is a breaking
  change too.

`regex.comptime_regex` stays out of the freeze, as experimental. It does not have
the linear search, and adding it could change its API.

Since 0.22.1 unsupported syntax raises an error, so new syntax can be added
without changing the result of any pattern that works today.

## Before 1.0

### Decisions that shape the API

These have to be settled before the freeze.

**1. Capture groups.** Done in 0.24.0, with `captures()`. It is a separate
function because finding the groups takes about 20 times longer than finding
the match, so `search` would be slower for everybody. `Match` can't find them
on demand either: it would need a pointer to the compiled pattern, which lives
in a cache that can move it or drop it.

**2. Named groups.** Done in 0.24.0, as `(?P<name>...)` and `(?<name>...)`.

**3. Flags.** `(?i)`, `(?m)` and `(?s)` work since 0.25.0, for all the pattern or
for a group, and `(?i)` with non-ASCII letters since 0.27.0. Every function also
takes them in `flags`, which is a parameter in the compile-time API:
`search[pattern, flags]`.

**4. Bytes or characters.** Matches take whole characters since 0.25.0, and
positions are in bytes. Classes can have non-ASCII characters, such as `[áé]`.
Since 0.28.0 `\w` and `\b` know about all letters, or only ASCII with the flag
`a`. `\d` and `\s` stay ASCII.

### Syntax without API impact

**5. Negated predefined classes** `\S`, `\D`, `\W`. Done in 0.23.0. They
match a whole character, like the other negated classes.

**6. Non-greedy quantifiers** `*?`, `+?`, `??`, `{n,m}?`. Done in 0.23.0. The
DFA keeps its threads in priority order, so they only swap the two branches of
a split.

**7. Word boundaries** `\b`, `\B`. Done in 0.23.0. Only the lazy DFA runs
them, so they are slower than the patterns that the eager DFA takes, and the
compile-time API falls back to the runtime engine.

**9. Smaller escapes.** Done in 0.24.0: `\A`, `\Z`, `\uXXXX`, octal escapes
and comments `(?#...)`.

### Missing functions

**10. The rest of the functions of `re`.** Done in 0.24.0: `full_match`,
`find_iter`, `captures_iter`, `escape`, `subn`, and `sub` with a function as the
replacement, which gets a `Captures`.

### Packaging

**8. Pixi git dependency.** `regex = { git = "..." }`. Done in 0.23.0.

## After 1.0

- Unicode classes `\p{L}`, `\p{N}`, which need large tables.
- Lookahead and lookbehind, which do not fit in the current engines.
- Backreferences in the pattern, for the same reason.

## Proposed order

The versions are a guide, not a contract.

| Version | Contents |
|---|---|
| 0.23.0 | Items 5 to 8: `\S \D \W`, non-greedy, word boundaries, git dependency |
| 0.24.0 | Items 1, 2, 9 and 10: `captures()`, named groups, missing functions, smaller escapes (done) |
| 0.25.0 | Items 3 and 4: flags, characters instead of bytes, and non-ASCII classes (done) |
| 1.0.0 | API freeze |

1.0.0 comes after 4 to 6 weeks in use without changes in the API or in the
results, and without serious bugs. If one appears, the wait starts again.

Every syntax feature also has to be added to the fuzzer in `fuzz/`, which
compares the results with Python's `re`.
