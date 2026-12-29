# Contributing to regex

Thank you for your interest in contributing to regex! This guide will help you understand the project structure, development workflow, and contribution guidelines.

## Architecture Overview

The regex library runs patterns with DFAs, and searches with SIMD when it can:

### Core Components

```
   Input Regex String
       ↓
   📝 Lexer (lexer.mojo)
       ↓
   🔣 Tokens (tokens.mojo)
       ↓
   🌳 Parser (parser.mojo)
       ↓
   🎯 AST (ast.mojo)
       ↓
   ⚙️ Program (program.mojo)
       ↓
   🔀 HybridMatcher (matcher.mojo)
      ├─ 🏎️ DFA Engine (literals and runs of a class, with SIMD)
      └─ 🔄 Lazy DFA (everything else)
       ↓
   📊 Match Results
```

#### 1. **Lexer** (`src/regex/lexer.mojo`)
- **Purpose**: Tokenizes regex strings into a stream of tokens
- **Input**: Raw regex string (e.g., `"a*b+"`)
- **Output**: List of tokens (e.g., `[Element('a'), Asterisk(), Element('b'), Plus()]`)
- **Key function**: `scan(regex: String) -> List[Token]`

#### 2. **Tokens** (`src/regex/tokens.mojo`)
- **Purpose**: Defines all regex token types and their properties
- **Contains**: 27+ token types including `ELEMENT`, `WILDCARD`, `QUANTIFIER`, `ANCHOR`, etc.
- **Key structures**: `Token` struct with type constants and factory functions

#### 3. **Parser** (`src/regex/parser.mojo`)
- **Purpose**: Builds an Abstract Syntax Tree (AST) from tokens
- **Input**: List of tokens from lexer
- **Output**: AST representing the regex pattern structure
- **Key functions**: `parse()`, `parse_token_list()` for recursive parsing
- **Handles**: Precedence, grouping, quantifiers, alternation

#### 4. **AST** (`src/regex/ast.mojo`)
- **Purpose**: Represents regex patterns as tree structures
- **Node types**: `RE`, `ELEMENT`, `WILDCARD`, `SPACE`, `RANGE`, `START`, `END`, `OR`, `GROUP`
- **Key functions**: `is_match()`, `is_leaf()`, node factory functions
- **Supports**: Quantifiers, capturing groups, character ranges

#### 5. **Program** (`src/regex/program.mojo`)
- **Purpose**: Compiles the AST to the instructions that both DFAs are built from
- **Also**: Finds the capture groups of a match, for `captures()` and `sub()`

#### 6. **Hybrid Matcher** (`src/regex/matcher.mojo`)
- **Purpose**: Chooses the engine of a pattern, and has the public functions
- **Key structures**: `CompiledRegex`, `HybridMatcher`, `DFAMatcher`, `LazyDFAMatcher`

#### 7. **DFA Engine** (`src/regex/dfa.mojo`)
- **Purpose**: Finds literals and runs of a class such as `[a-z]+` with SIMD
- **Also**: Runs the patterns of the compile-time API, with all their states built beforehand

#### 8. **Lazy DFA** (`src/regex/lazy_dfa.mojo`)
- **Purpose**: Runs the rest of the patterns, of any size
- **Algorithm**: Builds a state the first time that the text needs it, and follows a table afterwards

#### 9. **Comptime Regex** (`src/regex/comptime_regex.mojo`)
- **Purpose**: Compile-time pattern specialization when the pattern is a comptime parameter (`search["hello"](text)`)
- **Strategy**: The parser and DFA compiler run inside Mojo's comptime interpreter; the resulting `DFAEngine` is embedded in the binary and materialized once per pattern per process into a `_Global` slot
- **Dispatch**: `comptime assert` rejects invalid patterns at build time; a comptime AST probe selects the comptime engine for the supported envelope (literals, anchors, quantifiers, alternations) and falls back to the runtime engine for everything else
- **Design doc**: `proposals/comptime-regex.md` (includes the envelope constraints and why character classes need a follow-up refactor)

### Data Flow Example

```mojo
// Input: "hello" (simple literal pattern)
// 1. Lexer produces: [Element('h'), Element('e'), Element('l'), Element('l'), Element('o')]
// 2. Parser produces: RE -> [ELEMENT('h'), ELEMENT('e'), ELEMENT('l'), ELEMENT('l'), ELEMENT('o')]
// 3. It is just a literal, so HybridMatcher uses the DFA engine, which searches it with SIMD

// Input: "a*b+" (quantified pattern)
// 1. Lexer produces: [Element('a'), Asterisk(), Element('b'), Plus()]
// 2. Parser produces: RE -> [ELEMENT('a'), quantified(*), ELEMENT('b'), quantified(+)]
// 3. HybridMatcher uses the lazy DFA
```

### Implementation Patterns

- **Functional approach**: Most functions are pure with clear inputs/outputs
- **Error handling**: Uses Mojo's `raises` for parsing errors
- **Memory management**: Uses Mojo's ownership system and List collections with zero-copy optimizations
- **Performance**: No backtracking, so matching at a position is linear
- **SIMD integration**: Uses vectorized operations for character class matching and string search

## Development Setup

### Prerequisites
- [Mojo](https://docs.modular.com/mojo/manual/get-started) development environment
- [pixi](https://pixi.sh/) package manager

### Quick Start

1. **Activate the development environment**:
```bash
pixi shell
```

2. **Set up pre-commit hooks**:
```bash
pre-commit install
```

3. **Build the package**:
```bash
./tools/build.sh
```

4. **Run tests**:
```bash
./tools/run-tests.sh
```

5. **Run benchmarks**:
```bash
mojo benchmarks/bench_engine.mojo
```

## Testing

### Test Structure
- `tests/test_*.mojo` - Comprehensive test suites for each module
- `tests/test_matcher.mojo` - Main integration tests covering both engines
- `tests/test_nfa.mojo` - Tests of the patterns that the lazy DFA runs

### Running Specific Tests
```bash
# Test a specific module
pixi run mojo run -I src tests/test_lexer.mojo
pixi run mojo run -I src tests/test_parser.mojo
pixi run mojo run -I src tests/test_matcher.mojo
pixi run mojo run -I src tests/test_nfa.mojo

# Test all
./tools/run-tests.sh
```

### Adding Tests
When contributing new features:
1. Add unit tests for the specific module
2. Add integration tests in `test_matcher.mojo` for both engines
3. Ensure all existing tests continue to pass
4. Add performance benchmarks if applicable

## Contribution Areas
See `docs/roadmap-1.0.md` for what is missing before 1.0. Contributions are welcome.

## Code Style Guidelines

### General Principles
1. **Follow existing patterns** in the codebase
2. **Use descriptive names** for functions and variables
3. **Add comprehensive docstrings** for public functions
4. **Handle errors gracefully** using Mojo's error system
5. **Write tests** for all new functionality

### Naming Conventions
- **Functions**: `snake_case` (e.g., `match_first`, `parse_token_list`)
- **Structs**: `PascalCase` (e.g., `ASTNode`, `Token`)
- **Constants using aliases**: `UPPER_CASE` (e.g., `ELEMENT`, `WILDCARD`)
- **Files**: `snake_case.mojo` (e.g., `test_engine.mojo`)

### Documentation
- Use triple-quoted docstrings for functions
- Include `Parameters:` and `Args:` sections as appropriate
- Provide usage examples for complex functions
- Document algorithm complexity where relevant

## Performance Considerations

### How each pattern runs

| Pattern | How | Example |
|---|---|---|
| Literals | SIMD search | `"hello"` |
| Runs of a class | SIMD scan | `"[a-z]+"`, `"\\d+"` |
| A literal and `.*` | SIMD search of the literal | `".*@example.com"`, `"hello.*"` |
| Starts with a literal | Lazy DFA, from each place where the literal is | `"hello[0-9]+"` |
| Has a rarer byte after the start | In `find_all`, lazy DFA from the places near that byte | `"[a-z]+@[a-z]+"` |
| The rest | Lazy DFA, from each byte that can start a match | `"(?:cat\|dog)s?"` |

A match takes linear time from the position where it starts. A search tries the
positions in order, so it can be quadratic in the worst case.

### Optimization Guidelines
- Profile before optimizing
- Look at `get_stats()` to know the engine of a pattern
- Compare with `benchmarks/compare_revisions.py`, as the placement of the code can hide what a change does
- Maintain correctness while improving performance

### Benchmarking
Use the comprehensive benchmark suite to measure performance:
```bash
mojo benchmarks/bench_engine.mojo
```
This covers literal matching, wildcards, quantifiers, character ranges, anchors, alternation, and groups.

## Getting Help

- **GitHub Issues**: For bugs, feature requests, and discussions
- **Code Review**: All contributions go through review process
- **Architecture Questions**: Reference this document and existing code patterns

## Code of Conduct

Please be respectful and constructive in all interactions. This project follows standard open-source community guidelines for inclusive and collaborative development.

---

Thank you for contributing to regex! Your efforts help make regex processing in Mojo better for everyone. 🙏
