"""
DFA (Deterministic Finite Automaton) implementation for high-performance regex matching.

This module provides O(n) time complexity regex matching for simple patterns that can be
compiled to DFA, as opposed to the exponential worst-case of NFA backtracking.
"""

from regex.aliases import WORD_CHARS
from regex.ast import ASTNode
from regex.engine import Engine
from regex.matching import Match, MatchList
from regex.optimizer import (
    get_literal_string,
    is_literal_pattern,
    pattern_has_anchors,
)
from regex.pikevm import (
    SeenSet,
    Program,
    accepts,
    accepts_at_end,
    compile_ast,
    consumes,
    start_threads,
    step_threads,
)
from regex.simd_ops import (
    CharacterClassSIMD,
    create_character_class_matcher,
    get_character_class_matcher,
    simd_search,
    verify_match,
)

comptime DEFAULT_DFA_CAPACITY = 64  # Default capacity for DFA states
comptime DEFAULT_DFA_TRANSITIONS = 256  # Number of ASCII transitions (0-255)

comptime MAX_DFA_STATES = 128
"""Patterns needing more states run on the lazy DFA, which builds only the ones
that the text reaches."""


struct DFAState(ImplicitlyCopyable, Movable, RegisterPassable):
    """A single state in the DFA state machine."""

    var transitions: SIMD[DType.int32, DEFAULT_DFA_TRANSITIONS]
    """Transition table for this state, indexed by character code (0-255)."""
    var is_accepting: Bool
    """A state is accepting if it can end a match following this path."""
    var is_accepting_at_end: Bool
    """Whether a match can end in this state if the text ends too. Implied by
    `is_accepting`, and the only one set when a `$` is pending."""

    def __init__(
        out self, is_accepting: Bool = False, is_accepting_at_end: Bool = False
    ):
        """Initialize a DFA state with no transitions."""
        self.transitions = SIMD[DType.int32, DEFAULT_DFA_TRANSITIONS](
            -1
        )  # -1 means no transition
        self.is_accepting = is_accepting
        self.is_accepting_at_end = is_accepting or is_accepting_at_end

    @always_inline
    def add_transition(mut self, char_code: Int, target_state: Int):
        """Add a transition from this state to target_state on character char_code.

        Args:
            char_code: ASCII code of the character (0-255).
            target_state: Target state index, or -1 for no transition.
        """
        if char_code >= 0 and char_code < DEFAULT_DFA_TRANSITIONS:
            self.transitions[char_code] = Int32(target_state)

    @always_inline
    def get_transition(self, char_code: Int) -> Int:
        """Get the target state for a given character.

        Args:
            char_code: ASCII code of the character (0-255).

        Returns:
            Target state index, or -1 if no transition exists.
        """
        return Int(self.transitions[char_code])


struct DFAEngine(Engine):
    """DFA-based regex engine for O(n) pattern matching."""

    var states: List[DFAState]
    """List of DFA states in the state machine."""
    var start_state: Int
    """State for a match starting at the beginning of the text."""
    var mid_start_state: Int
    """State for a match starting anywhere else, where `^` fails, or -1 if the
    pattern can only match at the beginning."""
    var is_pure_literal: Bool
    """Whether this is a pure literal pattern (no regex operators)."""
    var _simd_char_matcher: CharacterClassSIMD
    """SIMD-optimized character class matcher for simple patterns."""
    var _has_simd_matcher: Bool
    """Whether the SIMD matcher is set. Workaround for Mojo 0.26.2 bug where
    Optional[T] silently fails for large TrivialRegisterPassable structs
    (https://github.com/modular/modular/issues/6253).
    TODO: Revert to Optional[CharacterClassSIMD] once upgraded to Mojo 0.26.3+
    where this bug is fixed."""
    var _simd_scan_eligible: Bool
    """Whether matches are the runs of bytes in `_simd_char_matcher`, as in
    `[a-z]+`, so that the state machine is not needed."""
    var literal_pattern: String
    """Storage for literal pattern to keep it alive for SIMD string search."""

    def __init__(out self):
        """Initialize an empty DFA engine."""
        self.states = List[DFAState](capacity=DEFAULT_DFA_CAPACITY)
        self.start_state = 0
        self.mid_start_state = 0
        self.is_pure_literal = False
        self._simd_char_matcher = CharacterClassSIMD("")
        self._has_simd_matcher = False
        self._simd_scan_eligible = False
        self.literal_pattern = ""

    def __init__(out self, *, deinit move: Self):
        """Move constructor."""
        self.states = move.states^
        self.start_state = move.start_state
        self.mid_start_state = move.mid_start_state
        self.is_pure_literal = move.is_pure_literal
        self._simd_char_matcher = move._simd_char_matcher
        self._has_simd_matcher = move._has_simd_matcher
        self._simd_scan_eligible = move._simd_scan_eligible
        self.literal_pattern = move.literal_pattern^

    def compile_pattern(
        mut self,
        pattern: String,
        has_start_anchor: Bool,
        has_end_anchor: Bool,
    ) raises:
        """Compile a literal string pattern into a DFA.

        This creates a simple linear DFA where each character of the pattern
        corresponds to one state transition.

        Args:
            pattern: Literal string to match (e.g., "hello").
            has_start_anchor: Whether pattern has ^ anchor.
            has_end_anchor: Whether pattern has $ anchor.
        """
        var len_pattern = pattern.byte_length()
        self.literal_pattern = pattern
        self.start_state = 0
        self.mid_start_state = -1 if has_start_anchor else 0
        # Unanchored literals use SIMD string search instead of the states
        self.is_pure_literal = (
            len_pattern > 0 and not has_start_anchor and not has_end_anchor
        )

        # Create states: one for each character + one final accepting state
        # Set up transitions for each character in the pattern
        var pattern_ptr = pattern.unsafe_ptr()
        for i in range(len_pattern):
            var state = DFAState()
            var char_code = Int(pattern_ptr[unsafe_offset=i])
            state.add_transition(char_code, i + 1)
            self.states.append(state)

        # Add final accepting state
        self.states.append(
            DFAState(is_accepting=not has_end_anchor, is_accepting_at_end=True)
        )

    def compile_program[
        use_matcher_cache: Bool = True
    ](mut self, program: Program) raises:
        """Build the state machine of any pattern by subset construction.

        Parameters:
            use_matcher_cache: When False, SIMD matchers are constructed
                directly instead of through the `_Global` cache, whose FFI
                call the comptime interpreter cannot execute.

        Args:
            program: The compiled pattern.

        Raises:
            If the pattern needs more than `MAX_DFA_STATES` states or has word
            boundaries.
        """
        if program.has_boundaries:
            raise Error("Word boundaries need the lazy DFA")

        # Bytes that every instruction treats alike share their transitions
        var classes = List[List[Int]]()
        classes.append([c for c in range(256)])
        for pc in range(len(program)):
            for k in range(len(classes)):
                var matching = List[Int]()
                var others = List[Int]()
                for c in classes[k]:
                    if consumes(program, pc, c):
                        matching.append(c)
                    else:
                        others.append(c)
                if len(matching) > 0 and len(others) > 0:
                    classes[k] = matching^
                    classes.append(others^)

        var sets = List[List[Int]]()
        var seen = SeenSet(program)
        self.states.clear()
        self.start_state = self._add_state(
            program, sets, start_threads(program, True, seen), seen
        )
        self.mid_start_state = self._add_state(
            program, sets, start_threads(program, False, seen), seen
        )
        var current = 0
        while current < len(sets):
            for k in range(len(classes)):
                var target = self._add_state(
                    program,
                    sets,
                    step_threads(program, sets[current], classes[k][0], seen),
                    seen,
                )
                if target == -1:
                    continue
                for c in classes[k]:
                    self.states[current].add_transition(c, target)
            current += 1

        self._enable_simd[use_matcher_cache]()

    def _add_state(
        mut self,
        program: Program,
        mut sets: List[List[Int]],
        var threads: List[Int],
        mut seen: SeenSet,
    ) raises -> Int:
        """Return the state for `threads`, or -1 if there are none left."""
        if len(threads) == 0:
            return -1
        for i in range(len(sets)):
            if sets[i] == threads:
                return i
        if len(sets) >= MAX_DFA_STATES:
            raise Error("Pattern too complex for current DFA implementation")
        self.states.append(
            DFAState(
                accepts(program, threads),
                accepts_at_end(program, threads, seen),
            )
        )
        sets.append(threads^)
        return len(sets) - 1

    def _enable_simd[use_matcher_cache: Bool](mut self):
        """Skip to the bytes that can start a match with SIMD if possible."""
        if self.start_state != self.mid_start_state or self.start_state == -1:
            return
        var start = self.states[self.start_state]
        if start.is_accepting_at_end:
            return  # Empty matches can be anywhere

        # Common classes are listed first, as the matcher cache spells them
        var first_bytes = List[Byte]()
        for c in WORD_CHARS.as_bytes():
            if start.get_transition(Int(c)) != -1:
                first_bytes.append(c)
        for c in range(256):
            if start.get_transition(c) == -1:
                continue
            if c >= 128:
                return  # Negated classes and `.` match almost everything
            if Byte(c) not in first_bytes:
                first_bytes.append(Byte(c))
        if len(first_bytes) == 0:
            return

        # SAFETY: every byte is ASCII.
        var char_class = StringSpan(unsafe_from_utf8=first_bytes)
        comptime if use_matcher_cache:
            self._simd_char_matcher = get_character_class_matcher(char_class)
        else:
            self._simd_char_matcher = create_character_class_matcher(char_class)
        self._has_simd_matcher = True

        # `[a-z]+` has a second state that loops on the bytes that lead to it
        if len(self.states) == 2:
            var loop = self.states[1]
            var only_loops = loop.is_accepting_at_end
            for c in range(256):
                var target = start.get_transition(c)
                if target == 0 or loop.get_transition(c) != target:
                    only_loops = False
            self._simd_scan_eligible = only_loops

    @always_inline
    def get_pattern(self) -> String:
        """Returns the pattern string (Engine trait requirement).

        Returns:
            The pattern string.
        """
        return self.literal_pattern

    @always_inline
    def is_match[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Bool:
        """Check if pattern matches at the given position without computing
        match boundaries. Much faster than match_first for simple checks.

        Args:
            text: Input text to match against.
            start: Starting position in text.

        Returns:
            True if pattern matches, False otherwise.
        """
        if self._has_simd_matcher and not self._scan_needs_end():
            if start >= text.byte_length() or not (
                self._simd_char_matcher.contains(
                    Int(text.unsafe_ptr()[unsafe_offset=start])
                )
            ):
                return False
            if self._simd_scan_eligible:
                return True

        return Bool(
            self._try_match_at_position(
                text, start, require_exact_position=True
            )
        )

    @always_inline
    def _scan_needs_end(self) -> Bool:
        """Check if this is `[a-z]+$`, whose runs have to reach the end."""
        return (
            self._simd_scan_eligible
            and not self.states.unsafe_ptr()[unsafe_offset=1].is_accepting
        )

    @always_inline
    def match_first[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Execute DFA matching against input text. To be Python compatible,
        it will not match if the start position is not at the beginning of a line.

        Args:
            text: Input text to match against.
            start: Starting position in text.

        Returns:
            Optional Match if pattern matches, None otherwise.
        """
        # Python only allows matching at the start of the string
        return self._try_match_at_position(
            text, start, require_exact_position=True
        )

    @always_inline
    def match_next[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Execute DFA matching against input text. It will match from the given start
        position.

        Args:
            text: Input text to match against.
            start: Starting position in text.

        Returns:
            Optional Match if pattern matches, None otherwise.
        """
        if self.mid_start_state == -1:
            return self._try_match_at_position(text, 0) if start == 0 else None

        # Optimization: Use SIMD to quickly find candidate positions for character class patterns
        if self._has_simd_matcher:
            return self._optimized_simd_search(text, start)

        # Fallback: Try to find a match starting from each position from 'start' onwards
        for try_pos in range(start, text.byte_length() + 1):
            var match_result = self._try_match_at_position(text, try_pos)
            if match_result:
                return match_result
        return None

    @always_inline
    def _try_match_at_position[
        O: ImmOrigin
    ](
        self,
        text: StringSpan[O],
        start_pos: Int,
        require_exact_position: Bool = False,
    ) -> Optional[Match[O]]:
        """Try to match pattern starting at a specific position.

        Args:
            text: Input text to match against.
            start_pos: Position to start matching from.
            require_exact_position: If True, only match at exact start_pos (for match_first).

        Returns:
            Optional Match if pattern matches at this position, None otherwise.
        """
        if start_pos > text.byte_length():
            return None

        # Fast path for pure literal patterns using SIMD.
        # Access literal_pattern directly to avoid the String copy that
        # get_pattern() would produce on every match attempt.
        if self.is_pure_literal:
            var pattern_bytes = self.literal_pattern.as_bytes()
            var pattern_len = self.literal_pattern.byte_length()
            if require_exact_position:
                # For match_first, must match at exact position
                if verify_match(
                    pattern_bytes,
                    text,
                    start_pos,
                ):
                    return Match(0, start_pos, start_pos + pattern_len, text)
                return None
            else:
                # For match_next, can search from position
                var pos = simd_search(
                    pattern_bytes,
                    text,
                    start_pos,
                )
                if pos != -1:
                    return Match(0, pos, pos + pattern_len, text)
                return None

        if self._simd_scan_eligible:
            var text_len = text.byte_length()
            var end = (
                start_pos
                + self._simd_char_matcher.count_consecutive_matches(
                    text.unsafe_ptr(), start_pos, text_len
                )
            )
            if end == start_pos or (self._scan_needs_end() and end != text_len):
                return None
            return Match(0, start_pos, end, text)

        var current_state = (
            self.start_state if start_pos == 0 else self.mid_start_state
        )
        if current_state == -1:
            return None
        var pos = start_pos
        var last_accepting_pos = -1
        var text_ptr = text.unsafe_ptr()
        var text_len = text.byte_length()

        # Direct pointer to states for unchecked access in hot loop
        var states_ptr = self.states.unsafe_ptr()

        # Check if start state is accepting (for patterns like a*)
        if states_ptr[unsafe_offset=current_state].is_accepting:
            last_accepting_pos = pos

        while pos < text_len:
            var next_state = states_ptr[
                unsafe_offset=current_state
            ].get_transition(Int(text_ptr[unsafe_offset=pos]))

            if next_state == -1:
                break

            current_state = next_state
            pos += 1

            # Check if current state is accepting
            if states_ptr[unsafe_offset=current_state].is_accepting:
                last_accepting_pos = pos

        if (
            pos == text_len
            and states_ptr[unsafe_offset=current_state].is_accepting_at_end
        ):
            last_accepting_pos = pos

        if last_accepting_pos != -1:
            return Match(0, start_pos, last_accepting_pos, text)

        return None

    def match_all[O: ImmOrigin](self, text: StringSpan[O]) -> MatchList[O]:
        """Find all non-overlapping matches using DFA.

        Args:
            text: Input text to search.

        Returns:
            Matches container with all matches found.
        """
        # Pre-allocate for long-text findall to avoid 5-7 reallocations.
        # Skip the hint on short texts where over-allocating wastes more
        # than the grows cost.
        var text_len = text.byte_length()
        var matches = MatchList[O](
            capacity=text_len >> 7 if text_len >= 1024 else 0
        )

        if self.mid_start_state == -1:
            var match_result = self._try_match_at_position(text, 0)
            if case .some(m) = match_result:
                matches.append(m)
            return matches^

        var pos = 0
        var text_ptr = text.unsafe_ptr()

        # Fast path: pure literal patterns. The general loop below would
        # call `_try_match_at_position` per byte; for a literal pattern,
        # each call falls into `simd_search` and rescans the rest of the
        # text — O(N^2) on non-matching input. A single forward scan is
        # all that's needed: jump to the next occurrence, append, advance
        # past the match.
        if self.is_pure_literal:
            var pattern_bytes = self.literal_pattern.as_bytes()
            var pattern_len = self.literal_pattern.byte_length()
            while pos <= text_len - pattern_len:
                var hit = simd_search(pattern_bytes, text, pos)
                if hit == -1:
                    break
                matches.append(Match(0, hit, hit + pattern_len, text))
                pos = hit + pattern_len
            return matches^

        # Fast path: use SIMD matcher to skip non-matching positions
        if self._has_simd_matcher:
            if self._simd_scan_eligible:
                # Nibble-based SIMD scan for unlimited quantifiers
                var needs_end = self._scan_needs_end()
                ref simd_matcher = self._simd_char_matcher
                while pos < text_len:
                    var match_pos = simd_matcher.find_first_nibble_match(
                        text_ptr, pos, text_len
                    )
                    if match_pos == -1:
                        break
                    var match_len = simd_matcher.count_consecutive_matches(
                        text_ptr, match_pos, text_len
                    )
                    pos = match_pos + match_len
                    if not needs_end or pos == text_len:
                        matches.append(Match(0, match_pos, pos, text))
                return matches^

            # General SIMD path: nibble skip + full DFA
            ref skip_matcher = self._simd_char_matcher
            while pos < text_len:
                var next_pos = skip_matcher.find_first_nibble_match(
                    text_ptr, pos, text_len
                )
                if next_pos == -1:
                    break
                pos = next_pos
                var match_result = self._try_match_at_position(text, pos)
                if case .some(match_obj) = match_result:
                    matches.append(match_obj)
                    if match_obj.end_idx == match_obj.start_idx:
                        pos += 1
                    else:
                        pos = match_obj.end_idx
                else:
                    pos += 1
            return matches^

        # General path: try every position
        while pos <= text_len:
            var match_result = self._try_match_at_position(text, pos)
            if case .some(match_obj) = match_result:
                matches.append(match_obj)
                if match_obj.end_idx == match_obj.start_idx:
                    pos += 1
                else:
                    pos = match_obj.end_idx
            else:
                pos += 1

        return matches^

    @always_inline
    def _optimized_simd_search[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Optimized SIMD-based search for character class patterns.

        Args:
            text: Input text to search.
            start: Starting position for search.

        Returns:
            Optional Match if found, None otherwise.
        """
        if not self._has_simd_matcher:
            return None

        ref simd_matcher = self._simd_char_matcher
        var text_len = text.byte_length()
        var text_ptr = text.unsafe_ptr()
        var pos = start

        # Fast path for unlimited quantifiers: use nibble-based SIMD scan
        # to find first match and its extent in one pass
        if self._simd_scan_eligible:
            while pos < text_len:
                var match_pos = simd_matcher.find_first_nibble_match(
                    text_ptr, pos, text_len
                )
                if match_pos == -1:
                    return None
                var match_len = simd_matcher.count_consecutive_matches(
                    text_ptr, match_pos, text_len
                )
                if match_len > 0:
                    var match_end = match_pos + match_len
                    if self._scan_needs_end() and match_end != text_len:
                        pos = match_end
                        continue
                    return Match(0, match_pos, match_end, text)
                pos = match_pos + 1
            return None

        # General path: nibble skip + full DFA
        while pos < text_len:
            var found_pos = simd_matcher.find_first_nibble_match(
                text_ptr, pos, text_len
            )
            if found_pos == -1:
                return None
            var match_result = self._try_match_at_position(text, found_pos)
            if match_result:
                return match_result
            pos = found_pos + 1

        return None


struct BoyerMoore:
    """Boyer-Moore string search algorithm for fast literal string matching."""

    var pattern: String
    """The literal string pattern to search for."""
    var bad_char_table: List[Int]
    """Bad character heuristic table for Boyer-Moore algorithm."""

    def __init__(out self, pattern: String):
        """Initialize Boyer-Moore with a pattern.

        Args:
            pattern: Literal string pattern to search for.
        """
        self.pattern = pattern
        self.bad_char_table = List[Int](capacity=256)
        self._build_bad_char_table()

    def _build_bad_char_table(mut self):
        """Build the bad character heuristic table."""
        # Initialize all characters to -1 (not in pattern)
        for _ in range(256):
            self.bad_char_table.append(-1)

        # Set the last occurrence of each character in pattern
        var pattern_ptr = self.pattern.unsafe_ptr()
        for i in range(self.pattern.byte_length()):
            var char_code = Int(pattern_ptr[unsafe_offset=i])
            self.bad_char_table[char_code] = i

    def search(self, text: String, start: Int = 0) -> Int:
        """Search for pattern in text using Boyer-Moore algorithm.

        Args:
            text: Text to search in.
            start: Starting position in text.

        Returns:
            Position of first match, or -1 if not found.
        """
        var m = self.pattern.byte_length()
        var n = text.byte_length()
        var s = start  # shift of the pattern
        var text_ptr = text.unsafe_ptr()
        var pattern_ptr = self.pattern.unsafe_ptr()

        while s <= n - m:
            var j = m - 1

            # Compare pattern from right to left
            while j >= 0 and Int(pattern_ptr[unsafe_offset=j]) == Int(
                text_ptr[unsafe_offset=s + j]
            ):
                j -= 1

            if j < 0:
                # Pattern found at position s
                return s
            else:
                # Mismatch occurred, use bad character heuristic
                var bad_char = Int(text_ptr[unsafe_offset=s + j])
                var shift = j - self.bad_char_table[bad_char]
                s += max(1, shift)

        return -1  # Pattern not found

    def search_all(self, text: String) -> List[Int]:
        """Find all occurrences of pattern in text.

        Args:
            text: Text to search in.

        Returns:
            List of starting positions of all matches.
        """
        var positions = List[Int]()
        var start = 0

        while True:
            var pos = self.search(text, start)
            if pos == -1:
                break
            positions.append(pos)
            start = pos + 1  # Look for next occurrence

        return positions^


def compile_dfa_pattern[
    use_matcher_cache: Bool = True
](ast: ASTNode) raises -> DFAEngine:
    """Compile an AST pattern into a DFA engine.

    Parameters:
        use_matcher_cache: When False, SIMD char-class matchers are
            constructed directly instead of through the `_Global` cache.
            Required when running under the comptime interpreter, which
            cannot execute the cache's external FFI call. Runtime callers
            should keep the default.

    Args:
        ast: AST representing a pattern that may include character classes.

    Returns:
        Compiled DFA engine ready for matching.

    Raises:
        Error if pattern is too complex for DFA compilation.
    """
    var dfa = DFAEngine()
    var has_start, has_end = pattern_has_anchors(ast)
    var literal = get_literal_string(ast) if is_literal_pattern(ast) else ""
    if literal.byte_length() > 0 and not has_start and not has_end:
        dfa.compile_pattern(literal, False, False)
    else:
        dfa.compile_program[use_matcher_cache](compile_ast(ast))
    return dfa^
