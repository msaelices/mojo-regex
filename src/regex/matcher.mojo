"""
Matchers and the public functions.

The lazy DFA runs the patterns, except literals and runs of a class such as
`[a-z]+`, which `DFAEngine` finds with SIMD.
"""
from std.memory import bitcast
from std.memory import ArcPointer, Pointer
from std.memory.alloc import unsafe_alloc
from std.os import abort
from std.ffi import _Global

from regex.aliases import (
    char,
    is_inside_character,
    next_character,
    slice_from_ptr,
)

from regex.ast import (
    ASTNode,
    group_names,
    has_non_ascii,
    is_word_class,
    NodeKind,
    OtherMembers,
)
from regex.matching import Captures, Match, MatchList, find_group
from regex.dfa import DFAEngine, compile_dfa_pattern
from regex.flags import Flags
from regex.lazy_dfa import LazyDFA
from regex.program import GroupFinder, Program, compile_ast
from regex.simd_ops import has_non_ascii_byte, simd_find_byte, simd_search
from regex.parser import parse
from regex.words import character_start, is_word_character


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
        if child.type == .word_boundary or child.type == .line_start:
            continue  # It has no width, so the match starts there too
        if child.type != .element or child.min != 1 or child.max != 1:
            break
        literal += child.value
    return literal^


def _leading_run(ast: ASTNode) -> Int:
    """Return how many characters of the same class every match starts with, or
    1 if it is not a repeated class of ASCII characters, maybe with `\\w`."""
    if ast.get_children_len() != 1 or ast.get_child(0).type != .group:
        return 1
    return _leading_run_of_group(ast.get_child(0))


def _leading_run_of_group(group: ASTNode) -> Int:
    for ref child in group.children:
        match child.type:
            case .word_boundary | .line_start:
                continue  # It has no width, so the match starts there too
            case .group if child.min == 1 and child.max == 1:
                return _leading_run_of_group(child)
            case .digit | .word | .space | .range:
                if child.positive_logic and (
                    not has_non_ascii(child) or is_word_class(child)
                ):
                    return max(child.min, 1)
                return 1
            case _:
                return 1
    return 1


def _ascii_word_run(ast: ASTNode) -> Optional[ASTNode]:
    """Return the ASCII version of a pattern such as `\\w+` or `([\\w.-]+)`, or
    nothing for any other."""
    if not _is_word_run(ast):
        return None
    var ascii = ast.copy()
    _make_ascii_run(ascii)
    return ascii^


def _is_word_run(node: ASTNode) -> Bool:
    if node.type == .root or node.type == .group:
        return (
            len(node.children) == 1
            and (node.type == .root or node.min == node.max == 1)
            and _is_word_run(node.children[0])
        )
    return (
        node.min == 1
        and node.max == -1
        and not node.lazy
        and is_word_class(node)
    )


def _make_ascii_run(mut node: ASTNode):
    if node.type == .root or node.type == .group:
        _make_ascii_run(node.children[0])
    else:
        node.others = .nothing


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
        elif (
            child.type == .wildcard
            and child.min == 0
            and child.max == -1
            and not child.lazy
        ):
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
    """Maximum number of characters before it, or -1 if they are an unbounded
    run of a class that does not have the byte, as in `[a-z]+@`."""
    var is_word_run: Bool
    """Whether that class has `\\w`, with its non-ASCII letters."""

    def __init__(
        out self,
        byte: Int = -1,
        min_offset: Int = 0,
        max_offset: Int = 0,
        is_word_run: Bool = False,
    ):
        self.byte = byte
        self.min_offset = min_offset
        self.max_offset = max_offset
        self.is_word_run = is_word_run


comptime MAX_REQUIRED_BYTE_STARTS = 8
"""Most starts worth trying per occurrence of the required byte."""


@always_inline
def _is_ascii_before(text_ptr: Pointer[Byte, _], pos: Int) -> Bool:
    """Check if the `MAX_REQUIRED_BYTE_STARTS` bytes before `pos` are ASCII."""
    if pos < MAX_REQUIRED_BYTE_STARTS:
        return False
    var before = text_ptr.unsafe_load[width=MAX_REQUIRED_BYTE_STARTS](
        pos - MAX_REQUIRED_BYTE_STARTS
    )
    return bitcast[DType.uint64, 1](before) & 0x8080808080808080 == 0


@no_inline
def _word_run_start(
    text: StringSpan, start: Int, end: Int, members: Pointer[UInt8, _]
) -> Int:
    """Return where the run of a class such as `[\\w.-]` before `end` starts, but
    not before `start`. `members` is the table of its ASCII members."""
    var text_ptr = text.unsafe_ptr()
    var pos = end
    while pos > start:
        var byte = Int(text_ptr[unsafe_offset=pos - 1])
        if byte < 128:
            if members[unsafe_offset=byte] == 0:
                break
            pos -= 1
            continue
        var first = character_start(text, pos - 1)
        if not is_word_character(text, first):
            break
        pos = first
    return max(pos, start)


@no_inline
def _skip_characters_back(
    text_ptr: Pointer[Byte, _], start: Int, end: Int, count: Int
) -> Int:
    """Return the position `count` characters before `end`, or `start` if it is
    not that far."""
    var pos = end
    for _ in range(count):
        if pos <= start:
            break
        pos -= 1
        while pos > start and is_inside_character(
            Int(text_ptr[unsafe_offset=pos])
        ):
            pos -= 1
    return pos


def _match_width(node: ASTNode) -> Tuple[Int, Int]:
    """Return the minimum bytes and the maximum characters a node matches, -1 if
    unbounded. The bytes of a non-ASCII literal count as characters."""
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
        case .start | .end | .line_start | .line_end | .word_boundary:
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
            # The lookup has just the class of the run, as the run goes first
            # and is not empty. Not with `[a-zñ]`: it has only the first byte.
            var is_word_run = is_word_class(child)
            var is_run = (
                i == 0
                and child.min == 1
                and (is_word_run or not has_non_ascii(child))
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
                    return RequiredByte(byte, 1, -1, is_word_run)
            return RequiredByte()
        lo += width[0]
        hi += width[1]
        if hi - lo >= MAX_REQUIRED_BYTE_STARTS:
            return RequiredByte()
    return RequiredByte()


struct DFAMatcher(Boolable, Copyable):
    """Matcher for the patterns that a SIMD scan solves."""

    var engine_ptr: Optional[ArcPointer[DFAEngine]]
    """The DFA, shared between copies because it never changes. None if the
    pattern needs the lazy DFA."""

    def __init__(out self):
        """Default constructor for empty DFA matcher."""
        self.engine_ptr = None

    def __init__(out self, ast: ASTNode, program: Program):
        """Compile the pattern if a SIMD scan solves it.

        Args:
            ast: AST representing the regex pattern.
            program: The program of `ast`.
        """
        self.engine_ptr = None
        try:
            # `[a-z]+` needs two states
            var dfa = compile_dfa_pattern(ast, program, max_states=2)
            if dfa.has_shortcut():
                self.engine_ptr = ArcPointer(dfa^)
        except:
            pass  # It needs more states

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


struct LazyDFAMatcher(Copyable):
    """Matcher for any pattern, with a lazy DFA.

    The lazy DFA is behind a pointer because it caches transitions as it
    runs, while the matching methods take a read-only `self`.
    """

    var _lazy_dfa_ptr: Pointer[LazyDFA, MutUntrackedOrigin]
    """Heap-allocated lazy DFA, owned by the matcher."""
    var _capture_program: Program
    """Program that finds the groups of a match."""
    var group_names: ArcPointer[List[String]]
    """The name of every group, shared with the `Captures`."""
    var _dotstar_shape: _DotstarShape
    """Whether the pattern is just a literal and `.*`."""
    var _dotstar_literal: String
    """The literal of such a pattern."""

    def __init__(out self, ast: ASTNode) raises:
        """Compile the pattern."""
        self._capture_program = compile_ast(ast, captures=True)
        self.group_names = ArcPointer(group_names(ast))
        var dotstar = _dotstar_shape(ast)
        self._dotstar_shape = dotstar[0]
        self._dotstar_literal = dotstar[1]
        var prefix = _leading_literal(ast)
        if prefix.byte_length() < 2:
            prefix = ""  # The first byte filter does it
        self._lazy_dfa_ptr = unsafe_alloc[LazyDFA](1)
        self._lazy_dfa_ptr.unsafe_write(
            LazyDFA(compile_ast(ast), prefix^, _leading_run(ast))
        )

    def __init__(out self, *, copy: Self):
        """Copy constructor. Deep-copies owned engines."""
        self._lazy_dfa_ptr = unsafe_alloc[LazyDFA](1)
        self._lazy_dfa_ptr.unsafe_write(copy._lazy_dfa_ptr[].copy())
        self._capture_program = copy._capture_program.copy()
        self.group_names = copy.group_names
        self._dotstar_shape = copy._dotstar_shape
        self._dotstar_literal = copy._dotstar_literal

    def __init__(out self, *, deinit move: Self):
        """Move constructor. Transfers ownership of the heap-allocated
        engines from `move` to `self`."""
        self._lazy_dfa_ptr = move._lazy_dfa_ptr
        self._capture_program = move._capture_program^
        self.group_names = move.group_names^
        self._dotstar_shape = move._dotstar_shape
        self._dotstar_literal = move._dotstar_literal^

    def __deinit__(deinit self):
        """Free the heap-allocated lazy DFA."""
        self._lazy_dfa_ptr.unsafe_deinit_pointee()
        self._lazy_dfa_ptr.unsafe_free()

    @always_inline
    def match_first[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Match at `start`."""
        return self._lazy_dfa_ptr[].match_first(text, start)

    def match_full[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Match from `start` to the end of the text."""
        return self._lazy_dfa_ptr[].match_full(text, start)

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
            and Int(text_ptr[unsafe_offset=first - 1]) != char["\n"]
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
        return self._lazy_dfa_ptr[].match_next(text, start)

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
        return self._lazy_dfa_ptr[].match_all(text)


@always_inline
def _line_end(text: StringSpan, start: Int) -> Int:
    """Return the position of the first newline from `start` on, or the end."""
    var text_len = text.byte_length()
    var pos = simd_find_byte(
        text.unsafe_ptr(), start, text_len, UInt8(char["\n"])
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


struct HybridMatcher(Copyable):
    """Matcher that chooses the engine for the pattern."""

    var dfa_matcher: DFAMatcher
    """Matcher for literals and runs of a class."""
    var lazy_dfa_matcher: LazyDFAMatcher
    """Matcher for the rest, and for the groups of `sub()`."""
    var is_wildcard_match_any: Bool
    """True if pattern is exactly .* (matches any string)."""
    var _use_dfa: Bool
    """Whether `dfa_matcher` has the pattern."""
    var _use_ascii_dfa: Bool
    """Whether `dfa_matcher` has the ASCII version of the pattern, as in `\\w+`.
    It is right if there are no other characters where it looked. The lazy DFA
    knows the first bytes too."""
    var _required_byte: RequiredByte
    """Literal to locate matches with in `match_all`: memchr finds it, and the
    lazy DFA only runs from the few starts at the right distance."""

    def __init__(out self, pattern: String, flags: Flags = .NONE) raises:
        """Compile the pattern.

        Args:
            pattern: Regex pattern string to compile.
            flags: The flags for all the pattern.
        """
        self = Self(pattern, parse(pattern, flags), flags)

    def __init__(out self, pattern: String, ast: ASTNode, flags: Flags) raises:
        """Compile a pattern that is already parsed.

        Args:
            pattern: Regex pattern string to compile.
            ast: The AST of `pattern`.
            flags: The flags for all the pattern.
        """
        # Early optimization: Check for wildcard match any pattern (.*)
        self.is_wildcard_match_any = (
            _is_wildcard_match_any(pattern) and Flags.DOT_ALL not in flags
        )

        # Fast path: Skip all expensive operations for .* pattern
        if self.is_wildcard_match_any:
            # Initialize with minimal state for .* pattern
            self.dfa_matcher = DFAMatcher()
            self._use_dfa = False
            self._use_ascii_dfa = False
            self._required_byte = RequiredByte()
            # A required field, but it is not used
            self.lazy_dfa_matcher = LazyDFAMatcher(ast)
            return

        self.lazy_dfa_matcher = LazyDFAMatcher(ast)
        ref lazy_dfa = self.lazy_dfa_matcher._lazy_dfa_ptr[]
        self.dfa_matcher = DFAMatcher(ast, lazy_dfa.program)
        self._use_dfa = Bool(self.dfa_matcher)
        self._use_ascii_dfa = False
        if lazy_dfa.has_filter:
            if case .some(ascii) = _ascii_word_run(ast):
                self.dfa_matcher = DFAMatcher(ascii, compile_ast(ascii))
                self._use_ascii_dfa = Bool(self.dfa_matcher)

        # For patterns that can start anywhere, unless they have a literal to
        # search at the start, which is better
        self._required_byte = RequiredByte()
        if (
            not self._use_dfa
            and self.lazy_dfa_matcher._dotstar_shape == .none
            and lazy_dfa.literal_prefix.byte_length() == 0
            and lazy_dfa.has_filter
            and lazy_dfa.start_state_id == lazy_dfa.mid_start_state_id
        ):
            self._required_byte = _find_required_byte(
                ast, lazy_dfa.first_bytes.lookup_table
            )

    @always_inline
    def is_match(self, text: StringSpan, start: Int = 0) -> Bool:
        """Check if pattern matches without computing boundaries."""
        if self.is_wildcard_match_any:
            return start <= text.byte_length()

        if self._use_dfa:
            return self.dfa_matcher.is_match(text, start)

        if self._use_ascii_dfa and self.dfa_matcher.is_match(text, start):
            return True
        return self.lazy_dfa_matcher._lazy_dfa_ptr[].is_match(text, start)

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

        if self._use_dfa:
            return self.dfa_matcher.match_first(text, start)
        if self._use_ascii_dfa:
            var found = self.dfa_matcher.match_first(text, start)
            if case .some(m) = found:
                if (
                    m.end_idx == text.byte_length()
                    or text.unsafe_ptr()[unsafe_offset=m.end_idx] < 128
                ):
                    return found
        return self.lazy_dfa_matcher.match_first(text, start)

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
        if self._use_dfa:
            return self.dfa_matcher.match_next(text, start)
        if self._use_ascii_dfa:
            ref lazy_dfa = self.lazy_dfa_matcher._lazy_dfa_ptr[]
            var pos = lazy_dfa.first_bytes.find_first_nibble_match(
                text.unsafe_ptr(), start, text.byte_length()
            )
            if pos == -1:
                return None
            var found = self.match_first(text, pos)
            if found:
                return found
            return self.lazy_dfa_matcher.match_next(text, pos + 1)
        return self.lazy_dfa_matcher.match_next(text, start)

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
        # Required-byte prefilter path: for patterns like
        # `[a-zA-Z0-9._%+-]+@[...]\.[...]` where `@` is a required 1-byte
        # literal NOT in the first-element class. memchr-scan for `@`,
        # backward-scan to the earliest possible match start (greedy
        # first-element class match), then DFA.match_first from there.
        # Near-memchr throughput on non-matching spans.
        if self._required_byte.byte >= 0:
            return self._match_all_required_byte(text)

        # Standard path: Use regular engine matching
        if self._use_dfa or (
            self._use_ascii_dfa and not has_non_ascii_byte(text)
        ):
            return self.dfa_matcher.match_all(text)
        return self.lazy_dfa_matcher.match_all(text)

    def match_full[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Match from `start` to the end of the text."""
        var text_len = text.byte_length()
        if start > text_len:
            return None
        if self.is_wildcard_match_any or self._use_dfa:
            guard case .some(m) = self.match_first(text, start) else:
                return None
            if m.end_idx == text_len:
                return m
            if self.is_wildcard_match_any:
                return None
        return self.lazy_dfa_matcher.match_full(text, start)

    def _match_all_required_byte[
        O: ImmOrigin
    ](self, text: StringSpan[O]) raises -> MatchList[O]:
        """`find_all` fast path for patterns with a rare required byte."""
        var text_len = text.byte_length()
        var matches = MatchList[O](
            capacity=text_len >> 7 if text_len >= 1024 else 0
        )
        var text_ptr = text.unsafe_ptr()
        var required = self._required_byte
        var needle = UInt8(required.byte)
        ref first_bytes = (
            self.lazy_dfa_matcher._lazy_dfa_ptr[].first_bytes.lookup_table
        )
        var pos = 0
        ref lazy_dfa = self.lazy_dfa_matcher._lazy_dfa_ptr[]
        lazy_dfa.start_search(text_len)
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
                    and first_bytes[Int(text_ptr[unsafe_offset=start - 1])] != 0
                ):
                    start -= 1
                if (
                    start > pos
                    and required.is_word_run
                    and text_ptr[unsafe_offset=start - 1] >= 128
                ):
                    start = _word_run_start(
                        text,
                        pos,
                        start,
                        Pointer(to=first_bytes).unsafe_bitcast[UInt8](),
                    )
                last_start = start
            else:
                start = max(pos, hit - required.max_offset)
                if start > pos and not _is_ascii_before(text_ptr, hit):
                    start = _skip_characters_back(
                        text_ptr, pos, hit, required.max_offset
                    )
            pos = hit - required.min_offset + 1
            while start <= last_start:
                if first_bytes[Int(text_ptr[unsafe_offset=start])] == 0:
                    start += 1
                    continue
                var found = self.lazy_dfa_matcher.match_first(text, start)
                if case .some(m) = found:
                    matches.append(m)
                    pos = m.end_idx
                    break
                start += 1
                if lazy_dfa.is_slow():
                    var next = lazy_dfa.match_next_linear(text, start)
                    guard case .some(m) = next else:
                        return matches^
                    matches.append(m)
                    pos = m.end_idx
                    break
        return matches^

    def get_engine_type(self) -> String:
        """Get the type of engine being used (for debugging/profiling).

        Returns:
            String indicating which engine is active.
        """
        return "DFA" if self._use_dfa else "LazyDFA"


struct CompiledRegex(ImplicitlyCopyable, Movable):
    """High-level compiled regex object with caching and optimization.

    Compile a pattern once with it to skip the cache lookup of the module
    level functions.
    """

    var matcher: HybridMatcher
    """The hybrid matcher instance for this compiled regex."""
    var pattern: String
    """The original regex pattern string."""
    var flags: Flags
    """The flags it was compiled with, besides those in the pattern."""
    var _fixed_sub_total_width: Int
    """For patterns matching a sequence of fixed-width `(\\d{N})`
    capture groups (with optional fixed-byte literal separators): the
    total byte width of one match. Negative means the pattern isn't a
    fixed-width form and `sub()` looks for the groups of each match."""
    var _fixed_sub_num_groups: Int
    """Number of capture groups in the fixed-width pattern (1..9)."""
    var _fixed_sub_offsets: Array[Int, 10]
    """Byte offset of each capture group relative to the match start.
    Indexed by group number, and 0 for the whole match."""
    var _fixed_sub_widths: Array[Int, 10]
    """Byte width of each capture group. Indexed by group number."""
    var _fixed_sub_concat: Bool
    """True when the fixed-width pattern has no literal separators (pure
    concatenated `(\\d{N})` groups). Enables the whole-text-match
    validate-and-emit fast path in `sub()`. False patterns keep the
    DFA match_next + offset-slicing path."""

    def __init__(out self, pattern: String, flags: Flags = .NONE) raises:
        """Compile a regex pattern with automatic optimization.

        Args:
            pattern: Regex pattern string.
            flags: The flags for all the pattern.
        """
        self.pattern = pattern
        self.flags = flags
        var ast = parse(pattern, flags)
        self.matcher = HybridMatcher(pattern, ast, flags)
        self._fixed_sub_total_width = -1
        self._fixed_sub_num_groups = 0
        self._fixed_sub_offsets = Array[Int, 10](fill=0)
        self._fixed_sub_widths = Array[Int, 10](fill=0)
        self._fixed_sub_concat = False
        self._try_precompute_fixed_sub(ast)

    def __init__(out self, *, copy: Self):
        """Copy constructor, written by hand to allow implicit copies."""
        self.matcher = copy.matcher.copy()
        self.pattern = copy.pattern
        self.flags = copy.flags
        self._fixed_sub_total_width = copy._fixed_sub_total_width
        self._fixed_sub_num_groups = copy._fixed_sub_num_groups
        self._fixed_sub_offsets = copy._fixed_sub_offsets.copy()
        self._fixed_sub_widths = copy._fixed_sub_widths.copy()
        self._fixed_sub_concat = copy._fixed_sub_concat

    def _try_precompute_fixed_sub(mut self, ast: ASTNode):
        """If `pattern` is a sequence of fixed-width `(\\d{N})` capture
        groups (with optional fixed-byte literal separators),
        precompute offsets/widths/total_width so `sub()` can skip the
        search for the groups. Sets `_fixed_sub_concat` when there are no
        literal separators, enabling an additional whole-text-match
        fast path that validates digits and emits the template
        without any engine dispatch."""
        if ast.get_child(0).type != .group:
            return

        var num_groups = 0
        var total_width = 0
        var only_groups = True
        for ref child in ast.get_child(0).children:
            match child.type:
                case .group:
                    if (
                        not child.is_capturing()
                        or child.min != 1
                        or child.max != 1
                        or child.get_children_len() != 1
                    ):
                        return
                    ref digits = child.get_child(0)
                    if (
                        digits.type != .digit
                        or digits.min != digits.max
                        or digits.min == 0
                    ):
                        return
                    num_groups += 1
                    if num_groups > 9:
                        return
                    self._fixed_sub_offsets[num_groups] = total_width
                    self._fixed_sub_widths[num_groups] = digits.min
                    total_width += digits.min
                case .element:
                    if child.min != child.max:
                        return
                    total_width += child.min
                    only_groups = False
                case .start | .end:
                    only_groups = False
                case _:
                    return

        if num_groups == 0:
            return
        self._fixed_sub_num_groups = num_groups
        self._fixed_sub_total_width = total_width
        self._fixed_sub_widths[0] = total_width
        self._fixed_sub_concat = only_groups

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

    def full_match[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Match the whole text. This is equivalent to re.fullmatch in Python.

        Args:
            text: Input text to match.
            start: Starting position (default 0).

        Returns:
            The match if the pattern can match from start to the end.
        """
        return self.matcher.match_full(text, start)

    def find_iter[
        O: ImmOrigin
    ](self, text: StringSpan[O]) -> MatchIterator[origin_of(self), O]:
        """Iterate over the matches in text, finding each one when needed.

        Args:
            text: Input text to search.

        Returns:
            An iterator of `Match`.
        """
        return MatchIterator(Pointer(to=self), text)

    def captures_iter[
        O: ImmOrigin
    ](self, text: StringSpan[O]) -> CapturesIterator[origin_of(self), O]:
        """Iterate over the matches in text, with their capture groups.

        Args:
            text: Input text to search.

        Returns:
            An iterator of `Captures`.
        """
        return CapturesIterator(self.find_iter(text))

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

    def captures[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Captures[O]]:
        """Find the first match in text, with its capture groups.

        Finding the groups takes longer than finding the match, so use
        `match_next` if you don't need them.

        Args:
            text: Input text to search.
            start: Starting position (default 0).

        Returns:
            The groups of the match if found.
        """
        guard case .some(m) = self.match_next(text, start) else:
            return None
        var finder = GroupFinder()
        return self._captures_of(m, text, finder)

    def _captures_of[
        O: ImmOrigin
    ](
        self, m: Match[O], text: StringSpan[O], mut finder: GroupFinder
    ) -> Captures[O]:
        """Find the groups of a match."""
        ref matcher = self.matcher.lazy_dfa_matcher
        var slots: List[Int]
        if len(matcher.group_names[]) == 1:
            slots = [m.start_idx, m.end_idx]
        else:
            slots = List[Int]()
            finder.match_groups(
                matcher._capture_program, text, m.start_idx, m.end_idx, slots
            )
        return Captures(text, slots^, matcher.group_names)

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
            repl: Replacement string (may contain group references: \\1..\\9,
                \\g<12> or \\g<name>).
            text: Text to search and replace in.
            count: Maximum number of replacements (0 means replace all).

        Returns:
            New string with replacements applied.
        """
        var replaced = 0
        return _sub_impl(self, repl, text, count, replaced)

    def sub[
        F: def[O: ImmOrigin](Captures[O]) raises -> String
    ](self, repl: F, text: StringSpan, count: Int = 0) raises -> String:
        """Replace every match with what a function returns for it.

        Args:
            repl: Function that gets the `Captures` of the match.
            text: Text to search and replace in.
            count: Maximum number of replacements (0 means replace all).

        Returns:
            New string with replacements applied.
        """
        return self.subn(repl, text, count)[0]

    def subn(
        self, repl: StringSpan, text: StringSpan, count: Int = 0
    ) raises -> Tuple[String, Int]:
        """Do the same as `sub`, and count the replacements.

        Args:
            repl: Replacement string, as in `sub`.
            text: Text to search and replace in.
            count: Maximum number of replacements (0 means replace all).

        Returns:
            The new string and the number of replacements.
        """
        var replaced = 0
        var result = _sub_impl(self, repl, text, count, replaced)
        return (result^, replaced)

    def subn[
        F: def[O: ImmOrigin](Captures[O]) raises -> String
    ](self, repl: F, text: StringSpan, count: Int = 0) raises -> Tuple[
        String, Int
    ]:
        """Do the same as `sub`, and count the replacements.

        Args:
            repl: Function that gets the `Captures` of the match.
            text: Text to search and replace in.
            count: Maximum number of replacements (0 means replace all).

        Returns:
            The new string and the number of replacements.
        """
        var result = String(capacity_bytes=text.byte_length() + 64)
        var bytes = text.as_bytes()
        var pos = 0
        var replaced = 0
        for m in self.captures_iter(text):
            var span = m.span()
            result += StringSpan(unsafe_from_utf8=bytes[pos : span[0]])
            result += repl(m)
            pos = span[1]
            replaced += 1
            if count > 0 and replaced >= count:
                break
        result += StringSpan(unsafe_from_utf8=bytes[pos:])
        return (result^, replaced)

    def get_stats(self) -> String:
        """Get performance statistics and engine information.

        Returns:
            String with debugging information.
        """
        return String(
            t"Pattern: '{self.pattern}', Engine:"
            t" {self.matcher.get_engine_type()}"
        )


struct MatchIterator[regex_origin: ImmOrigin, origin: ImmOrigin](
    Copyable, Iterable, Iterator
):
    """The matches of a pattern in a text, found one by one."""

    comptime Element = Match[Self.origin]
    comptime IteratorType[
        iterable_mut: Bool, //, iterable_origin: Origin[mut=iterable_mut]
    ]: Iterator = Self

    var _regex: Pointer[CompiledRegex, Self.regex_origin]
    var _owner: Optional[ArcPointer[CompiledRegex]]
    """Keeps a pattern of the cache alive."""
    var _text: StringSpan[Self.origin]
    var _pos: Int
    """Where to search for the next match."""

    def __init__(
        out self,
        regex: Pointer[CompiledRegex, Self.regex_origin],
        text: StringSpan[Self.origin],
        var owner: Optional[ArcPointer[CompiledRegex]] = None,
    ):
        self._regex = regex
        self._owner = owner^
        self._text = text
        self._pos = 0

    def __iter__(ref self) -> Self.IteratorType[origin_of(self)]:
        return self.copy()

    def __next__(mut self) raises StopIteration -> Self.Element:
        if self._pos <= self._text.byte_length():
            var found = self._regex[].match_next(self._text, self._pos)
            if case .some(m) = found:
                self._pos = m.end_idx
                if m.end_idx == m.start_idx:
                    # An empty match does not move, so skip a character
                    self._pos = next_character(self._text, m.end_idx + 1)
                return m
            self._pos = self._text.byte_length() + 1
        raise StopIteration()


struct CapturesIterator[regex_origin: ImmOrigin, origin: ImmOrigin](
    Copyable, Iterable, Iterator
):
    """Like `MatchIterator`, with the capture groups of every match."""

    comptime Element = Captures[Self.origin]
    comptime IteratorType[
        iterable_mut: Bool, //, iterable_origin: Origin[mut=iterable_mut]
    ]: Iterator = Self

    var _matches: MatchIterator[Self.regex_origin, Self.origin]
    var _finder: GroupFinder
    """Reused between matches."""

    def __init__(
        out self, var matches: MatchIterator[Self.regex_origin, Self.origin]
    ):
        self._matches = matches^
        self._finder = GroupFinder()

    def __iter__(ref self) -> Self.IteratorType[origin_of(self)]:
        return self.copy()

    def __next__(mut self) raises StopIteration -> Self.Element:
        var m = next(self._matches)
        return self._matches._regex[]._captures_of(
            m, self._matches._text, self._finder
        )


# Global pattern cache for improved performance.
#
# Keyed on `hash(pattern) -> UInt64` rather than `String` so that cache
# lookups from a `StringSpan` caller do not require allocating a new
# `String` just to probe the map. On a cache hit we verify that the
# stored `CompiledRegex.pattern` byte-equals the caller's pattern, which
# handles (astronomically unlikely) 64-bit hash collisions by falling
# through to a fresh compile. See the collision analysis on issue #97.
#
# The patterns are shared so that an iterator, or a function that `sub()`
# calls, can keep one while the cache changes.
comptime RegexCache = Dict[UInt64, ArcPointer[CompiledRegex]]

comptime _CACHES_GLOBAL = _Global["RegexCaches", _init_caches]


def _get_caches() -> Pointer[_Caches, MutUntrackedOrigin]:
    """Return a pointer to the global caches."""
    try:
        return _CACHES_GLOBAL.get_or_create_ptr()
    except e:
        abort[prefix="ERROR:"](String(e))


# One-slot cache for the module-level `sub()` hot path.
#
# The pattern hash is keyed on `(address, byte length)` of the pattern. A
# reused buffer can make it stale, which is harmless: the regex cache compares
# the pattern bytes on every hit and recompiles on a mismatch. The parsed
# template has no such second check, so it is keyed on the bytes of `repl`.
#
# It does not hold the pattern itself, as that would keep it alive after
# `clear_regex_cache()`. Caching `hash(pattern)` skips the hash computation.
#
# Like the regex cache itself, this state is process-global with no
# locking; concurrent sub() calls from different threads can race and
# produce a torn state (wrong template applied to wrong repl bytes).
# Mojo's threading story is single-threaded today, so this matches
# the posture of the regex cache; revisit when that changes.
@fieldwise_init
struct _LastSubCache(Copyable, Movable):
    var pattern_addr: Int
    var pattern_len: Int
    var pattern_hash: UInt64

    var repl: String
    var repl_has_groups: Bool
    var repl_template: List[_ReplSegment]


@fieldwise_init
struct _Caches(Movable):
    """All the caches, as finding a global takes a good part of a short call."""

    var patterns: RegexCache
    var last_sub: _LastSubCache


def _init_caches() -> _Caches:
    return _Caches(
        patterns=RegexCache(),
        last_sub=_LastSubCache(
            pattern_addr=0,
            pattern_len=0,
            pattern_hash=UInt64(0),
            repl="",
            repl_has_groups=False,
            repl_template=List[_ReplSegment](),
        ),
    )


@always_inline
def _cache_key(pattern_hash: UInt64, flags: Flags) -> UInt64:
    """Return the key of a pattern in the cache. The cache checks the flags."""
    return pattern_hash ^ UInt64(flags.bits)


def _compile_and_cache(
    pattern: StringSpan, flags: Flags = .NONE
) raises -> Pointer[CompiledRegex, MutUntrackedOrigin]:
    """Compile a regex pattern and return a pointer into the global cache.

    Returns an Pointer to the cached CompiledRegex, avoiding the
    copy that compile_regex() must do when returning by value. Callers
    must not store this pointer past the current call, as a hash collision
    or `clear_regex_cache()` can drop the pattern: see `_compile_shared`.
    """
    # The CPU can finish the hash while it finds the caches, but not after
    var pattern_hash = hash(pattern)
    return _compile_and_cache_with_key(
        _get_caches(), pattern, pattern_hash, flags
    )


@always_inline
def _compile_and_cache_with_key(
    caches: Pointer[_Caches, MutUntrackedOrigin],
    pattern: StringSpan,
    pattern_hash: UInt64,
    flags: Flags,
) raises -> Pointer[CompiledRegex, MutUntrackedOrigin]:
    """Variant of `_compile_and_cache` that takes a precomputed hash.

    Used by `sub()` with a pointer-identity fast path so repeat calls
    with the same `StaticString` pattern skip the `hash()` call
    entirely."""
    ref cache = caches[].patterns
    var key = _cache_key(pattern_hash, flags)

    if key in cache:
        try:
            ref cached = cache[key][]
            if cached.flags == flags and cached.pattern == pattern:
                return Pointer(to=cached)
        except:
            pass

    var compiled = CompiledRegex(String(pattern), flags)
    try:
        cache[key] = ArcPointer(compiled^)
        return Pointer(to=cache[key][])
    except e:
        # Dict insertion must succeed (failure here would indicate an
        # allocator bug). 1.0.0b1 forbids returning a null Pointer
        # sentinel, so propagate the error instead of silently producing
        # a dangling pointer.
        raise e


def compile_regex(
    pattern: StringSpan, flags: Flags = .NONE
) raises -> CompiledRegex:
    """Compile a regex pattern with caching for repeated use.

    Args:
        pattern: Regex pattern.
        flags: The flags for all the pattern, besides those in it.

    Returns:
        Compiled regex object ready for matching.
    """
    return _compile_and_cache(pattern, flags)[]


def _compile_shared(
    pattern: StringSpan, flags: Flags
) raises -> ArcPointer[CompiledRegex]:
    """Like `_compile_and_cache`, for a use that outlives the cache entry."""
    var pattern_hash = hash(pattern)
    var caches = _get_caches()
    _ = _compile_and_cache_with_key(caches, pattern, pattern_hash, flags)
    return caches[].patterns[_cache_key(pattern_hash, flags)]


def clear_regex_cache():
    """Clear the compiled regex cache."""
    _get_caches()[].patterns.clear()


# High-level convenience functions that match Python's re module interface
def search[
    O: ImmOrigin
](
    pattern: StringSpan, text: StringSpan[O], flags: Flags = .NONE
) raises -> Optional[Match[O]]:
    """Search for pattern in text (equivalent to re.search in Python).

    Args:
        pattern: Regex pattern.
        text: Text to search in.
        flags: The flags for all the pattern, besides those in it.

    Returns:
        Optional Match if found.
    """
    var compiled_ptr = _compile_and_cache(pattern, flags)
    return compiled_ptr[].match_next(text)


def full_match[
    O: ImmOrigin
](
    pattern: StringSpan, text: StringSpan[O], flags: Flags = .NONE
) raises -> Optional[Match[O]]:
    """Match the whole text (equivalent to re.fullmatch in Python).

    Args:
        pattern: The regex pattern to match.
        text: The text to match.
        flags: The flags for all the pattern, besides those in it.

    Returns:
        The match if the pattern can match all the text.
    """
    return _compile_and_cache(pattern, flags)[].full_match(text)


def find_iter[
    O: ImmOrigin
](
    pattern: StringSpan, text: StringSpan[O], flags: Flags = .NONE
) raises -> MatchIterator[ImmUntrackedOrigin, O]:
    """Iterate over the matches in text (equivalent to re.finditer).

    Every match is found when the iterator gets to it. `find_all` is faster to
    get all of them.

    Args:
        pattern: The regex pattern to search for.
        text: The text to search in.
        flags: The flags for all the pattern, besides those in it.

    Returns:
        An iterator of `Match`.
    """
    var regex = _compile_shared(pattern, flags)
    # SAFETY: the iterator keeps the pattern alive.
    var regex_ptr: ImmPointer[CompiledRegex, _] = Pointer(to=regex[])
    var untracked = regex_ptr.unsafe_origin_cast[ImmUntrackedOrigin]()
    return MatchIterator(untracked, text, regex^)


def captures_iter[
    O: ImmOrigin
](
    pattern: StringSpan, text: StringSpan[O], flags: Flags = .NONE
) raises -> CapturesIterator[ImmUntrackedOrigin, O]:
    """Iterate over the matches in text, with their capture groups.

    Args:
        pattern: The regex pattern to search for.
        text: The text to search in.
        flags: The flags for all the pattern, besides those in it.

    Returns:
        An iterator of `Captures`.
    """
    return CapturesIterator(find_iter(pattern, text, flags))


def captures[
    O: ImmOrigin
](
    pattern: StringSpan, text: StringSpan[O], flags: Flags = .NONE
) raises -> Optional[Captures[O]]:
    """Search for pattern in text, and get its capture groups.

    It is what `re.search` does in Python. `search` is much faster, but it
    only gives the whole match.

    Args:
        pattern: The regex pattern to search for.
        text: The text to search in.
        flags: The flags for all the pattern, besides those in it.

    Returns:
        The groups of the first match, or None if there is no match.
    """
    return _compile_and_cache(pattern, flags)[].captures(text)


def find_all[
    O: ImmOrigin
](
    pattern: StringSpan, text: StringSpan[O], flags: Flags = .NONE
) raises -> MatchList[O]:
    """Find all matches of pattern in text (equivalent to re.findall in Python).

    Args:
        pattern: Regex pattern.
        text: Text to search in.
        flags: The flags for all the pattern, besides those in it.

    Returns:
        Matches container with all matches found.
    """
    var compiled_ptr = _compile_and_cache(pattern, flags)
    return compiled_ptr[].match_all(text)


def split[
    O: ImmOrigin
](
    pattern: StringSpan,
    text: StringSpan[O],
    maxsplit: Int = 0,
    flags: Flags = .NONE,
) raises -> List[String]:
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
        flags: The flags for all the pattern, besides those in it.

    Returns:
        The list of substrings between matches.
    """
    var matches = find_all(pattern, text, flags)
    # SAFETY: matches start and end at whole characters.
    var bytes = text.as_bytes()
    var num_splits = len(matches)
    if maxsplit != 0:
        num_splits = max(0, min(num_splits, maxsplit))
    var result = List[String](capacity=num_splits + 1)
    var prev_end = 0
    var splits_done = 0
    for m in matches:
        if maxsplit != 0 and splits_done >= maxsplit:
            break
        result.append(
            String(StringSpan(unsafe_from_utf8=bytes[prev_end : m.start_idx]))
        )
        prev_end = m.end_idx
        splits_done += 1
    result.append(String(StringSpan(unsafe_from_utf8=bytes[prev_end:])))
    return result^


def match_first[
    O: ImmOrigin
](
    pattern: StringSpan, text: StringSpan[O], flags: Flags = .NONE
) raises -> Optional[Match[O]]:
    """Match pattern at beginning of text (equivalent to re.match in Python).

    Args:
        pattern: Regex pattern.
        text: Text to match against.
        flags: The flags for all the pattern, besides those in it.

    Returns:
        Optional Match if pattern matches at start of text.
    """
    var compiled_ptr = _compile_and_cache(pattern, flags)
    var result = compiled_ptr[].match_first(text, 0)

    # Python's re.match only succeeds if match starts at position 0
    if result and result.value().start_idx == 0:
        return result
    else:
        return None


struct _ReplSegment(Copyable, Movable, TrivialRegisterPassable):
    """A segment of a pre-parsed replacement template."""

    comptime __unsafe_is_trivially_copyable = True
    comptime LITERAL = -1
    comptime NAME = -2

    var group: Int
    """Number of the group to insert, `LITERAL` for the bytes of repl at
    [start, start+length), or `NAME` for the group that they name."""
    var start: Int
    var length: Int

    @always_inline
    def __init__(out self, group: Int, start: Int, length: Int):
        self.group = group
        self.start = start
        self.length = length


def _parse_repl_template(repl: StringSpan) raises -> List[_ReplSegment]:
    """Pre-parse replacement string into template segments.

    Literal runs are batched into single segments, and every group reference
    is one. This runs once per sub() call so the per-match interpolation just
    walks the pre-parsed template without re-scanning repl.
    """
    var bytes = repl.as_bytes()
    var segments = List[_ReplSegment](capacity=8)
    var i = 0
    var literal_start = 0

    while i + 1 < len(bytes):
        if not _is_group_ref(bytes, i):
            i += 1
            continue
        if i > literal_start:
            segments.append(
                _ReplSegment(
                    _ReplSegment.LITERAL, literal_start, i - literal_start
                )
            )
        if Int(bytes[i + 1]) != char["g"]:
            segments.append(_ReplSegment(Int(bytes[i + 1]) - char["0"], 0, 0))
            i += 2
        else:
            var start = i + 3
            var number = 0
            i = start
            while i < len(bytes) and Int(bytes[i]) != char[">"]:
                var digit = Int(bytes[i]) - char["0"]
                if not 0 <= digit <= 9 or number > 1_000_000:
                    number = _ReplSegment.NAME
                elif number != _ReplSegment.NAME:
                    number = number * 10 + digit
                i += 1
            if i == len(bytes) or i == start:
                raise Error("Bad group reference at index ", start - 3)
            segments.append(_ReplSegment(number, start, i - start))
            i += 1
        literal_start = i

    if literal_start < len(bytes):
        segments.append(
            _ReplSegment(
                _ReplSegment.LITERAL, literal_start, len(bytes) - literal_start
            )
        )
    return segments^


@always_inline
def _is_group_ref(repl: Span[Byte, _], i: Int) -> Bool:
    """Check if there is a `\\1`..`\\9` or `\\g<` at `i`, before the last byte.
    """
    if Int(repl.unsafe_get(i)) != char["\\"]:
        return False
    var next = Int(repl.unsafe_get(i + 1))
    return char["1"] <= next <= char["9"] or (
        next == char["g"]
        and i + 2 < len(repl)
        and Int(repl.unsafe_get(i + 2)) == char["<"]
    )


@always_inline
def _has_group_refs(repl: StringSpan) -> Bool:
    """Check if repl has references to groups."""
    var bytes = repl.as_bytes()
    for i in range(len(bytes) - 1):
        if _is_group_ref(bytes, i):
            return True
    return False


@always_inline
def _apply_template_fixed(
    mut out: String,
    template: List[_ReplSegment],
    repl_ptr: ImmPointer[Byte, _],
    text_ptr: ImmPointer[Byte, _],
    match_start: Int,
    group_offsets: Array[Int, 10],
    group_widths: Array[Int, 10],
):
    """Append the template to `out` using precomputed fixed-width offsets.

    No repl scanning. Walks the template list and emits slices.
    """
    var tpl_ptr = template.unsafe_ptr()
    var tpl_len = len(template)

    for ti in range(tpl_len):
        ref seg = tpl_ptr[unsafe_offset=ti]
        if seg.group >= 0:
            var gs = match_start + group_offsets[seg.group]
            var gw = group_widths[seg.group]
            out += slice_from_ptr(text_ptr.unsafe_offset(gs), gw)
        else:
            out += slice_from_ptr(repl_ptr.unsafe_offset(seg.start), seg.length)


def _expand_template_fixed(
    template: List[_ReplSegment],
    repl_ptr: ImmPointer[Byte, _],
    text_ptr: ImmPointer[Byte, _],
    group_offsets: Array[Int, 10],
    group_widths: Array[Int, 10],
) -> String:
    """Return the template for a match at the start of the text. Knowing its
    length first, a short result needs no heap memory."""
    var length = 0
    for ref seg in template:
        length += group_widths[seg.group] if seg.group >= 0 else seg.length
    # SAFETY: the segments of the template fill all the bytes.
    var result = String(unsafe_uninit_length=length)
    var out = result.unsafe_ptr_mut()
    for ref seg in template:
        var width = seg.length
        if seg.group >= 0:
            width = group_widths[seg.group]
            var start = group_offsets[seg.group]
            for i in range(width):
                out[unsafe_offset=i] = text_ptr[unsafe_offset=start + i]
        else:
            for i in range(width):
                out[unsafe_offset=i] = repl_ptr[unsafe_offset=seg.start + i]
        out = out.unsafe_offset(width)
    return result^


@always_inline
def _apply_template_groups(
    mut out: String,
    template: List[_ReplSegment],
    repl_ptr: ImmPointer[Byte, _],
    text_ptr: ImmPointer[Byte, _],
    slots: List[Int],
):
    """Append the pre-parsed template to `out` using the captured groups."""
    for ref seg in template:
        if seg.group >= 0:
            var start = slots[2 * seg.group]
            if start >= 0:
                out += slice_from_ptr(
                    text_ptr.unsafe_offset(start),
                    slots[2 * seg.group + 1] - start,
                )
        else:
            out += slice_from_ptr(repl_ptr.unsafe_offset(seg.start), seg.length)


@always_inline
def _parse_repl_info(
    repl: StringSpan,
) raises -> Tuple[Bool, List[_ReplSegment]]:
    """Scan repl for group references and pre-parse the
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
    count: Int,
    mut replacements: Int,
) raises -> String:
    """Parse repl and delegate to `_sub_impl_with_repl`. Module-level
    `sub()` caches the parse and calls `_sub_impl_with_repl` directly.
    """
    var info = _parse_repl_info(repl)
    return _sub_impl_with_repl(
        compiled, repl, text, count, info[0], info[1], replacements
    )


def _resolve_names(
    template: List[_ReplSegment], repl: StringSpan, names: List[String]
) raises -> List[_ReplSegment]:
    """Return the template with the names of groups turned into numbers."""
    var resolved = template.copy()
    for ref seg in resolved:
        if seg.group == _ReplSegment.NAME:
            var name = repl[byte = seg.start : seg.start + seg.length]
            seg.group = find_group(names, name)
    return resolved^


@always_inline
def _copy_character(mut result: String, text: StringSpan, pos: Int) -> Int:
    """Append the character at `pos`, if any, and return the position after it.
    """
    var end = pos
    while True:
        # Copying a fixed length is faster, and most characters are ASCII
        if end < text.byte_length():
            result += slice_from_ptr(text.unsafe_ptr().unsafe_offset(end), 1)
        end += 1
        if next_character(text, end) == end:
            return end


def _sub_impl_with_repl(
    compiled: CompiledRegex,
    repl: StringSpan,
    text: StringSpan,
    count: Int,
    use_groups: Bool,
    imm template: List[_ReplSegment],
    mut replacements: Int,
) raises -> String:
    """Core sub() body with pre-parsed repl info passed in. Counts the
    replacements in `replacements`, which has to start at 0.

    Three fast paths:
    1. No group refs: literal replacement via optimized matcher chain.
    2. Fixed-width \\d{N} groups + len(text)==total_width: skip match entirely,
       slice at precomputed offsets.
    3. Fixed-width groups + search needed: DFA match_next + offset slicing.
    4. General: match_next, then `match_groups` on each match.
    """
    var text_len = text.byte_length()
    var text_ptr = text.unsafe_ptr()
    var result: String
    var pos = 0

    if use_groups:
        var repl_ptr = repl.unsafe_ptr()
        ref names = compiled.matcher.lazy_dfa_matcher.group_names[]
        for ref seg in template:
            if seg.group == _ReplSegment.NAME:
                return _sub_impl_with_repl(
                    compiled,
                    repl,
                    text,
                    count,
                    True,
                    _resolve_names(template, repl, names),
                    replacements,
                )
            if seg.group >= len(names):
                raise Error("No such group: ", seg.group)

        if compiled._fixed_sub_total_width >= 0:
            ref group_offsets = compiled._fixed_sub_offsets
            ref group_widths = compiled._fixed_sub_widths
            var total_width = compiled._fixed_sub_total_width

            # FAST PATH (no literal separators, whole-text match):
            # validate digit-ness and emit the template at position 0
            # without any engine dispatch. For patterns with literal
            # separators the DFA path below still applies.
            if compiled._fixed_sub_concat and text_len == total_width:
                var all_digits = True
                for i in range(total_width):
                    var b = Int(text_ptr[unsafe_offset=i])
                    if b < char["0"] or b > char["9"]:
                        all_digits = False
                        break
                if all_digits:
                    replacements = 1
                    return _expand_template_fixed(
                        template,
                        repl_ptr,
                        text_ptr,
                        group_offsets,
                        group_widths,
                    )
                return String(text)

            # DFA fast path: match_next + offset slicing
            result = String(capacity_bytes=text_len + 64)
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

                _apply_template_fixed(
                    result,
                    template,
                    repl_ptr,
                    text_ptr,
                    match_start,
                    group_offsets,
                    group_widths,
                )
                replacements += 1

                if match_end == match_start:
                    pos = _copy_character(result, text, match_end)
                else:
                    pos = match_end

                if count > 0 and replacements >= count:
                    break
        else:
            # General group path: DFA match + groups inside it
            result = String(capacity_bytes=text_len + 64)
            var slots = List[Int]()
            var finder = GroupFinder()
            while pos <= text_len:
                var found = compiled.match_next(text, pos)
                guard case .some(m) = found else:
                    break
                finder.match_groups(
                    compiled.matcher.lazy_dfa_matcher._capture_program,
                    text,
                    m.start_idx,
                    m.end_idx,
                    slots,
                )

                if m.start_idx > pos:
                    result += slice_from_ptr(
                        text_ptr.unsafe_offset(pos), m.start_idx - pos
                    )

                _apply_template_groups(
                    result, template, repl_ptr, text_ptr, slots
                )
                replacements += 1

                if m.end_idx == m.start_idx:
                    pos = _copy_character(result, text, m.end_idx)
                else:
                    pos = m.end_idx

                if count > 0 and replacements >= count:
                    break
    else:
        # No group refs: literal replacement
        result = String(capacity_bytes=text_len + 64)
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
                pos = _copy_character(result, text, match_end)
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
    flags: Flags = .NONE,
) raises -> String:
    """Replace occurrences of pattern in text with repl (equivalent to re.sub).

    The references to groups in repl, \\1..\\9, \\g<12> and \\g<name>, are
    replaced with the text of the group in each match.

    Args:
        pattern: Regex pattern to search for.
        repl: Replacement string, which may have group references.
        text: Text to search and replace in.
        count: Maximum number of replacements (0 means replace all).
        flags: The flags for all the pattern, besides those in it.

    Returns:
        New string with replacements applied.
    """
    var caches = _get_caches()
    var cache = Pointer(to=caches[].last_sub)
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

    var compiled_ptr = _compile_and_cache_with_key(
        caches, pattern, pattern_hash, flags
    )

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

    var replaced = 0
    return _sub_impl_with_repl(
        compiled_ptr[],
        repl,
        text,
        count,
        cache[].repl_has_groups,
        cache[].repl_template,
        replaced,
    )


def sub[
    F: def[O: ImmOrigin](Captures[O]) raises -> String
](
    pattern: StringSpan,
    repl: F,
    text: StringSpan,
    count: Int = 0,
    flags: Flags = .NONE,
) raises -> String:
    """Replace every match with what a function returns for it.

    Args:
        pattern: Regex pattern to search for.
        repl: Function that gets the `Captures` of the match.
        text: Text to search and replace in.
        count: Maximum number of replacements (0 means replace all).
        flags: The flags for all the pattern, besides those in it.

    Returns:
        New string with replacements applied.
    """
    return subn(pattern, repl, text, count, flags)[0]


def subn(
    pattern: StringSpan,
    repl: StringSpan,
    text: StringSpan,
    count: Int = 0,
    flags: Flags = .NONE,
) raises -> Tuple[String, Int]:
    """Do the same as `sub`, and count the replacements.

    Args:
        pattern: Regex pattern to search for.
        repl: Replacement string, as in `sub`.
        text: Text to search and replace in.
        count: Maximum number of replacements (0 means replace all).
        flags: The flags for all the pattern, besides those in it.

    Returns:
        The new string and the number of replacements.
    """
    return _compile_and_cache(pattern, flags)[].subn(repl, text, count)


def subn[
    F: def[O: ImmOrigin](Captures[O]) raises -> String
](
    pattern: StringSpan,
    repl: F,
    text: StringSpan,
    count: Int = 0,
    flags: Flags = .NONE,
) raises -> Tuple[String, Int]:
    """Do the same as `sub`, and count the replacements.

    Args:
        pattern: Regex pattern to search for.
        repl: Function that gets the `Captures` of the match.
        text: Text to search and replace in.
        count: Maximum number of replacements (0 means replace all).
        flags: The flags for all the pattern, besides those in it.

    Returns:
        The new string and the number of replacements.
    """
    # The function can use other patterns, or clear the cache
    var regex = _compile_shared(pattern, flags)
    return regex[].subn(repl, text, count)


def escape(text: StringSpan) -> String:
    """Escape the special characters of a text (equivalent to re.escape).

    Args:
        text: Any text.

    Returns:
        A pattern that matches exactly that text.
    """
    var bytes = List[Byte](capacity=text.byte_length() + 8)
    for byte in text.as_bytes():
        if byte in "()[]{}?*+-|^$\\.&~# \t\n\r\v\f".as_bytes():
            bytes.append(Byte(char["\\"]))
        bytes.append(byte)
    # SAFETY: it only adds ASCII before other ASCII.
    return String(StringSpan(unsafe_from_utf8=bytes))
