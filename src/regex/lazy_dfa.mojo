"""
Lazy DFA: the engine for the patterns that `dfa.mojo` does not take.

It caches the transitions between sets of threads of the program as it runs,
so after warming up it is nearly as fast as a DFA built up front, and patterns
of any size work.
"""

from std.sys import size_of

from regex.aliases import (
    byte_kind,
    is_inside_character,
    NEWLINE_BYTE,
    next_character,
    NON_ASCII_WORD,
    OTHER_BYTE,
    slice_from_ptr,
    WORD_BYTE,
)
from regex.matching import Match, MatchList
from regex.program import (
    kind_after,
    kind_before,
    NUM_SYMBOLS,
    Program,
    SeenSet,
    Surroundings,
    accepts,
    accepts_at_end,
    close_thread,
    follow,
    resolve_threads,
    start_threads,
    OTHER_SYMBOL,
    step_threads,
    symbol_byte,
    THREADS_CAPACITY,
    WORD_SYMBOL,
)
from regex.simd_ops import (
    CharacterClassSIMD,
    simd_find_rare_byte,
    simd_search,
)
from regex.words import character_start, is_word_character


comptime MIN_WASTED = 4096
"""Bytes that a search can always read in vain."""

comptime MAX_WASTED_PER_BYTE = 16
"""How many times more it can read each byte of the text, on average."""

comptime MIN_LEADING_RUN = 5
"""Looking for shorter runs takes as long as trying to match them."""

comptime MAX_CACHED_STATES_BYTES = 64 * 1024 * 1024
"""Memory for the states of a lazy DFA. It starts over when they need more."""

# Special state IDs
comptime LAZY_DFA_DEAD = -1
"""Dead state: no NFA states active, no match possible."""
comptime LAZY_DFA_UNKNOWN = -2
"""Transition not yet cached."""


struct CachedState(Copyable, Movable):
    """A cached DFA state: the live NFA threads in priority order."""

    var threads: List[Int]
    """Program counters of the threads, highest priority first."""
    var is_match: Bool
    """Whether a match can end here."""
    var is_match_at_end: Bool
    """Whether a match can end here if the text does too."""
    var boundary_matches: Int
    """Whether a match can end here before each `byte_kind`, as a bit mask.
    Only set in patterns with `has_boundaries`."""
    var after: Int
    """The `byte_kind` of the last byte. Only set if a thread needs it."""
    var at_start: Bool
    """Whether this is the start of the text. Only set if a thread needs it."""
    var transitions: Array[Int32, NUM_SYMBOLS]
    """Next DFA state ID per input byte, or symbol with `has_words`.
    LAZY_DFA_UNKNOWN = not cached. With `has_words` it always is for the bytes
    from 128, which are not symbols, so ASCII texts need no other check."""

    def __init__(
        out self,
        program: Program,
        var threads: List[Int],
        after: Int,
        at_start: Bool,
        mut seen: SeenSet,
    ):
        self.after = after
        self.at_start = at_start
        self.is_match = accepts(program, threads)
        self.boundary_matches = 0
        if program.has_boundaries:
            var resolved = List[Int](capacity=THREADS_CAPACITY)
            for kind in range(4 if program.has_words else 3):
                resolved.clear()
                var around = Surroundings(
                    at_start=at_start, after=after, before=kind
                )
                if resolve_threads(program, threads, around, seen, resolved):
                    self.boundary_matches |= 1 << kind
            resolved.clear()
            self.is_match_at_end = resolve_threads(
                program,
                threads,
                Surroundings(
                    at_start=at_start,
                    at_end=True,
                    after=after,
                    before=OTHER_BYTE,
                ),
                seen,
                resolved,
            )
        else:
            self.is_match_at_end = accepts_at_end(program, threads, seen)
        self.threads = threads^
        self.transitions = Array[Int32, NUM_SYMBOLS](fill=LAZY_DFA_UNKNOWN)


struct LazyDFA(Copyable, Movable):
    """DFA that creates its states as the text needs them.

    A state is a set of threads of the program. Once it knows where a byte
    leads to, following it again is a table lookup."""

    var program: Program
    """The compiled pattern, to compute the transitions not seen yet."""
    var first_bytes: CharacterClassSIMD
    """The bytes that can start a match. Only set if `has_filter`."""
    var has_filter: Bool
    """True if `first_bytes` leaves out enough bytes to be useful."""
    var states: List[CachedState]
    """Cached DFA states. Index = DFA state ID."""
    var _state_ids: Dict[UInt64, Int]
    """State IDs by the hash of what identifies them, to find them again."""
    var _states_bytes: Int
    """Memory taken by the states."""
    var _seen: SeenSet
    """Reused between steps, as allocating it for each one is quadratic."""
    var start_state_id: Int
    """DFA state ID for a match starting at the beginning of the text."""
    var mid_start_state_id: Int
    """DFA state ID for a match starting anywhere else, where `^` fails.
    LAZY_DFA_DEAD if the pattern can only match at the beginning."""
    var word_start_state_id: Int
    """Like `mid_start_state_id`, for a match that starts after a word byte."""
    var line_start_state_id: Int
    """Like `mid_start_state_id`, for a match that starts after a newline."""
    var letter_start_state_id: Int
    """Like `mid_start_state_id`, for a match that starts after a non-ASCII
    letter."""
    var literal_prefix: String
    """Literal that every match starts with, to skip to candidates. Empty if
    there is none worth searching for."""
    var leading_run: Int
    """How many bytes of `first_bytes` every match starts with, at least. It is
    10 in `[a-z]{10,20}-`. Only set from `MIN_LEADING_RUN`, or else 1."""
    var _run_bytes: SIMD[DType.uint8, 256]
    """The bytes of the characters of that class."""
    var _first_byte: Int
    """The byte that every match starts with, or -1 if there are several or
    there is a `literal_prefix`."""
    var _wasted: Int
    """Bytes read in this search by the attempts that failed."""
    var _max_wasted: Int
    """From here, the search goes on with `match_next_linear`."""
    var _full: List[Self]
    """The same pattern anchored to the end, for `match_full`. Empty until it
    is needed."""

    def __init__(
        out self,
        var program: Program,
        var literal_prefix: String = "",
        leading_run: Int = 1,
    ):
        self.program = program^
        self.first_bytes = CharacterClassSIMD("")
        self.has_filter = False
        self.literal_prefix = literal_prefix^
        self.leading_run = leading_run if leading_run >= MIN_LEADING_RUN else 1
        self._run_bytes = SIMD[DType.uint8, 256](0)
        self._first_byte = -1
        self._full = []
        self._wasted = 0
        self._max_wasted = 0
        self.states = List[CachedState](capacity=16)
        self._state_ids = {}
        self._states_bytes = 0
        self._seen = SeenSet(self.program)
        self.start_state_id = LAZY_DFA_DEAD
        self.mid_start_state_id = LAZY_DFA_DEAD
        self.word_start_state_id = LAZY_DFA_DEAD
        self.line_start_state_id = LAZY_DFA_DEAD
        self.letter_start_state_id = LAZY_DFA_DEAD
        self._add_start_states()
        self._build_first_byte_filter()

    def _add_start_states(mut self):
        """Create the states that a match can start from."""
        self.start_state_id = self._find_or_create_state(
            start_threads(self.program, True, self._seen), at_start=True
        )
        self.mid_start_state_id = self._find_or_create_state(
            start_threads(self.program, False, self._seen)
        )
        self.word_start_state_id = self._find_or_create_state(
            start_threads(self.program, False, self._seen),
            after=WORD_BYTE,
        )
        self.line_start_state_id = self._find_or_create_state(
            start_threads(self.program, False, self._seen),
            after=NEWLINE_BYTE,
        )
        if self.program.has_words:
            self.letter_start_state_id = self._find_or_create_state(
                start_threads(self.program, False, self._seen),
                after=NON_ASCII_WORD,
            )

    def _build_first_byte_filter(mut self):
        """Extract which bytes can start a match from the epsilon closure
        of state 0. Used to skip positions in search/find_all."""
        if len(self.program) == 0:
            return

        # Compute epsilon closure of state 0
        var seen = List[Bool](length=len(self.program), fill=False)
        var stack = List[Int]()
        stack.append(0)

        var table = SIMD[DType.uint8, 256](0)
        while len(stack) > 0:
            var pc = stack.pop()
            if pc >= len(self.program) or seen[pc]:
                continue
            seen[pc] = True
            ref inst = self.program.instructions[pc]

            match inst.opcode:
                case .byte:
                    table[inst.arg0] = 1
                case .char_class:
                    ref class_table = self.program.class_tables[inst.arg0]
                    for c in range(256):
                        if class_table[c] != 0:
                            table[c] = 1
                case .range:
                    for c in range(inst.arg0, inst.arg1 + 1):
                        table[c] = 1
                case .first_byte | .character:
                    for symbol in range(NUM_SYMBOLS):
                        if self.program.symbol_tables[inst.arg0 + symbol]:
                            table[symbol_byte(symbol)] = 1
                case .any_char:
                    # Matches everything except newline - filter won't help
                    self.has_filter = False
                    return
                case .accept:
                    # Empty match possible - filter won't help
                    self.has_filter = False
                    return
                case .split:
                    stack.append(inst.arg0)
                    stack.append(inst.arg1)
                case .jump:
                    stack.append(inst.arg0)
                case (
                    .start_anchor
                    | .end_anchor
                    | .line_start
                    | .line_end
                    | .word_boundary
                    | .save
                ):
                    stack.append(pc + 1)

        # Filter is useful if it excludes at least half the byte values. It
        # does not for a negated class. No literal has the byte 0xC0, as it is
        # not valid in UTF-8.
        self.has_filter = (
            Int(table.cast[DType.int32]().reduce_add()) < 128
            and table[0xC0] == 0
        )
        if self.has_filter:
            self.first_bytes = CharacterClassSIMD(lookup_table=table)
            self._run_bytes = table
            if self.program.has_words:
                for c in range(0x80, 0xC0):
                    self._run_bytes[c] = 1
            if (
                self.first_bytes.num_ranges == 1
                and self.first_bytes.range_start == self.first_bytes.range_end
                and self.literal_prefix.byte_length() == 0
            ):
                self._first_byte = self.first_bytes.range_start

    @always_inline
    def _find_first_candidate(
        self,
        text_ptr: Pointer[Byte, _],
        start: Int,
        text_len: Int,
    ) -> Int:
        """Find first text position where the first-byte filter matches,
        using SIMD nibble scan. Returns -1 if not found."""
        if self.literal_prefix.byte_length() > 0:
            return simd_search(
                self.literal_prefix.as_bytes(),
                slice_from_ptr(text_ptr, text_len),
                start,
            )
        return self.first_bytes.find_first_nibble_match(
            text_ptr, start, text_len
        )

    @always_inline
    def match_first[
        O: ImmOrigin
    ](mut self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Match at position using cached DFA transitions."""
        return self._run_lazy(text, start)

    def match_full[
        O: ImmOrigin
    ](mut self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Match from `start` to the end of the text."""
        guard case .some(m) = self.match_first(text, start) else:
            return None
        if m.end_idx == text.byte_length():
            return m
        # A path with less priority can still get there, as in `a|ab`
        if len(self._full) == 0:
            var program = self.program.copy()
            # The jumps to `accept` go through the anchor
            program.instructions[len(program) - 1].opcode = .end_anchor
            _ = program.emit(.accept)
            self._full.append(Self(program^))
        return self._full[0].match_first(text, start)

    @always_inline
    def match_next[
        O: ImmOrigin
    ](mut self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Search using cached DFA with SIMD first-byte prefilter."""
        if self.mid_start_state_id == LAZY_DFA_DEAD:
            return self._run_lazy(text, 0) if start == 0 else None

        var text_len = text.byte_length()
        self.start_search(text_len - start)
        if self.has_filter:
            if self.leading_run > 1:
                return self._match_next_run(text, start)
            var text_ptr = text.unsafe_ptr()
            var pos = start
            if self._first_byte >= 0:
                pos = simd_find_rare_byte(
                    text_ptr, start, text_len, UInt8(self._first_byte)
                )
                if pos == -1:
                    return None
            while pos < text_len:
                pos = self._find_first_candidate(text_ptr, pos, text_len)
                if pos == -1:
                    break
                var result = self._run_lazy(text, pos)
                if result:
                    return result
                pos += 1
                if self.is_slow():
                    return self.match_next_linear(text, pos)
            return None

        if not self.program.has_byte_loops:
            return self._match_next_character(text, start)
        for try_pos in range(start, text_len + 1):
            var result = self._run_lazy(text, try_pos)
            if result:
                return result
            if self.is_slow():
                return self.match_next_linear(text, try_pos + 1)
        return None

    @no_inline
    def _match_next_run[
        O: ImmOrigin
    ](mut self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Search where there are `leading_run` bytes that can start a match."""
        var text_ptr = text.unsafe_ptr()
        var text_len = text.byte_length()
        var pos = start
        while True:
            pos = self.first_bytes.find_first_nibble_match(
                text_ptr, pos, text_len
            )
            var i = pos + self.leading_run - 1
            if pos == -1 or i >= text_len:
                return None
            # Going back, the first byte that is not valid rules out the starts
            # before it, and there is no need to look at them
            ref table = self._run_bytes
            while i >= pos and table[Int(text_ptr[unsafe_offset=i])] != 0:
                i -= 1
            if i >= pos:
                pos = i + 1
                continue
            var result = self._run_lazy(text, pos)
            if result:
                return result
            pos += 1
            if self.is_slow():
                return self.match_next_linear(text, pos)

    def _match_next_character[
        O: ImmOrigin
    ](mut self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Search from the start of each character, and not from each byte.

        Only `\\B` needs it. Without it, an empty match is found at the first
        try or where there is no character to split, and any other match that
        could start inside a character is found first from its start.
        """
        var pos = next_character(text, start)
        while pos <= text.byte_length():
            var result = self._run_lazy(text, pos)
            if result:
                return result
            pos = next_character(text, pos + 1)
            if self.is_slow():
                return self.match_next_linear(text, pos)
        return None

    @always_inline
    def match_all[O: ImmOrigin](mut self, text: StringSpan[O]) -> MatchList[O]:
        """Find all matches using cached DFA."""
        var text_len = text.byte_length()
        var matches = MatchList[O](
            capacity=text_len >> 7 if text_len >= 1024 else 0
        )
        var pos = 0
        self.start_search(text_len)

        if self.mid_start_state_id == LAZY_DFA_DEAD:
            var result = self._run_lazy(text, 0)
            if case .some(m) = result:
                matches.append(m)
            return matches^

        if self.has_filter:
            if self.leading_run > 1:
                while pos < text_len:
                    guard case .some(m) = self._match_next_run(text, pos) else:
                        break
                    matches.append(m)
                    pos = m.end_idx
                return matches^
            var text_ptr = text.unsafe_ptr()
            while pos < text_len:
                pos = self._find_first_candidate(text_ptr, pos, text_len)
                if pos == -1:
                    break
                var result = self._run_lazy(text, pos)
                if not result and self.is_slow():
                    result = self.match_next_linear(text, pos + 1)
                    if not result:
                        break
                if case .some(m) = result:
                    matches.append(m)
                    pos = max(m.start_idx + 1, m.end_idx)
                else:
                    pos += 1
            return matches^

        if not self.program.has_byte_loops:
            while pos <= text_len:
                guard case .some(m) = self._match_next_character(
                    text, pos
                ) else:
                    break
                matches.append(m)
                pos = max(m.start_idx + 1, m.end_idx)
            return matches^

        while pos <= text_len:
            var result = self._run_lazy(text, pos)
            if not result and self.is_slow():
                result = self.match_next_linear(text, pos + 1)
                if not result:
                    break
            if case .some(m) = result:
                matches.append(m)
                if m.end_idx == m.start_idx:
                    pos = next_character(text, m.end_idx + 1)
                else:
                    pos = m.end_idx
            else:
                pos += 1
        return matches^

    @always_inline
    def _run_lazy[
        O: ImmOrigin
    ](mut self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Run the lazy DFA from a start position."""
        if self.program.has_boundaries:
            return self._run_with_boundaries(text, start)
        return self._run_states[False](text, start)

    @no_inline
    def _run_with_boundaries[
        O: ImmOrigin
    ](mut self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Run a pattern with boundaries, out of the way of the rest."""
        return self._run_states[True](text, start)

    @no_inline
    def is_match(mut self, text: StringSpan, start: Int) -> Bool:
        """Check if there is a match at a position, without looking for its end.
        """
        if self.program.has_boundaries:
            return Bool(self._run_states[True, True](text, start))
        return Bool(self._run_states[False, True](text, start))

    @always_inline
    def _run_states[
        O: ImmOrigin,
        //,
        has_boundaries: Bool,
        any_end: Bool = False,
    ](mut self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Follow the transitions from a start position.

        Parameters:
            O: Origin of the text.
            has_boundaries: The same as in the program.
            any_end: Whether to stop at the first place where a match can end.
        """
        var text_ptr = text.unsafe_ptr()
        var state_id = (
            self.start_state_id if start == 0 else self.mid_start_state_id
        )
        # Whether the last non-ASCII character is in `\w`
        var is_word = False
        comptime if has_boundaries:
            if start > 0:
                var last_byte = Int(text_ptr[unsafe_offset=start - 1])
                var before = byte_kind(last_byte)
                if before == WORD_BYTE:
                    state_id = self.word_start_state_id
                elif before == NEWLINE_BYTE:
                    state_id = self.line_start_state_id
                elif last_byte >= 128 and self.program.has_words:
                    is_word = is_word_character(
                        text, character_start(text, start - 1)
                    )
                    if is_word:
                        state_id = self.letter_start_state_id
        if state_id == LAZY_DFA_DEAD:
            return None
        return self._follow[has_boundaries, False, any_end](
            text, start, start, state_id, -1, is_word
        )

    @no_inline
    def _follow_words[
        O: ImmOrigin, //, has_boundaries: Bool, any_end: Bool
    ](
        mut self,
        text: StringSpan[O],
        start: Int,
        pos: Int,
        state_id: Int,
        match_end: Int,
        is_word: Bool,
    ) -> Optional[Match[O]]:
        """Go on from a non-ASCII character in a program with `has_words`."""
        return self._follow[has_boundaries, True, any_end](
            text, start, pos, state_id, match_end, is_word
        )

    @always_inline
    def _follow[
        O: ImmOrigin,
        //,
        has_boundaries: Bool,
        has_words: Bool,
        any_end: Bool,
    ](
        mut self,
        text: StringSpan[O],
        start: Int,
        first: Int,
        first_state: Int,
        last_end: Int,
        after_word: Bool,
    ) -> Optional[Match[O]]:
        """Follow the transitions from a state.

        Parameters:
            O: Origin of the text.
            has_boundaries: The same as in the program.
            has_words: Whether the program has them and there may be non-ASCII
                characters. If not, `_follow_words` goes on when it finds one.
            any_end: Whether to stop at the first place where a match can end.

        Args:
            text: The text.
            start: Where the match starts.
            first: Where to go on from.
            first_state: The state there.
            last_end: Where the match can end before it, or -1.
            after_word: Whether `\\w` matches the last non-ASCII character.

        Returns:
            The match, if any.
        """
        var text_ptr = text.unsafe_ptr()
        var text_len = text.byte_length()
        var pos = first
        var state_id = first_state
        var match_end = last_end
        var is_word = after_word

        # Get direct pointer to states data for unchecked access in hot loop
        var states_ptr = self.states.unsafe_ptr()

        while pos < text_len:
            # Check if current state is a match
            if states_ptr[unsafe_offset=state_id].is_match:
                match_end = pos
                comptime if any_end:
                    break

            var ch = Int(text_ptr[unsafe_offset=pos])
            comptime if has_words:
                if ch >= 128:
                    if not is_inside_character(ch):
                        is_word = is_word_character(text, pos)
                    ch += WORD_SYMBOL if is_word else OTHER_SYMBOL

            comptime if has_boundaries:
                var ends = states_ptr[unsafe_offset=state_id].boundary_matches
                if ends != 0:
                    var kind: Int
                    comptime if has_words:
                        kind = kind_before(ch)
                    else:
                        if ch >= 128 and self.program.has_words:
                            return self._follow_words[has_boundaries, any_end](
                                text, start, pos, state_id, match_end, is_word
                            )
                        kind = byte_kind(ch)
                    if (ends >> kind) & 1:
                        match_end = pos
                        comptime if any_end:
                            break

            # Look up cached transition
            var next_id = Int(
                states_ptr[unsafe_offset=state_id].transitions.unsafe_get(ch)
            )

            if next_id == LAZY_DFA_UNKNOWN:
                comptime if not has_words:
                    if ch >= 128 and self.program.has_words:
                        return self._follow_words[has_boundaries, any_end](
                            text, start, pos, state_id, match_end, is_word
                        )
                # Cache miss: compute by stepping the program
                next_id = self._compute_transition(state_id, ch)
                # Re-fetch pointer in case _compute_transition grew the list
                states_ptr = self.states.unsafe_ptr()

            if next_id == LAZY_DFA_DEAD:
                break

            state_id = next_id
            pos += 1

        ref last = states_ptr[unsafe_offset=state_id]
        if last.is_match or (pos == text_len and last.is_match_at_end):
            match_end = pos

        if match_end >= 0:
            return Match(0, start, match_end, text)
        self._wasted += pos - start
        return None

    @always_inline
    def start_search(mut self, length: Int):
        """Prepare to count the bytes read in vain in a text of this length."""
        self._wasted = 0
        self._max_wasted = MIN_WASTED + length * MAX_WASTED_PER_BYTE

    @always_inline
    def is_slow(self) -> Bool:
        """Check if the attempts read the same bytes too many times, as each
        start of `a+b` does in a long run of `a`."""
        return self._wasted > self._max_wasted

    @no_inline
    def match_next_linear[
        O: ImmOrigin
    ](mut self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Search from all the starts at once, reading each byte one time.

        It steps the program, which is much slower than the cached states, but
        the time only depends on the lengths of the text and of the program.
        """
        ref program = self.program
        var text_ptr = text.unsafe_ptr()
        var text_len = text.byte_length()
        # Where each thread goes on, and where its match starts
        var targets = List[Int]()
        var target_starts = List[Int]()
        var threads = List[Int]()
        var thread_starts = List[Int]()
        var found: Optional[Match[O]] = None

        var after = OTHER_BYTE
        var is_word = False
        if start > 0:
            var last_byte = Int(text_ptr[unsafe_offset=start - 1])
            after = byte_kind(last_byte)
            if last_byte >= 128 and program.has_words:
                is_word = is_word_character(
                    text, character_start(text, start - 1)
                )
                if is_word:
                    after = NON_ASCII_WORD

        for pos in range(start, text_len + 1):
            var symbol = -1
            var before = OTHER_BYTE
            var can_start = not found and not self.has_filter
            if pos < text_len:
                symbol = Int(text_ptr[unsafe_offset=pos])
                before = byte_kind(symbol)
                if self.has_filter:
                    can_start = (
                        not found and self.first_bytes.lookup_table[symbol] != 0
                    )
                elif not program.has_byte_loops and is_inside_character(symbol):
                    can_start = False
                if program.has_words and symbol >= 128:
                    if not is_inside_character(symbol):
                        is_word = is_word_character(text, pos)
                    symbol += WORD_SYMBOL if is_word else OTHER_SYMBOL
                    before = kind_before(symbol)
            # A later start has less priority than any other thread
            if can_start:
                targets.append(0)
                target_starts.append(pos)

            var around = Surroundings(
                at_start=pos == 0,
                at_end=pos == text_len,
                after=after,
                before=before,
            )
            self._seen.clear()
            threads.clear()
            thread_starts.clear()
            for i in range(len(targets)):
                var accepts = close_thread(
                    program, targets[i], around, self._seen, threads
                )
                thread_starts.resize(len(threads), target_starts[i])
                if accepts:
                    found = Match(0, target_starts[i], pos, text)
                    break
            if pos == text_len or (found and len(threads) == 0):
                break

            targets.clear()
            target_starts.clear()
            for i in range(len(threads)):
                var next = follow(program, threads[i], symbol)
                if next != -1:
                    targets.append(next)
                    target_starts.append(thread_starts[i])
            after = kind_after(symbol) if program.has_words else byte_kind(
                symbol
            )
        return found

    @no_inline
    def _compute_transition(mut self, state_id: Int, ch: Int) -> Int:
        """Compute and cache the next DFA state for (state_id, ch), where `ch`
        is a symbol with `has_words`.

        It may drop every other state, so only the returned ID is valid.
        """
        ref program = self.program
        ref state = self.states[state_id]
        var kind = OTHER_BYTE
        var threads: List[Int]
        if program.has_boundaries:
            var before = byte_kind(ch)
            kind = before
            if program.has_words:
                before = kind_before(ch)
                kind = kind_after(ch)
            var resolved = List[Int](capacity=THREADS_CAPACITY)
            _ = resolve_threads(
                program,
                state.threads,
                Surroundings(
                    at_start=state.at_start,
                    after=state.after,
                    before=before,
                ),
                self._seen,
                resolved,
            )
            threads = step_threads(program, resolved, ch, self._seen)
        else:
            threads = step_threads(program, state.threads, ch, self._seen)

        if self._states_bytes > MAX_CACHED_STATES_BYTES:
            self.states.clear()
            self._state_ids.clear()
            self._states_bytes = 0
            self._add_start_states()
            return self._find_or_create_state(threads^, after=kind)

        var next_id = self._find_or_create_state(threads^, after=kind)
        self.states[state_id].transitions[ch] = Int32(next_id)
        return next_id

    def _find_or_create_state(
        mut self,
        var threads: List[Int],
        after: Int = OTHER_BYTE,
        at_start: Bool = False,
    ) -> Int:
        """Find existing cached state or create a new one."""
        if len(threads) == 0:
            return LAZY_DFA_DEAD

        # What comes before only matters to threads still at this position
        var is_pending = False
        if self.program.has_boundaries:
            for pc in threads:
                match self.program.instructions[pc].opcode:
                    case .word_boundary | .line_start | .line_end | .end_anchor:
                        is_pending = True
                    case _:
                        pass
        var needed_after = after if is_pending else OTHER_BYTE
        var needs_start = is_pending and at_start

        var key = UInt64(needed_after) | UInt64(needs_start) << 2
        for pc in threads:
            key = (key ^ UInt64(pc)) * 0x9E3779B97F4A7C15
            key ^= key >> 32
        while True:
            guard case .some(i) = self._state_ids.get(key) else:
                break
            ref state = self.states[i]
            if (
                state.threads == threads
                and state.after == needed_after
                and state.at_start == needs_start
            ):
                return i
            key += 1  # Another state has the same hash

        var id = len(self.states)
        self._state_ids[key] = id
        self._states_bytes += (
            size_of[CachedState]() + len(threads) * size_of[Int]()
        )
        self.states.append(
            CachedState(
                self.program,
                threads^,
                needed_after,
                needs_start,
                self._seen,
            )
        )
        return id
