# Claude guidance for mojo-regex

This file briefs future Claude sessions on how to work in this repo.
Keep it terse — load-bearing facts only. Everything here overrides
generic priors.

## Project shape

A pure-Mojo regex library with three dispatch paths:

- **LazyDFA** (`src/regex/lazy_dfa.mojo`) — runs the patterns, of any
  size. It builds the states as the text needs them, and starts over
  when they take more than `MAX_CACHED_STATES_BYTES`.
- **DFA** (`src/regex/dfa.mojo`) — builds all the states first. At
  runtime it only takes literals and runs of a class such as `[a-z]+`,
  which it finds with SIMD (`has_shortcut`). For the rest the lazy DFA
  is as fast or faster. The compile-time API uses it for any pattern
  that fits. States come from subset construction (`compile_program`),
  so don't add compilers for specific pattern shapes.
- **HybridMatcher** (`src/regex/matcher.mojo`) — `CompiledRegex` entry
  point. Chooses the engine, and has the search for a required byte.

`src/regex/program.mojo` compiles the AST to the program that both DFAs are
built from, and has `match_groups`, which finds the capture groups of a match
for `sub()`. SIMD primitives
(nibble scans, character class matchers) live in `src/regex/simd_ops.mojo`.

## Commands

| Task | Command |
|---|---|
| Run tests | `pixi run test` |
| Fuzz against Python's `re` | `pixi run fuzz` (`--seed N --cases N`) |
| Format code | `pixi run format` |
| Full bench (stable, ~4 min) | `mojo run -I src benchmarks/bench_engine.mojo` |
| Compare speed with a revision (~3 min) | `pixi run python3 benchmarks/compare_revisions.py origin/main` |
| Fast dev bench (~8 s, noisier) | `mojo run -I src benchmarks/bench_engine.mojo -- --dev` |
| Filtered bench | `mojo run -I src benchmarks/bench_engine.mojo -- --filter=<substr>` |
| Compare with Python and Rust (~7 min, needs `cargo`) | `python3 benchmarks/compare_all.py` |

Benchmarks compose the flags: `-- --dev --filter=sub_` runs the `sub_*`
subset in dev mode for rapid iteration. See
`benchmarks/BENCHMARKING_GUIDE.md` for the full workflow.

**Never publish numbers from `--dev`**; it's 10x faster but noisier
(1 ms samples instead of 10 ms). Always do a full stable run before
committing benchmark deltas or updating `benchmarks/results/`.

## Performance change workflow

1. Identify the hot path (see `docs/optimization-opportunities-v2.md` /
   `v3.md` for open items; `docs/optimization-opportunities.md` for the
   history of what's already been tried).
2. Edit, run `pixi run test` — must be green before benchmarking.
3. Get a directional signal: `-- --dev --filter=<relevant>`.
4. If the signal is positive, run the full stable bench and compare
   to a freshly-measured baseline on the pre-change commit. The
   committed `benchmarks/results/mojo_results.json` is a long-lived
   reference that may be stale after infrastructure tweaks
   (e.g. `MIN_SAMPLE_NS` changes), so always re-measure the baseline
   in the same run; don't compare against the stored JSON alone.
5. The placement of the code moves benchmarks by up to ±30 %, the same
   way in every run of a binary, so repeating it or taking medians does
   not help. Before acting on a regression, or claiming a win, check it
   with `benchmarks/compare_revisions.py`.

## Optimization audits

The authoritative list of open performance work is in
`docs/optimization-opportunities-v3.md`. When asked to find new
opportunities, read v1/v2/v3 first to avoid duplicating analysis, then
scrutinize the code directly — several v1/v2 items have been fixed or
were re-evaluated as not worth pursuing. See the "Items re-evaluated"
sections at the bottom of each doc for what was tried and dropped.

Be skeptical of agent-reported findings: verify each claim by reading
the cited lines before writing anything down. Common false positives
already encountered:
- SIMD broadcasts "inside loops" that are actually hoisted.
- `@always_inline` candidates that are recursive (Mojo rejects).
- Trait virtual dispatch "overhead" on `Optional[ConcreteType]` —
  Mojo devirtualizes.

## Git conventions

- One commit per topic. Don't mix refactor + logic + tests.
- Don't amend; stack new commits.
- No Claude attribution on commits or PRs (no `Co-Authored-By`, no
  "Assisted by Claude"). Project-level global rule — see
  `~/.claude/CLAUDE.md` for the user-wide version.
- Don't use the `—` character in messages; use `.` instead.
- The pre-commit hook (`.pre-commit-config.yaml`) is installed locally
  and runs `pixi run format` on every commit touching `.mojo` files.
  If the hook reformats files, the commit fails; re-add and commit
  again. To save the round-trip, run `pixi run format` before
  `git commit` on any `.mojo` change. CI runs the same hook.

## Releasing a new version

Two repos are involved: this repo and `modular/modular-community`
(packaging recipe). The `mojo-regex` version field is bumped in two
places inside this repo, then the recipe is updated to point at the
new commit.

### Version locations in this repo

- `pixi.toml` — both `[workspace]` and `[package]` sections list a
  `version = "X.Y.Z"`. Both must change together (`replace_all` on a
  full version string is fine since no other line uses that exact form).
  A new Mojo version changes four pins there, and the one in the CI: `mojo` and the three
  `mojo-compiler` ones of the package.
- `CHANGELOG.md` — top of file, add `## vX.Y.Z (YYYY-MM-DD)` with
  per-PR subsections. Each subsection follows the existing style:
  one-paragraph summary + measured numbers. New PRs that land
  *between* a version bump and the recipe update are added to the
  existing in-flight section, not a new one (see "Mid-version PRs"
  below).

### Bump checklist

1. Land all the PRs you want in the release on `main`. Confirm tests
   are green and `benchmarks/results/` reflects post-merge numbers
   (re-run the comparison if needed).
2. Edit `pixi.toml` (both occurrences) and `CHANGELOG.md`. Date the
   changelog header to today's UTC date.
3. Commit as `Bump version to X.Y.Z with <one-line summary>` —
   single commit covering both files.
4. Open a PR and merge it with a merge commit, not squash or rebase, so
   the bump commit's SHA stays reachable from `main`. Then tag that
   commit: `git tag vX.Y.Z <bump SHA> && git push origin vX.Y.Z`.
5. Capture the bump commit's full SHA — this is what the recipe pins.

Pushing the tag publishes the package to Mojo Forge as `regex`, with
`.github/workflows/publish.yml`. prefix.dev trusts that file name, so don't
rename it. The tag has to be the version in `pixi.toml`.

### Updating modular-community

The recipe is `recipes/mojo-regex/recipe.yaml` in `modular-community`.
There is no fixed local checkout. If you don't find one, make a temporary
clone outside this repo:

```bash
git clone --depth 1 git@github.com:msaelices/modular-community.git
cd modular-community
git remote add upstream git@github.com:modular/modular-community.git
```

Workflow:

1. `cd` into the `modular-community` clone. The fork's `origin` is
   `msaelices/modular-community`; upstream is
   `modular/modular-community`. Always `git fetch upstream main` and
   branch off `upstream/main` (not `origin/main`, which can be stale).
2. Branch name convention: `regex-X.Y.Z-bump`. One PR per release.
3. Edit `recipe.yaml`:
   - `context.version: X.Y.Z`
   - `source[0].rev: <bump commit FULL 40-char SHA>` (short SHAs fail:
     rattler-build fetches the rev as a git ref and GitHub only serves
     full SHAs; the error is "couldn't find remote ref <sha>")
   - Update the description's Python/Rust win percentages if they
     materially shifted (refresh from `benchmarks/results/comparison.md`).
4. Commit `Bump mojo-regex from <prev> to X.Y.Z`.
5. Push to fork, open PR against `modular/modular-community:main`.
6. If a previous bump PR for an unreleased intermediate version
   (e.g. 0.11.0) is still open, close it with a "superseded by #N"
   comment. Do not stack PRs.

### Mid-version PRs (when the version bump is unreleased)

A release is "released" only when the recipe PR is merged into
`modular/modular-community`. Until then, additional perf PRs that land
on `main` are folded into the in-flight version:

- The version stays the same in `pixi.toml`.
- The new PR's section is added to the existing `## vX.Y.Z` block in
  `CHANGELOG.md` (above prior PRs in that block).
- The recipe is updated in place: bump only `source[0].rev` to the new
  HEAD, keep `version: X.Y.Z`.
- Force-push the recipe branch (or stack a new commit on it). PR title
  may need a touch-up if the description references a stale commit.

### Common gotchas

- The pre-commit hook reformats `*.mojo` files on commit; it does not
  touch `pixi.toml` or `recipe.yaml`. The `end-of-files-fixer` hook
  *does* touch JSON / YAML / Markdown — expect the first
  `git commit -m ...` for benchmark-result JSON files to fail with
  reformatting, and just re-stage and re-commit.
- The recipe pins a *commit SHA*, not a tag. Tags are nice-to-have but
  the recipe ignores them; what matters is that the SHA is reachable
  on `https://github.com/msaelices/mojo-regex.git`.
- After publishing the recipe PR, the GitHub Actions on
  `modular-community` will rebuild against the pinned SHA. The
  recipe's `mojo_version` must match the `mojo` pin in `pixi.toml`
  (both `==1.3.0` as of v0.22.0).
- A `.mojoc` only loads in the compiler version that built it, so the
  recipe pins `mojo-compiler` exactly in `run` too. Every Mojo upgrade
  needs a new package release.

## Mojo syntax notes

See the `mojo-syntax` skill for the full set, but the ones that bite
most often in this repo:

- `comptime` replaces `alias` and `@parameter`.
- `def` does **not** imply `raises`; add it explicitly.
- `@always_inline` errors on recursive functions — the compiler
  rejects them outright, not silently.
- Mojo `Dict` `__getitem__` raises even after a `in` check; wrap the
  subscript in `try/except` or propagate `raises` up.
- Don't build strings with `a + b`, not even in tests: each `+` allocates a
  temporary. Use a t-string (`t"x={x}"`), `String(a, b)`, `out.write(a, b)`
  or `print(a, b, sep="")`. `out += slice` is fine.
- `sys.argv()` returns `Span[StaticString, StaticConstantOrigin]`.
- SIMD bit-pattern reinterpretation uses the free function
  `bitcast[dtype, size](value)` from `std.memory`, not a method.
- **1.0.0b1 turns CPU bounds checks on by default** for `List`, `Span`,
  and (when called via `[i]`) `StringSpan`. The per-access check is
  small but adds up in tight loops; index through `unsafe_ptr()` on
  hot paths where bounds are already guaranteed (see `verify_match`
  in `simd_ops.mojo` and the DFA start-state probe in `dfa.mojo`).
  Global `-D ASSERT=none` is a sledgehammer; prefer per-callsite
  `unsafe_ptr` so non-hot code keeps the safety net.
- `find()` / `rfind()` return `Optional[Int]` since 1.3. Comparing the
  result with `-1` still compiles and is always `False`; use `in`,
  `if case .some(i) = ...` or `.or_else(-1)`.
- `ASTNode` owns its text and children and is not implicitly copyable.
  Borrow with `ref child = node.get_child(i)`. A `ref` or `Pointer`
  cannot be re-pointed one level deeper, so walk trees by recursion.
- Node kinds, opcodes and tokens are enums. Prefer `match` over `elif`
  chains: the compiler reports the missing cases.
