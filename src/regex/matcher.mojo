"""
Regex matcher traits and hybrid architecture for optimal performance.

This module provides the unified interface for different regex matching engines
and implements the hybrid routing system that selects the optimal engine based
on pattern complexity.
"""
from std.memory import Pointer
from std.memory.alloc import unsafe_alloc
from std.os import abort
from std.ffi import _Global
from std.time import monotonic

from regex.aliases import (
    slice_from_ptr,
    CHAR_SLASH,
    CHAR_NEWLINE,
    CHAR_ZERO,
    CHAR_NINE,
    CHAR_LEFT_PAREN,
    CHAR_RIGHT_PAREN,
    CHAR_LEFT_CURLY,
    CHAR_RIGHT_CURLY,
    CHAR_VERTICAL_BAR,
    CHAR_LEFT_BRACKET,
    CHAR_QUESTION_MARK,
    CHAR_DIGIT,
)

comptime CHAR_ONE = ord("1")
from regex.ast import ASTNode, NodeKind
from regex.matching import Match, MatchList
from regex.nfa import NFAEngine
from regex.dfa import DFAEngine, compile_dfa_pattern
from regex.pikevm import (
    compile_ast,
    PikeVMEngine,
    LazyDFA,
    Program,
)
from regex.simd_ops import simd_find_byte, simd_search
from regex.optimizer import (
    PatternAnalyzer,
    PatternComplexity,
    is_literal_pattern,
)
from regex.parser import parse
from regex.prefilter import (
    MemchrPrefilter,
    PrefilterMatcher,
)

from regex.literal_optimizer import (
    extract_literals,
    LiteralSet,
    has_literal_prefix,
)


# Adapter struct to maintain compatibility while using optimized literal_optimizer
struct OptimizedLiteralInfo(Copyable, Movable):
    """Optimized literal info that wraps literal extraction results for better performance.
    """

    var best_literal: Optional[String]
    """Best literal for prefiltering, extracted once and cached."""
    var has_anchors: Bool
    """True if pattern has start or end anchors."""
    var is_exact_match: Bool
    """True if pattern matches only exact literals."""

    def __init__(
        out self,
        best_literal: Optional[String],
        has_anchors: Bool,
        is_exact_match: Bool,
    ):
        """Initialize with extracted literal info."""
        self.best_literal = best_literal
        self.has_anchors = has_anchors
        self.is_exact_match = is_exact_match

    def __init__(out self, *, copy: Self):
        """Copy constructor."""
        self.best_literal = copy.best_literal
        self.has_anchors = copy.has_anchors
        self.is_exact_match = copy.is_exact_match

    def __init__(out self, *, deinit move: Self):
        """Move constructor."""
        self.best_literal = move.best_literal^
        self.has_anchors = move.has_anchors
        self.is_exact_match = move.is_exact_match

    def get_best_required_literal(self) -> Optional[String]:
        """Get the best required literal for matching."""
        return self.best_literal


def create_optimized_prefilter(
    literal_info: OptimizedLiteralInfo,
) -> Optional[MemchrPrefilter]:
    """Create optimized prefilter using the better literal selection."""
    if literal_info.best_literal:
        var literal = literal_info.best_literal.value()
        # Only use literals that are long enough to be effective
        if literal.byte_length() >= 2:
            return MemchrPrefilter(literal, False)
    return None


def _leading_literal(ast: ASTNode) -> String:
    """Return the literal that every match starts with, maybe empty.

    Args:
        ast: Root AST node.

    Returns:
        The unquantified literals at the start of the pattern's sequence.
    """
    var literal = String()
    if ast.get_children_len() != 1 or ast.get_child(0).type != .group:
        return literal^
    for ref child in ast.get_child(0).children:
        if child.type != .element or child.min != 1 or child.max != 1:
            break
        literal += child.value
    return literal^


enum _DotstarShape:
    """Patterns made of a literal and `.*`, solved by searching the literal."""

    case none
    """Any other pattern."""
    case prefix
    """`.*literal`"""
    case suffix
    """`literal.*`"""


def _dotstar_shape(ast: ASTNode) -> Tuple[_DotstarShape, String]:
    """Return which `_DotstarShape` the pattern has, and its literal."""
    if ast.get_children_len() != 1 or ast.get_child(0).type != .group:
        return (_DotstarShape.none, String())
    ref children = ast.get_child(0).children
    var literal = String()
    var shape = _DotstarShape.none
    for i in range(len(children)):
        ref child = children[i]
        if child.type == .element and child.min == 1 and child.max == 1:
            literal += child.value
        elif child.type == .wildcard and child.min == 0 and child.max == -1:
            if i == 0:
                shape = _DotstarShape.prefix
            elif i == len(children) - 1 and shape == _DotstarShape.none:
                shape = _DotstarShape.suffix
            else:
                return (_DotstarShape.none, String())
        else:
            return (_DotstarShape.none, String())
    if literal.byte_length() == 0 or (
        shape == _DotstarShape.prefix and "\n" in literal
    ):
        return (_DotstarShape.none, String())
    return (shape, literal^)


struct RequiredByte(ImplicitlyCopyable, Movable):
    """A byte in every match, at a bounded distance from its start."""

    var byte: Int
    """The byte, or -1 if the pattern has no useful one."""
    var min_offset: Int
    """Minimum number of bytes before it."""
    var max_offset: Int
    """Maximum number of bytes before it, or -1 if they are an unbounded run
    of a class that does not have the byte, as in `[a-z]+@`."""

    def __init__(
        out self, byte: Int = -1, min_offset: Int = 0, max_offset: Int = 0
    ):
        self.byte = byte
        self.min_offset = min_offset
        self.max_offset = max_offset


comptime MAX_REQUIRED_BYTE_STARTS = 8
"""Most starts worth trying per occurrence of the required byte."""


def _match_width(node: ASTNode) -> Tuple[Int, Int]:
    """Return the minimum and maximum bytes a node matches, -1 if unbounded."""
    var lo = 0
    var hi = 0
    match node.type:
        case .group:
            for ref child in node.children:
                var width = _match_width(child)
                lo += width[0]
                hi = -1 if hi == -1 or width[1] == -1 else hi + width[1]
        case .alternation:
            var left = _match_width(node.children[0])
            var right = _match_width(node.children[1])
            lo = min(left[0], right[0])
            hi = -1 if left[1] == -1 or right[1] == -1 else max(
                left[1], right[1]
            )
        case .start | .end:
            return (0, 0)
        case _:
            lo = 1
            hi = 1
    if hi == 0:
        return (0, 0)
    return (lo * node.min, -1 if hi == -1 or node.max == -1 else hi * node.max)


def _find_required_byte(
    ast: ASTNode, first_class_lookup: SIMD[DType.uint8, 256]
) -> RequiredByte:
    """Find a literal to locate matches with, like `@` in `[a-z]+@[a-z]+` or
    `-` in `[0-9]{3}-[0-9]{4}`.

    It is searched with `memchr`, so it has to be rarer in the text than the
    first byte of the match. Not being one of those is the heuristic.

    Args:
        ast: Root AST node.
        first_class_lookup: Table of the bytes that can start a match.

    Returns:
        The first byte that qualifies.
    """
    if ast.get_children_len() != 1 or ast.get_child(0).type != .group:
        return RequiredByte()
    ref children = ast.get_child(0).children
    var lo = 0
    var hi = 0
    for i in range(len(children)):
        ref child = children[i]
        if child.type == .element and child.min >= 1:
            var byte = Int(child.value.as_bytes()[0])
            if first_class_lookup[byte] == 0:
                return RequiredByte(byte, lo, hi)
        var width = _match_width(child)
        if width[1] == -1:
            # The lookup has just the class of the run, as it cannot be empty
            var is_run = (
                i == 0
                and child.min == 1
                and child.type
                in (
                    NodeKind.range,
                    NodeKind.digit,
                    NodeKind.word,
                    NodeKind.space,
                )
            )
            if (
                is_run
                and len(children) > 1
                and children[1].type == .element
                and children[1].min >= 1
            ):
                var byte = Int(children[1].value.as_bytes()[0])
                if first_class_lookup[byte] == 0:
                    return RequiredByte(byte, 1, -1)
            return RequiredByte()
        lo += width[0]
        hi += width[1]
        if hi - lo >= MAX_REQUIRED_BYTE_STARTS:
            return RequiredByte()
    return RequiredByte()


def check_ast_for_anchors(ast: ASTNode) -> Bool:
    """Check if AST contains start or end anchors."""

    if ast.type == .start or ast.type == .end:
        return True
    elif ast.type == .group or ast.type == .root:
        for i in range(ast.get_children_len()):
            if check_ast_for_anchors(ast.get_child(i)):
                return True
    return False


trait RegexMatcher:
    """Interface for different regex matching engines."""

    def match_first[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Find the first match in text starting from the given position.

        Args:
            text: Input text to search.
            start: Starting position in text (default 0).

        Returns:
            Optional Match if found, None otherwise.
        """
        ...

    def match_all[
        O: ImmOrigin
    ](self, text: StringSpan[O]) raises -> MatchList[O]:
        """Find all non-overlapping matches in text.

        Args:
            text: Input text to search.

        Returns:
            MatchList container with all matches found.
        """
        ...


struct DFAMatcher(Boolable, Copyable, Movable, RegexMatcher):
    """High-performance DFA-based matcher for simple patterns."""

    var engine_ptr: Optional[Pointer[DFAEngine, MutUntrackedOrigin]]
    """The underlying DFA engine for pattern matching. None when the
    matcher was default-constructed and no AST has been compiled into
    it (1.0.0b1 forbids null Pointer, so absence goes through
    Optional's None niche)."""

    def __init__(out self):
        """Default constructor for empty DFA matcher."""
        self.engine_ptr = None

    def __init__(out self, ast: ASTNode, pattern: String) raises:
        """Initialize DFA matcher by compiling the AST.

        Args:
            ast: AST representing the regex pattern.
            pattern: The original regex pattern string.
        """
        var engine = compile_dfa_pattern(ast)
        var ptr = unsafe_alloc[DFAEngine](1)
        ptr.unsafe_write(engine^)
        self.engine_ptr = ptr

    def __init__(out self, *, copy: Self):
        """Copy constructor."""
        self.engine_ptr = copy.engine_ptr

    def __bool__(self) -> Bool:
        """Check if DFA matcher is valid (compiled)."""
        return Bool(self.engine_ptr)

    @always_inline
    def is_match(self, text: StringSpan, start: Int = 0) -> Bool:
        """Check if pattern matches without computing boundaries."""
        return self.engine_ptr.value()[].is_match(text, start)

    @always_inline
    def match_first[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Find first match using DFA execution."""
        return self.engine_ptr.value()[].match_first(text, start)

    @always_inline
    def match_next[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Find first match using DFA execution."""
        return self.engine_ptr.value()[].match_next(text, start)

    def match_all[
        O: ImmOrigin
    ](self, text: StringSpan[O]) raises -> MatchList[O]:
        """Find all matches using DFA execution."""
        return self.engine_ptr.value()[].match_all(text)


struct NFAMatcher(Copyable, Movable, RegexMatcher):
    """NFA-based matcher with lazy DFA acceleration.

    Owns an optional heap-allocated `LazyDFA`. The lazy DFA is stored
    behind a nullable `Pointer` rather than an `Optional[LazyDFA]`
    inline so that calling `mut self` methods on it (the lazy DFA caches
    transitions as it runs) is possible through the read-only `self` that
    the `RegexMatcher` trait demands. An empty `Optional` means no lazy
    DFA is available; this collapses the previous `(ptr, has_dfa_bool)`
    pair into a single source of truth and avoids the dead-store-
    elimination pitfall that would fire when the bool was zeroed in
    `__moveinit__`.
    """

    var engine: NFAEngine
    """The underlying NFA engine for pattern matching."""
    var _lazy_dfa_ptr: Optional[Pointer[LazyDFA, MutUntrackedOrigin]]
    """Heap-allocated lazy DFA. None when the pattern is not eligible
    for lazy-DFA acceleration (e.g., the program is too big).
    """
    var _dotstar_shape: _DotstarShape
    """Whether the pattern is just a literal and `.*`."""
    var _dotstar_literal: String
    """The literal of such a pattern."""

    def __init__(out self, ast: ASTNode, pattern: String):
        """Initialize NFA matcher with LazyDFA acceleration."""
        self.engine = NFAEngine(pattern)
        var vm = PikeVMEngine(compile_ast(ast))
        var dotstar = _dotstar_shape(ast)
        self._dotstar_shape = dotstar[0]
        self._dotstar_literal = dotstar[1]
        if vm.is_supported():
            var prefix = _leading_literal(ast)
            if prefix.byte_length() < 2:
                prefix = ""  # The first byte filter does it
            var ptr = unsafe_alloc[LazyDFA](1)
            # `unsafe_write` constructs into uninitialized memory.
            # The previous `self._lazy_dfa_ptr[] = LazyDFA(vm^)` form ran
            # move-assignment into garbage storage, which was the source
            # of the flaky double-free at process exit (issue #97).
            ptr.unsafe_write(LazyDFA(vm^, prefix^))
            self._lazy_dfa_ptr = ptr
        else:
            self._lazy_dfa_ptr = None

    def __init__(out self, *, copy: Self):
        """Copy constructor. Deep-copies owned engines."""
        self.engine = copy.engine.copy()
        if copy._lazy_dfa_ptr:
            var ptr = unsafe_alloc[LazyDFA](1)
            ptr.unsafe_write(copy._lazy_dfa_ptr.value()[].copy())
            self._lazy_dfa_ptr = ptr
        else:
            self._lazy_dfa_ptr = None
        self._dotstar_shape = copy._dotstar_shape
        self._dotstar_literal = copy._dotstar_literal

    def __init__(out self, *, deinit move: Self):
        """Move constructor. Transfers ownership of the heap-allocated
        engines from `move` to `self`."""
        self.engine = move.engine^
        self._lazy_dfa_ptr = move._lazy_dfa_ptr
        self._dotstar_shape = move._dotstar_shape
        self._dotstar_literal = move._dotstar_literal^

    def __deinit__(deinit self):
        """Free the heap-allocated engines if we still own them."""
        if self._lazy_dfa_ptr:
            var ptr = self._lazy_dfa_ptr.value()
            ptr.unsafe_deinit_pointee()
            ptr.unsafe_free()

    @always_inline
    def match_first[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Match at `start`. The backtracking NFA is only for programs that
        are too big for the lazy DFA."""
        if self._lazy_dfa_ptr:
            return self._lazy_dfa_ptr.value()[].match_first(text, start)
        return self.engine.match_first(text, start)

    def _match_next_dotstar[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Search for `.*literal` or `literal.*`."""
        var literal = self._dotstar_literal.as_bytes()
        var hit = simd_search(literal, text, start)
        if hit == -1:
            return None
        if self._dotstar_shape == _DotstarShape.suffix:
            return Match(0, hit, _line_end(text, hit + len(literal)), text)

        # Extend to the start of the line and to the last literal in it
        var text_ptr = text.unsafe_ptr()
        var first = hit
        while (
            first > start
            and Int(text_ptr[unsafe_offset=first - 1]) != CHAR_NEWLINE
        ):
            first -= 1
        var line = StringSpan(
            unsafe_from_utf8=text.as_bytes()[hit : _line_end(text, hit)]
        )
        var last = hit + line.rfind(self._dotstar_literal).or_else(0)
        return Match(0, first, last + len(literal), text)

    @always_inline
    def match_next[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Search for match."""
        if self._dotstar_shape != _DotstarShape.none:
            return self._match_next_dotstar(text, start)
        if self._lazy_dfa_ptr:
            return self._lazy_dfa_ptr.value()[].match_next(text, start)
        return self.engine.match_next(text, start)

    @always_inline
    def match_all[
        O: ImmOrigin
    ](self, text: StringSpan[O]) raises -> MatchList[O]:
        """Find all matches."""
        if self._dotstar_shape != _DotstarShape.none:
            var matches = MatchList[O]()
            var pos = 0
            while pos < text.byte_length():
                var found = self._match_next_dotstar(text, pos)
                guard case .some(m) = found else:
                    break
                matches.append(m)
                pos = m.end_idx
            return matches^
        if self._lazy_dfa_ptr:
            return self._lazy_dfa_ptr.value()[].match_all(text)
        return self.engine.match_all(text)


@always_inline
def _line_end(text: StringSpan, start: Int) -> Int:
    """Return the position of the first newline from `start` on, or the end."""
    var text_len = text.byte_length()
    var pos = simd_find_byte(
        text.unsafe_ptr(), start, text_len, UInt8(CHAR_NEWLINE)
    )
    return pos if pos != -1 else text_len


@always_inline
def _is_wildcard_match_any(pattern: String) -> Bool:
    """Check if pattern is exactly .* which matches any string.

    Args:
        pattern: The regex pattern string.

    Returns:
        True if pattern is exactly .* (dot star - match any character zero or more times).
    """
    return pattern == ".*"


def _is_simple_pattern_skip_prefilter(pattern: String) -> Bool:
    """Check if pattern is too simple to benefit from prefilter analysis.

    This function identifies patterns that are unlikely to yield useful prefilters,
    where the overhead of analysis exceeds any potential benefit.

    Args:
        pattern: The regex pattern string.

    Returns:
        True if prefilter analysis should be skipped for performance.
    """
    var pattern_len = pattern.byte_length()

    # Skip very short patterns entirely - unlikely to yield useful prefilters
    if pattern_len <= 4:
        return True

    # Check for regex metacharacters
    var has_quantifiers = False
    var has_alternation = False
    var has_anchors = False
    var has_wildcards = False
    var has_character_classes = False

    var pattern_ptr = pattern.unsafe_ptr()
    for i in range(pattern_len):
        var c = Int(pattern_ptr[unsafe_offset=i])
        if c == ord("*") or c == ord("+") or c == ord("?"):
            has_quantifiers = True
        elif c == ord("|"):
            has_alternation = True
        elif c == ord("^") and i == 0:
            has_anchors = True
        elif c == ord("$") and i == pattern_len - 1:
            has_anchors = True
        elif c == ord("."):
            has_wildcards = True
        elif c == ord("["):
            has_character_classes = True

    # Patterns likely to yield poor prefilters (mostly single-char literals):

    # 1. Simple quantifiers on single characters (a*, a+, [0-9]+)
    #    These rarely have multi-char literals that are required
    if has_quantifiers and not has_alternation and not has_wildcards:
        # Simple quantified character classes like [0-9]+ should skip prefilter
        if has_character_classes and pattern_len <= 8:
            return True
        # Other simple quantified patterns like "a*", "a+"
        return True

    # 2. Simple alternations of single characters (a|b|c)
    #    These yield only single-char literals which aren't very selective
    if has_alternation and pattern_len <= 10 and not has_wildcards:
        # Short alternation patterns like "a|b|c" yield single-char literals
        var alternation_chars = 0
        for i in range(pattern_len):
            if Int(pattern_ptr[unsafe_offset=i]) == ord("|"):
                alternation_chars += 1
        # If it's mostly single chars separated by |, skip
        if (
            alternation_chars >= pattern_len // 3
        ):  # Lots of | relative to length
            return True

    # 3. Simple anchored patterns
    if has_anchors and pattern_len <= 10:
        return True

    # Patterns likely to yield good prefilters:

    # 1. Patterns with literals mixed with wildcards (.*.domain.com, hello.*world)
    if has_wildcards and pattern_len >= 8:
        return False

    # 2. Complex alternations that might have common prefixes
    if has_alternation and pattern_len >= 12:
        return False

    # 3. Longer patterns are more likely to have useful literals
    if pattern_len >= 15:
        return False

    # Default: skip analysis for patterns that don't match good prefilter criteria
    return True


struct HybridMatcher(Copyable, Movable, RegexMatcher):
    """Intelligent matcher that routes to optimal engine based on pattern complexity.
    """

    var dfa_matcher: DFAMatcher
    """DFA matcher for simple patterns."""
    var nfa_matcher: NFAMatcher
    """NFA matcher as fallback for complex patterns."""
    var complexity: PatternComplexity
    """Analyzed complexity level of the regex pattern."""
    var prefilter: Optional[MemchrPrefilter]
    """Optional prefilter for fast candidate identification."""
    var literal_info: OptimizedLiteralInfo
    """Extracted literal information for optimization."""
    var is_exact_literal: Bool
    """True if pattern matches only exact literals (can bypass regex entirely)."""
    var is_wildcard_match_any: Bool
    """True if pattern is exactly .* (matches any string)."""
    var use_pure_dfa: Bool
    """True if pattern should use pure DFA without SIMD integration."""
    var _use_dfa: Bool
    """Cached dispatch flag: True when dfa_matcher is valid and complexity
    is SIMPLE. Eliminates a pointer null-check + enum comparison per call."""
    var _required_byte: RequiredByte
    """Literal to locate matches with in `match_all`: memchr finds it, and the
    DFA only runs from the few starts at the right distance."""

    def __init__(out self, pattern: String) raises:
        """Initialize hybrid matcher by analyzing pattern and creating appropriate engines.

        Args:
            pattern: Regex pattern string to compile.
        """
        # Early optimization: Check for wildcard match any pattern (.*)
        self.is_wildcard_match_any = _is_wildcard_match_any(pattern)

        # Fast path: Skip all expensive operations for .* pattern
        if self.is_wildcard_match_any:
            # Initialize with minimal state for .* pattern
            self.literal_info = OptimizedLiteralInfo(None, False, False)
            self.is_exact_literal = False
            self.prefilter = None
            self.complexity = PatternComplexity.simple
            self.dfa_matcher = DFAMatcher()
            self.use_pure_dfa = False  # Special wildcard handling
            self._use_dfa = False
            self._required_byte = RequiredByte()
            # Create minimal NFA matcher (required field, but won't be used)
            var dummy_ast = parse(
                "a"
            )  # Simple dummy pattern for required initialization
            self.nfa_matcher = NFAMatcher(dummy_ast, "a")
            return

        var ast = parse(pattern)

        # Analyze pattern complexity early
        var analyzer = PatternAnalyzer()
        self.complexity = analyzer.classify(ast)

        # Check if pattern should use pure DFA
        self.use_pure_dfa = analyzer.should_use_pure_dfa(ast)

        # Early optimization: Skip prefilter analysis for very simple patterns
        # that are unlikely to benefit from the overhead
        var should_analyze_prefilter = (
            not _is_simple_pattern_skip_prefilter(pattern)
            and not self.use_pure_dfa
        )  # Skip prefilter for pure DFA patterns

        if should_analyze_prefilter:
            # Extract literal information using optimized implementation
            var literal_set = extract_literals(ast)
            var has_anchors = check_ast_for_anchors(ast)

            # Get the best literal from the optimized selection
            var best_literal_opt: Optional[String] = None
            var is_exact = False

            var best_literal_info = literal_set.get_best_literal()
            if best_literal_info:
                var literal = best_literal_info.value().literal
                if literal.byte_length() > 0:
                    best_literal_opt = literal
                    # Simple heuristic: if we have a required literal and no complex regex constructs
                    # Must also check that the pattern doesn't contain regex operators
                    var has_regex_operators = (
                        "*" in pattern
                        or "+" in pattern
                        or "?" in pattern
                        or "." in pattern
                        or "|" in pattern
                        or "(" in pattern
                        or "[" in pattern
                        or "{" in pattern
                    )
                    is_exact = (
                        best_literal_info.value().is_required
                        and has_literal_prefix(ast)
                        and not has_anchors
                        and not has_regex_operators
                        and is_literal_pattern(ast)
                    )

            self.literal_info = OptimizedLiteralInfo(
                best_literal_opt, has_anchors, is_exact
            )
            self.is_exact_literal = is_exact

            # Only a literal at the start of the match says where to start
            # looking. One found later on does not bound how far back.
            var prefix = _leading_literal(ast)
            self.prefilter = None
            if prefix.byte_length() >= 2:
                self.prefilter = MemchrPrefilter(prefix, True)
        else:
            # Initialize with empty info for simple patterns
            self.literal_info = OptimizedLiteralInfo(None, False, False)
            self.is_exact_literal = False
            self.prefilter = None

        # Always create NFA matcher as fallback
        self.nfa_matcher = NFAMatcher(ast, pattern)

        # Create DFA matcher if pattern is simple enough
        if self.complexity == .simple:
            try:
                self.dfa_matcher = DFAMatcher(ast, pattern)
                self._use_dfa = Bool(self.dfa_matcher)
            except:
                # DFA compilation failed, fall back to NFA only
                self.dfa_matcher = DFAMatcher()
                self._use_dfa = False
        else:
            self.dfa_matcher = DFAMatcher()
            self._use_dfa = False

        # Enable the single-byte required prefilter when:
        # - pattern is DFA-routed with no anchors
        # - the AST contains a required single-byte ELEMENT (e.g. `@` in
        #   an email pattern) whose byte is NOT in the first-element
        #   character class. The extra class check ensures a memchr hit
        #   uniquely identifies a candidate position; without it every
        #   byte in the text would be a hit.
        self._required_byte = RequiredByte()
        if (
            self._use_dfa
            and not check_ast_for_anchors(ast)
            and self.dfa_matcher.engine_ptr.value()[]._has_simd_matcher
        ):
            self._required_byte = _find_required_byte(
                ast,
                self.dfa_matcher.engine_ptr.value()[]._simd_char_matcher.lookup_table,
            )

    def __init__(out self, *, copy: Self):
        """Copy constructor."""
        self.dfa_matcher = copy.dfa_matcher.copy()
        self.nfa_matcher = copy.nfa_matcher.copy()
        self.complexity = copy.complexity
        self.prefilter = copy.prefilter.copy()
        self.literal_info = copy.literal_info.copy()
        self.is_exact_literal = copy.is_exact_literal
        self.is_wildcard_match_any = copy.is_wildcard_match_any
        self.use_pure_dfa = copy.use_pure_dfa
        self._use_dfa = copy._use_dfa
        self._required_byte = copy._required_byte

    def __init__(out self, *, deinit move: Self):
        """Move constructor."""
        self.dfa_matcher = move.dfa_matcher^
        self.nfa_matcher = move.nfa_matcher^
        self.complexity = move.complexity
        self.prefilter = move.prefilter^
        self.literal_info = move.literal_info^
        self.is_exact_literal = move.is_exact_literal
        self.is_wildcard_match_any = move.is_wildcard_match_any
        self.use_pure_dfa = move.use_pure_dfa
        self._use_dfa = move._use_dfa
        self._required_byte = move._required_byte

    @always_inline
    def is_match(self, text: StringSpan, start: Int = 0) -> Bool:
        """Check if pattern matches without computing boundaries."""
        if self.is_wildcard_match_any:
            return start <= text.byte_length()

        if self._use_dfa:
            return self.dfa_matcher.is_match(text, start)

        # NFA fallback: use full match
        return Bool(self.nfa_matcher.match_first(text, start))

    @always_inline
    def match_first[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Find first match using optimal engine. This equivalent to re.match in Python.
        """

        # Fast path: Wildcard match any (.* pattern) matches up to the newline
        if self.is_wildcard_match_any:
            if start <= text.byte_length():
                return Match(0, start, _line_end(text, start), text)
            else:
                return None

        # Prioritize DFA for SIMPLE patterns, especially pure DFA patterns
        if self._use_dfa:
            # Use high-performance DFA for simple patterns
            return self.dfa_matcher.match_first(text, start)
        else:
            # Fall back to NFA for complex patterns
            return self.nfa_matcher.match_first(text, start)

    @always_inline
    def match_next[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Find first match using optimal engine. This is equivalent to re.search in Python.
        """
        # Fast path: Wildcard match any (.* pattern) matches up to the newline
        if self.is_wildcard_match_any:
            if start <= text.byte_length():
                return Match(0, start, _line_end(text, start), text)
            else:
                return None
        # Fast path: Exact literal bypass (only for non-anchored patterns)
        if self.is_exact_literal and not self.literal_info.has_anchors:
            var best_literal = self.literal_info.get_best_required_literal()
            if case .some(literal) = best_literal:
                # Simple bounds check to avoid issues
                if start >= text.byte_length():
                    return None
                if case .some(pos) = text.find(literal, start):
                    # Ensure we don't exceed text bounds
                    var end_pos = pos + literal.byte_length()
                    if end_pos <= text.byte_length():
                        return Match(0, pos, end_pos, text)
                return None

        # Prefilter path: Use literal scanning for candidates (non-anchored only)
        if self.prefilter and not self.literal_info.has_anchors:
            var candidate_pos = self.prefilter.value().find_first_candidate(
                text, start
            )
            guard case .some(search_start) = candidate_pos else:
                return None  # No candidates found
            # Use appropriate engine for the filtered position
            if self._use_dfa:
                return self.dfa_matcher.match_next(text, search_start)
            else:
                return self.nfa_matcher.match_next(text, search_start)

        # Standard path: Regular matching without prefilters
        if self._use_dfa:
            return self.dfa_matcher.match_next(text, start)
        else:
            return self.nfa_matcher.match_next(text, start)

    def match_all[
        O: ImmOrigin
    ](self, text: StringSpan[O]) raises -> MatchList[O]:
        """Find all matches using optimal engine."""
        # Fast path: Wildcard match any (.* pattern) matches line by line
        if self.is_wildcard_match_any:
            var matches = MatchList[O](capacity=1)
            var pos = 0
            while pos <= text.byte_length():
                var end = _line_end(text, pos)
                matches.append(Match(0, pos, end, text))
                pos = max(pos + 1, end)
            return matches^
        # Fast path: Exact literal patterns without anchors
        if self.is_exact_literal and not self.literal_info.has_anchors:
            var text_len = text.byte_length()
            var matches = MatchList[O](
                capacity=text_len >> 7 if text_len >= 1024 else 0
            )
            var best_literal = self.literal_info.get_best_required_literal()
            if case .some(literal) = best_literal:
                var literal_len = literal.byte_length()
                var text_len = text.byte_length()

                # Bounds check to avoid issues
                if literal_len > text_len:
                    return matches^

                var start = 0
                var max_start = text_len - literal_len

                # Safe loop with explicit bounds checking
                while start <= max_start:
                    guard case .some(pos) = text.find(literal, start) else:
                        break
                    # Double-check bounds before creating Match
                    var end_pos = pos + literal_len
                    if end_pos <= text_len:
                        matches.append(Match(0, pos, end_pos, text))
                    start = end_pos
                    # Safety check to prevent runaway loops
                    if start > max_start:
                        break
            return matches^

        # Required-byte prefilter path: for patterns like
        # `[a-zA-Z0-9._%+-]+@[...]\.[...]` where `@` is a required 1-byte
        # literal NOT in the first-element class. memchr-scan for `@`,
        # backward-scan to the earliest possible match start (greedy
        # first-element class match), then DFA.match_first from there.
        # Near-memchr throughput on non-matching spans.
        if self._required_byte.byte >= 0:
            return self._match_all_required_byte(text)

        # Standard path: Use regular engine matching
        if self._use_dfa:
            return self.dfa_matcher.match_all(text)
        else:
            return self.nfa_matcher.match_all(text)

    def _match_all_required_byte[
        O: ImmOrigin
    ](self, text: StringSpan[O]) raises -> MatchList[O]:
        """findall fast path for patterns with a rare required byte."""
        var text_len = text.byte_length()
        var matches = MatchList[O](
            capacity=text_len >> 7 if text_len >= 1024 else 0
        )
        var text_ptr = text.unsafe_ptr()
        var required = self._required_byte
        var needle = UInt8(required.byte)
        ref cc = self.dfa_matcher.engine_ptr.value()[]._simd_char_matcher
        var pos = 0
        while pos < text_len:
            # Any start before `pos` has already been tried
            var hit = simd_find_byte(
                text_ptr, pos + required.min_offset, text_len, needle
            )
            if hit == -1:
                break
            var start: Int
            var last_start = hit - required.min_offset
            if required.max_offset == -1:
                # The earliest start of the run matches if any other does
                start = hit
                while (
                    start > pos
                    and cc.lookup_table[Int(text_ptr[unsafe_offset=start - 1])]
                    != 0
                ):
                    start -= 1
                last_start = start
            else:
                start = max(pos, hit - required.max_offset)
            pos = hit - required.min_offset + 1
            while start <= last_start:
                if cc.lookup_table[Int(text_ptr[unsafe_offset=start])] == 0:
                    start += 1
                    continue
                var found = self.dfa_matcher.match_first(text, start)
                if case .some(m) = found:
                    matches.append(m)
                    pos = m.end_idx
                    break
                start += 1
        return matches^

    def get_engine_type(self) -> String:
        """Get the type of engine being used (for debugging/profiling).

        Returns:
            String indicating which engine is active with prefilter info.
        """
        var base_engine: String
        if self._use_dfa:
            base_engine = "DFA"
        else:
            base_engine = "NFA"

        # Add optimization information
        if self.is_exact_literal and not self.literal_info.has_anchors:
            return base_engine + "+ExactLiteral"
        elif self.prefilter and not self.literal_info.has_anchors:
            return base_engine + "+Prefilter"
        else:
            return base_engine

    def get_complexity(self) -> PatternComplexity:
        """Get the analyzed complexity of the pattern.

        Returns:
            PatternComplexity classification.
        """
        return self.complexity


struct CompiledRegex(ImplicitlyCopyable, Movable):
    """High-level compiled regex object with caching and optimization.

    Uses cached HybridMatcher instances for optimal performance. The caching approach
    avoids expensive matcher recreation on each operation while maintaining correctness
    for normal regex operations.

    Note: There is a known corruption issue that affects complex pattern sequences,
    but this occurs at a deeper level in the regex engine beyond the caching layer.
    """

    var matcher: HybridMatcher
    """The hybrid matcher instance for this compiled regex."""
    var pattern: String
    """The original regex pattern string."""
    var compiled_at: Int
    """Timestamp when the regex was compiled, used for cache management."""
    var _fixed_sub_total_width: Int
    """For patterns matching a sequence of fixed-width `(\\d{N})`
    capture groups (with optional fixed-byte literal separators): the
    total byte width of one match. Negative means the pattern isn't a
    fixed-width form and `sub()` goes through the general NFA path."""
    var _fixed_sub_num_groups: Int
    """Number of capture groups in the fixed-width pattern (1..9)."""
    var _fixed_sub_offsets: Array[Int, 10]
    """Byte offset of each capture group relative to the match start.
    Indexed by group number (1..num_groups)."""
    var _fixed_sub_widths: Array[Int, 10]
    """Byte width of each capture group. Indexed by group number."""
    var _fixed_sub_concat: Bool
    """True when the fixed-width pattern has no literal separators (pure
    concatenated `(\\d{N})` groups). Enables the whole-text-match
    validate-and-emit fast path in `sub()`. False patterns keep the
    DFA match_next + offset-slicing path."""

    def __init__(out self, pattern: String) raises:
        """Compile a regex pattern with automatic optimization.

        Args:
            pattern: Regex pattern string.
        """
        self.pattern = pattern
        self.matcher = HybridMatcher(pattern)
        self.compiled_at = Int(monotonic())
        self._fixed_sub_total_width = -1
        self._fixed_sub_num_groups = 0
        self._fixed_sub_offsets = Array[Int, 10](fill=0)
        self._fixed_sub_widths = Array[Int, 10](fill=0)
        self._fixed_sub_concat = False
        self._try_precompute_fixed_sub()

    def __init__(out self, *, copy: Self):
        """Copy constructor."""
        self.matcher = copy.matcher.copy()
        self.pattern = copy.pattern
        self.compiled_at = copy.compiled_at
        self._fixed_sub_total_width = copy._fixed_sub_total_width
        self._fixed_sub_num_groups = copy._fixed_sub_num_groups
        self._fixed_sub_offsets = copy._fixed_sub_offsets.copy()
        self._fixed_sub_widths = copy._fixed_sub_widths.copy()
        self._fixed_sub_concat = copy._fixed_sub_concat

    def __init__(out self, *, deinit move: Self):
        """Move constructor."""
        self.matcher = move.matcher^
        self.pattern = move.pattern^
        self.compiled_at = move.compiled_at
        self._fixed_sub_total_width = move._fixed_sub_total_width
        self._fixed_sub_num_groups = move._fixed_sub_num_groups
        self._fixed_sub_offsets = move._fixed_sub_offsets^
        self._fixed_sub_widths = move._fixed_sub_widths^
        self._fixed_sub_concat = move._fixed_sub_concat

    def _try_precompute_fixed_sub(mut self):
        """If `pattern` is a sequence of fixed-width `(\\d{N})` capture
        groups (with optional fixed-byte literal separators),
        precompute offsets/widths/total_width so `sub()` can skip the
        general NFA path. Sets `_fixed_sub_concat` when there are no
        literal separators, enabling an additional whole-text-match
        fast path that validates digits and emits the template
        without any engine dispatch."""
        var fixed = _detect_fixed_width_groups(self.pattern)
        if not fixed:
            return

        var segs = fixed.value().copy()
        var num_groups = 0
        var total_width = 0
        var has_literals = False
        for s in segs:
            if s > 0:
                num_groups += 1
                if num_groups > 9:
                    return
                self._fixed_sub_offsets[num_groups] = total_width
                self._fixed_sub_widths[num_groups] = s
                total_width += s
            else:
                has_literals = True
                total_width += -s

        if num_groups == 0:
            return
        self._fixed_sub_num_groups = num_groups
        self._fixed_sub_total_width = total_width
        self._fixed_sub_concat = not has_literals

    # @always_inline
    # fn __del__(deinit self):
    #     """Destructor to clean up resources."""
    #     call_location = __call_location()
    #     print(
    #         "CompiledRegex for pattern '",
    #         self.pattern,
    #         "' is being deleted in ",
    #         call_location,
    #     )

    @always_inline
    def match_first[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Find first match in text. This is equivalent to re.match in Python.

        Args:
            text: Input text to search.
            start: Starting position (default 0).

        Returns:
            Optional Match if found.
        """
        return self.matcher.match_first(text, start)

    @always_inline
    def match_next[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Find first match in text. This is equivalent to re.search in Python.

        Args:
            text: Input text to search.
            start: Starting position (default 0).

        Returns:
            Optional Match if found.
        """
        return self.matcher.match_next(text, start)

    def match_all[
        O: ImmOrigin
    ](self, text: StringSpan[O]) raises -> MatchList[O]:
        """Find all matches in text.

        Args:
            text: Input text to search.

        Returns:
            MatchList container with all matches found.
        """
        return self.matcher.match_all(text)

    def test(mut self, text: StringSpan) -> Bool:
        """Test if pattern matches anywhere in text.

        Args:
            text: Input text to test.

        Returns:
            True if pattern matches, False otherwise.
        """
        var result = self.matcher.match_next(text, 0)
        return result.__bool__()

    @always_inline
    def is_match(self, text: StringSpan, start: Int = 0) -> Bool:
        """Check if pattern matches at the given position without computing
        match boundaries. Much faster than match_first for simple existence checks.

        Args:
            text: Input text to test.
            start: Starting position (default 0).

        Returns:
            True if pattern matches, False otherwise.
        """
        return self.matcher.is_match(text, start)

    @always_inline
    def sub(
        self,
        repl: StringSpan,
        text: StringSpan,
        count: Int = 0,
    ) raises -> String:
        """Replace matches with repl, bypassing the regex cache lookup.

        This is faster than the module-level sub() when you already have a
        CompiledRegex (e.g., compiled once and reused across many calls).

        Args:
            repl: Replacement string (may contain \\1..\\9 group references).
            text: Text to search and replace in.
            count: Maximum number of replacements (0 means replace all).

        Returns:
            New string with replacements applied.
        """
        return _sub_impl(self, repl, text, count)

    def get_stats(self) -> String:
        """Get performance statistics and engine information.

        Returns:
            String with debugging information.
        """
        var engine_type = self.matcher.get_engine_type()
        var complexity = self.matcher.get_complexity()

        var complexity_str: String
        if complexity == .simple:
            complexity_str = "SIMPLE"
        elif complexity == .medium:
            complexity_str = "MEDIUM"
        else:
            complexity_str = "COMPLEX"

        return (
            "Pattern: '"
            + self.pattern
            + "', Engine: "
            + engine_type
            + ", Complexity: "
            + complexity_str
        )


# Global pattern cache for improved performance.
#
# Keyed on `hash(pattern) -> UInt64` rather than `String` so that cache
# lookups from a `StringSpan` caller do not require allocating a new
# `String` just to probe the map. On a cache hit we verify that the
# stored `CompiledRegex.pattern` byte-equals the caller's pattern, which
# handles (astronomically unlikely) 64-bit hash collisions by falling
# through to a fresh compile. See the collision analysis on issue #97.
comptime RegexCache = Dict[UInt64, CompiledRegex]

comptime _CACHE_GLOBAL = _Global["RegexCache", _init_regex_cache]


def _init_regex_cache() -> RegexCache:
    """Initialize the global regex cache."""
    return RegexCache()


def _get_regex_cache() -> Pointer[RegexCache, MutUntrackedOrigin]:
    """Returns an pointer to the global regex cache."""
    try:
        return _CACHE_GLOBAL.get_or_create_ptr()
    except e:
        abort[prefix="ERROR:"](String(e))


# One-slot cache for the module-level `sub()` hot path.
#
# The pattern hash is keyed on `(address, byte length)` of the pattern. A
# reused buffer can make it stale, which is harmless: the regex cache compares
# the pattern bytes on every hit and recompiles on a mismatch. The parsed
# template has no such second check, so it is keyed on the bytes of `repl`.
#
# We cannot cache the `Pointer[CompiledRegex]` returned from the
# regex Dict across calls: an intervening `compile_regex` on a
# different pattern can rehash the Dict and invalidate prior pointers.
# Caching only `hash(pattern)` is safe — we re-probe the Dict but skip
# the hash recomputation.
#
# Like the regex cache itself, this state is process-global with no
# locking; concurrent sub() calls from different threads can race and
# produce a torn state (wrong template applied to wrong repl bytes).
# Mojo's threading story is single-threaded today, so this matches
# the posture of `_CACHE_GLOBAL`; revisit when that changes.
@fieldwise_init
struct _LastSubCache(Copyable, Movable):
    var pattern_addr: Int
    var pattern_len: Int
    var pattern_hash: UInt64

    var repl: String
    var repl_has_groups: Bool
    var repl_template: List[_ReplSegment]


comptime _LAST_SUB_CACHE_GLOBAL = _Global["LastSubCache", _init_last_sub_cache]


def _init_last_sub_cache() -> _LastSubCache:
    return _LastSubCache(
        pattern_addr=0,
        pattern_len=0,
        pattern_hash=UInt64(0),
        repl="",
        repl_has_groups=False,
        repl_template=List[_ReplSegment](),
    )


def _get_last_sub_cache() -> Pointer[_LastSubCache, MutUntrackedOrigin]:
    try:
        return _LAST_SUB_CACHE_GLOBAL.get_or_create_ptr()
    except e:
        abort[prefix="ERROR:"](String(e))


def _compile_and_cache(
    pattern: StringSpan,
) raises -> Pointer[CompiledRegex, MutUntrackedOrigin]:
    """Compile a regex pattern and return a pointer into the global cache.

    Returns an Pointer to the cached CompiledRegex, avoiding the
    copy that compile_regex() must do when returning by value. Callers
    must not store this pointer past the current call — the cache may
    rehash on a subsequent compile_regex() call.
    """
    return _compile_and_cache_with_key(pattern, hash(pattern))


@always_inline
def _compile_and_cache_with_key(
    pattern: StringSpan,
    key: UInt64,
) raises -> Pointer[CompiledRegex, MutUntrackedOrigin]:
    """Variant of `_compile_and_cache` that takes a precomputed hash.

    Used by `sub()` with a pointer-identity fast path so repeat calls
    with the same `StaticString` pattern skip the `hash()` call
    entirely. The Dict lookup itself is unavoidable (pointers into the
    cache can rehash, so we cannot cache the resulting `Pointer`
    across calls without stale-pointer risk)."""
    var regex_cache_ptr = _get_regex_cache()

    if key in regex_cache_ptr[]:
        try:
            ref cached = regex_cache_ptr[][key]
            if cached.pattern == pattern:
                return Pointer(to=cached)
        except:
            pass

    var compiled = CompiledRegex(String(pattern))
    try:
        regex_cache_ptr[][key] = compiled
        return Pointer(to=regex_cache_ptr[][key])
    except e:
        # Dict insertion must succeed (failure here would indicate an
        # allocator bug). 1.0.0b1 forbids returning a null Pointer
        # sentinel, so propagate the error instead of silently producing
        # a dangling pointer.
        raise e


def compile_regex(pattern: StringSpan) raises -> CompiledRegex:
    """Compile a regex pattern with caching for repeated use.

    Args:
        pattern: Regex pattern.

    Returns:
        Compiled regex object ready for matching.
    """
    var regex_cache_ptr = _get_regex_cache()
    var key = hash(pattern)
    var compiled: CompiledRegex

    if key in regex_cache_ptr[]:
        compiled = regex_cache_ptr[][key]
        if compiled.pattern == pattern:
            return compiled
        # Hash collision: fall through to a fresh compile and overwrite.

    # Cache miss: allocate the pattern String once for CompiledRegex to
    # own. `get_stats` and engine construction both need a real String.
    compiled = CompiledRegex(String(pattern))
    regex_cache_ptr[][key] = compiled
    return compiled


def clear_regex_cache():
    """Clear the compiled regex cache."""
    var regex_cache_ptr = _get_regex_cache()
    regex_cache_ptr[].clear()


# High-level convenience functions that match Python's re module interface
def search[
    O: ImmOrigin
](pattern: StringSpan, text: StringSpan[O]) raises -> Optional[Match[O]]:
    """Search for pattern in text (equivalent to re.search in Python).

    Args:
        pattern: Regex pattern.
        text: Text to search in.

    Returns:
        Optional Match if found.
    """
    var compiled_ptr = _compile_and_cache(pattern)
    return compiled_ptr[].match_next(text)


def findall[
    O: ImmOrigin
](pattern: StringSpan, text: StringSpan[O]) raises -> MatchList[O]:
    """Find all matches of pattern in text (equivalent to re.findall in Python).

    Args:
        pattern: Regex pattern.
        text: Text to search in.

    Returns:
        Matches container with all matches found.
    """
    var compiled_ptr = _compile_and_cache(pattern)
    return compiled_ptr[].match_all(text)


def split[
    O: ImmOrigin
](pattern: StringSpan, text: StringSpan[O], maxsplit: Int = 0) raises -> List[
    String
]:
    """Split `text` by the occurrences of `pattern` (equivalent to re.split).

    The text between successive non-overlapping matches is returned as a
    list of substrings; the matched separators themselves are removed. A
    separator at the very start or end (or two adjacent separators)
    yields an empty string in that position, matching Python's `re.split`.

    Args:
        pattern: Regex pattern to split on.
        text: Text to split.
        maxsplit: Maximum number of splits to perform. `0` (the default)
            means no limit; after `maxsplit` splits the remainder of the
            text is returned unsplit as the final element. A negative
            value performs no split at all (matching Python's `re.split`),
            returning the whole text as a single element.

    Returns:
        The list of substrings between matches.
    """
    var matches = findall(pattern, text)
    var result = List[String]()
    var prev_end = 0
    var splits_done = 0
    for i in range(len(matches)):
        if maxsplit != 0 and splits_done >= maxsplit:
            break
        ref m = matches[i]
        result.append(String(text[byte = prev_end : m.start_idx]))
        prev_end = m.end_idx
        splits_done += 1
    result.append(String(text[byte = prev_end : text.byte_length()]))
    return result^


def match_first[
    O: ImmOrigin
](pattern: StringSpan, text: StringSpan[O]) raises -> Optional[Match[O]]:
    """Match pattern at beginning of text (equivalent to re.match in Python).

    Args:
        pattern: Regex pattern.
        text: Text to match against.

    Returns:
        Optional Match if pattern matches at start of text.
    """
    var compiled_ptr = _compile_and_cache(pattern)
    var result = compiled_ptr[].match_first(text, 0)

    # Python's re.match only succeeds if match starts at position 0
    if result and result.value().start_idx == 0:
        return result
    else:
        return None


struct _ReplSegment(Copyable, Movable, TrivialRegisterPassable):
    """A segment of a pre-parsed replacement template.
    group_ref > 0: group reference \\N.
    group_ref == 0: literal bytes at [start, start+length) in repl.
    """

    comptime __unsafe_is_trivially_copyable = True
    var group_ref: Int
    var start: Int
    var length: Int

    @always_inline
    def __init__(out self, group_ref: Int, start: Int, length: Int):
        self.group_ref = group_ref
        self.start = start
        self.length = length


@always_inline
def _parse_repl_template(repl: StringSpan) -> List[_ReplSegment]:
    """Pre-parse replacement string into template segments.

    Returns a list of _ReplSegment. Literal runs are batched into single
    segments. Group references (\\1..\\9) are individual segments.
    This runs once per sub() call so the per-match interpolation just
    walks the pre-parsed template without re-scanning repl.
    """
    var repl_ptr = repl.unsafe_ptr()
    var repl_len = repl.byte_length()
    var segments = List[_ReplSegment](capacity=8)
    var i = 0
    var literal_start = 0

    while i < repl_len:
        if Int(repl_ptr[unsafe_offset=i]) == CHAR_SLASH and i + 1 < repl_len:
            var next_ch = Int(repl_ptr[unsafe_offset=i + 1])
            if next_ch >= CHAR_ONE and next_ch <= CHAR_NINE:
                if i > literal_start:
                    segments.append(
                        _ReplSegment(0, literal_start, i - literal_start)
                    )
                segments.append(_ReplSegment(next_ch - CHAR_ZERO, 0, 0))
                i += 2
                literal_start = i
                continue
        i += 1

    if literal_start < repl_len:
        segments.append(
            _ReplSegment(0, literal_start, repl_len - literal_start)
        )
    return segments^


@always_inline
def _has_group_refs(repl: StringSpan) -> Bool:
    """Check if repl contains \\1..\\9 backreferences."""
    var repl_ptr = repl.unsafe_ptr()
    var repl_len = repl.byte_length()
    for i in range(repl_len - 1):
        if Int(repl_ptr[unsafe_offset=i]) == CHAR_SLASH:
            var next_ch = Int(repl_ptr[unsafe_offset=i + 1])
            if next_ch >= CHAR_ONE and next_ch <= CHAR_NINE:
                return True
    return False


@always_inline
def _detect_fixed_width_groups(
    pattern: StringSpan,
) -> Optional[List[Int]]:
    """Detect if pattern is a sequence of fixed-width \\d{N} capture groups
    with optional fixed-width literals/escapes between them.

    Returns a list encoding the pattern structure: positive values are
    capture group widths (in order), negative values are inter-group
    literal byte counts to skip. Example: `(\\d{3})-(\\d{4})` returns
    [3, -1, 4].

    Returns None if the pattern doesn't qualify (alternation, variable
    quantifiers, nested groups, non-\\d groups, character classes).
    """
    var p = pattern.unsafe_ptr()
    var plen = pattern.byte_length()
    var segments = List[Int]()
    var i = 0
    var literal_run = 0  # track bytes of literal content between groups

    while i < plen:
        if Int(p[unsafe_offset=i]) == CHAR_LEFT_PAREN:
            # Flush any literal run
            if literal_run > 0:
                segments.append(-literal_run)
                literal_run = 0

            # Check for non-capturing (?:...)
            if (
                i + 1 < plen
                and Int(p[unsafe_offset=i + 1]) == CHAR_QUESTION_MARK
            ):
                return None

            i += 1  # skip (

            # Expect \d or \d{N}
            if (
                i + 1 >= plen
                or Int(p[unsafe_offset=i]) != CHAR_SLASH
                or Int(p[unsafe_offset=i + 1]) != CHAR_DIGIT
            ):
                return None
            i += 2  # skip \d

            # Check for {N}
            if i < plen and Int(p[unsafe_offset=i]) == CHAR_LEFT_CURLY:
                i += 1  # skip {
                var num_start = i
                while (
                    i < plen
                    and Int(p[unsafe_offset=i]) >= CHAR_ZERO
                    and Int(p[unsafe_offset=i]) <= CHAR_NINE
                ):
                    i += 1
                if (
                    i == num_start
                    or i >= plen
                    or Int(p[unsafe_offset=i]) != CHAR_RIGHT_CURLY
                ):
                    return None
                var width = 0
                for j in range(num_start, i):
                    width = width * 10 + (Int(p[unsafe_offset=j]) - CHAR_ZERO)
                i += 1  # skip }
                segments.append(width)
            elif i < plen and Int(p[unsafe_offset=i]) == CHAR_RIGHT_PAREN:
                # Bare \d: width 1
                segments.append(1)
            else:
                return None  # Variable quantifier

            # Expect closing )
            if i >= plen or Int(p[unsafe_offset=i]) != CHAR_RIGHT_PAREN:
                return None
            i += 1  # skip )
        elif (
            Int(p[unsafe_offset=i]) == CHAR_VERTICAL_BAR
            or Int(p[unsafe_offset=i]) == CHAR_LEFT_BRACKET
        ):
            return None
        else:
            # Literal or escape between groups
            if Int(p[unsafe_offset=i]) == CHAR_SLASH and i + 1 < plen:
                literal_run += (
                    1  # the escaped char takes 1 byte in matched text
                )
                i += 2
            else:
                literal_run += 1
                i += 1

    # Check we found at least one group
    var has_group = False
    for seg in segments:
        if seg > 0:
            has_group = True
            break
    if not has_group:
        return None
    return segments^

    # _interpolate_groups removed: replaced by _apply_template_groups
    # which uses the pre-parsed template instead of re-scanning repl.


@always_inline
def _apply_template_fixed(
    template: List[_ReplSegment],
    repl_ptr: ImmPointer[Byte, _],
    text_ptr: ImmPointer[Byte, _],
    match_start: Int,
    group_offsets: Array[Int, 10],
    group_widths: Array[Int, 10],
    num_groups: Int,
    output_estimate: Int,
) -> String:
    """Apply pre-parsed template using precomputed fixed-width group offsets.

    No repl scanning. Walks the template list and emits slices.
    """
    var out = String(capacity_bytes=output_estimate + 4)
    var tpl_ptr = template.unsafe_ptr()
    var tpl_len = len(template)

    for ti in range(tpl_len):
        ref seg = tpl_ptr[unsafe_offset=ti]
        if seg.group_ref > 0 and seg.group_ref <= num_groups:
            var gs = match_start + group_offsets[seg.group_ref]
            var gw = group_widths[seg.group_ref]
            out += slice_from_ptr(text_ptr.unsafe_offset(gs), gw)
        else:
            out += slice_from_ptr(repl_ptr.unsafe_offset(seg.start), seg.length)
    return out


@always_inline
def _apply_template_groups[
    O: ImmOrigin
](
    template: List[_ReplSegment],
    repl_ptr: ImmPointer[Byte, _],
    groups: List[Match[O]],
    group_idx: Array[Int, 10],
) -> String:
    """Apply pre-parsed template using NFA-extracted group matches."""
    var out = String(capacity_bytes=32)
    var tpl_ptr = template.unsafe_ptr()
    var tpl_len = len(template)

    for ti in range(tpl_len):
        ref seg = tpl_ptr[unsafe_offset=ti]
        if seg.group_ref > 0:
            var idx = group_idx[seg.group_ref]
            if idx >= 0:
                out += groups[idx].get_match_text()
        else:
            out += slice_from_ptr(repl_ptr.unsafe_offset(seg.start), seg.length)
    return out


@always_inline
def _parse_repl_info(
    repl: StringSpan,
) -> Tuple[Bool, List[_ReplSegment]]:
    """Scan repl for `\\1..\\9` group references and pre-parse the
    template when any are present. Returns (use_groups, template);
    template is an empty list when use_groups is False."""
    var use_groups = _has_group_refs(repl)
    if use_groups:
        return (True, _parse_repl_template(repl))
    return (False, List[_ReplSegment]())


@always_inline
def _sub_impl(
    compiled: CompiledRegex,
    repl: StringSpan,
    text: StringSpan,
    count: Int = 0,
) raises -> String:
    """Parse repl and delegate to `_sub_impl_with_repl`. Module-level
    `sub()` caches the parse and calls `_sub_impl_with_repl` directly.
    """
    var info = _parse_repl_info(repl)
    return _sub_impl_with_repl(compiled, repl, text, count, info[0], info[1])


@always_inline
def _sub_impl_with_repl(
    compiled: CompiledRegex,
    repl: StringSpan,
    text: StringSpan,
    count: Int,
    use_groups: Bool,
    imm template: List[_ReplSegment],
) raises -> String:
    """Core sub() body with pre-parsed repl info passed in.

    Three fast paths:
    1. No group refs: literal replacement via optimized matcher chain.
    2. Fixed-width \\d{N} groups + len(text)==total_width: skip match entirely,
       slice at precomputed offsets.
    3. Fixed-width groups + search needed: DFA match_next + offset slicing.
    4. General: NFA match_next_with_groups for complex patterns.
    """
    var text_len = text.byte_length()
    var text_ptr = text.unsafe_ptr()
    var result = String(capacity_bytes=text_len + 64)
    var pos = 0
    var replacements = 0

    if use_groups:
        var repl_ptr = repl.unsafe_ptr()

        if compiled._fixed_sub_total_width >= 0:
            ref group_offsets = compiled._fixed_sub_offsets
            ref group_widths = compiled._fixed_sub_widths
            var num_groups = compiled._fixed_sub_num_groups
            var total_width = compiled._fixed_sub_total_width

            # Estimate output size from template.
            var output_est = 0
            for tseg in template:
                if tseg.group_ref > 0 and tseg.group_ref <= num_groups:
                    output_est += group_widths[tseg.group_ref]
                else:
                    output_est += tseg.length

            # FAST PATH (no literal separators, whole-text match):
            # validate digit-ness and emit the template at position 0
            # without any engine dispatch. For patterns with literal
            # separators the DFA path below still applies.
            if compiled._fixed_sub_concat and text_len == total_width:
                var all_digits = True
                for i in range(total_width):
                    var b = Int(text_ptr[unsafe_offset=i])
                    if b < CHAR_ZERO or b > CHAR_NINE:
                        all_digits = False
                        break
                if all_digits:
                    return _apply_template_fixed(
                        template,
                        repl_ptr,
                        text_ptr,
                        0,
                        group_offsets,
                        group_widths,
                        num_groups,
                        output_est,
                    )
                return String(text)

            # DFA fast path: match_next + offset slicing
            while pos <= text_len:
                var m = compiled.match_next(text, pos)
                if not m:
                    break
                var match_start = m.value().start_idx
                var match_end = m.value().end_idx

                if match_start > pos:
                    result += slice_from_ptr(
                        text_ptr.unsafe_offset(pos), match_start - pos
                    )

                result += _apply_template_fixed(
                    template,
                    repl_ptr,
                    text_ptr,
                    match_start,
                    group_offsets,
                    group_widths,
                    num_groups,
                    output_est,
                )
                replacements += 1

                if match_end == match_start:
                    if match_end < text_len:
                        result += slice_from_ptr(
                            text_ptr.unsafe_offset(match_end), 1
                        )
                    pos = match_end + 1
                else:
                    pos = match_end

                if count > 0 and replacements >= count:
                    break
        else:
            # General group path: NFA with pre-parsed template
            while pos <= text_len:
                var mg = (
                    compiled.matcher.nfa_matcher.engine.match_next_with_groups(
                        text, pos
                    )
                )
                if not mg[0]:
                    break
                var m = mg[0].value()

                if m.start_idx > pos:
                    result += slice_from_ptr(
                        text_ptr.unsafe_offset(pos), m.start_idx - pos
                    )

                # Build group index for this match
                var group_idx = Array[Int, 10](fill=-1)
                for gi in range(len(mg[1])):
                    var gid = mg[1][gi].group_id
                    if 1 <= gid <= 9:
                        group_idx[gid] = gi

                result += _apply_template_groups(
                    template, repl_ptr, mg[1], group_idx
                )
                replacements += 1

                if m.end_idx == m.start_idx:
                    if m.end_idx < text_len:
                        result += slice_from_ptr(
                            text_ptr.unsafe_offset(m.end_idx), 1
                        )
                    pos = m.end_idx + 1
                else:
                    pos = m.end_idx

                if count > 0 and replacements >= count:
                    break
    else:
        # No group refs: literal replacement
        while pos <= text_len:
            var m = compiled.match_next(text, pos)
            if not m:
                break
            var match_start = m.value().start_idx
            var match_end = m.value().end_idx

            if match_start > pos:
                result += slice_from_ptr(
                    text_ptr.unsafe_offset(pos), match_start - pos
                )

            result += repl
            replacements += 1

            if match_end == match_start:
                if match_end < text_len:
                    result += slice_from_ptr(
                        text_ptr.unsafe_offset(match_end), 1
                    )
                pos = match_end + 1
            else:
                pos = match_end

            if count > 0 and replacements >= count:
                break

    if pos < text_len:
        result += slice_from_ptr(text_ptr.unsafe_offset(pos), text_len - pos)

    return result


def sub(
    pattern: StringSpan,
    repl: StringSpan,
    text: StringSpan,
    count: Int = 0,
) raises -> String:
    """Replace occurrences of pattern in text with repl (equivalent to re.sub).

    If repl contains \\1..\\9 backreferences, they are replaced with the
    corresponding capture group text from each match.

    Args:
        pattern: Regex pattern to search for.
        repl: Replacement string (may contain \\1..\\9 group references).
        text: Text to search and replace in.
        count: Maximum number of replacements (0 means replace all).

    Returns:
        New string with replacements applied.
    """
    var cache = _get_last_sub_cache()
    var pattern_addr = Int(pattern.unsafe_ptr())
    var pattern_len = pattern.byte_length()

    var pattern_hash: UInt64
    if (
        cache[].pattern_addr == pattern_addr
        and cache[].pattern_len == pattern_len
    ):
        pattern_hash = cache[].pattern_hash
    else:
        pattern_hash = hash(pattern)
        cache[].pattern_addr = pattern_addr
        cache[].pattern_len = pattern_len
        cache[].pattern_hash = pattern_hash

    var compiled_ptr = _compile_and_cache_with_key(pattern, pattern_hash)

    if cache[].repl != repl:
        # Cache miss: parse into the cache slot directly so the template
        # is stored without an extra `.copy()`. _sub_impl_with_repl then
        # reads it back through the cache ref.
        cache[].repl = String(repl)
        cache[].repl_has_groups = _has_group_refs(repl)
        if cache[].repl_has_groups:
            cache[].repl_template = _parse_repl_template(repl)
        else:
            cache[].repl_template = List[_ReplSegment]()

    return _sub_impl_with_repl(
        compiled_ptr[],
        repl,
        text,
        count,
        cache[].repl_has_groups,
        cache[].repl_template,
    )
