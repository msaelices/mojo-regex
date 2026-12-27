# Road to 1.0

## What 1.0 means here

`1.0.0` is a **commitment to a stable public API under SemVer**: after it, any
breaking change costs a major version. It is not a statement about engine
quality, and it is not tied to the version of the Mojo compiler.

The library stays on `0.x` because it still lacks features that users of `re`
expect, and some of them will shape the API. Freezing now would lock in an
incomplete API or force a fast 2.0.

What a freeze would lock:

- `search`, `match_first`, `findall`, `split` and `sub`, exported by `regex`.
- `compile_regex` and `CompiledRegex`, in `regex.matcher`.
- The compile-time `search`, `match_first` and `findall`, in
  `regex.comptime_regex`.
- `Match` and `MatchList`.
- What a pattern means. Changing the result of a valid pattern is a breaking
  change too.

Since 0.22.1 unsupported syntax raises an error, so new syntax can be added
without changing the result of any pattern that works today.

## Before 1.0

### Decisions that shape the API

These have to be settled before the freeze.

**1. Capture groups.** A user can match `(\d{3})-(\d{4})` but cannot read group
1. Only `sub()` uses the groups, through `match_groups()` in `pikevm.mojo`,
which finds them inside a match that the DFA has already located.

The open question is where to keep them. `Match` is a trivial 32-byte struct,
and `findall` is fast partly because of that. A list of groups in every `Match`
would make all callers pay for it. The options are a separate type for matches
with groups, or finding the groups on demand, which needs the compiled pattern.

**2. Named groups.** `(?P<name>...)`, as in Python. `(?<name>...)` can be
accepted too, as Rust does. Design the accessor together with item 1.

**3. Flags.** There is no mechanism for them.

- Inline flags such as `(?i)` are pattern syntax and do not change the API.
  They go first.
- A `flags` argument touches every function, and becomes a parameter in the
  compile-time API: `search[pattern, flags]`.
- Case-insensitive matching can expand the byte sets when the pattern is
  parsed, so the engines need no change. Literal prefilters do need care.
- Multiline and dot-all use the same mechanism.

**4. Bytes or characters.** Matching works on bytes, so `.` and negated classes
can split a non-ASCII character. Changing that after 1.0 would break code.
Either keep bytes and document it as final, or match whole UTF-8 characters.

### Syntax without API impact

**5. Negated predefined classes** `\S`, `\D`, `\W`. Common, and close to the
negated classes that already work. They depend on item 4 for non-ASCII text.

**6. Non-greedy quantifiers** `*?`, `+?`, `??`, `{n,m}?`. They change where a
match ends, so they affect the DFA. Its states already keep threads in priority
order, and a lazy quantifier swaps the order of the two branches of a split.

**7. Word boundaries** `\b`, `\B`. They look at the bytes on both sides of a
position. `^` and `$` only look at the ends of the text, so the DFA needs more
than what it does for them.

### Packaging

**8. Pixi git dependency.** `mojo-regex = { git = "..." }` fails because the
build backend looks for a `recipe.yaml` that is not in the repository.

## After 1.0

- Unicode classes `\p{L}`, `\p{N}`, which need large tables.
- Lookahead and lookbehind, which do not fit in the current engines.
- Backreferences in the pattern, for the same reason.

## Proposed order

The versions are a guide, not a contract.

| Version | Contents |
|---|---|
| 0.23.0 | Items 5 to 8: `\S \D \W`, non-greedy, word boundaries, git dependency |
| 0.24.0 | Items 1 and 2: capture groups, with names |
| 0.25.0 | Items 3 and 4: flags, and bytes or characters |
| 1.0.0 | API freeze, after the above have been in use for a cycle |

`regex.comptime_regex` has to be declared stable or experimental at the freeze.

Every syntax feature also has to be added to the fuzzer in `fuzz/`, which
compares the results with Python's `re`.
