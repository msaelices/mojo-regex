"""
Patterns compiled to a program, and how to step through it.

A program is an NFA: every thread is a position in it, and following all of
them at once reads each byte of the text a single time, without backtracking.
Threads are kept in priority order, to match what Python does.

Both DFAs (`dfa.mojo` and `lazy_dfa.mojo`) get their states from here, and
`GroupFinder` finds the capture groups of a match.
"""

from regex.aliases import (
    byte_kind,
    char,
    INSIDE_CHARACTER,
    is_inside_character,
    is_word_byte,
    MAX_INSTRUCTIONS,
    NEWLINE_BYTE,
    NON_ASCII_WORD,
    OTHER_BYTE,
    WORD_BYTE,
)
from regex.ast import (
    ASTNode,
    CharacterRange,
    NodeKind,
    add_class_members,
    ByteSet,
    group_names,
    has_non_ascii,
    non_ascii_ranges,
    non_ascii_start,
    OtherMembers,
)
from regex.words import character_start, is_word_character


# ===-----------------------------------------------------------------------===#
# Bytecode Instructions
# ===-----------------------------------------------------------------------===#


enum Opcode(Writable):
    """Operation of an instruction."""

    case byte
    """Match a specific byte."""
    case range
    """Match byte in range [lo, hi]."""
    case char_class
    """Match byte using a 256-bit lookup table (index into class_tables)."""
    case any_char
    """Match any byte except newline."""
    case first_byte
    """Match the first byte of a character by its symbol, with the table that
    starts at arg0.
    After an ASCII one, go to arg1."""
    case character
    """Match a whole character by the symbol of its first byte, with the table
    that starts at arg0. Only in capture programs, to make them shorter."""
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
    case line_start
    """Match at the start of the text or after a newline."""
    case line_end
    """Match at the end of the text or before a newline."""
    case word_boundary
    """`\\b`, or `\\B` if arg0 is 0."""
    case save
    """Record the position in capture slot arg0. Only in capture programs."""


comptime NUM_SYMBOLS = 512
"""A program with `has_words` reads symbols instead of bytes. An ASCII byte is
the same symbol. A byte of any other character has `WORD_SYMBOL` added if `\\w`
matches the character, or else `OTHER_SYMBOL`."""
comptime SymbolSet = Array[Bool, NUM_SYMBOLS]
"""A flag for each symbol."""

comptime OTHER_SYMBOL = 128
comptime WORD_SYMBOL = 256


@always_inline
def symbol_byte(symbol: Int) -> Int:
    """Return the byte of a symbol."""
    return symbol if symbol < 256 else 128 + (symbol & 127)


@always_inline
def kind_after(symbol: Int) -> Int:
    """Return the kind of a symbol for what comes after it."""
    if symbol < 128:
        return byte_kind(symbol)
    return NON_ASCII_WORD if symbol >= 128 + WORD_SYMBOL else OTHER_BYTE


@always_inline
def kind_before(symbol: Int) -> Int:
    """Return the kind of a symbol for what comes before it."""
    if symbol >= 128 and is_inside_character(symbol_byte(symbol)):
        return INSIDE_CHARACTER
    return kind_after(symbol)


struct Instruction(Copyable, Movable, TrivialRegisterPassable):
    """A single instruction."""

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
    """The instructions, with capacity for most patterns."""
    var class_tables: List[SIMD[DType.uint8, 256]]
    """Lookup tables for Opcode.char_class instructions."""
    var symbol_tables: List[Bool]
    """Tables of the symbols for Opcode.first_byte instructions, joined."""
    var has_words: Bool
    """Whether some `\\w` or `\\b` knows about non-ASCII letters. Then the
    program reads symbols instead of bytes."""
    var captures: Bool
    """Whether groups emit Opcode.save. The DFAs need programs without them."""
    var num_slots: Int
    """Number of capture slots: a start and an end per group. The first two are
    for the whole match."""
    var has_boundaries: Bool
    """Whether any instruction depends on the bytes on both sides of a position:
    word_boundary, line_start or line_end."""
    var has_splits: Bool
    """Whether there is any Opcode.split."""
    var has_byte_loops: Bool
    """Whether loops like `.*` can read non-ASCII characters byte by byte."""
    var is_too_big: Bool
    """Whether it needs more than `MAX_INSTRUCTIONS`, so it is not complete."""

    def __init__(out self, captures: Bool = False):
        self.symbol_tables = List[Bool]()
        self.has_words = False
        self.captures = captures
        self.num_slots = 0
        self.has_boundaries = False
        self.has_splits = False
        self.has_byte_loops = True
        self.is_too_big = False
        self.instructions = List[Instruction](capacity=16)
        self.class_tables = List[SIMD[DType.uint8, 256]](capacity=2)

    def __len__(self) -> Int:
        return len(self.instructions)

    def emit(mut self, opcode: Opcode, arg0: Int = 0, arg1: Int = 0) -> Int:
        """Emit an instruction and return its index."""
        var idx = len(self.instructions)
        self.instructions.append(Instruction(opcode, arg0, arg1))
        if opcode == .split:
            self.has_splits = True
        return idx

    def repeat(mut self, first: Int, length: Int):
        """Emit again the instructions of a node, which only jump inside it."""
        var shift = len(self) - first
        for pc in range(first, first + length):
            var inst = self.instructions[pc]
            if inst.opcode == .split or inst.opcode == .first_byte:
                inst.arg1 += shift
            if inst.opcode == .split or inst.opcode == .jump:
                inst.arg0 += shift
            self.instructions.append(inst)

    def add_class_table(mut self, table: SIMD[DType.uint8, 256]) -> Int:
        """Add a character class lookup table, deduplicating identical tables.
        """
        for i in range(len(self.class_tables)):
            if self.class_tables[i].eq(table).reduce_and():
                return i
        var idx = len(self.class_tables)
        self.class_tables.append(table)
        return idx

    def add_symbol_table(mut self, table: SymbolSet) -> Int:
        """Add a table of symbols if it is new, and return where it starts."""
        self.has_words = True
        var start = 0
        while start < len(self.symbol_tables) and self.symbol_tables[
            start : start + NUM_SYMBOLS
        ] != Span(table):
            start += NUM_SYMBOLS
        if start == len(self.symbol_tables):
            self.symbol_tables.extend(Span(table))
        return start

    def patch(mut self, idx: Int, arg0: Int = -1, arg1: Int = -1):
        """Patch an instruction's arguments (for forward references)."""
        if arg0 >= 0:
            self.instructions[idx].arg0 = arg0
        if arg1 >= 0:
            self.instructions[idx].arg1 = arg1


# ===-----------------------------------------------------------------------===#
# AST to Bytecode Compiler
# ===-----------------------------------------------------------------------===#


def compile_ast(ast: ASTNode, captures: Bool = False) raises -> Program:
    """Compile an AST into a program.

    Args:
        ast: Root AST node (RE type).
        captures: Whether to record the capture groups, for `match_groups`.

    Returns:
        Compiled Program ready for execution.

    Raises:
        If the program would be too big.
    """
    var program = Program(captures)
    if captures:
        program.num_slots = 2 * len(group_names(ast))

    # `\\B` matches between the bytes of a character
    program.has_byte_loops = not _has_not_boundary(ast)

    if ast.type == .root and ast.get_children_len() > 0:
        _compile_node(ast.get_child(0), program)

    _ = program.emit(Opcode.accept)
    if program.is_too_big or len(program) > MAX_INSTRUCTIONS:
        raise Error("Pattern too big")
    return program^


def _has_not_boundary(node: ASTNode) -> Bool:
    """Check if there is a `\\B` in the pattern."""
    if node.type == .word_boundary and not node.positive_logic:
        return True
    for ref child in node.children:
        if _has_not_boundary(child):
            return True
    return False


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
            _compile_class(node, program)
        case .word:
            _compile_class(node, program)
        case .space:
            _compile_class(node, program)
        case .range:
            _compile_class(node, program)
        case .wildcard:
            _compile_class(node, program)
        case .start:
            _ = program.emit(Opcode.start_anchor)
        case .end:
            _ = program.emit(Opcode.end_anchor)
        case .line_start:
            _ = program.emit(Opcode.line_start)
            program.has_boundaries = True
        case .line_end:
            _ = program.emit(Opcode.line_end)
            program.has_boundaries = True
        case .word_boundary:
            var has_words = node.others == .words
            _ = program.emit(
                Opcode.word_boundary, Int(node.positive_logic), Int(has_words)
            )
            program.has_words = program.has_words or has_words
            program.has_boundaries = True
        case .root:
            pass


def _compile_group(node: ASTNode, mut program: Program):
    """Compile a GROUP node (sequence of children)."""
    var saves = program.captures and node.group_id > 0
    if saves:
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


def _compile_copies(node: ASTNode, count: Int, mut program: Program):
    """Compile a node `count` times in a row."""
    if count == 0:
        return
    var first = len(program)
    _compile_node(node, program)
    var length = len(program) - first
    if length == 0:
        return
    if count - 1 > (MAX_INSTRUCTIONS - len(program)) // length:
        program.is_too_big = True
        return
    for _ in range(count - 1):
        program.repeat(first, length)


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
        _compile_copies(node, min_rep, program)
        return

    # {n,m} = bounded repetition
    if max_rep > 0:
        # Emit min required copies
        _compile_copies(node, min_rep, program)
        # Emit (max - min) optional copies
        var splits = List[Int]()
        var first = len(program) + 1
        var length = 0
        for _ in range(max_rep - min_rep):
            if len(program) + length >= MAX_INSTRUCTIONS:
                program.is_too_big = True
                break
            var split_pc = program.emit(Opcode.split, 0, 0)
            splits.append(split_pc)
            if length == 0:
                _compile_node(node, program)
                length = len(program) - first
            else:
                program.repeat(first, length)
        # Patch all splits to jump past the optional parts
        var after = len(program)
        for split in splits:
            _patch_repeat(program, split, after, node.lazy)
        return

    # {n,} = unbounded repetition (min then loop)
    if max_rep == -1:
        # Emit min required copies
        _compile_copies(node, min_rep, program)
        # Loop: SPLIT(body, after); body; JUMP(split)
        var split_pc = program.emit(Opcode.split, 0, 0)
        if (
            program.has_byte_loops
            and not node.lazy
            and node.type in (NodeKind.wildcard, NodeKind.range)
            and not has_non_ascii(node)
        ):
            # A greedy loop takes all the bytes of a character: if it left
            # some, nothing after it could match them. This is much smaller
            # than reading whole characters.
            _emit_class(program, _class_table(node))
        else:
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


def _class_table(node: ASTNode) -> SIMD[DType.uint8, 256]:
    """Return which bytes a WILDCARD, DIGIT, WORD, SPACE or RANGE matches.

    Non-ASCII bytes are either all in the table or none, and mean nothing for
    a class with `non_ascii_ranges`.
    """
    if node.type == .wildcard:
        var any_but_newline = SIMD[DType.uint8, 256](1)
        any_but_newline[char["\n"]] = 0
        return any_but_newline

    var members = ByteSet(fill=False)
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
                var end = min(non_ascii_start(text), text.byte_length() - 1)
                add_class_members(text[byte=first:end], members)

    var table = SIMD[DType.uint8, 256](0)
    for c in range(256):
        if members[c]:
            table[c] = 1

    # Handle negated classes
    if not node.positive_logic:
        for c in range(256):
            table[c] = 1 - table[c]

    return table


def _emit_class(mut program: Program, table: SIMD[DType.uint8, 256]):
    """Match a byte of the table."""
    if table[char["\n"]] == 0 and table.cast[DType.int32]().reduce_add() == 255:
        _ = program.emit(Opcode.any_char)
    else:
        _ = program.emit(Opcode.char_class, program.add_class_table(table))


def _compile_class(node: ASTNode, mut program: Program):
    """Compile a class to match a whole character."""
    var table = _class_table(node)
    if node.others != .nothing:
        _compile_word_class(node, table, program)
        return
    if has_non_ascii(node):
        for c in range(128, 256):
            table[c] = 0
        _compile_ranges(non_ascii_ranges(node), table, program)
        return
    if table[128] == 0:
        _emit_class(program, table)
        return

    # A negated class or `.`: an ASCII byte, or the UTF-8 encoding of any other
    # character. The first byte gives the length, and the longer encodings
    # share their last bytes.
    for c in range(128, 256):
        table[c] = 0
    var start = len(program)
    var last_one = start + 12
    var last_two = start + 11
    _ = program.emit(Opcode.split, start + 1, start + 3)
    _ = program.emit(Opcode.char_class, program.add_class_table(table))
    _ = program.emit(Opcode.jump, start + 13)
    _ = program.emit(Opcode.split, start + 4, start + 6)
    _ = program.emit(Opcode.range, 0xC0, 0xDF)
    _ = program.emit(Opcode.jump, last_one)
    _ = program.emit(Opcode.split, start + 7, start + 9)
    _ = program.emit(Opcode.range, 0xE0, 0xEF)
    _ = program.emit(Opcode.jump, last_two)
    _ = program.emit(Opcode.range, 0xF0, 0xF7)
    for _ in range(3):
        _ = program.emit(Opcode.range, 0x80, 0xBF)


def _compile_word_class(
    node: ASTNode, table: SIMD[DType.uint8, 256], mut program: Program
):
    """Compile a class with `\\w` or `\\W`."""
    var ranges = non_ascii_ranges(node)
    var has_words = (node.others == .words) == node.positive_logic
    if not node.positive_logic and len(ranges) > 0:
        # Not in the ranges, and also a word or not
        var ascii = table
        for c in range(128, 256):
            ascii[c] = 0
        _compile_ranges(ranges^, ascii, program, 1 if has_words else 0)
        return

    var split = -1
    if len(ranges) > 0:
        split = program.emit(Opcode.split, len(program) + 1)
    var symbols = SymbolSet(fill=False)
    for c in range(128):
        symbols[c] = table[c] != 0
    # No word starts with the bytes that are not valid in UTF-8. The other
    # classes have them, as in `_compile_class`.
    for c in range(0xC2 if has_words else 0xC0, 0xF5 if has_words else 0xF8):
        symbols[c + (WORD_SYMBOL if has_words else OTHER_SYMBOL)] = True
    # The first byte, and the others until there are no more. An end before
    # that never wins, as reading more has priority.
    var table_start = program.add_symbol_table(symbols)
    if program.captures:
        _ = program.emit(Opcode.character, table_start)
    else:
        var first = len(program)
        _ = program.emit(Opcode.first_byte, table_start, first + 3)
        _ = program.emit(Opcode.range, 0x80, 0xBF)
        _ = program.emit(Opcode.split, first + 1, first + 3)
    if split >= 0:
        var jump = program.emit(Opcode.jump)
        program.patch(split, arg1=len(program))
        _compile_ranges(ranges^, SIMD[DType.uint8, 256](0), program)
        program.patch(jump, arg0=len(program))


def _compile_ranges(
    var pending: List[CharacterRange],
    ascii: SIMD[DType.uint8, 256],
    mut program: Program,
    only_words: Int = -1,
):
    """Compile a class such as `[a-zñ]` as an alternation of byte sequences.

    Args:
        pending: The non-ASCII ranges.
        ascii: Table of the ASCII bytes.
        program: The program to add it to.
        only_words: 1 to match only the characters of the ranges that are in
            `\\w`, 0 for only the others, or -1 for all.
    """
    # Split the ranges until each is a sequence of independent byte ranges, as
    # `[E1-EC][80-BF][80-BF]`
    var sequences = List[CharacterRange]()
    while len(pending) > 0:
        var lo, hi = pending.pop()
        var cut = _utf8_cut(lo, hi)
        if cut < hi:
            pending.append((cut + 1, hi))
            pending.append((lo, cut))
        elif not 0xD800 <= lo <= 0xDFFF:  # The surrogates have no UTF-8
            sequences.append((lo, hi))

    if len(sequences) == 0:
        _emit_class(program, ascii)
        return

    var jumps = List[Int]()
    if ascii.reduce_max() == 1:
        var split = program.emit(Opcode.split, len(program) + 1)
        _emit_class(program, ascii)
        jumps.append(program.emit(Opcode.jump))
        program.patch(split, arg1=len(program))
    for i in range(len(sequences)):
        var is_last = i == len(sequences) - 1
        var split = -1
        if not is_last:
            split = program.emit(Opcode.split, len(program) + 1)
        var first = String(chr(sequences[i][0]))
        var last = String(chr(sequences[i][1]))
        for byte in range(first.byte_length()):
            var lo = Int(first.as_bytes()[byte])
            var hi = Int(last.as_bytes()[byte])
            if byte == 0 and only_words != -1:
                var symbols = SymbolSet(fill=False)
                for c in range(lo, hi + 1):
                    symbols[
                        c + (WORD_SYMBOL if only_words == 1 else OTHER_SYMBOL)
                    ] = True
                # It is never ASCII, so arg1 does not matter
                _ = program.emit(
                    Opcode.first_byte, program.add_symbol_table(symbols)
                )
            else:
                _ = program.emit(Opcode.range, lo, hi)
        if not is_last:
            jumps.append(program.emit(Opcode.jump))
            program.patch(split, arg1=len(program))
    for jump in jumps:
        program.patch(jump, arg0=len(program))


def _utf8_cut(lo: Int, hi: Int) -> Int:
    """Return where to end the first piece of a range of codepoints, or `hi` if
    all of it is a sequence of independent byte ranges in UTF-8."""
    # Where the length changes, and around the surrogates, which have no UTF-8
    for limit in [0x7FF, 0xD7FF, 0xDFFF, 0xFFFF]:
        if lo <= limit < hi:
            return limit
    # The last bytes have 6 bits each
    for bits in [6, 12, 18]:
        var low = (1 << bits) - 1
        if lo | low >= hi | low:
            break
        if lo & low != 0:
            return lo | low
        if hi & low != low:
            return (hi & ~low) - 1
    return hi


# ===-----------------------------------------------------------------------===#
# Subset construction, shared by the lazy and the eager DFA
# ===-----------------------------------------------------------------------===#


struct Surroundings(TrivialRegisterPassable):
    """What is known about the text around a position, for `^`, `$`, `\\b`."""

    var at_start: Bool
    """Whether `^` matches here."""
    var at_end: Bool
    """Whether `$` matches here."""
    var after: Int
    """The `byte_kind` of the previous byte."""
    var before: Int
    """The `byte_kind` of the next byte, or -1 if it is not known yet."""

    def __init__(
        out self,
        *,
        at_start: Bool = False,
        at_end: Bool = False,
        after: Int = OTHER_BYTE,
        before: Int = -1,
    ):
        self.at_start = at_start
        self.at_end = at_end
        self.after = after
        self.before = before


comptime THREADS_CAPACITY = 4
"""Enough for the threads of most states."""


struct SeenSet(Copyable, Movable):
    """Instructions seen in a step. Emptying it does not take time, which
    matters when a step only looks at a few of a big program."""

    var pending: List[Int]
    """The branches that `close_thread` still has to follow. Here to reuse its
    memory."""

    var _rounds: List[Int]
    """The last round that each instruction was added in."""
    var _round: Int
    """The current round."""

    def __init__(out self, program: Program):
        self.pending = List[Int]()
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


def _boundary_matches(inst: Instruction, around: Surroundings) -> Bool:
    """Check an instruction that depends on the bytes on both sides."""
    match inst.opcode:
        case .line_start:
            return around.at_start or around.after == NEWLINE_BYTE
        case .line_end:
            return around.at_end or around.before == NEWLINE_BYTE
        case _:
            if around.before == INSIDE_CHARACTER:
                return False
            var after_word = around.after == WORD_BYTE
            var before_word = around.before == WORD_BYTE
            if inst.arg1 != 0:
                after_word = after_word or around.after == NON_ASCII_WORD
                before_word = before_word or around.before == NON_ASCII_WORD
            return (after_word != before_word) == Bool(inst.arg0)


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

    A `$`, `\\b` or multiline `^` that depends on what comes next is kept as a
    thread, for `resolve_threads` to try when that is known.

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
    seen.pending.clear()
    var at = pc
    while True:
        var next = -1
        if at < len(program) and seen.add(at):
            var inst = program.instructions[at]
            match inst.opcode:
                case .split:
                    next = inst.arg0
                    seen.pending.append(inst.arg1)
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
                case .word_boundary | .line_start | .line_end:
                    if around.before == -1:
                        threads.append(at)
                    elif _boundary_matches(inst, around):
                        next = at + 1
                case .save:
                    next = at + 1
                case .accept:
                    threads.append(at)
                    return True
                case (
                    .byte
                    | .range
                    | .char_class
                    | .any_char
                    | .first_byte
                    | .character
                ):
                    threads.append(at)
        if next == -1:
            if len(seen.pending) == 0:
                return False
            next = seen.pending.pop()
        at = next


def start_threads(
    program: Program, at_start: Bool, mut seen: SeenSet
) -> List[Int]:
    """Return the threads before reading any input."""
    seen.clear()
    var threads = List[Int](capacity=THREADS_CAPACITY)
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


@always_inline
def follow(program: Program, pc: Int, symbol: Int) -> Int:
    """Return where a thread goes after a byte, or a symbol with `has_words`,
    or -1 if it does not match."""
    ref inst = program.instructions[pc]
    if inst.opcode == .first_byte:
        if not program.symbol_tables[inst.arg0 + symbol]:
            return -1
        return inst.arg1 if symbol < 128 else pc + 1
    return pc + 1 if consumes(program, pc, symbol_byte(symbol)) else -1


def step_threads(
    program: Program, threads: List[Int], symbol: Int, mut seen: SeenSet
) -> List[Int]:
    """Return the threads after reading a byte, or a symbol with `has_words`.

    With word boundaries, `threads` must come from `resolve_threads`.
    """
    seen.clear()
    var result = List[Int](capacity=THREADS_CAPACITY)
    for pc in threads:
        var next = follow(program, pc, symbol)
        if next == -1:
            continue
        if close_thread(program, next, Surroundings(), seen, result):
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
    var resolved = List[Int](capacity=THREADS_CAPACITY)
    return resolve_threads(
        program, threads, Surroundings(at_end=True), seen, resolved
    )


# ===-----------------------------------------------------------------------===#
# Capture groups
# ===-----------------------------------------------------------------------===#


def _is_word_boundary(text: StringSpan, pos: Int, inst: Instruction) -> Bool:
    """Check if `\\b` or `\\B` matches at a position of the text."""
    var bytes = text.unsafe_ptr()
    var after = Int(bytes[unsafe_offset=pos - 1]) if pos > 0 else 0
    var before = (
        Int(bytes[unsafe_offset=pos]) if pos < text.byte_length() else 0
    )
    if is_inside_character(before):
        return False
    var after_word = is_word_byte(after)
    var before_word = is_word_byte(before)
    if inst.arg1 != 0:
        if after >= 128:
            after_word = is_word_character(text, character_start(text, pos - 1))
        if before >= 128:
            before_word = is_word_character(text, pos)
    return (after_word != before_word) == Bool(inst.arg0)


struct GroupFinder(Copyable, Movable):
    """Finds the capture groups of matches. Use the same one for several, to
    reuse its memory."""

    var _visited: List[Bool]
    """Whether each split was seen at each position."""
    var _stack: List[Tuple[Int, Int]]
    """Pending (pc, position) pairs. A negative pc restores a slot instead."""

    def __init__(out self):
        self._visited = []
        self._stack = []

    def match_groups(
        mut self,
        program: Program,
        text: StringSpan,
        start: Int,
        end: Int,
        mut slots: List[Int],
    ):
        """Find the capture groups of a match already located by a DFA.

        Backtracks in priority order, so it takes the same path as the DFA, and
        never visits an instruction twice at the same position, so the time is
        bounded by the program size times the match length.

        Args:
            program: The pattern compiled with `captures=True`.
            text: The text that was searched.
            start: Start of the match.
            end: End of the match.
            slots: Gets the start and the end of every group, from group 0, or -1
                if it took no part in the match.
        """
        slots.clear()
        slots.resize(program.num_slots, -1)
        var text_ptr = text.unsafe_ptr()
        var text_len = text.byte_length()
        var code = program.instructions.unsafe_ptr()
        var width = end - start + 1
        # Only a split can lead to the same place twice, so only those are marked
        self._visited.clear()
        if program.has_splits:
            self._visited.resize(len(program) * width, False)
        self._stack.clear()
        self._stack.reserve(width + program.num_slots)
        var pc = 0
        var pos = start
        while True:
            ref inst = code[unsafe_offset=pc]
            var alive = True
            match inst.opcode:
                case .split:
                    var key = pc * width + pos - start
                    alive = not self._visited.unsafe_get(key)
                    if alive:
                        self._visited.unsafe_get(key) = True
                        self._stack.append((inst.arg1, pos))
                        pc = inst.arg0
                case .jump:
                    pc = inst.arg0
                case .save:
                    self._stack.append((-inst.arg0, slots[inst.arg0]))
                    slots[inst.arg0] = pos
                    pc += 1
                case .start_anchor:
                    alive = pos == 0
                    pc += 1
                case .end_anchor:
                    alive = pos == text_len
                    pc += 1
                case .line_start:
                    alive = pos == 0 or (
                        Int(text_ptr[unsafe_offset=pos - 1]) == char["\n"]
                    )
                    pc += 1
                case .line_end:
                    alive = pos == text_len or (
                        Int(text_ptr[unsafe_offset=pos]) == char["\n"]
                    )
                    pc += 1
                case .word_boundary:
                    alive = _is_word_boundary(text, pos, inst)
                    pc += 1
                case .accept:
                    if pos == end:
                        break
                    alive = False
                case .first_byte | .character:
                    alive = pos < end
                    if alive:
                        var symbol = Int(text_ptr[unsafe_offset=pos])
                        pos += 1
                        pc += 1
                        if symbol >= 128:
                            var is_word = is_word_character(text, pos - 1)
                            if inst.opcode == .character:
                                while pos < end and is_inside_character(
                                    Int(text_ptr[unsafe_offset=pos])
                                ):
                                    pos += 1
                            symbol += WORD_SYMBOL if is_word else OTHER_SYMBOL
                        alive = program.symbol_tables.unsafe_get(
                            inst.arg0 + symbol
                        )
                case .byte | .range | .char_class | .any_char:
                    alive = pos < end and consumes(
                        program, pc, Int(text_ptr[unsafe_offset=pos])
                    )
                    pc += 1
                    pos += 1

            # Go back to the last pending path, undoing the captures since then
            while not alive and len(self._stack) > 0:
                var item = self._stack.pop()
                if item[0] < 0:
                    slots[-item[0]] = item[1]
                else:
                    pc = item[0]
                    pos = item[1]
                    alive = True
            if not alive:
                break

        slots[0] = start
        slots[1] = end
