from regex.aliases import (
    CHAR_ZERO,
    CHAR_NINE,
    CHAR_A,
    CHAR_Z,
    CHAR_A_UPPER,
    CHAR_Z_UPPER,
    CHAR_NEWLINE,
    CHAR_SPACE,
    CHAR_TAB_CHAR,
    CHAR_CR,
    CHAR_FF,
    CHAR_UNDERSCORE,
    CHAR_CIRCUMFLEX,
    CHAR_DASH,
    WORD_CHARS,
    byte_in_string,
)


comptime RE = 0
comptime ELEMENT = 1
comptime WILDCARD = 2
comptime SPACE = 3
comptime DIGIT = 4
comptime WORD = 5
comptime RANGE = 6
comptime START = 7
comptime END = 8
comptime OR = 9
comptime NOT = 10
comptime GROUP = 11

# Range classification tags, precomputed at AST build time so that
# _match_range / _apply_quantifier_simd can switch on an Int instead
# of doing per-character string comparisons.
comptime RANGE_KIND_NONE = 0  # not a RANGE node
comptime RANGE_KIND_LOWERCASE = 1  # [a-z]
comptime RANGE_KIND_UPPERCASE = 2  # [A-Z]
comptime RANGE_KIND_DIGITS = 3  # [0-9]
comptime RANGE_KIND_ALNUM = 4  # [a-zA-Z0-9]
comptime RANGE_KIND_ALPHA = 5  # [a-zA-Z]
comptime RANGE_KIND_COMPLEX_ALNUM = 6  # [a-zA-Z0-9...] with extra chars
comptime RANGE_KIND_OTHER = 7  # anything else

# Threshold for complex character class patterns (e.g. [a-zA-Z0-9._%+-]).
# Shared between classify_range_kind() and nfa.mojo's _match_range fallback.
comptime COMPLEX_CHAR_CLASS_THRESHOLD = 10

comptime LEAF_ELEMS: SIMD[DType.int8, 8] = [
    Int8(ELEMENT),
    Int8(WILDCARD),
    Int8(SPACE),
    Int8(DIGIT),
    Int8(WORD),
    Int8(RANGE),
    Int8(START),
    Int8(END),
]
comptime SIMD_QUANTIFIERS: SIMD[DType.int8, 4] = [
    Int8(SPACE),
    Int8(DIGIT),
    Int8(WORD),
    Int8(RANGE),
]


struct ASTNode(Copyable, Equatable, Writable):
    """A node of the regex AST.

    A plain recursive value: a node owns its text and its children, so
    copying, moving and destroying a tree need no hand-written code and
    children are borrowed with `get_child()` under the parent's origin."""

    var type: Int
    """The type of AST node (e.g., ELEMENT, GROUP, RANGE, etc.)."""
    var value: String
    """Pattern text of a leaf node. Empty for GROUP, OR, NOT and RE."""
    var children: List[Self]
    """Child nodes, in pattern order."""
    var capturing_group: Bool
    """Whether this node represents a capturing group."""
    var min: Int
    """Minimum number of matches for quantifiers (e.g., 0 for *, 1 for +)."""
    var max: Int
    """Maximum number of matches for quantifiers (-1 for unlimited)."""
    var positive_logic: Bool
    """For character ranges: True for [abc], False for [^abc]."""
    var range_kind: Int
    """Precomputed RANGE_KIND_* tag for RANGE nodes. Eliminates per-character
    string comparisons in _match_range / _apply_quantifier_simd."""
    var group_id: Int
    """1-based capturing group ID for GROUP nodes (-1 if non-capturing)."""

    def __init__(
        out self,
        type: Int,
        var value: String = "",
        var children: List[Self] = List[Self](),
        *,
        capturing_group: Bool = False,
        min: Int = 1,
        max: Int = 1,
        positive_logic: Bool = True,
        range_kind: Int = RANGE_KIND_NONE,
        group_id: Int = -1,
    ):
        """Initialize a node. It matches exactly once by default."""
        self.type = type
        self.value = value^
        self.children = children^
        self.capturing_group = capturing_group
        self.min = min
        self.max = max
        self.positive_logic = positive_logic
        self.range_kind = range_kind
        self.group_id = group_id

    @no_inline
    def write_to(self, mut writer: Some[Writer]):
        """Write a debug representation of the node."""
        writer.write("ASTNode(type=", self.type, ", value=")
        if self.value:
            writer.write(self.value)
        else:
            writer.write("None")
        writer.write(")")

    @always_inline
    def is_leaf(self) -> Bool:
        """Check if the AST node is a leaf node."""
        if LEAF_ELEMS.eq(SIMD[DType.int8, 8](self.type)).reduce_or():
            return True
        else:
            return False

    @always_inline
    def is_simd_optimizable(self, min_matches: Int, max_matches: Int) -> Bool:
        """Check if the AST node would benefit from SIMD quantifier optimization.

        Only use SIMD for patterns that will truly benefit, avoiding overhead
        for simple cases that can be handled more efficiently by regular matching.
        """
        if not SIMD_QUANTIFIERS.eq(Int8(self.type)).reduce_or():
            return False

        if min_matches == 1 and max_matches == 1:
            return False  # No quantifier

        # Only use SIMD for complex patterns or significant repetition
        if max_matches == -1:  # Unlimited quantifiers like *, +
            # Predefined types (DIGIT, WORD, SPACE) use cached SIMD matchers
            # so the overhead is minimal even for small min_matches
            if self.type == DIGIT or self.type == WORD or self.type == SPACE:
                return min_matches >= 1
            # For RANGE and other types, require more repetition to justify SIMD
            return min_matches > 3
        elif max_matches > 8:  # Large bounded quantifiers {9,} or {5,20}
            return True
        elif self.type == RANGE and self.get_value():
            # Complex character classes benefit more from SIMD
            return (
                self.get_value().value().byte_length() > 8
            )  # Complex patterns like [a-zA-Z0-9._%+-]
        else:
            return False  # Simple quantifiers use regular matching

    def is_match(self, value: String, str_i: Int = 0, str_len: Int = 0) -> Bool:
        """Check if the node matches a given value."""
        if self.type == START:
            return str_i == 0
        elif self.type == END:
            return str_i == str_len
        elif value.byte_length() == 1:
            return self.is_match_char(Int(value.as_bytes()[0]), str_i, str_len)
        elif self.type == ELEMENT:
            return self.get_value() and (self.get_value().value() == value)
        return False

    @always_inline
    def is_match_char(
        self, ch_code: Int, str_i: Int = 0, str_len: Int = 0
    ) -> Bool:
        """Check if the node matches a character code without allocating."""
        if self.type == ELEMENT:
            var value = self.get_value()
            if value:
                ref val = value.value()
                return (
                    val.byte_length() == 1
                    and Int(val.unsafe_ptr()[unsafe_offset=0]) == ch_code
                )
            return False
        elif self.type == WILDCARD:
            return ch_code != CHAR_NEWLINE
        elif self.type == SPACE:
            return (
                ch_code == CHAR_SPACE
                or ch_code == CHAR_TAB_CHAR
                or ch_code == CHAR_NEWLINE
                or ch_code == CHAR_CR
                or ch_code == CHAR_FF
            )
        elif self.type == DIGIT:
            return CHAR_ZERO <= ch_code <= CHAR_NINE
        elif self.type == WORD:
            # O(1) range checks instead of O(n) string search
            return (
                (CHAR_A <= ch_code <= CHAR_Z)
                or (CHAR_A_UPPER <= ch_code <= CHAR_Z_UPPER)
                or (CHAR_ZERO <= ch_code <= CHAR_NINE)
                or ch_code == CHAR_UNDERSCORE
            )
        elif self.type == RANGE:
            var ch_found = False
            var value = self.get_value()
            if value:
                ref range_pattern = value.value()
                ch_found = self._is_char_in_range_by_code(
                    ch_code, range_pattern
                )
            return not (ch_found ^ self.positive_logic)
        elif self.type == START:
            return str_i == 0
        elif self.type == END:
            return str_i == str_len
        else:
            return False

    def _is_char_in_range_by_code(
        self,
        ch_code: Int,
        range_pattern: StringSpan,
    ) -> Bool:
        """Check if a character code is in a range pattern. Zero-allocation
        version of _is_char_in_range."""
        if range_pattern.startswith("["):
            var inner_pattern = range_pattern[
                byte = 1 : range_pattern.byte_length() - 1
            ]
            return self._char_code_matches_range(ch_code, inner_pattern)
        else:
            # Expanded string, check if char is in it
            return byte_in_string(ch_code, range_pattern)

    def _char_code_matches_range(
        self,
        ch_code: Int,
        range_syntax: StringSpan,
    ) -> Bool:
        """Check if a character code matches range syntax like 'a-z'."""
        var rs_ptr = range_syntax.unsafe_ptr()
        var i = 0
        if (
            range_syntax.byte_length() > 0
            and Int(rs_ptr[unsafe_offset=0]) == CHAR_CIRCUMFLEX
        ):
            i = 1

        while i < range_syntax.byte_length():
            if (
                i + 2 < range_syntax.byte_length()
                and Int(rs_ptr[unsafe_offset=i + 1]) == CHAR_DASH
            ):
                var start_code = Int(rs_ptr[unsafe_offset=i])
                var end_code = Int(rs_ptr[unsafe_offset=i + 2])
                if start_code <= ch_code <= end_code:
                    return True
                i += 3
            else:
                if Int(rs_ptr[unsafe_offset=i]) == ch_code:
                    return True
                i += 1
        return False

    def is_capturing(self) -> Bool:
        """Check if the node is capturing."""
        return self.capturing_group

    @always_inline
    def get_children_len(self) -> Int:
        """Get the number of children."""
        return len(self.children)

    @always_inline
    def has_children(self) -> Bool:
        """Check if the node has any children."""
        return len(self.children) > 0

    @always_inline
    def get_child(self, i: Int) -> ref[self.children[i]] Self:
        """Borrow the child at index `i`."""
        return self.children[i]

    @always_inline
    def get_value(
        self,
    ) -> Optional[StringSpan[origin_of(self.value.as_bytes()[0])]]:
        """Get the pattern text of a leaf, or `None` if it has none."""
        if self.value.byte_length() == 0:
            return None
        return StringSpan(self.value)


def Element(var value: String) -> ASTNode:
    """Create a literal node."""
    return ASTNode(ELEMENT, value^)


def WildcardElement() -> ASTNode:
    """Create a `.` node."""
    return ASTNode(WILDCARD, ".")


def SpaceElement() -> ASTNode:
    """Create a `\\s` node."""
    return ASTNode(SPACE, "\\s")


def DigitElement() -> ASTNode:
    """Create a `\\d` node."""
    return ASTNode(DIGIT, "\\d")


def WordElement() -> ASTNode:
    """Create a `\\w` node."""
    return ASTNode(WORD, "\\w")


@always_inline
def _has_range_seq(pattern: StringSpan, lo: Int, hi: Int) -> Bool:
    """Scalar scan for a `lo-hi` byte triple (e.g. 'a','-','z') inside `pattern`.

    Deliberately avoids `StringSpan.__contains__` / slicing: those lower
    to a SIMD substring search that over-reads a 16-byte chunk past the
    end of a short class, which the 1.0.0 comptime interpreter rejects
    as an out-of-bounds access. A plain byte loop through `unsafe_ptr`
    stays interpretable at comptime and keeps `classify_range_kind`
    usable from the comptime-regex path for explicit classes.
    """
    var ptr = pattern.unsafe_ptr()
    var n = pattern.byte_length()
    var dash = ord("-")
    for i in range(n - 2):
        if (
            Int(ptr[unsafe_offset=i]) == lo
            and Int(ptr[unsafe_offset=i + 1]) == dash
            and Int(ptr[unsafe_offset=i + 2]) == hi
        ):
            return True
    return False


@always_inline
def classify_range_kind(pattern: StringSpan) -> Int:
    """Classify a RANGE pattern into a RANGE_KIND_* tag at build time.

    This runs once when the AST is constructed so that per-character matching
    can switch on an Int instead of doing string comparisons.
    """
    if pattern == "[a-z]":
        return RANGE_KIND_LOWERCASE
    if pattern == "[A-Z]":
        return RANGE_KIND_UPPERCASE
    if pattern == "[0-9]":
        return RANGE_KIND_DIGITS
    if pattern == "[a-zA-Z0-9]" or pattern == "[0-9a-zA-Z]":
        return RANGE_KIND_ALNUM
    if pattern == "[a-zA-Z]":
        return RANGE_KIND_ALPHA
    # Check for complex alphanumeric patterns like [a-zA-Z0-9._%+-].
    # The length gate (inner length = pattern length minus the two
    # brackets) short-circuits short explicit classes before the byte
    # scans. Both the gate and the scans stay scalar so this remains
    # comptime-evaluable (see `_has_range_seq`).
    if pattern.startswith("[") and pattern.endswith("]"):
        if (
            pattern.byte_length() - 2 > COMPLEX_CHAR_CLASS_THRESHOLD
            and _has_range_seq(pattern, ord("a"), ord("z"))
            and _has_range_seq(pattern, ord("A"), ord("Z"))
            and _has_range_seq(pattern, ord("0"), ord("9"))
        ):
            return RANGE_KIND_COMPLEX_ALNUM
    return RANGE_KIND_OTHER


def RangeElement(var value: String, is_positive_logic: Bool = True) -> ASTNode:
    """Create a character class node, classifying its range up front."""
    var kind = classify_range_kind(value)
    return ASTNode(
        RANGE,
        value^,
        positive_logic=is_positive_logic,
        range_kind=kind,
    )


def StartElement() -> ASTNode:
    """Create a `^` anchor node."""
    return ASTNode(START, "^")


def EndElement() -> ASTNode:
    """Create a `$` anchor node."""
    return ASTNode(END, "$")


def OrNode(var left: ASTNode, var right: ASTNode) -> ASTNode:
    """Create an alternation between two branches."""
    return ASTNode(OR, children=[left^, right^])


def NotNode(var child: ASTNode) -> ASTNode:
    """Create a negation of `child`."""
    return ASTNode(NOT, children=[child^], min=0, max=0)


def GroupNode(
    var children: List[ASTNode],
    capturing_group: Bool = False,
    group_id: Int = -1,
) -> ASTNode:
    """Create a group matching `children` in sequence."""
    return ASTNode(
        GROUP,
        children=children^,
        capturing_group=capturing_group,
        group_id=group_id,
    )
