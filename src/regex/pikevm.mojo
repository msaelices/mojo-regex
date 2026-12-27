"""
PikeVM: Thompson NFA simulation for guaranteed O(n*m) regex matching.

Instead of backtracking, the PikeVM tracks all active NFA states
simultaneously. Each input byte processes at most N states (N = program
size), eliminating exponential blowup on alternation + quantifier patterns.

This module provides:
- Instruction: bytecode instruction enum
- Program: compiled NFA bytecode from AST
- PikeVMEngine: executor that runs the bytecode against text
"""

from std.sys import size_of

from regex.aliases import (
    char,
    is_word_boundary,
    is_word_byte,
    slice_from_ptr,
)
from regex.ast import (
    ASTNode,
    add_class_members,
)
from regex.matching import Match, MatchList
from regex.simd_ops import (
    build_nibble_tables,
    find_first_in_nibble_tables,
    simd_search,
)


# ===-----------------------------------------------------------------------===#
# Bytecode Instructions
# ===-----------------------------------------------------------------------===#


enum Opcode(Writable):
    """Operation of a PikeVM instruction."""

    case byte
    """Match a specific byte."""
    case range
    """Match byte in range [lo, hi]."""
    case char_class
    """Match byte using a 256-bit lookup table (index into class_tables)."""
    case any_char
    """Match any byte except newline."""
    case split
    """Fork: add both targets to active states."""
    case jump
    """Unconditional jump."""
    case accept
    """Accepting state."""
    case start_anchor
    """Match only at start of text."""
    case end_anchor
    """Match only at end of text."""
    case word_boundary
    """`\\b`, or `\\B` if arg0 is 0."""
    case save
    """Record the position in capture slot arg0. Only in capture programs."""


struct Instruction(Copyable, Movable, TrivialRegisterPassable):
    """A single PikeVM bytecode instruction."""

    var opcode: Opcode
    """What the instruction does."""
    var arg0: Int
    """First argument (byte value, jump target, range lo, class index)."""
    var arg1: Int
    """Second argument (split second target, range hi)."""

    def __init__(out self, opcode: Opcode, arg0: Int = 0, arg1: Int = 0):
        self.opcode = opcode
        self.arg0 = arg0
        self.arg1 = arg1


# ===-----------------------------------------------------------------------===#
# Program (compiled bytecode)
# ===-----------------------------------------------------------------------===#


struct Program(Copyable, Movable, Sized):
    """Compiled NFA bytecode program."""

    var instructions: List[Instruction]
    """Flat instruction array, pre-allocated to avoid reallocs during compilation."""
    var class_tables: List[SIMD[DType.uint8, 256]]
    """Lookup tables for Opcode.char_class instructions."""
    var captures: Bool
    """Whether groups emit Opcode.save. The DFAs need programs without them."""
    var num_slots: Int
    """Number of capture slots: a start and an end per group, from slot 2."""
    var has_boundaries: Bool
    """Whether there is any Opcode.word_boundary."""

    def __init__(out self, captures: Bool = False):
        self.captures = captures
        self.num_slots = 0
        self.has_boundaries = False
        self.instructions = List[Instruction](capacity=MAX_STATES)
        self.class_tables = List[SIMD[DType.uint8, 256]](capacity=8)

    def __len__(self) -> Int:
        return len(self.instructions)

    def emit(mut self, opcode: Opcode, arg0: Int = 0, arg1: Int = 0) -> Int:
        """Emit an instruction and return its index."""
        var idx = len(self.instructions)
        self.instructions.append(Instruction(opcode, arg0, arg1))
        return idx

    def add_class_table(mut self, table: SIMD[DType.uint8, 256]) -> Int:
        """Add a character class lookup table, deduplicating identical tables.
        """
        for i in range(len(self.class_tables)):
            if self.class_tables[i].eq(table).reduce_and():
                return i
        var idx = len(self.class_tables)
        self.class_tables.append(table)
        return idx

    def patch(mut self, idx: Int, arg0: Int = -1, arg1: Int = -1):
        """Patch an instruction's arguments (for forward references)."""
        if arg0 >= 0:
            self.instructions[idx].arg0 = arg0
        if arg1 >= 0:
            self.instructions[idx].arg1 = arg1


# ===-----------------------------------------------------------------------===#
# AST to Bytecode Compiler
# ===-----------------------------------------------------------------------===#


def compile_ast(ast: ASTNode, captures: Bool = False) -> Program:
    """Compile an AST into PikeVM bytecode.

    Args:
        ast: Root AST node (RE type).
        captures: Whether to record the capture groups, for `match_groups`.

    Returns:
        Compiled Program ready for execution.
    """
    var program = Program(captures)

    if ast.type == .root and ast.get_children_len() > 0:
        _compile_node(ast.get_child(0), program)

    _ = program.emit(Opcode.accept)
    return program^


def _compile_node(node: ASTNode, mut program: Program):
    """Compile a single AST node into bytecode."""

    match node.type:
        case .group:
            _compile_group(node, program)
        case .alternation:
            _compile_or(node, program)
        case .element:
            _compile_element(node, program)
        case .digit:
            _compile_char_class_node(node, program)
        case .word:
            _compile_char_class_node(node, program)
        case .space:
            _compile_char_class_node(node, program)
        case .range:
            _compile_char_class_node(node, program)
        case .wildcard:
            _compile_wildcard(node, program)
        case .start:
            _ = program.emit(Opcode.start_anchor)
        case .end:
            _ = program.emit(Opcode.end_anchor)
        case .word_boundary:
            _ = program.emit(Opcode.word_boundary, Int(node.positive_logic))
            program.has_boundaries = True
        case .root | .negation:
            pass


def _compile_group(node: ASTNode, mut program: Program):
    """Compile a GROUP node (sequence of children)."""
    var saves = program.captures and node.group_id > 0
    if saves:
        program.num_slots = max(program.num_slots, 2 * node.group_id + 2)
        _ = program.emit(Opcode.save, 2 * node.group_id)
    for i in range(node.get_children_len()):
        ref child = node.get_child(i)
        _compile_quantified(child, program)
    if saves:
        _ = program.emit(Opcode.save, 2 * node.group_id + 1)


def _patch_repeat(mut program: Program, split: Int, after: Int, lazy: Bool):
    """Point a split to the body that follows it and to what comes `after`.

    The first branch has priority: the body if greedy, leaving it if lazy.
    """
    if lazy:
        program.patch(split, arg0=after, arg1=split + 1)
    else:
        program.patch(split, arg0=split + 1, arg1=after)


def _compile_quantified(node: ASTNode, mut program: Program):
    """Compile a node with quantifier (min/max repetition)."""
    var min_rep = node.min
    var max_rep = node.max

    # No quantifier: single match
    if min_rep == 1 and max_rep == 1:
        _compile_node(node, program)
        return

    # {0,1} = ? (optional)
    if min_rep == 0 and max_rep == 1:
        var split_pc = program.emit(Opcode.split, 0, 0)
        _compile_node(node, program)
        _patch_repeat(program, split_pc, len(program), node.lazy)
        return

    # {n} = exact repetition
    if min_rep == max_rep and min_rep > 1:
        for _ in range(min_rep):
            _compile_node(node, program)
        return

    # {n,m} = bounded repetition
    if max_rep > 0:
        # Emit min required copies
        for _ in range(min_rep):
            _compile_node(node, program)
        # Emit (max - min) optional copies
        var splits = List[Int](capacity=max_rep - min_rep)
        for _ in range(max_rep - min_rep):
            var split_pc = program.emit(Opcode.split, 0, 0)
            splits.append(split_pc)
            _compile_node(node, program)
        # Patch all splits to jump past the optional parts
        var after = len(program)
        for split in splits:
            _patch_repeat(program, split, after, node.lazy)
        return

    # {n,} = unbounded repetition (min then loop)
    if max_rep == -1:
        # Emit min required copies
        for _ in range(min_rep):
            _compile_node(node, program)
        # Loop: SPLIT(body, after); body; JUMP(split)
        var split_pc = program.emit(Opcode.split, 0, 0)
        _compile_node(node, program)
        _ = program.emit(Opcode.jump, split_pc)
        _patch_repeat(program, split_pc, len(program), node.lazy)
        return


def _compile_or(node: ASTNode, mut program: Program):
    """Compile an OR node (alternation)."""
    if node.get_children_len() == 0:
        return

    if node.get_children_len() == 1:
        _compile_node(node.get_child(0), program)
        return

    # Two branches: SPLIT(left, right); left; JUMP(after); right;
    ref left = node.get_child(0)
    ref right = node.get_child(1)

    var split_pc = program.emit(Opcode.split, 0, 0)
    var left_start = len(program)
    _compile_node(left, program)
    var jump_pc = program.emit(Opcode.jump, 0)
    var right_start = len(program)
    _compile_node(right, program)
    var after = len(program)

    program.patch(split_pc, arg0=left_start, arg1=right_start)
    program.patch(jump_pc, arg0=after)


def _compile_element(node: ASTNode, mut program: Program):
    """Compile an ELEMENT node (literal byte)."""
    var val = node.get_value()
    if case .some(ch) = val:
        if ch.byte_length() > 0:
            _ = program.emit(Opcode.byte, Int(ch.unsafe_ptr()[unsafe_offset=0]))


def _compile_wildcard(node: ASTNode, mut program: Program):
    """Compile a WILDCARD node (. matches any except newline)."""
    _ = program.emit(Opcode.any_char)


def _compile_char_class_node(node: ASTNode, mut program: Program):
    """Compile a character class node (DIGIT, WORD, SPACE, RANGE) using a
    256-byte lookup table for O(1) membership testing."""
    var members = List[Bool](length=256, fill=False)
    match node.type:
        case .digit:
            add_class_members("0-9", members)
        case .word:
            add_class_members("a-zA-Z0-9_", members)
        case .space:
            add_class_members(" \t\n\r\f\v", members)
        case _:
            var value = node.get_value()
            if case .some(text) = value:
                # Skip the brackets and the `^` of a negated class
                var first = 1 if node.positive_logic else 2
                add_class_members(
                    text[byte = first : text.byte_length() - 1], members
                )

    var table = SIMD[DType.uint8, 256](0)
    for c in range(256):
        if members[c]:
            table[c] = 1

    # Handle negated classes
    if not node.positive_logic:
        for c in range(256):
            table[c] = 1 - table[c]

    var class_idx = program.add_class_table(table)
    _ = program.emit(Opcode.char_class, class_idx)


# ===-----------------------------------------------------------------------===#
# PikeVM Executor
# ===-----------------------------------------------------------------------===#

# Maximum program size for PikeVM. Uses fixed-size SIMD for state tracking.
comptime MAX_STATES = 512

comptime MAX_CACHED_STATES_BYTES = 64 * 1024 * 1024
"""Memory for the states of a lazy DFA. It starts over when they need more."""


struct PikeVMEngine(Copyable, Movable):
    """Thompson NFA simulation engine. Tracks all active states simultaneously
    using fixed-size SIMD vectors for zero per-step allocations.
    Limited to programs with <= MAX_STATES instructions."""

    var program: Program
    """Compiled bytecode program."""
    var first_byte_filter: SIMD[DType.uint8, 256]
    """Lookup table: which bytes can start a match (from epsilon closure of state 0)."""
    var has_filter: Bool
    """True if first_byte_filter is selective (not all-ones)."""

    def __init__(out self, var program: Program):
        self.program = program^
        self.first_byte_filter = SIMD[DType.uint8, 256](0)
        self.has_filter = False
        self._build_first_byte_filter()

    def _build_first_byte_filter(mut self):
        """Extract which bytes can start a match from the epsilon closure
        of state 0. Used to skip positions in search/findall."""
        if len(self.program) == 0:
            return

        # Compute epsilon closure of state 0
        var seen = List[Bool](length=len(self.program), fill=False)
        var stack = List[Int]()
        stack.append(0)

        var matching_bytes = 0
        while len(stack) > 0:
            var pc = stack.pop()
            if pc >= len(self.program) or seen[pc]:
                continue
            seen[pc] = True
            ref inst = self.program.instructions[pc]

            match inst.opcode:
                case .byte:
                    self.first_byte_filter[inst.arg0] = 1
                    matching_bytes += 1
                case .char_class:
                    ref table = self.program.class_tables[inst.arg0]
                    for c in range(256):
                        if table[c] != 0:
                            self.first_byte_filter[c] = 1
                            matching_bytes += 1
                case .range:
                    for c in range(inst.arg0, inst.arg1 + 1):
                        self.first_byte_filter[c] = 1
                        matching_bytes += 1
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
                case .start_anchor | .end_anchor | .word_boundary | .save:
                    stack.append(pc + 1)

        # Filter is useful if it excludes at least half the byte values
        self.has_filter = matching_bytes < 128

    def match_first[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Match pattern at the given position (like re.match)."""
        return self._run(text, start)

    @always_inline
    def match_next[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Search for pattern anywhere in text (like re.search)."""
        var text_len = text.byte_length()
        if self.has_filter:
            var text_ptr = text.unsafe_ptr()
            var pos = start
            while pos < text_len:
                # Skip positions where first byte can't match
                if (
                    self.first_byte_filter[Int(text_ptr[unsafe_offset=pos])]
                    == 0
                ):
                    pos += 1
                    continue
                var result = self._run(text, pos)
                if result:
                    return result
                pos += 1
            # Try at text_len for empty/anchor matches
            return self._run(text, text_len)

        for try_pos in range(start, text_len + 1):
            var result = self._run(text, try_pos)
            if result:
                return result
        return None

    def match_all[O: ImmOrigin](self, text: StringSpan[O]) -> MatchList[O]:
        """Find all non-overlapping matches (like re.findall)."""
        var text_len = text.byte_length()
        var matches = MatchList[O](
            capacity=text_len >> 7 if text_len >= 1024 else 0
        )
        var pos = 0

        if self.has_filter:
            var text_ptr = text.unsafe_ptr()
            while pos < text_len:
                if (
                    self.first_byte_filter[Int(text_ptr[unsafe_offset=pos])]
                    == 0
                ):
                    pos += 1
                    continue
                var result = self._run(text, pos)
                if case .some(m) = result:
                    matches.append(m)
                    if m.end_idx == m.start_idx:
                        pos += 1
                    else:
                        pos = m.end_idx
                else:
                    pos += 1
            return matches^

        while pos <= text_len:
            var result = self._run(text, pos)
            if case .some(m) = result:
                matches.append(m)
                if m.end_idx == m.start_idx:
                    pos += 1
                else:
                    pos = m.end_idx
            else:
                pos += 1

        return matches^

    def _run[
        O: ImmOrigin
    ](self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Run PikeVM with fixed-size SIMD state tracking.
        Zero heap allocations per step."""
        var text_ptr = text.unsafe_ptr()
        var text_len = text.byte_length()
        var prog_len = len(self.program)

        if prog_len > MAX_STATES:
            return None

        # Fixed-size state arrays on stack - zero allocation per step
        var cur_pcs = Array[Int, MAX_STATES](fill=0)
        var nxt_pcs = Array[Int, MAX_STATES](fill=0)
        var cur_count = 0
        var nxt_count = 0

        # SIMD dedup vectors: byte per state, 0=unseen, 1=seen
        var cur_seen = SIMD[DType.uint8, MAX_STATES](0)
        var nxt_seen = SIMD[DType.uint8, MAX_STATES](0)

        var match_end = -1

        # Seed with epsilon closure of start state
        self._add_state(
            cur_pcs, cur_count, cur_seen, 0, text_ptr, start, text_len
        )

        var pos = start
        while pos <= text_len:
            if cur_count == 0:
                break

            # Threads are in priority order, so an accepting one discards
            # every thread after it
            for i in range(cur_count):
                if self.program.instructions[cur_pcs[i]].opcode == .accept:
                    match_end = pos
                    cur_count = i
                    break

            if pos == text_len:
                break

            var ch = Int(text_ptr[unsafe_offset=pos])

            # Process all current states
            for i in range(cur_count):
                var pc = cur_pcs[i]
                ref inst = self.program.instructions[pc]

                match inst.opcode:
                    case .byte:
                        if ch == inst.arg0:
                            self._add_state(
                                nxt_pcs,
                                nxt_count,
                                nxt_seen,
                                pc + 1,
                                text_ptr,
                                pos + 1,
                                text_len,
                            )
                    case .char_class:
                        if self.program.class_tables[inst.arg0][ch] != 0:
                            self._add_state(
                                nxt_pcs,
                                nxt_count,
                                nxt_seen,
                                pc + 1,
                                text_ptr,
                                pos + 1,
                                text_len,
                            )
                    case .any_char:
                        if ch != char["\n"]:
                            self._add_state(
                                nxt_pcs,
                                nxt_count,
                                nxt_seen,
                                pc + 1,
                                text_ptr,
                                pos + 1,
                                text_len,
                            )
                    case .range:
                        if ch >= inst.arg0 and ch <= inst.arg1:
                            self._add_state(
                                nxt_pcs,
                                nxt_count,
                                nxt_seen,
                                pc + 1,
                                text_ptr,
                                pos + 1,
                                text_len,
                            )
                    case _:
                        pass

            # Swap: copy next -> current, zero next
            for i in range(nxt_count):
                cur_pcs[i] = nxt_pcs[i]
            cur_count = nxt_count
            nxt_count = 0
            nxt_seen = SIMD[DType.uint8, MAX_STATES](0)
            pos += 1

        if match_end >= 0:
            return Match(0, start, match_end, text)
        return None

    def _add_state(
        self,
        mut pcs: Array[Int, MAX_STATES],
        mut count: Int,
        mut seen: SIMD[DType.uint8, MAX_STATES],
        pc: Int,
        text_ptr: Pointer[UInt8, _],
        pos: Int,
        text_len: Int,
    ):
        """Add state with epsilon closure using fixed arrays and SIMD dedup."""
        if pc >= len(self.program) or seen[pc] != 0:
            return

        ref inst = self.program.instructions[pc]

        match inst.opcode:
            case .split:
                seen[pc] = 1
                self._add_state(
                    pcs, count, seen, inst.arg0, text_ptr, pos, text_len
                )
                self._add_state(
                    pcs, count, seen, inst.arg1, text_ptr, pos, text_len
                )
            case .jump:
                seen[pc] = 1
                self._add_state(
                    pcs, count, seen, inst.arg0, text_ptr, pos, text_len
                )
            case .start_anchor:
                if pos == 0:
                    seen[pc] = 1
                    self._add_state(
                        pcs, count, seen, pc + 1, text_ptr, pos, text_len
                    )
            case .end_anchor:
                if pos == text_len:
                    seen[pc] = 1
                    self._add_state(
                        pcs, count, seen, pc + 1, text_ptr, pos, text_len
                    )
            case .word_boundary:
                var text = slice_from_ptr(text_ptr, text_len)
                if is_word_boundary(text, pos) == Bool(inst.arg0):
                    seen[pc] = 1
                    self._add_state(
                        pcs, count, seen, pc + 1, text_ptr, pos, text_len
                    )
            case _:
                seen[pc] = 1
                pcs[count] = pc
                count += 1


# ===-----------------------------------------------------------------------===#
# Subset construction, shared by the lazy and the eager DFA
# ===-----------------------------------------------------------------------===#


struct Surroundings(TrivialRegisterPassable):
    """What is known about the text around a position, for `^`, `$`, `\\b`."""

    var at_start: Bool
    """Whether `^` matches here."""
    var at_end: Bool
    """Whether `$` matches here."""
    var after_word: Bool
    """Whether the previous byte is a word one."""
    var before_word: Int
    """Whether the next byte is a word one, or -1 if it is not known yet."""

    def __init__(
        out self,
        *,
        at_start: Bool = False,
        at_end: Bool = False,
        after_word: Bool = False,
        before_word: Int = -1,
    ):
        self.at_start = at_start
        self.at_end = at_end
        self.after_word = after_word
        self.before_word = before_word


struct SeenSet(Copyable, Movable):
    """Instructions seen in a step. Emptying it does not take time, which
    matters when a step only looks at a few of a big program."""

    var _rounds: List[Int]
    """The last round that each instruction was added in."""
    var _round: Int
    """The current round."""

    def __init__(out self, program: Program):
        self._rounds = List[Int](length=len(program), fill=0)
        self._round = 1

    def clear(mut self):
        """Remove every instruction."""
        self._round += 1

    def add(mut self, pc: Int) -> Bool:
        """Add an instruction, and return whether it was not there."""
        if self._rounds[pc] == self._round:
            return False
        self._rounds[pc] = self._round
        return True


def close_thread(
    program: Program,
    pc: Int,
    around: Surroundings,
    mut seen: SeenSet,
    mut threads: List[Int],
) -> Bool:
    """Append to `threads` the instructions reachable from `pc` without input.

    Threads are kept in priority order. Reaching `accept` ends the closure:
    lower priority threads cannot win anymore, which is what makes a DFA over
    these lists agree with a backtracking engine such as Python's `re`.

    A `$` or `\\b` that depends on what comes next is kept as a thread, for
    `resolve_threads` to try when that is known.

    Args:
        program: The compiled pattern.
        pc: Instruction to start from.
        around: What is known about the text around the position.
        seen: The instructions already in the closure.
        threads: The closure so far.

    Returns:
        True if `accept` was reached, so the caller must not add more threads.
    """
    # Lower priority branches still to follow. Not recursive, because a big
    # pattern would overflow the call stack.
    var pending = List[Int]()
    var at = pc
    while True:
        var next = -1
        if at < len(program) and seen.add(at):
            var inst = program.instructions[at]
            match inst.opcode:
                case .split:
                    next = inst.arg0
                    pending.append(inst.arg1)
                case .jump:
                    next = inst.arg0
                case .start_anchor:
                    if around.at_start:
                        next = at + 1
                case .end_anchor:
                    if around.at_end:
                        next = at + 1
                    else:
                        threads.append(at)
                case .word_boundary:
                    if around.before_word == -1:
                        threads.append(at)
                    elif (around.after_word != Bool(around.before_word)) == (
                        Bool(inst.arg0)
                    ):
                        next = at + 1
                case .save:
                    next = at + 1
                case .accept:
                    threads.append(at)
                    return True
                case .byte | .range | .char_class | .any_char:
                    threads.append(at)
        if next == -1:
            if len(pending) == 0:
                return False
            next = pending.pop()
        at = next


def start_threads(
    program: Program, at_start: Bool, mut seen: SeenSet
) -> List[Int]:
    """Return the threads before reading any input."""
    seen.clear()
    var threads = List[Int]()
    _ = close_thread(program, 0, Surroundings(at_start=at_start), seen, threads)
    return threads^


def resolve_threads(
    program: Program,
    threads: List[Int],
    around: Surroundings,
    mut seen: SeenSet,
    mut resolved: List[Int],
) -> Bool:
    """Append to `resolved` the threads left once `around` is known.

    Returns:
        True if a match ends here.
    """
    seen.clear()
    for pc in threads:
        if close_thread(program, pc, around, seen, resolved):
            return True
    return False


@always_inline
def consumes(program: Program, pc: Int, byte: Int) -> Bool:
    """Check if the instruction at `pc` matches `byte`."""
    ref inst = program.instructions.unsafe_get(pc)
    match inst.opcode:
        case .byte:
            return byte == inst.arg0
        case .range:
            return inst.arg0 <= byte <= inst.arg1
        case .char_class:
            return program.class_tables[inst.arg0][byte] != 0
        case .any_char:
            return byte != char["\n"]
        case _:
            return False


def step_threads(
    program: Program, threads: List[Int], byte: Int, mut seen: SeenSet
) -> List[Int]:
    """Return the threads after reading `byte`.

    With word boundaries, `threads` must come from `resolve_threads`.
    """
    seen.clear()
    var result = List[Int]()
    for pc in threads:
        if consumes(program, pc, byte) and close_thread(
            program, pc + 1, Surroundings(), seen, result
        ):
            break
    return result^


def accepts(program: Program, threads: List[Int]) -> Bool:
    """Check if the threads can end a match anywhere in the text."""
    for pc in threads:
        if program.instructions[pc].opcode == .accept:
            return True
    return False


def accepts_at_end(
    program: Program, threads: List[Int], mut seen: SeenSet
) -> Bool:
    """Check if the threads can end a match at the end of the text."""
    var resolved = List[Int]()
    return resolve_threads(
        program, threads, Surroundings(at_end=True), seen, resolved
    )


# ===-----------------------------------------------------------------------===#
# Capture groups
# ===-----------------------------------------------------------------------===#


def match_groups[
    O: ImmOrigin
](program: Program, text: StringSpan[O], start: Int, end: Int) -> List[
    Match[O]
]:
    """Find the capture groups of a match already located by a DFA.

    Backtracks in priority order, so it takes the same path as the DFA, and
    never visits an instruction twice at the same position, so the time is
    bounded by the program size times the match length.

    Args:
        program: The pattern compiled with `captures=True`.
        text: The text that was searched.
        start: Start of the match.
        end: End of the match.

    Returns:
        A `Match` per group that took part, with its number as `group_id`.
    """
    var text_ptr = text.unsafe_ptr()
    var text_len = text.byte_length()
    var code = program.instructions.unsafe_ptr()
    var width = end - start + 1
    # Only a split can lead to the same place twice, so only those are marked
    var visited = List[Bool](length=len(program) * width, fill=False)
    var slots = List[Int](length=program.num_slots, fill=-1)
    # Pending (pc, position) pairs. A negative pc restores a slot instead.
    var stack = List[Tuple[Int, Int]](capacity=width + program.num_slots)
    var pc = 0
    var pos = start
    while True:
        ref inst = code[unsafe_offset=pc]
        var alive = True
        match inst.opcode:
            case .split:
                var key = pc * width + pos - start
                alive = not visited.unsafe_get(key)
                if alive:
                    visited.unsafe_get(key) = True
                    stack.append((inst.arg1, pos))
                    pc = inst.arg0
            case .jump:
                pc = inst.arg0
            case .save:
                stack.append((-inst.arg0, slots[inst.arg0]))
                slots[inst.arg0] = pos
                pc += 1
            case .start_anchor:
                alive = pos == 0
                pc += 1
            case .end_anchor:
                alive = pos == text_len
                pc += 1
            case .word_boundary:
                alive = is_word_boundary(text, pos) == Bool(inst.arg0)
                pc += 1
            case .accept:
                if pos == end:
                    break
                alive = False
            case .byte | .range | .char_class | .any_char:
                alive = pos < end and consumes(
                    program, pc, Int(text_ptr[unsafe_offset=pos])
                )
                pc += 1
                pos += 1

        # Go back to the last pending path, undoing the captures since then
        while not alive and len(stack) > 0:
            var item = stack.pop()
            if item[0] < 0:
                slots[-item[0]] = item[1]
            else:
                pc = item[0]
                pos = item[1]
                alive = True
        if not alive:
            break

    var groups = List[Match[O]]()
    for slot in range(2, len(slots), 2):
        if slots[slot] != -1 and slots[slot + 1] != -1:
            groups.append(Match(slot // 2, slots[slot], slots[slot + 1], text))
    return groups^


# ===-----------------------------------------------------------------------===#
# Lazy DFA: caches PikeVM state-set transitions for near-full-DFA speed
# ===-----------------------------------------------------------------------===#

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
    """Whether a match can end here before a word byte (bit 1) or before any
    other (bit 0). Only set in patterns with word boundaries."""
    var after_word: Bool
    """Whether the last byte is a word one. Only set if a thread needs it."""
    var at_start: Bool
    """Whether this is the start of the text. Only set if a thread needs it."""
    var transitions: Array[Int, 256]
    """Next DFA state ID per input byte. LAZY_DFA_UNKNOWN = not cached."""

    def __init__(
        out self,
        program: Program,
        var threads: List[Int],
        after_word: Bool,
        at_start: Bool,
        mut seen: SeenSet,
    ):
        self.after_word = after_word
        self.at_start = at_start
        self.is_match = accepts(program, threads)
        self.boundary_matches = 0
        if program.has_boundaries:
            var resolved = List[Int]()
            for word in range(2):
                var around = Surroundings(
                    at_start=at_start, after_word=after_word, before_word=word
                )
                if resolve_threads(program, threads, around, seen, resolved):
                    self.boundary_matches |= 1 << word
            self.is_match_at_end = resolve_threads(
                program,
                threads,
                Surroundings(
                    at_start=at_start,
                    at_end=True,
                    after_word=after_word,
                    before_word=0,
                ),
                seen,
                resolved,
            )
        else:
            self.is_match_at_end = accepts_at_end(program, threads, seen)
        self.threads = threads^
        self.transitions = Array[Int, 256](fill=LAZY_DFA_UNKNOWN)


struct LazyDFA(Copyable, Movable):
    """Lazy DFA built on top of PikeVM bytecode.
    Caches NFA state-set transitions as DFA states for O(1) per-byte
    matching after warmup."""

    var pikevm: PikeVMEngine
    """Underlying PikeVM for cache misses."""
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
    var literal_prefix: String
    """Literal that every match starts with, to skip to candidates. Empty if
    there is none worth searching for."""
    var _filter_lo_nibble: SIMD[DType.uint8, 16]
    """Low-nibble lookup table for SIMD first-byte scan."""
    var _filter_hi_nibble: SIMD[DType.uint8, 16]
    """High-nibble lookup table for SIMD first-byte scan."""

    def __init__(
        out self, var pikevm: PikeVMEngine, var literal_prefix: String = ""
    ):
        self._filter_lo_nibble = SIMD[DType.uint8, 16](0)
        self._filter_hi_nibble = SIMD[DType.uint8, 16](0)
        self.pikevm = pikevm^
        self.literal_prefix = literal_prefix^
        self.states = List[CachedState](capacity=16)
        self._state_ids = {}
        self._states_bytes = 0
        self._seen = SeenSet(self.pikevm.program)
        self.start_state_id = LAZY_DFA_DEAD
        self.mid_start_state_id = LAZY_DFA_DEAD
        self.word_start_state_id = LAZY_DFA_DEAD
        self._add_start_states()
        # Build nibble tables for SIMD first-byte scan
        if self.pikevm.has_filter:
            self._build_filter_nibble_tables()

    def _add_start_states(mut self):
        """Create the states that a match can start from."""
        self.start_state_id = self._find_or_create_state(
            start_threads(self.pikevm.program, True, self._seen), at_start=True
        )
        self.mid_start_state_id = self._find_or_create_state(
            start_threads(self.pikevm.program, False, self._seen)
        )
        self.word_start_state_id = self._find_or_create_state(
            start_threads(self.pikevm.program, False, self._seen),
            after_word=True,
        )

    def _build_filter_nibble_tables(mut self):
        """Build nibble lookup tables from first_byte_filter for SIMD scan."""
        var tables = build_nibble_tables(self.pikevm.first_byte_filter)
        self._filter_lo_nibble = tables[0]
        self._filter_hi_nibble = tables[1]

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
        return find_first_in_nibble_tables(
            self._filter_lo_nibble,
            self._filter_hi_nibble,
            self.pikevm.first_byte_filter,
            text_ptr,
            start,
            text_len,
        )

    @always_inline
    def match_first[
        O: ImmOrigin
    ](mut self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Match at position using cached DFA transitions."""
        return self._run_lazy(text, start)

    @always_inline
    def match_next[
        O: ImmOrigin
    ](mut self, text: StringSpan[O], start: Int = 0) -> Optional[Match[O]]:
        """Search using cached DFA with SIMD first-byte prefilter."""
        if self.mid_start_state_id == LAZY_DFA_DEAD:
            return self._run_lazy(text, 0) if start == 0 else None

        var text_len = text.byte_length()
        if self.pikevm.has_filter:
            var text_ptr = text.unsafe_ptr()
            var pos = start
            while pos < text_len:
                pos = self._find_first_candidate(text_ptr, pos, text_len)
                if pos == -1:
                    break
                var result = self._run_lazy(text, pos)
                if result:
                    return result
                pos += 1
            return None

        for try_pos in range(start, text_len + 1):
            var result = self._run_lazy(text, try_pos)
            if result:
                return result
        return None

    @always_inline
    def match_all[O: ImmOrigin](mut self, text: StringSpan[O]) -> MatchList[O]:
        """Find all matches using cached DFA."""
        var text_len = text.byte_length()
        var matches = MatchList[O](
            capacity=text_len >> 7 if text_len >= 1024 else 0
        )
        var pos = 0

        if self.mid_start_state_id == LAZY_DFA_DEAD:
            var result = self._run_lazy(text, 0)
            if case .some(m) = result:
                matches.append(m)
            return matches^

        if self.pikevm.has_filter:
            var text_ptr = text.unsafe_ptr()
            while pos < text_len:
                pos = self._find_first_candidate(text_ptr, pos, text_len)
                if pos == -1:
                    break
                var result = self._run_lazy(text, pos)
                if case .some(m) = result:
                    matches.append(m)
                    pos = max(pos + 1, m.end_idx)
                else:
                    pos += 1
            return matches^

        while pos <= text_len:
            var result = self._run_lazy(text, pos)
            if case .some(m) = result:
                matches.append(m)
                pos = max(pos + 1, m.end_idx)
            else:
                pos += 1
        return matches^

    @always_inline
    def _run_lazy[
        O: ImmOrigin
    ](mut self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Run the lazy DFA from a start position."""
        if self.pikevm.program.has_boundaries:
            return self._run_with_boundaries(text, start)
        return self._run_states[False](text, start)

    @no_inline
    def _run_with_boundaries[
        O: ImmOrigin
    ](mut self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Run a pattern with word boundaries, out of the way of the rest."""
        return self._run_states[True](text, start)

    @always_inline
    def _run_states[
        O: ImmOrigin, //, has_boundaries: Bool
    ](mut self, text: StringSpan[O], start: Int) -> Optional[Match[O]]:
        """Follow the transitions from a start position."""
        var text_ptr = text.unsafe_ptr()
        var text_len = text.byte_length()
        var state_id = (
            self.start_state_id if start == 0 else self.mid_start_state_id
        )
        comptime if has_boundaries:
            if start > 0 and is_word_byte(
                Int(text_ptr[unsafe_offset=start - 1])
            ):
                state_id = self.word_start_state_id
        var match_end = -1

        if state_id == LAZY_DFA_DEAD:
            return None

        # Get direct pointer to states data for unchecked access in hot loop
        var states_ptr = self.states.unsafe_ptr()

        var pos = start
        while pos < text_len:
            # Check if current state is a match
            if states_ptr[unsafe_offset=state_id].is_match:
                match_end = pos

            var ch = Int(text_ptr[unsafe_offset=pos])

            comptime if has_boundaries:
                var ends = states_ptr[unsafe_offset=state_id].boundary_matches
                if ends != 0 and (ends >> Int(is_word_byte(ch))) & 1:
                    match_end = pos

            # Look up cached transition
            var next_id = states_ptr[unsafe_offset=state_id].transitions[ch]

            if next_id == LAZY_DFA_UNKNOWN:
                # Cache miss: compute via PikeVM one-step simulation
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
        return None

    @no_inline
    def _compute_transition(mut self, state_id: Int, ch: Int) -> Int:
        """Compute and cache the next DFA state for (state_id, ch).

        It may drop every other state, so only the returned ID is valid.
        """
        ref program = self.pikevm.program
        ref state = self.states[state_id]
        var is_word = False
        var threads: List[Int]
        if program.has_boundaries:
            is_word = is_word_byte(ch)
            var resolved = List[Int]()
            _ = resolve_threads(
                program,
                state.threads,
                Surroundings(
                    at_start=state.at_start,
                    after_word=state.after_word,
                    before_word=Int(is_word),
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
            return self._find_or_create_state(threads^, after_word=is_word)

        var next_id = self._find_or_create_state(threads^, after_word=is_word)
        self.states[state_id].transitions[ch] = next_id
        return next_id

    def _find_or_create_state(
        mut self,
        var threads: List[Int],
        after_word: Bool = False,
        at_start: Bool = False,
    ) -> Int:
        """Find existing cached state or create a new one."""
        if len(threads) == 0:
            return LAZY_DFA_DEAD

        # What comes before only matters to threads still at this position
        var is_pending = False
        if self.pikevm.program.has_boundaries:
            for pc in threads:
                match self.pikevm.program.instructions[pc].opcode:
                    case .word_boundary | .end_anchor:
                        is_pending = True
                    case _:
                        pass
        var needs_word = is_pending and after_word
        var needs_start = is_pending and at_start

        var key = UInt64(needs_word) | UInt64(needs_start) << 1
        for pc in threads:
            key = (key ^ UInt64(pc)) * 0x9E3779B97F4A7C15
            key ^= key >> 32
        while True:
            guard case .some(i) = self._state_ids.get(key) else:
                break
            ref state = self.states[i]
            if (
                state.threads == threads
                and state.after_word == needs_word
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
                self.pikevm.program,
                threads^,
                needs_word,
                needs_start,
                self._seen,
            )
        )
        return id
