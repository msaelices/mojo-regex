# Changelog

## Unreleased

- `regex.comptime_regex` is experimental, and will still be in 1.0: its API can change in a minor version. The roadmap says what has to happen before 1.0.

## v0.29.0 (2026-12-30)

**Update if you search long texts, or use patterns that you don't trust**: some searches took quadratic time, and some patterns stopped the process.

Matching takes 2% more time than in the table of 0.28.0 on average. Faster than Python on all 76 shared benchmarks, and than Rust on 69, with 1 equal. Patterns such as `[0-9]{10}` take up to 7% more, to notice the slow searches. `match_all_digits` takes 43% more in the table, and `alternation_simple` and three others that take 6 ns about 25%, but they run about the same instructions: it depends on where the compiler places the code.

### Faster `sub` (PR #225)

- **`sub` takes less than half the time to format a text with groups of fixed width**, such as `sub("(\\d{3})(\\d{3})(\\d{4})", "\\1 \\2 \\3", "2025550123")`: from 145 to 70 ns. It writes the result at once, and does not allocate if it has 23 bytes or less.
- Any other `sub` runs 1 to 7% fewer instructions in a short text, as the two global caches are now one.

### Slow searches and big patterns (PR #224)

- **Searches take linear time**. `search("a+b", text)` with 100 KB of `a` took 12 seconds, as each start read the rest of the text, and now it takes 12 ms. No pattern was exponential before either.
- **A long list of alternatives does not crash**. With about 5,000 words, `one|two|...` overflowed the call stack.
- **Patterns that are too big raise an error**, such as `a{9999999999}` or 100,000 nested groups. They took all the memory and stopped the process.
- The README has a section about patterns and texts that you don't trust.
- Searches with many short attempts that fail, such as `[A-Z]{3}[0-9]{4}`, run about 5% more instructions, to count what they read. The time is 0 to 7% more, and about the same on average in all the benchmarks.

### Fewer heap allocations (PR #223)

- **Compiling a pattern allocates much less**: 45 times instead of 253 for `[a-z]+\d+`, and 63 instead of 147 for `\b(\w+)@(\w+)\.com`. It runs 28% and 15% fewer instructions.
- Each compiled literal takes 128 KB less memory.
- `captures_iter` and `sub` with groups reuse their lists between matches, and `split` reserves its result. They run 13 to 21% fewer instructions in a short text.
- The rest takes the same time.
- `pixi run allocations` counts the allocations of each function, and shows the lines they come from.

## v0.28.0 (2026-12-30)

**The results of `\w` and `\b` change** in texts with non-ASCII letters. Use the flag `ASCII` for the previous ones.

Matching takes 1% less time than in the table of 0.27.0 on average. Faster than Python on all 76 shared benchmarks, and than Rust on 68, with 1 equal. `optimize_range_quantifier` takes 25% more in the table, but it runs 1% more instructions: it depends on where the compiler places the code.

### `\w` and `\b` with all letters (PR #221)

- **`\w`, `\W`, `\b` and `\B` know about all letters and digits**, like in `re`: `\w+` finds `niño` and not `ni` and `o`, and `\bo` does not match in `ño`. Classes such as `[\w.-]` and `[^\W\d]` do too.
- **The results change** in texts that are not ASCII. The new flag `ASCII`, or `(?a)` at the start of the pattern, gives the previous ones. `(?a:...)` is for a part of it.
- `\d` and `\s` still match only ASCII.
- ASCII texts take about the same time as before. Word boundaries can take 10% more, as in `\b[a-z]+\b`, and compiling a pattern with `\w` about a third more, 8 us.
- In the compile-time API, `\w+` and the like use the runtime engine now, unless they have the flag `ASCII`.
- `is_match` stops at the first place where the pattern can end, so it is faster for patterns such as `\d+-\w+`.

## v0.27.0 (2026-12-30)

**Update if you use `find_all` or `split`**: they could hang with patterns such as `\w+`.

Matching takes 1% more time than in the table of 0.26.0 on average. Faster than Python on all 76 shared benchmarks, and than Rust on 67, with 4 equal. `sub_literal` and `sub_limited_count` take about 30% more in the table, but they run the same instructions as before: it depends on where the compiler places the code.

### Fixes a search that never ended (PR #219)

- **`find_all` and `split` could hang** with patterns that are only a repeated class with 4 or more ranges, such as `\w+` or `[a-zA-Z0-9._%+-]+`. It happened when the text had certain other characters, as `:` or `@` for `\w`, 32 bytes or more before its end. **All versions from 0.8.0 to 0.26.0 have it, so please update.**
- Those patterns take 3 to 5% more time.
- The fuzzer now tries long texts too, and finds it.

### Ignore the case of all letters (PR #218)

- **`(?i)` and `IGNORE_CASE` work with non-ASCII letters**, also in classes: `(?i)ñ` matches `Ñ`, and `(?i)[à-ý]` matches `É`. Letters with more than two forms work too, such as `Σ`, `σ` and `ς`.
- **The results change** for patterns with those letters that ignore the case. To match only one case, use `(?-i:ñ)`.
- An ASCII letter still only matches ASCII, so patterns without other letters do the same, at the same speed.

## v0.26.0 (2026-12-30)

Matching takes 7% less time than in the table of 0.25.0 on average, mostly from three benchmarks that take between 2.5 and 5 times less. Faster than Python on all 76 shared benchmarks, and than Rust on 66, with 5 equal. The search of a short text for a class at compile time, `ct_char_class_short`, takes 21% more, 7 ns.

### Loops over `find_all` (PR #216)

- **`for m in find_all("\\d+", text)`** works. It needed an index before.

### Faster searches of long runs and far bytes (PR #215)

- **Patterns that start with 5 or more characters of a class**, such as `[A-Z]{10,20}[0-9]{15,25}`, skip the shorter runs without trying to match them. That one takes less than a third of the time.
- **`search` of a pattern that starts with a byte**, such as `\(\d{3}\)`, takes about half the time if the match is far.

## v0.25.0 (2026-12-29)

Matching takes 3% less time than in 0.24.0 on average. Faster than Python on all 76 shared benchmarks, and than Rust on 65. Finding `hello.*` in a long text takes 25% more, 0.26 us, and `match_first` of `a+` 27% more, 1.6 ns. The table now has the best of five rounds with pauses, instead of the median of three, as the processor got too hot and slowed down some of them.

**The results change in texts that are not ASCII**: see "Characters instead of bytes".

### The `flags` argument (PR #212)

- **Every function takes `flags`**, as in `search("hello", text, flags=.IGNORE_CASE)`. `CompiledRegex` takes it too.
- The flags are `Flags.IGNORE_CASE`, `Flags.MULTILINE` and `Flags.DOT_ALL`, and `|` joins them. They do the same as `(?i)`, `(?m)` and `(?s)`.
- In the compile-time API it is a parameter: `search["hello", .IGNORE_CASE](text)`.

### Classes with non-ASCII characters (PR #211)

- **`[áé]`, `[^ñ]` and ranges such as `[а-я]`** work, and mean the same as in Python. They used to raise an error.
- **`\xe9` and `\351`** match the character `é`, in a class or out of it. They used to raise an error too.
- `(?i)` still only knows about ASCII letters, so `(?i)[é]` does not match `É`.

### Characters instead of bytes (PR #210)

- **`.`, `[^a]`, `\S`, `\D` and `\W` match a whole character**, as in Python. They used to match one byte, so `.` found two matches in `ñ`, and neither was valid text. **This changes the results in texts that are not ASCII.** The rest are the same.
- Empty matches, as in `b*`, are never inside a character.
- Positions are still in bytes.
- Patterns that repeat a class, as `[^,]{10,200};`, compile up to 25 times faster. The class was compiled again for each repetition.
- The fuzzer compares with `re` on text instead of on `bytes`.

### Flags in the pattern (PR #209)

- **`(?i)`**, **`(?m)`** and **`(?s)`** at the start of the pattern: ignore the case of ASCII letters, match `^` and `$` at every line, and match newlines with `.`. They can go together, as in `(?im)`.
- **`(?i:...)` and `(?-i:...)`** turn them on or off for a part of the pattern.
- They used to raise an error. `(?i)` in the middle of a pattern still does, as in Python.
- The fuzzer covers all of them.

## v0.24.0 (2026-12-29)

Matching takes 3% less time than in 0.23.0 on average. Faster than Python on all 76 shared benchmarks, and than Rust on 63. Finding a short match with `search` and a pattern of the cache takes 3 to 8 ns more. The notes of PR #204 list the other benchmarks that are slower.

### Smaller escapes, and a crash in `split` (PR #207)

- **`\A` and `\Z`**, the start and the end of the text.
- **`\uXXXX` and `\UXXXXXXXX`**, also for non-ASCII characters outside a class, and **octal escapes** such as `\101`, with the rules of Python to tell them from references to groups.
- **Comments `(?#...)`**.
- All of them used to raise an error.
- **`split` aborted the program when a match split a non-ASCII character**, as in `split("[^a]", "añb")`. Now it returns the bytes on each side.
- The fuzzer covers all of this, and its texts have non-ASCII characters.

### The rest of the functions of `re` (PR #206)

- **`full_match`**, **`find_iter`**, **`subn`** and **`escape`**, as in Python, and **`captures_iter`**, which is `find_iter` with the capture groups. `CompiledRegex` has them as methods, except `escape`.
- The names are in snake case, as usual in Mojo, also where Python writes one word. So **`findall` is now `find_all`**, in the compile-time API too: code that uses `findall` has to change the name.
- **`sub` and `subn` take a function** as the replacement. It gets the `Captures` of each match and returns the text to insert.
- The cache of patterns shares them with `ArcPointer`, so an iterator, or a function that `sub` calls, can go on while the cache changes. **`RegexCache` has another type**: `Dict[UInt64, ArcPointer[CompiledRegex]]`.
- The fuzzer checks all of them.

### Capture groups (PR #205)

- **`captures(pattern, text)`** finds the first match with its groups, and `CompiledRegex.captures()` does the same. The result has `group()`, `groups()`, `group_dict()`, `start()`, `end()` and `span()`, as in Python, by number or by name. It is a new function because finding the groups takes about 20 times longer than finding the match. `search`, `findall` and `Match` do not change.
- **Named groups** `(?P<name>...)` and `(?<name>...)`. They used to raise an error.
- `sub()` understands `\g<name>`, `\g<12>` and `\g<0>` in the replacement. With groups of variable width it takes about a third less time than before.
- **`sub()` raises an error if the replacement refers to a group that the pattern does not have**, as in Python. It used to insert nothing.
- The fuzzer compares every group with Python's `re`.

### No pattern classifier (PR #204)

- The lazy DFA runs every pattern except literals and runs of a class such as `[a-z]+`, which are found with SIMD. Before, `optimizer.mojo` guessed from the shape of the pattern which of the two DFAs to use, and the one it called fast was usually the slower one.
- Matching takes between 1% and 3% less time on average. `datetime_quantifiers` takes 46% less, and other patterns with quantifiers 10% to 20% less. Six of the 88 benchmarks take more, by 10% to 28%: `large_8_alternations`, `rtapi_multi_class_short`, `sub_digits`, `literal_heavy_alternation`, `optimize_extreme_quantifiers` and `flexible_phone`.
- Compiling most patterns is cheaper: `a{1000}` takes 30 us instead of 859, and an email pattern 30 instead of 71. Some small ones take up to 7 us more.
- `src/` goes from 6,360 to 5,529 lines. **Code that imports internal modules may need changes**: `regex.optimizer` and `HybridMatcher.get_complexity()` no longer exist, and `get_stats()` does not give a complexity.
- `benchmarks/compare_revisions.py` compares the speed of two revisions without the noise of where the linker puts the code. With it, 0.23.0 is about 3% faster than 0.22.1, and only three of the six benchmarks that its notes list as slower really are: `match_all_simple` (18%), `pure_dfa_dot` (13%) and `pure_dfa_dash` (10%).

## v0.23.0 (2026-12-28)

### New syntax (PRs #193, #196, #197)

These patterns used to raise an error. They now give the same results as Python's `re`, in the runtime and compile-time APIs, and the fuzzer generates them.

- **Negated classes** `\S`, `\D` and `\W`, alone or inside a class, as in `[^\S\n]`. They match one byte, so a single `\S` can split a non-ASCII character (#193).
- **Non-greedy quantifiers** `*?`, `+?`, `??` and `{n,m}?` (#196).
- **Word boundaries** `\b` and `\B`. They are ASCII only, like `\w`. `\B` matches an empty text, as in Python 3.14 (#197).

### Patterns of any size (PR #198)

- The backtracking engine is gone. It ran the patterns that compile to more than 8,192 instructions, and some of its results were wrong: `(?:ab){5000}c` found nothing in a text that has it. The lazy DFA runs them now, so `\b` and non-greedy quantifiers work in them too.
- These huge patterns are right, but usually slower than before: `a{100000}` takes 207 ms instead of 98, including its compilation.
- `\s` did not match a vertical tab in that engine (#195).

### Fixes and a smaller code base (PR #199)

- `search()` for a literal that is not in the text took quadratic time: 12 ms for 20 KB, now 1 us.
- The DFA of a pattern was never freed, about 19 KB each, not even with `clear_regex_cache()`.
- `src/` goes from 10,026 to 6,360 lines. Nothing used most of what is removed: SIMD matchers, literal searchers, the PikeVM executor, Boyer-Moore and the token constructors. The literal prefilter goes too, as both DFAs already skip to where a match can start.
- `pikevm.mojo` is split into `program.mojo` and `lazy_dfa.mojo`. **Code that imports internal modules may need changes**: `simd_matchers`, `literal_optimizer`, `prefilter`, `engine` and `nfa` no longer exist. The functions exported by `regex` and `CompiledRegex` keep their names and arguments, but `CompiledRegex.compiled_at` is gone, and `get_stats()` says `LazyDFA` where it said `NFA`.

### Published to Mojo Forge as `regex` (PRs #200, #201)

- The package is called **`regex`** in [Mojo Forge](https://forge.mojolang.org), like the module. Put that channel before `conda-forge`, where `regex` is a Python library. The code does not change.
- `regex = { git = "https://github.com/msaelices/mojo-regex.git", branch = "main" }` works in `pixi.toml`, with `preview = ["pixi-build"]`. It failed with "Could not find a recipe.yaml". Tags before v0.23.0 still fail.

### Speed

- Overall the same as 0.22.1: faster than Python's `re` on the 76 shared benchmarks and than Rust's `regex` on 66 of them, as before.
- `is_match()` for a single class takes about 20% less time, and so do some quantifiers, such as `single_quantifier_digits`.
- Six benchmarks take 14% to 39% more: `literal_prefix_long` (1.06 to 1.48 us), `pure_dfa_dot`, `predefined_digits`, `match_all_simple`, `pure_dfa_dash` and `range_digits`.

### Character codes (PR #194)

- The `CHAR_*` constants of `regex.aliases` are replaced with `char["x"]`, which is resolved when compiling. No change in behaviour or speed.

## v0.22.1 (2026-12-24)

### Results that silently differed from Python's `re`

Fuzzing against `re` showed that about 4% of random cases gave another result. After this change, 180,000 cases agree, except for the differences listed in the README.

- **Unsupported syntax now raises** instead of matching something else: `\b`, `\D`, `\W`, `\S`, backreferences, `(?i)` and other `(?...)` groups, lookarounds, `a+?`, `a++` and non-ASCII characters in a class. So do invalid patterns such as `*a`, `a**` or `a\`. **Code that used these patterns without noticing will start to fail.**
- `[áé]` and `a{2,1}` crashed the process. They raise too.
- `ab*` was read as `(ab)*`, `(ab)+` split its matches, `\d{3,}` accepted shorter runs, `^\w` matched anywhere in `findall`, `\w$` found nothing, `.*` crossed newlines and `aa` overlapped with itself.
- Classes: escapes (`[^\d]`, `[\d-]`, `[\]]`), special characters (`[a|b]`, `[(]`) and a leading `]` now work. `[a-zA-Z0-9._%]` no longer accepts `-`.
- New escapes: `\n`, `\r`, `\f`, `\v`, `\a`, `\0` and `\xhh` (ASCII).
- `a|ab` prefers the first branch, as in Python. It used to return the longest match.
- `sub()`: empty matches repeated or misplaced text, and `\1` was wrong for patterns such as `(b)-?`.

The DFA had a compiler for each pattern shape, and most of the bugs were there. They are replaced with one subset construction over the PikeVM program, which the lazy DFA and the capture groups share, so `dfa.mojo` goes from 3,486 to about 750 lines. The OnePass engine is gone, as the lazy DFA now handles `$`.

`pixi run fuzz` compares random patterns with `re`, and runs in CI.

Stable bench, 3-run medians over 92 benchmarks: 4% faster on average (geometric mean ratio 0.961) leaving out `.*`, which goes from 2 to 204 ns because it now looks for newlines. `ultra_dense_quantifiers` is 2.6x slower, as it now tries every possible start around a separator. `sub()` with variable-width groups is about 1.3x slower.

### Fewer temporary strings

`sub()` with group references writes into the result directly instead of building a string per match, which makes the `sub_group_*` benchmarks about 10% faster. Strings built with `+` now use t-strings, `String(a, b)` or `write()`, in the tests and benchmarks too.

## v0.22.0 (2026-12-23)

### Mojo 1.3.0, recursive AST and enums (PR #186)

- Moves to **Mojo 1.3.0** (pin `mojo ==1.3.0`), which is now required; stay on v0.21.0 for Mojo 1.0.0. The regex functions keep the same names and arguments. `mojo package` is deprecated, so CI builds a `.mojoc` with `mojo precompile`.
- `ASTNode` is an owned recursive value (`List[Self]` children) instead of a 560 byte handle into a leaked arena. 20,000 parses grew the process by 472 MiB before and by 4 KiB now, and sequences are no longer limited to 256 elements.
- Node kinds, range kinds, opcodes, token kinds, SIMD matcher kinds and `PatternComplexity` are enums dispatched with exhaustive `match`.
- Fixes: `|` and other empty alternations crashed the process, `\t` matched a backslash instead of a tab, and `sub()` applied a stale template when a replacement buffer was reused.
- Stable bench, 5-run medians over 88 benchmarks against 1.0.0: overall a tie (geometric mean ratio 0.984, within run-to-run noise), with 18 faster and 24 slower by more than 10%. The slowest (`*_quantifiers`, up to 1.5x) are branch alignment on a CPU with the JCC erratum: with branches aligned that group is 6% faster than before. `literal_prefix_long` is slower because of the standard library `find`.

## v0.21.0 (2026-08-01)

### `split()` (PR #182)

- New top-level `split(pattern, text, maxsplit=0)`, equivalent to Python's `re.split`: it returns the text between matches, with empty fields for adjacent, leading and trailing separators. A negative `maxsplit` performs no split, as in Python. Capture groups are not added to the result.

### Packaging and benchmark fixes for Mojo 1.0.0 (PRs #183, #184)

- `mojo package src/regex` failed under 1.0.0 with 33 errors, mostly `len()` on strings, which is now `byte_length()`. CI builds the package on every run so this cannot regress unnoticed (#184).
- The benchmark harness no longer crashes on an out-of-bounds slice when printing a median (#183).

### Stable Mojo 1.0.0 (PR #180)

- Moves off the nightly toolchain onto the released **Mojo 1.0.0**, pulling from the stable `https://conda.modular.com/max` channel (pin `mojo ==1.0.0`). The intervening development tracked the `1.0.0b3` nightlies (PRs #163, #170-#179), adapting to each breaking change; this release consolidates on the stable API surface.
- Stable-release migrations: `UnsafePointer` -> `Pointer`, `alloc` -> `unsafe_alloc`, negative slice indices removed (`[byte=1:-1]` -> explicit length), `get_static_string` removal (the comptime `_Global` slot name is built via `StaticString` concatenation), and a scalar rewrite of `classify_range_kind`'s complex-alnum detection so comptime char-class specialization keeps working under 1.0.0's stricter comptime interpreter (its `StringSlice` substring scan over-read a 16-byte chunk past short classes). Runtime classification is unchanged. 389 tests pass, zero compiler warnings.

### Comptime regex: compile-time pattern specialization (PRs #167, #168, #169)

- New `regex.comptime_regex` module: pass the pattern as a comptime parameter (`search["hello"](text)`, plus `match_first` / `findall`) and the parser and DFA compiler run inside Mojo's comptime interpreter, embedding the automaton in the binary. Matching needs no runtime compilation, no pattern hashing and no cache probe; the engine is materialized once per pattern per process into a `_Global` slot. Invalid patterns fail the build via `comptime assert`; anything the DFA compiler rejects transparently falls back to the runtime engine with identical semantics.
- The compile-time envelope covers everything the DFA accepts: literals, anchors, quantifiers, alternations, and (via #168) char classes (`[0-9]+`, `[^abc]+`), shorthands (`\d`, `\w`), wildcards, bounded quantifiers (`[0-9]{3}`) and multi-class sequences (`[a-z]+[0-9]+`), verified across a 16-pattern matrix. Unlocking char classes required a comptime `use_matcher_cache: Bool = True` parameter on `compile_dfa_pattern`: with `False`, SIMD matchers are constructed directly via the new `create_character_class_matcher` instead of the `_Global` cache, whose FFI call is a hard comptime-interpreter error.
- Measured in the bench suite (PR #169 adds paired `ct_*` vs `rtapi_*` benchmarks; stable mode, 3-run medians, load < 2): short-text literal search **36 vs 53 ns/op (1.5x)**, short-text char class **49 vs 93 ns/op (~1.4-1.9x, runtime side noisy)**, long-text literal **546 vs 556 ns/op (parity, walk-dominated as expected)**, short multi-class **parity within noise**. The win is the per-call pattern-hash + cache-probe elimination (~17 ns), decisive when inputs are short. The runtime path is provably unchanged by #168: a normalized objdump diff of `bench_engine` shows identical instruction counts and opcodes, differing only in source-line immediates on assert paths.
- Design doc and verified experiments in `proposals/comptime-regex.md` (PR #166). 389 tests pass, zero warnings.

### Mojo 1.0.0b3.dev2026062806 + AnyOrigin to UntrackedOrigin migration (PR #163)

- Bumps the pinned nightly and adapts to three breaking changes: struct fields may no longer expose `AnyOrigin`, `alloc` / `_Global.get_or_create_ptr` now return `*UntrackedOrigin` pointers, and `fn` is fully removed. AST/pointer types move to `UntrackedOrigin`; the string-slice family stays on `AnyOrigin` (only origin `String` still implicitly converts to). All 377 tests pass, zero compiler warnings.

### Playground modernization + latent simd_matchers factory bug (PR #161)

- Fixes `Int` vs `UInt8` type errors in the `create_*_matcher` range-factory functions (latent: imported but never instantiated by tests) and modernizes the playground examples for current Mojo.

### Compiler-tracked match lifetimes (PRs #159, #160)

- `LiteralInfo.node_ptr` becomes a safe origin-tracked borrow (`Optional[Pointer[..., node_origin]]`), and `Match[origin]` / `MatchList[origin]` are parameterized on the backing-text origin, threaded from the public API through every engine. A `Match` can no longer outlive the text it points into; the compiler enforces what a docstring used to ask for.

### Toolchain bumps: 1.0.0b2 and 1.0.0b3 nightlies (PRs #155, #157, #158)

- Migrates the deprecated `StringSlice(ptr=..., length=...)` constructor to `unsafe_from_utf8` behind a new `imm_slice_from_ptr` helper (#155), renames `as_any_origin()` to `as_unsafe_any_origin()` and makes implicit any-origin pointer conversions explicit (#157), and takes a no-source-change nightly bump (#158). Warning-free builds throughout.

### Recover hot-path perf regressions under mojo 1.0.0b1 (PR #154)

- 1.0.0b1 turned CPU bounds checks on by default for stdlib collections; the literal-search inner loops paid them per byte. Indexing through a hoisted `unsafe_ptr()` in `verify_match`, the two-byte `simd_search` probe and the two-way scan loops, plus two DFA fixes on the bounded-quantifier path, recovers most of it: `pure_dfa_paren` 110 -> 67 ns, `optimize_extreme_quantifiers` 86 -> 57 ns.

## v0.20.0 (2026-05-18)

### Compatibility with mojo 1.0.0b1 (PR #152)

- Pins the toolchain to `mojo ==1.0.0b1` (up from `>=0.26.1,<0.27`). All 377 tests pass; no API changes.
- Heads-up on perf: full `bench_engine` 3-median geomean is **~13% slower** than v0.13.0 on the same hardware (single-run inter-bench variance turned out to be high, so the earlier 7% number from a single run was optimistic). Attribution work in #153 confirms the regression is mojo-1.0.0b1 codegen, not the source adaptations: with the `Optional[UnsafePointer]` migration reverted the regression deepens to ~26%, so the migration actually *recovers* about half. Several DFA-routed patterns are 1.4-2.2x slower individually; a few are 10-25% faster. If you're on the perf-critical path, stay on v0.13.0 / mojo 0.26.x until upstream codegen catches back up.

## v0.13.0 (2026-05-01)

### Two-byte memchr-style SIMD scan in simd_search (PR #148)

- `simd_search` previously compared each text byte to `pattern[0]` and called `verify_match` on every hit. For `"hello"` on alphabet text every `'h'` triggered a verify, dominating the inner loop on long no-match prefixes.
- New scan loads two SIMD chunks per iteration: one at `pos` and one at `pos + (pattern_len - 1)`, ANDing the byte-equality results. Only positions where both the first and last bytes match advance to `verify_match`. Discrimination factor is roughly the alphabet size (~26x fewer verifies on alphabet text), so the loop becomes bound by the SIMD scan rather than per-hit verification. `pattern_len == 1` now dispatches to the existing `simd_find_byte` SIMD memchr helper instead of a scalar fallback. The dead `_search_short_pattern` was removed.
- Stable bench (full 80-bench geomean post-change vs pre-change): **1.089x faster**. Targeted benches (3-median verified): `literal_match_long` 9169 → 565 ns (**16.2x**), `literal_match_short` 927 → 83 ns (**11.1x**), `optimize_extreme_quantifiers` 628 → 76 ns (**8.2x**), `sub_digits` 132 → 94 us (1.41x), `toll_free_simple` 15.0 → 11.2 us (1.34x). Apparent single-run regressions on `toll_free_complex`, `sub_char_class`, `dfa_dot_phone`, `simple_phone` all returned equal-or-faster on 3-median re-runs.
- vs Rust on the targeted bench: `literal_match_long` was 2.6x slower; with this change Mojo (565 ns) is **6.5x faster** than Rust (3679 ns) on the same machine state. The published v0.13.0 numbers reflect a fresher Rust toolchain (~1.5x faster than the v0.12.0 measurement) so the headline ratio is closer; the underlying Mojo improvement is the same.

## v0.12.0 (2026-04-26)

### Route fixed-bounded literal quantifiers to DFA + fix O(N^2) literal findall (PR #147)

- Two coordinated fixes that close `optimize_extreme_quantifiers` (the worst remaining Mojo-vs-Rust gap, 11.7x slower) and a latent O(N^2) DFA bug they exposed.
- **DFA `match_all` O(N^2) fix**: when `is_pure_literal` was True, `match_all` fell through to the generic loop that calls `_try_match_at_position` per byte. Each call ended up in `simd_search`, which scans from `pos` to end of text — so on non-matching input the outer `pos += 1` loop rescanned the whole remaining tail every iteration. Added a literal fast path: a single forward `simd_search` loop that advances past each match by `pattern_len`. One pass, O(N).
- **Routing extension**: patterns like `a{1}b{2}c{3}d{4}e{5}f{6}g{7}h{8}` were classified MEDIUM/NFA even though they expand to a fixed-width literal the DFA already handles. Extended `_is_literal_sequence`, `_extract_literal_chars`, and the inline literal check in `_analyze_group` to accept `ELEMENT`s with `min == max <= MAX_LITERAL_QUANT_REPETITIONS = 10` (cap matches the existing `_classify_quantifier` SIMPLE cap; longer fixed quantifiers stay MEDIUM/NFA).
- Stable best-of-3: `optimize_extreme_quantifiers` 2427 → 382 ns (**6.35x**, closes the 11.7x Mojo-vs-Rust gap to ~2.0x), `pure_dfa_dash` 1231 → 117 ns (**10.5x**, the latent O(N^2) bug was hurting this one too), `sub_literal` / `range_alphanumeric` / `datetime_quantifiers` small but real wins. Mojo-vs-Rust geomean 3.44x → 3.86x (+12%).

### Shrink OnePass NFA runtime: SoA + Int16 transitions (PR #146)

- The hot `OnePassNFA.match_first` per-byte loop touched a 2576-byte `OnePassState` per step (512B `nfa_set` + 8B/cell transitions + flags), busting L1 for any pattern with more than ~12 states. Refactored the runtime layout into struct-of-arrays: `transitions: List[InlineArray[Int16, 256]]` (512B/state, 4x denser; state ids fit in `Int16` since `ONEPASS_MAX_STATES = 512`), `is_match_flags` / `is_end_match_flags` as parallel `List[Bool]`. The cold compile-time `nfa_set` is dropped from runtime entirely, along with the unused `program` field on `OnePassNFA`.
- For `phone_validation` (27 OnePass states), pre-change working set was 27 × 2576 ≈ 70KB (busts L1); post-change ≈ 14KB (fits in L1).
- Stable best-of-3 vs v0.11.0 main: `phone_validation` 18.1 → 15.4 ns (1.18x), `literal_match_short` 703 → 464 ns (1.51x), `literal_match_long` 6.55 → 4.44 us (1.48x), `sparse_email_findall` 1.19 us → 856 ns (1.39x), `large_8_alternations` 53.6 → 44.7 us (1.20x), `sub_digits` 82.6 → 70.3 us (1.18x). Geomean across 80 benches +2.5% (W/L/N 21/14/45). Top losses are 5–18% on small sub-µs benches where code-layout side effects exceed the OnePass win.

## v0.11.0 (2026-04-17)

### Perf deep-dive: range-path find_first + precomputed OnePass end-anchor (PR #145)

- Two independent hot-path wins from a profiling pass.
- **Range fast path in `CharacterClassSIMD.find_first_nibble_match`**: for 1/2/3-range character classes (`[0-9]`, `[a-z]`, `[a-zA-Z]`, `[a-zA-Z0-9]`, `\d`, `\w`, ...), the previous code always went through the nibble-table `pshufb` scan (2x `_dynamic_shuffle` + AND + cmp per 32-byte chunk). Contiguous byte ranges can use one unsigned subtract + one range compare per chunk — ~2x fewer SIMD instructions. Mirrors the existing specialization in `count_consecutive_matches`.
- **Precompute OnePass end-anchor fixup per state**: `OnePassNFA.match_first` previously ran `_fire_end_anchor(nfa_set, text_len)` for every `$`-anchored match — and the method took `nfa_set` (SIMD[uint8, 512] = 512 bytes) **by value**, copying the whole state set to the stack per call on top of doing a DFS closure walk. The answer is fully determined by the state's `nfa_set` and the program graph, so precompute it at `compile_onepass` time and store a `Bool is_end_match` on `OnePassState`. Match-time fixup is now a single byte load.
- Measurements (best-of-3 vs v0.11.0 baseline): `phone_validation` **315 → 28 ns (11.2x, now faster than Rust's `regex`)**, `predefined_digits` 874 → 421 ns (2.08x), `sparse_phone_search` 6044 → 3238 ns (1.87x), `range_digits` 596 → 342 ns (1.74x), `multi_format_phone` 150 → 95 μs (1.58x), `complex_email` 8.2 → 5.5 μs (1.50x), `range_lowercase` 368 → 266 ns (1.38x). Full-bench geo vs Rust lifted from 2.93x to ~3.16x; vs Python from 21.7x to ~23.8x.

### Pattern + repl identity cache for module-level `sub()` (PR #144)

- Closes the remainder of issue #142. Module-level `sub(pattern, repl, text)` re-did `hash(pattern)`, `_has_group_refs(repl)`, and `_parse_repl_template(repl)` on every call even when the caller passed the same `StaticString` pointers each time. Adds a one-slot `_LastSubCache` keyed on pointer-identity `(address, byte_length)` of pattern and repl: on hit, reuse the cached `hash(pattern)` and the parsed `_ReplSegment` template. `_sub_impl` split into a wrapper + `_sub_impl_with_repl` so the module-level `sub()` can feed in the cached template without recomputing per call.
- Microbench (best of 5, module-level `sub()`, whole-text match): ES `(\d{3})(\d{2})(\d{2})(\d{2})` **559 → 192 ns (2.9x)**, US `(\d{3})(\d{3})(\d{4})` **535 → 166 ns (3.2x)**. Module-level path now nearly ties method-level `compiled.sub()` (180 ns) for the smith-phonenums `StaticString` usage.

### Precompute fixed-width `sub()` metadata; short-circuit whole-text matches (PR #143)

- Closes half of issue #142 (smith-phonenums `format_number` bottleneck). For `sub()` on patterns that are concatenated fixed-width `(\d{N})` capture groups, `CompiledRegex` now precomputes per-match offsets/widths at construction time and `_sub_impl` short-circuits whole-text matches without invoking the regex engine.
- Three fixes in one: (1) pattern parsing + offset/width computation moved from per-`sub()`-call to once-at-compile-time; (2) short-circuit condition `text_len == total_width and count != 1 or count == 0` (parses as `(text_len == total_width and count != 1) or count == 0`) didn't fire for the target `count=1` case — fixed to fire whenever `text_len == total_width`; (3) the old fast path produced garbage output on non-matching text of the right length (latent correctness bug) — now validates digit-ness and returns text unchanged when it doesn't match.
- Microbench (best of 5): ES `(\d{3})(\d{2})(\d{2})(\d{2})` **559 → 180 ns (3.1x)**, US `(\d{3})(\d{3})(\d{4})` **535 → 150 ns (3.6x)**. Full `bench_engine` symmetric best-of-4 vs main: geo 1.042x, W/L/S 17/0/63; `sub_char_class` 1.18x, `sub_group_word_swap` 1.14x, `sub_digits` 1.10x.

### Hoist redundant `ast.get_value()` call in NFA `_match_range` (b0179a0)

- `RANGE_KIND_COMPLEX_ALNUM` and `RANGE_KIND_OTHER` paths called `ast.get_value()` twice per character in the backtracking-NFA inner loop: once in the `elif` condition (coerced to Bool), once inside the branch to unwrap. `get_value` itself is not trivial (double pointer indirection + `Span`/`StringSlice`/`Optional` construction), and LLVM can't dedup through the `self.regex_ptr[]` indirection. Rewrote as `var opt = ast.get_value(); if opt: ...` to bind the first call's result and reuse it. Micro-cleanup; only affects patterns routing to backtracking NFA with custom bracket classes.

### OnePass NFA engine for `$`-anchored patterns (PR #140)

- Adds a OnePass NFA in `src/regex/onepass.mojo` for patterns where at every state, for every input byte, at most one forward transition fires. Such patterns run in O(n) per byte with no backtracking, no state-set tracking, and no per-call setup. Unlike LazyDFA it compiles all transitions ahead of time and correctly handles `$` (keeps `OP_END_ANCHOR` in the set, fires it only at `pos == text_len`), so it fills the niche LazyDFA declines. `NFAMatcher` dispatches to OnePass whenever the pattern has `$` and the program is one-pass; LazyDFA stays preferred for `$`-free patterns where its first-byte SIMD prefilter wins.
- `phone_validation` `^\+?1?[\s.-]?\(?([2-9]\d{2})\)?[\s.-]?([2-9]\d{2})[\s.-]?(\d{4})$` (5x median): backtracking NFA 1.76 us → OnePass 0.25 us (**6.92x faster**). Full `bench_engine` geom mean **1.09x** across 80 benchmarks (44 wins / 28 losses / 8 similar). Compile-time hash in `_hash_set` also rewritten from a 64-deep serial FNV-1a chain to a SIMD XOR-reduction over uint64 lanes (58 ns → 8 ns on the hash itself).

### Single-byte required-literal memchr prefilter for findall (PR #139)

- Patterns like `[a-zA-Z0-9._%+-]+@[...]\.[...]` (email) or `\d{3}-\d{3}-\d{4}` (phone) have a rare required byte (`@` or `-`) outside the first-element character class. Rust's prefilter memchr-scans for it; Mojo did not. Adds `simd_find_byte` (memchr-style SIMD scan), `_find_rare_required_byte` (top-level AST walker), and a `_match_all_required_byte` fast path on `HybridMatcher` that does memchr → backward-scan to candidate match start → `dfa.match_first`.
- Measurements (3x median): `sparse_email_findall` **~160x faster** (199 us → 1.25 us; previously 167x slower than Rust, now within ~5%); `simple_phone` **4.4x faster** (155 us → 35 us). Full bench geom mean vs main: **1.32x** across 80 benchmarks, with broad wins on phone and quantifier patterns that have rare separator bytes.

### Two-way unroll of count_consecutive_matches SIMD loops (PR #138)

- The SIMD loops in `CharacterClassSIMD.count_consecutive_matches` for contiguous-range character classes had a tight dependency chain per iteration (load → sub → min → eq → reduce_and). Unrolling two chunks per iteration lets LLVM schedule the two chains in parallel, doubling effective throughput on long all-matching runs. Applied to the single-range (`[a-z]+`, `[0-9]+`), 2-range (`[a-zA-Z]+`), and 3-range (`[a-zA-Z0-9]+`) paths, all deduped behind `@always_inline` helpers (`_in_range_1/2/3`, `_first_false`, `_first_false_in_two`).
- Measurements (3x median): `range_lowercase` `[a-z]+` **7.77x faster** (1.65us → 0.21us), `range_alphanumeric` `[a-zA-Z0-9]+` **3.1x faster** (2.08us → 0.67us), `range_digits` `[0-9]+` 1.4x faster. `range_lowercase` was ~33x slower than Rust before this change; after, ~5x.

### `--dev` and `--filter` flags for bench_engine (PR #137)

- Added two CLI flags to `bench_engine.mojo` for fast dev iteration. `--dev` switches sample budget from 10ms to 1ms and per-bench target from 500ms to 50ms (noisier, for directional signal only). `--filter=<substr>` runs only benchmarks whose name contains the substring. Flags compose: `--dev --filter=sub_` runs the sub() subset in ~8 s vs ~4 min for a full stable run. Added `CLAUDE.md` at project root and expanded `benchmarks/BENCHMARKING_GUIDE.md` to document the iteration workflow.

### Inline match_next dispatchers and pre-allocate MatchList in findall (PR #136)

- Added `@always_inline` to `DFAEngine.match_next`, `NFAEngine.match_next`, and `PikeVM.match_next` so the dispatch chain from `HybridMatcher` (already inlined) collapses end-to-end.
- Pre-allocated `MatchList` capacity in all 6 `match_all` entry points based on text length (`text_len >> 7` when `text_len >= 1024`, else lazy default), avoiding 5-7 reallocations on long-text findall.
- Vs baseline: 39 wins / 24 losses / 17 similar over 80 benchmarks, geom mean **1.060x**. sub() operations: clean 8/0 win, geom **1.28x**. Top wins: `deep_nested_groups_depth4` **2.95x**, `complex_group_5_children` 1.70x, `sub_group_phone_fmt` 1.62x, `simple_phone` 1.60x, `dfa_simple_phone` 1.56x, `sub_group_word_swap` 1.53x, `sub_digits` 1.49x, `multi_format_phone` 1.49x, `dfa_dot_phone` 1.48x, `complex_email` 1.46x.
- A Dict-keyed LazyDFA state lookup was also implemented and benchmarked, but reverted: net-neutral overall and slightly negative on the NFA path, reproducing PR #123's original conclusion.

### Precompute pattern properties, eliminate string ops from match paths (PR #135)

- Replaced runtime `endswith`, `startswith`, `len` calls on `self.pattern` with precomputed Bool/Int fields set once at construction. `nanpa_search` **17.9x faster**, `sub_whitespace` **1.49x**, `nanpa_findall` **1.42x**, `sparse_phone_search` **1.36x**, `multi_format_phone` **1.33x**. Also increased benchmark `MIN_SAMPLE_NS` from 1ms to 10ms for more stable sub-microsecond measurements.

### Use ref instead of copy for ASTNode in NFA match methods (PR #133)

- Replaced ~550-byte `ASTNode` copies with `ref` bindings in all 4 public NFA match methods (`match_all`, `match_first`, `match_next`, `match_next_with_groups`). Inlined `Match` temporaries directly into list appends. `findall` **2.6-2.9x faster**, free functions (`search`, `findall`, `match_first`) **1.6x faster**.

### Skip lazy DFA for $ anchor patterns, apply cache pointer to all free functions (PR #132)

- The lazy DFA's cached `is_match` flag is position-dependent for `$` anchor patterns, causing incorrect matches when the cache is shared. Fix: detect `OP_END_ANCHOR` at `LazyDFA` construction and skip lazy DFA for those patterns. With this fix, `_compile_and_cache` pointer applied to `match_first`, `search`, and `findall` — eliminating `CompiledRegex` copy from Dict cache on every call. `phone_validation` regresses (59x, falls to NFA) but 9 other benchmarks gain 1.1-1.2x.

### Eliminate CompiledRegex copy in sub() via cache pointer lookup (PR #127)

- `sub()` copied the entire `CompiledRegex` out of the Dict cache on every call (2.5µs copy overhead). Now uses `_compile_and_cache()` returning an `UnsafePointer` into the cache. `sub()` per call: 36,632ns -> 1,125ns (**33x faster**), now within 1.4x of `compiled.sub()`.

### Multi-range SIMD scan for [a-zA-Z0-9]+ and similar patterns (PR #126)

- Added multi-range SIMD path to `count_consecutive_matches` for character classes with 2-3 contiguous sub-ranges. Uses SIMD unsigned subtraction + OR across all ranges instead of scalar lookup. `range_alphanumeric` **9x faster** (0.025ms -> 0.003ms), flipped from 1.4x slower than Python to ~4.7x faster. Zero regressions on single-range benchmarks. Python win rate: 96% -> 97%.

### Increase PikeVM MAX_STATES to 512: enable lazy DFA for NANPA patterns (PR #124)

- The US NANPA area code pattern (290 PikeVM instructions) exceeded `MAX_STATES=128` and fell back to the backtracking NFA, 28x slower than Python. Bumping to 512 enables the lazy DFA which produces only 11 cached states. `nanpa_match_first` **94,579x faster** (3.594ms -> 0.000038ms), now **6.1x faster than Python** and **1.3x faster than Rust**. `nanpa_findall` **273x faster**, now 8x faster than Python. Added NANPA benchmarks to all 3 engines.

### Cache DFA dispatch condition and inline LazyDFA helpers (PR #122)

- M5: Replaced 6 occurrences of `self.dfa_matcher and self.complexity.value == PatternComplexity.SIMPLE` with a cached `_use_dfa` Bool field. `DFAMatcher` now conforms to `Boolable`.
- M6: Added `@always_inline` to 4 LazyDFA helpers (`_compute_transition`, `_get_or_create_state_for_pos`, `_find_or_create_state`, `_has_match_in_set`). `_add_state` is recursive and cannot be inlined.
- **64/77 benchmarks show >10% speedup.** Lazy DFA patterns (`flexible_phone` 2.2x, `multi_format_phone` 1.7x, `alternation_quantifiers` 1.9x, `simple_phone` 2.4x, `match_all_digits` 2.4x). LLVM was NOT inlining the LazyDFA helpers before.

### Fix large alternation (7+ branches) failing to match full pattern (PR #121)

- Root cause: `UInt8` overflow in `ASTNode.children_indexes`. Patterns with > 255 AST nodes (like the US NANPA area code pattern with 303 nodes) silently corrupted child indices, producing a 1-byte match instead of the full pattern. Fix: widened indices from `UInt8` to `UInt16` (`SIMD[uint16, 256]`), supporting up to 65535 AST nodes. Added `_has_nested_alternation` defense-in-depth in the optimizer.

### Skip per-character _create_range_matcher indirection (PR #119)

- For `RANGE_KIND_OTHER` patterns, `_match_range` called `_match_with_simd_or_fallback` -> `_create_range_matcher` per character, but `_create_range_matcher` returns `None` for all bracket patterns. Now goes directly to `ast._is_char_in_range_by_code`. Removed dead `_match_with_simd_or_fallback`.

## v0.10.0 (2026-04-11)

Performance tuning release. Mojo vs Rust win rate improved from 57% to 64%.

### Fix 3+ way alternation with character classes failing to match (PR #118)

- Fixed bug where patterns like `3[02]|40|[68]9` failed to match. The prefilter extracted a literal from one alternation branch (`"40"`) and rejected matches from other branches (`"30"` matching `3[02]`). Fix: skip prefilter creation when the pattern contains alternation (`|`).

### Inline match_next dispatch chain and _apply_quantifier_simd (PR #117)

- Added `@always_inline` to `HybridMatcher.match_next` and `CompiledRegex.match_next` (the most-used dispatch path for `search`, `sub`, `test`). Added `@always_inline` to `_apply_quantifier_simd`. The other 6 NFA recursive dispatch functions cannot be inlined due to mutual recursion with `_match_node`.

### Extract shared nibble table builder and SIMD scan (PR #116)

- `build_nibble_tables()` and `find_first_in_nibble_tables()` extracted into `simd_ops.mojo` as shared free functions. Both `CharacterClassSIMD` and `LazyDFA` now delegate to them, removing ~50 lines of duplicated nibble table logic. Removed redundant `SIMD_WIDTH` from `pikevm.mojo`.

### SIMD nibble scan for LazyDFA first-byte prefilter (PR #115)

- LazyDFA first-byte filter previously checked `first_byte_filter[text_ptr[pos]]` one byte at a time. Now builds nibble lookup tables at construction and uses SIMD `_dynamic_shuffle` to scan 16/32 bytes per iteration via `_find_first_candidate()`. Added 4 sparse-match benchmarks (~1 match per 2KB). `sparse_flex_phone_findall` (lazy DFA path): 330x faster than Python, 18x faster than Rust.

### Deep sub() optimization: CompiledRegex.sub, pre-parsed template, match bypass (PR #113)

- Added `CompiledRegex.sub()` method to bypass the regex cache lookup for callers with an already-compiled regex. `sub()` refactored into `_sub_impl(compiled, repl, text, count)`.
- Pre-parsed replacement template: `_parse_repl_template()` runs once per `sub()` call producing `List[_ReplSegment]`. Per-match interpolation walks the template via `unsafe_ptr()` without re-scanning repl.
- Full-string match bypass: when `len(text) == total_match_width` for fixed-width `\d{N}` patterns, skip DFA execution entirely. `sub_group_phone_fmt` 20% faster, `sub_group_date_fmt` 24% faster vs baseline.

### Optimize sub() internals (PR #112)

- Replaced all runtime `ord()` calls in sub-related functions with comptime `CHAR_*` constants. Added `@always_inline` to `_has_group_refs`, `_detect_fixed_width_groups`, `_interpolate_groups`. Batched literal runs in interpolation instead of one-byte appends. Hoisted group offset computation out of the per-match loop. `sub_literal` 23% faster, `sub_group_date_fmt` 7% faster.

### DFA fast path for sub() on fixed-width capture groups (PR #110)

- When all capture groups are fixed-width `\d{N}` segments, `sub()` now skips the NFA entirely and computes group boundaries via pointer arithmetic. Uses `_detect_fixed_width_groups()` to analyze pattern structure at call time, then `compiled.match_next()` (DFA/lazy-DFA) for position finding + `_interpolate_fixed_groups()` for substitution.
- Added 3 group-reference benchmarks (`sub_group_phone_fmt`, `sub_group_date_fmt`, `sub_group_word_swap`). Fixed-width path beats Python 2.8-3.2x and Rust 1.5-1.9x on phone number formatting.

### Capture group extraction and group-reference interpolation in sub() (PR #108)

- `sub()` now supports `\1`..\`\9` backreferences in replacement strings, matching Python's `re.sub` behavior. Parser assigns 1-based `group_id` to capturing groups. NFA `_match_group` tags `Match` objects with group IDs. New `match_next_with_groups()` returns group captures. `_interpolate_groups()` uses `InlineArray` indexed lookup for O(1) per backreference.
- Optimized `sub()`: split into two loop paths (group-aware vs fast) to avoid group machinery when no backreferences are used. `match_next_with_groups` uses literal prefiltering. Early return for empty text.

### sub() comparison benchmarks and pre-allocation fix (PR #106)

- Added 5 `sub()` benchmarks with equivalent logic across Mojo, Python, and Rust (`sub_literal`, `sub_digits`, `sub_char_class`, `sub_whitespace`, `sub_limited_count`). vs Python: 5/5 wins (1.2x-8.4x faster). vs Rust: 2 wins, 3 losses.
- Pre-allocated result `String` in `sub()` with `capacity=text_len + 64` to reduce reallocations on replacement-heavy patterns.

### Eliminate per-match String copies in DFA/NFA hot paths (PR #105)

- DFA `_try_match_at_position` called `get_pattern()` on every literal match attempt, copying `self.literal_pattern` (heap allocation). Now accesses the field directly.
- NFA `match_all`/`match_next` called `get_pattern().as_bytes()` in the literal prefilter loop. Added `_get_search_literal_bytes()` returning a zero-copy `Span[Byte]` view.

### Precompute range classification tag on ASTNode (PR #104)

- Added `range_kind: Int` field to `ASTNode` with 8 classification constants, computed once at AST build time by `classify_range_kind()`. Replaces per-character string comparison chains in `_match_range` and `_apply_quantifier_simd` (up to 5 equality checks + `startswith`/`endswith`/`in` per char) with a single integer switch. Extracted `_quantifier_negated_loop` and `_quantifier_range_loop` helpers (net -14% code in nfa.mojo). Moved `COMPLEX_CHAR_CLASS_THRESHOLD` to ast.mojo as shared constant.

### `re.sub()` pattern substitution (PR #103)

- Added `sub(pattern, repl, text, count=0)` function equivalent to Python's `re.sub()`. Replaces all non-overlapping matches of `pattern` in `text` with `repl`. Optional `count` parameter limits the number of replacements. Handles zero-length matches by advancing one byte to avoid infinite loops.

### Inline NFA per-character range checks (PR #102)

- Replaced per-character `get_digit_matcher()`/`get_word_matcher()`/`get_whitespace_matcher()`/`get_alnum_matcher()`/`get_alpha_matcher()` Dict lookups in `_match_digit`, `_match_word`, `_match_space`, and `_match_range` with direct O(1) comptime `CHAR_*` constant comparisons, matching the pattern already used by `ast.is_match_char`.

### `StringSlice` pattern in the public API (PR #99)

- `compile_regex`, `match_first`, `search`, `findall` now take `pattern: ImmSlice`, matching the `text: ImmSlice` signatures from PR #95.
- Regex cache rekeyed from `Dict[String, CompiledRegex]` to `Dict[UInt64, CompiledRegex]` on `hash(pattern)`. Cache hits allocate zero Strings (hash + probe + byte-compare against `cached.pattern`). On the astronomically rare 64-bit hash collision we fall through to a fresh compile.

### `NFAMatcher` lazy DFA initialization fix (PR #98)

- `NFAMatcher.__init__`/`__copyinit__` now use `init_pointee_move` instead of `self._lazy_dfa_ptr[] = LazyDFA(...)`, which was move-assigning into uninitialized `alloc` storage and crashing nondeterministically at process exit. Collapsed the `(ptr, _has_lazy_dfa: Bool)` pair into a single nullable `_lazy_dfa_ptr`.
- `@always_inline` on the `is_match` trampoline (`CompiledRegex` -> `HybridMatcher` -> `DFAMatcher` -> `DFAEngine`), so a 16-byte `ImmSlice` through four call levels folds into the one-byte fast path.
- `pixi run test` switched from `mojo run` to `mojo build -debug-level=line-tables` + execute for symbolicated stack traces on CI crashes.

### `StringSlice` text parameter in the matcher chain (PR #95)

- The whole matcher chain (`match_first`/`search`/`findall`, `CompiledRegex`, `HybridMatcher`, `DFAMatcher`/`NFAMatcher`, `DFAEngine`/`NFAEngine`/`PikeVMEngine`/`LazyDFA`, and shared SIMD helpers) now takes `text: ImmSlice` instead of `String`. Callers no longer allocate to hand over a literal or slice.
- `Match` stores a single byte pointer instead of `UnsafePointer[String]`, keeping the struct at 32 bytes so `MatchList` iteration stays cache-friendly.
- `is_match` is `@always_inline` end-to-end through the four-level trampoline, so the 16-byte slice folds into the one-byte-read fast path.
- Removed redundant `__str__`/`__repr__` on `Regex`, `ASTNode`, `PatternComplexity` (covered by `Writable`).
- Results (best-of-3, 65 engine benchmarks, 39 faster >5%, 4 slower >5%, average **-11.49%**): `is_match_*` -65%/-68% (~4 µs -> ~1.3 µs), `quad_quantifiers` -38%, `range_quantifiers` -24%, `dfa_dot_phone` -22%, `flexible_datetime` -21%, `ultra_dense_quantifiers` -20%.

### DFA inner loop optimization (PR #94)

- **Unsafe state access**: Use `unsafe_ptr()` for direct state array access in
  `_try_match_at_position` hot loop, bypassing List bounds checking.
- **Removed redundant bounds checks**: `get_transition` no longer checks
  `char_code >= 0 && < 256` (always true for uint8 input). Removed repeated
  `current_state < len(self.states)` checks inside the loop (was 3x per iteration).
- Key results: DFA findall benchmarks 1.3-1.8x faster.
  - `ultra_dense_quantifiers`: **1.8x faster**
  - `grouped_quantifiers`: **1.6x faster**
  - `dense_quantifiers`: **1.5x faster**
  - Mojo vs Rust: 57% -> **64% win rate** (36/20).

### SIMD range comparison for character classes (PR #93)

- **Contiguous range fast path**: `count_consecutive_matches` now uses SIMD unsigned
  subtraction + `min` + `eq` to check SIMD_WIDTH (32) bytes per iteration for
  contiguous byte ranges (e.g., `[a-z]`, `[0-9]`, `[A-Z]`).
- **`range_start`/`range_end` fields**: `CharacterClassSIMD` tracks whether the
  character class is a contiguous range, enabling the SIMD fast path at construction.
- Non-contiguous classes keep the scalar 4-way unrolled lookup table path.
- Key results:
  - `range_lowercase`: was 2x slower than Python, now **9.4x faster** (8x absolute speedup).
  - Overall vs Python: 97% -> **100% win rate** (61/0).

## v0.9.0 (2026-04-02)

PikeVM and lazy DFA release. Mojo vs Python win rate improved from 85% to 97%
(59 wins, 2 losses out of 61 benchmarks). Mojo vs Rust improved from 41% to 57%.

### PikeVM engine (PRs #86, #88, #89)

- **Thompson NFA simulation**: New PikeVM engine tracks all NFA states simultaneously
  instead of backtracking. Compiles AST to flat bytecode (BYTE, CLASS, SPLIT, JUMP,
  MATCH, etc.) and simulates using fixed-size `InlineArray[Int, 128]` state lists
  and `SIMD[DType.uint8, 128]` dedup vectors. Zero per-step heap allocations.
- **First-byte prefilter**: Extracts which bytes can start a match from the epsilon
  closure of state 0. Skips ~95% of positions for patterns like `\(?\d{3}\)?`.
- **Integration**: `NFAMatcher` routes `match_first` through PikeVM when available
  (programs <= 128 instructions). Search/findall use PikeVM with prefilter when
  NFA has no literal optimization or `.*` fast paths.
- **`\s`/`\d`/`\w` in bracket ranges**: PikeVM correctly expands escape sequences
  inside `[...]` (e.g., `[\s.-]`), which `_expand_character_range` doesn't handle.

### Lazy DFA (PR #91)

- **Cached state transitions**: Builds DFA states on-the-fly from PikeVM bytecode.
  Each unique NFA state set becomes a cached DFA state with a 256-entry transition
  table. After warmup (~20 bytes), most transitions hit cache for O(1) per byte.
- **Interior mutability**: Uses `UnsafePointer[LazyDFA]` for cache mutation through
  non-mut `self` (required by `RegexMatcher` trait). Proper `__del__` for cleanup.
- **No eviction**: State list grows freely (typically 10-50 states, ~2KB each).
  Avoids unsafe mid-match eviction that could invalidate live state IDs.
- Key results:
  - `flexible_phone`: **22.5x faster** than Python, **0.6x vs Rust**
  - `multi_format_phone`: **76.4x faster** than Python, **0.6x vs Rust**
  - `phone_validation`: **14.6x faster** than Python

### Lazy DFA hot path inlining (PR #92)

- **`@always_inline` on hot path**: Added `@always_inline` to `LazyDFA.match_first`,
  `match_next`, `match_all`, and `_run_lazy`. Eliminates function call overhead
  that dominated short-input benchmarks.
- **Unchecked state access**: Use `unsafe_ptr()` for direct state array access in
  `_run_lazy` inner loop, bypassing List bounds checking.
- Key results:
  - `phone_validation`: was 1.2x slower than Python, now **14.3x faster**. Now **1.2x faster than Rust**.
  - `flexible_phone` vs Rust: was 4.4x slower, now **1.7x faster**.
  - `multi_format_phone` vs Rust: was 8.1x slower, now **1.4x faster**.
  - Overall vs Python: 91% -> **97% win rate**. vs Rust: 41% -> **57% win rate**.
- **Benchmark parser fix**: `parse_mojo_output.py` regex now handles scientific
  notation (e.g., `3.97e-05`), previously silently dropping sub-microsecond results.

### `.*` last-literal optimization (PR #90)

- **`rfind` for last-literal search**: `_find_last_literal` used repeated forward
  `twoway_search` (O(N * occurrences)). Replaced with `String.rfind` for single-pass
  O(n) reverse scan.
- `required_literal_short` (`.*@example\.com`): **39x faster**, now 10.7x faster
  than Python (was the last consistent loss).

### Code quality

- `Instruction` marked `TrivialRegisterPassable` for zero-overhead access.
- Pre-allocated `List` capacity for instructions (128) and class tables (8).
- Class table deduplication via SIMD `eq()` check.
- Extracted `_use_pikevm_for_search` helper to deduplicate routing condition.
- Early return in `_build_first_byte_filter` for OP_ANY/OP_MATCH.
- Suppressed unused `emit()` return warnings.
- Reused `_expand_character_range` for DIGIT/WORD/SPACE in PikeVM compiler.

## v0.8.0 (2026-03-31)

Major performance release. Mojo vs Python win rate improved from 53% to 85% (52 wins, 9 losses out of 61 benchmarks).

### Performance improvements

#### DFA character class matching (PRs #74, #75)
- **Nibble-based SIMD scan**: Replaced slow `_dynamic_shuffle` on 256-byte lookup table with two 16-byte nibble tables using native `pshufb`. Matches 32 chars in 3 SIMD instructions.
- **`is_match` fast path**: O(1) single character check via SIMD lookup table, 2000-19000x faster than Python.
- **`@always_inline` on dispatch chain**: Inlined `CompiledRegex` -> `HybridMatcher` -> `DFAMatcher` -> `DFAEngine` -> `_try_match_simd` -> `count_consecutive_matches`.
- **SIMD scan bypass fix**: `_try_match_simd` was incorrectly classifying `[a-z]+` as a bounded quantifier. Added `_simd_scan_eligible` flag computed at compile time.
- Key result: `range_lowercase` **361x faster**, `predefined_word` **230x faster**.

#### NFA optimization (PR #76)
- **Inline dispatch**: Added `@always_inline` to NFAMatcher dispatch chain.
- **Backward search fix**: Reduced from 100 positions to pattern length.
- Key result: `literal_prefix_short` **3x faster**, `toll_free_complex` **1.5x faster**.

#### Parser and DFA compiler bug fixes (PR #77)
- **Escaped characters**: `\(`, `\)`, `\.`, `\+` now correctly stored as target character instead of backslash.
- **Dash outside brackets**: Literal `-` between pattern elements no longer silently dropped.
- **DFA start state**: Fixed missing start state for `min_matches > 1` sequences.
- Many benchmarks (`dfa_paren_phone`, `pure_dfa_dot`, `complex_email`) were silently returning zero matches before these fixes.

#### SIMD nibble scan for search/findall (PR #78)
- Applied nibble-based `count_consecutive_matches` and `find_first_nibble_match` to `_optimized_simd_search` and `match_all` paths.
- Key result: `predefined_digits` search **169x faster**, `match_all_digits` findall **90x faster**. vs-Rust gap for `\d+` search went from 1166x to 7x.

#### DFA non-capturing alternation groups (PR #79)
- Extended DFA compiler to handle `(?:00|33|44|...)` alternation within sequences.
- Key result: `toll_free_complex` **8.6x faster**, now 1.4x faster than Python.

#### Capturing group flattening
- Patterns with `(...)` capturing groups containing only char classes are flattened into DFA sequences since current API doesn't return sub-group captures.
- Key result: `grouped_quantifiers` **24x faster**, now 5x faster than Python.

#### First-element SIMD prefilter
- Multi-element DFA sequences use the first element's character class as a SIMD prefilter to skip positions in `match_all` and `match_next`.
- Key result: `grouped_quantifiers` **24x faster** (combined with flattening).

#### Nibble table overflow fix (PR #81)
- Fixed `UInt8` overflow for characters with nibble >= 8 (e.g., `8`, `9`, `(`). Changed to bucket-based encoding.
- Applied nibble SIMD skip to general DFA `match_all` and `_optimized_simd_search` paths.
- Key result: `dfa_paren_phone` now 2x faster than Python (was 4x slower).

#### `.*` prefix/suffix fast paths (PRs #82, #83)
- `.*LITERAL` patterns: Find last occurrence of literal suffix, skip NFA backtracking entirely.
- `LITERAL.*` patterns: Find first literal, match extends to end of text.
- Key result: `literal_prefix_long` **91x faster**, now 19.5x faster than Python. `required_literal_short` reduced from 42x to ~3x slower.

#### Variable-length alternation branches (PR #84)
- Removed equal-length constraint from `_is_literal_alternation_group`.
- Key result: `complex_group_5_children` **86x faster**, now 5.9x faster than Python (was 14.7x slower).

#### Deeply nested alternation groups (PR #85)
- DFA compiler now unwraps nested GROUP wrappers to detect and compile deeply nested alternations.
- Key result: `deep_nested_groups_depth4` **52x faster**, now 6.3x faster than Python (was 8.2x slower).

#### NFA literal prefiltering
- Enabled literal extraction for all complexity levels (not just MEDIUM/COMPLEX).
- Lowered prefix literal threshold from 3 to 1 character.
- Required prefix literals to also be `is_required=True` to avoid incorrect skipping for alternation patterns.

#### SIMD quantifier threshold (PR #72)
- Enabled SIMD quantifier path for `\d+`, `\w+`, `\s+` patterns by lowering threshold for predefined types.

#### StringSlice API changes (PRs #70, #71)
- `CharacterClassSIMD.__init__`, `get_character_class_matcher`, `simd_count_char` now take `StringSlice` instead of `String`.
- `PrefilterMatcher` trait methods take `StringSlice` instead of `String`.

### Benchmark infrastructure (PR #73)
- Pre-compile regex outside timing loop (was unfairly penalizing Mojo).
- Report median instead of mean for robustness to OS scheduling outliers.
- Auto-calibrate iterations so each sample takes >= 1ms.
- Increased target runtime from 100ms to 500ms, warmup from 3 to 10 iterations.
- Applied same methodology to Python and Rust harnesses for fair comparison.
- Added `is_match` benchmarks across all three engines.

### Code quality
- Extracted `_element_to_char_class` helper to deduplicate char class extraction.
- Extracted `find_first_nibble_match` and `_find_last_literal` helpers.
- Used existing `CHAR_A`/`CHAR_Z`/etc. constants instead of `ord()` calls.
- Pre-allocated lists with capacity hints in alternation branch collection.

## v0.7.0 (2026-03-23)

### Performance
- Pre-allocate String capacity in range expansion loops (#61)
- Fix SIMD character class matcher silently disabled by Mojo 0.26.2 Optional bug (#62)
- Route grouped literal alternations to DFA engine instead of NFA (#64)
- Use SIMD matcher to skip non-matching positions in match_all (#65)
- Optimize negated character class transition building (#66)
- Add zero-allocation `is_match_char` for NFA character matching (#63)

### Changed
- Replace all `fn` declarations with `def` (#60)
- Fix all compiler warnings: `alias` -> `comptime`, `@parameter` -> `comptime`,
  `Stringable` -> `Writable`, implicit stdlib imports, deprecated conversions (#67)
- Fix CI: avoid StringSlice mutability issue and SIMD bool construction (#66)

### Benchmark highlights (vs 0.6.0)
- `large_8_alternations`: 80x faster (DFA routing fix)
- `match_all_digits`: 16x faster (SIMD skip in match_all)
- `literal_prefix_long`: 14.5x faster (zero-allocation is_match_char)
- `range_digits`: 2.6x faster (SIMD matcher Optional bug fix)
- `predefined_digits`: 3.9x faster (SIMD matcher Optional bug fix)

## v0.6.0 (2026-03-22)

### Changed
- Upgrade from Mojo nightly 0.25.7 to stable 0.26.2 (#59)
- Migrate all source, test, and benchmark files to Mojo 0.26.2 API
- Origin type renames (ImmutableOrigin -> ImmutOrigin, etc.)
- `@register_passable("trivial")` -> `TrivialRegisterPassable` trait
- `UnsafePointer` API changes (explicit origin params, `alloc()` free function)
- `__copyinit__`/`__moveinit__` parameter naming (`copy`/`take`/`deinit`)
- String/StringSlice subscripting now requires `byte=` keyword
- `mojo test` removed, migrated to `TestSuite.discover_tests` pattern
- `vectorize` closures updated to `unified` convention with explicit captures
- Switch pixi channel from nightly to stable

### Performance
- Optimize hot paths to use `Int(text.unsafe_ptr()[pos])` instead of
  `ord(text[byte=pos])` for ~7x per-byte-access improvement

## v0.5.0 (2025-09-20)

### Changed
- Upgrade to Mojo 0.25.7.0.dev2025092005 (#56)
- Update to Mojo 0.25.6.0.dev2025090805 (#55)
- Update to Mojo 0.25.6.0.dev2025090605 (#53)
- Upgrade Mojo to 0.26.0.dev2025090505 (#51)

### Performance
- Optimize LiteralInfo struct to be register passable (#52)
- Optimize predefined character classes and SIMD performance (#48)
- Optimize check_for_quantifiers to eliminate string allocations (#44)

### Added
- Implement `\d` and `\w` predefined character classes (#47)

### Fixed
- Fix build issues by refactoring to standalone SIMD functions (#45)

## v0.4.0 (2025-08-31)

### Performance
- Extend DFA pattern coverage with selective optimizer improvements (#35)
- Optimize findall performance by preallocating estimated matches (#36)
- Optimize MatchList with lazy allocation and UnsafePointer internals (#37, #38)
- Implement Rust-inspired prefilter system for regex optimization (#28)
- Enhance DFA engine with advanced pattern support (common prefix alternation,
  quantified alternation groups) (#24)
- Optimize var->ref conversions across core modules (#25)
- Optimize .* wildcard pattern by bypassing regex compilation

### Added
- Literal extraction and prefiltering for faster pattern matching (#18)
- SIMD byte lookup for character class matching (#19)
- US phone number parsing benchmarks (#32)
- Rust regex benchmark comparison infrastructure (#23)

### Fixed
- Fix critical regex engine state corruption bug (#40)
- Fix critical dangling pointer vulnerability in SIMDStringSearch (#43, #22)

### Changed
- Upgrade to Mojo 25.6.0.dev2025082505 (#41)
- Refactor SIMD operations to use Span[Byte] instead of pointer+length (#46)
- Replace benchmark module with manual timing for fair Python comparison (#30)

## v0.3.0 (2025-07-31)

### Performance
- Optimize ASTNode: eliminate copying in backtracking (#10, #12)
- Prevent String allocations in hot paths (#13)
- Small optimizations - part 4 (#14)

### Added
- Add comprehensive docstrings (#16)
- Add benchmarking framework for performance analysis (#17)

### Fixed
- Fix memory corruptions in ASTNode rebind

## v0.2.0 (2025-07-04)

### Performance
- Hybrid DFA/NFA Engine Architecture (#3, #4, #5)
- Optimize NFA match_first for better performance and Python re.match()
  compatibility (#6)
- Make Match struct trivial and avoid string copies (#9)

### Added
- Phone number pattern matching support (#7)
- GH Actions CI pipeline (#1)
- Improved benchmarks (#2)

## v0.1.0 (2025-06-27)

### Added
- Initial release
- Regex lexer, parser, and AST
- NFA-based regex matching engine
- Support for basic patterns: literals, wildcards (`.`), quantifiers (`*`, `+`, `?`),
  character ranges (`[a-z]`), alternation (`a|b`), groups (`(abc)`),
  anchors (`^`, `$`), and escape sequences (`\d`, `\w`, `\s`)
- `match_first`, `findall`, and `search` public API
- Pixi-based build and test infrastructure
