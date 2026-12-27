from regex.aliases import char, WORD_CHARS, byte_in_string


enum NodeKind(Writable):
    """The kind of an AST node."""

    case root
    """The whole pattern, wrapping a single GROUP or OR child."""
    case element
    """A one-byte literal."""
    case wildcard
    """`.`"""
    case space
    """`\\s`"""
    case digit
    """`\\d`"""
    case word
    """`\\w`"""
    case range
    """A bracketed character class."""
    case start
    """The `^` anchor."""
    case end
    """The `$` anchor."""
    case word_boundary
    """`\\b`, or `\\B` with negative logic."""
    case alternation
    """`a|b`, always with two children."""
    case negation
    """Negation of its only child."""
    case group
    """A sequence, capturing or not."""


enum RangeKind(Writable):
    """Classification of a character class, precomputed when the AST is built so
    that matching never compares pattern text per character."""

    case none
    """Not a character class."""
    case lowercase
    """`[a-z]`."""
    case uppercase
    """`[A-Z]`."""
    case digits
    """`[0-9]`."""
    case alnum
    """`[a-zA-Z0-9]`."""
    case alpha
    """`[a-zA-Z]`."""
    case complex_alnum
    """[a-zA-Z0-9...] with extra characters."""
    case other
    """Anything else."""


# Threshold for complex character class patterns (e.g. [a-zA-Z0-9._%+-]).
# Shared between classify_range_kind() and nfa.mojo's _match_range fallback.
comptime COMPLEX_CHAR_CLASS_THRESHOLD = 10


struct ASTNode(Copyable, Equatable, Writable):
    """A node of the regex AST.

    A plain recursive value: a node owns its text and its children, so
    copying, moving and destroying a tree need no hand-written code and
    children are borrowed with `get_child()` under the parent's origin."""

    var type: NodeKind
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
    var lazy: Bool
    """Whether the quantifier is non-greedy, as in `a+?`."""
    var positive_logic: Bool
    """For character ranges: True for [abc], False for [^abc]. For word
    boundaries: True for `\\b`, False for `\\B`."""
    var range_kind: RangeKind
    """Precomputed RangeKind for RANGE nodes. Eliminates per-character
    string comparisons in _match_range / _apply_quantifier_simd."""
    var group_id: Int
    """1-based capturing group ID for GROUP nodes (-1 if non-capturing)."""

    def __init__(
        out self,
        type: NodeKind,
        var value: String = "",
        var children: List[Self] = List[Self](),
        *,
        capturing_group: Bool = False,
        min: Int = 1,
        max: Int = 1,
        lazy: Bool = False,
        positive_logic: Bool = True,
        range_kind: RangeKind = RangeKind.none,
        group_id: Int = -1,
    ):
        """Initialize a node. It matches exactly once by default."""
        self.type = type
        self.value = value^
        self.children = children^
        self.capturing_group = capturing_group
        self.min = min
        self.max = max
        self.lazy = lazy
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
        match self.type:
            case .root | .alternation | .negation | .group:
                return False
            case _:
                return True

    @always_inline
    def is_simd_optimizable(self, min_matches: Int, max_matches: Int) -> Bool:
        """Check if the AST node would benefit from SIMD quantifier optimization.

        Only use SIMD for patterns that will truly benefit, avoiding overhead
        for simple cases that can be handled more efficiently by regular matching.
        """
        if self.type not in (
            NodeKind.space,
            NodeKind.digit,
            NodeKind.word,
            NodeKind.range,
        ):
            return False

        if min_matches == 1 and max_matches == 1:
            return False  # No quantifier

        # Only use SIMD for complex patterns or significant repetition
        if max_matches == -1:  # Unlimited quantifiers like *, +
            # Predefined types (DIGIT, WORD, SPACE) use cached SIMD matchers
            # so the overhead is minimal even for small min_matches
            if self.type == .digit or self.type == .word or self.type == .space:
                return min_matches >= 1
            # For RANGE and other types, require more repetition to justify SIMD
            return min_matches > 3
        elif max_matches > 8:  # Large bounded quantifiers {9,} or {5,20}
            return True
        elif self.type == .range and self.get_value():
            # Complex character classes benefit more from SIMD
            return (
                self.get_value().value().byte_length() > 8
            )  # Complex patterns like [a-zA-Z0-9._%+-]
        else:
            return False  # Simple quantifiers use regular matching

    def is_match(self, value: String, str_i: Int = 0, str_len: Int = 0) -> Bool:
        """Check if the node matches a given value."""
        if self.type == .start:
            return str_i == 0
        elif self.type == .end:
            return str_i == str_len
        elif value.byte_length() == 1:
            return self.is_match_char(Int(value.as_bytes()[0]), str_i, str_len)
        elif self.type == .element:
            return self.get_value() and (self.get_value().value() == value)
        return False

    @always_inline
    def is_match_char(
        self, ch_code: Int, str_i: Int = 0, str_len: Int = 0
    ) -> Bool:
        """Check if the node matches a character code without allocating."""
        match self.type:
            case .element:
                var value = self.get_value()
                if case .some(val) = value:
                    return (
                        val.byte_length() == 1
                        and Int(val.unsafe_ptr()[unsafe_offset=0]) == ch_code
                    )
                return False
            case .wildcard:
                return ch_code != char["\n"]
            case .space:
                return (
                    ch_code == char[" "]
                    or ch_code == char["\t"]
                    or ch_code == char["\n"]
                    or ch_code == char["\r"]
                    or ch_code == char["\f"]
                    or ch_code == char["\v"]
                )
            case .digit:
                return char["0"] <= ch_code <= char["9"]
            case .word:
                # O(1) range checks instead of O(n) string search
                return (
                    (char["a"] <= ch_code <= char["z"])
                    or (char["A"] <= ch_code <= char["Z"])
                    or (char["0"] <= ch_code <= char["9"])
                    or ch_code == char["_"]
                )
            case .range:
                var ch_found = False
                var value = self.get_value()
                if case .some(range_pattern) = value:
                    ch_found = self._is_char_in_range_by_code(
                        ch_code, range_pattern
                    )
                return not (ch_found ^ self.positive_logic)
            case .start:
                return str_i == 0
            case .end:
                return str_i == str_len
            case _:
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
            and Int(rs_ptr[unsafe_offset=0]) == char["^"]
        ):
            i = 1

        while i < range_syntax.byte_length():
            if (
                i + 2 < range_syntax.byte_length()
                and Int(rs_ptr[unsafe_offset=i + 1]) == char["-"]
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

    def needs_lazy_dfa(self) -> Bool:
        """Check if the backtracking engine cannot run the tree."""
        if self.lazy or self.type == .word_boundary:
            return True
        for ref child in self.children:
            if child.needs_lazy_dfa():
                return True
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


def add_class_members(syntax: StringSpan, mut members: List[Bool]):
    """Add to `members` the bytes of class text like `a-z_`, without brackets.

    This is the reading all engines share: `lo-hi` triples and single bytes,
    with no escapes. See `_parse_bracket`, which guarantees it is enough.

    Args:
        syntax: The text between the brackets, without a leading `^`.
        members: A flag for each of the 256 bytes.
    """
    var bytes = syntax.as_bytes()
    var i = 0
    while i < len(bytes):
        if i + 2 < len(bytes) and Int(bytes[i + 1]) == char["-"]:
            for c in range(Int(bytes[i]), Int(bytes[i + 2]) + 1):
                members[c] = True
            i += 3
        else:
            members[Int(bytes[i])] = True
            i += 1


def Element(var value: String) -> ASTNode:
    """Create a literal node."""
    return ASTNode(NodeKind.element, value^)


def WildcardElement() -> ASTNode:
    """Create a `.` node."""
    return ASTNode(NodeKind.wildcard, ".")


def SpaceElement() -> ASTNode:
    """Create a `\\s` node."""
    return ASTNode(NodeKind.space, "\\s")


def DigitElement() -> ASTNode:
    """Create a `\\d` node."""
    return ASTNode(NodeKind.digit, "\\d")


def WordElement() -> ASTNode:
    """Create a `\\w` node."""
    return ASTNode(NodeKind.word, "\\w")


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
    var dash = char["-"]
    for i in range(n - 2):
        if (
            Int(ptr[unsafe_offset=i]) == lo
            and Int(ptr[unsafe_offset=i + 1]) == dash
            and Int(ptr[unsafe_offset=i + 2]) == hi
        ):
            return True
    return False


@always_inline
def classify_range_kind(pattern: StringSpan) -> RangeKind:
    """Classify a RANGE pattern into a RangeKind at build time.

    This runs once when the AST is constructed so that per-character matching
    can switch on an Int instead of doing string comparisons.
    """
    if pattern == "[a-z]":
        return RangeKind.lowercase
    if pattern == "[A-Z]":
        return RangeKind.uppercase
    if pattern == "[0-9]":
        return RangeKind.digits
    if pattern == "[a-zA-Z0-9]" or pattern == "[0-9a-zA-Z]":
        return RangeKind.alnum
    if pattern == "[a-zA-Z]":
        return RangeKind.alpha
    # Check for complex alphanumeric patterns like [a-zA-Z0-9._%+-].
    # The length gate (inner length = pattern length minus the two
    # brackets) short-circuits short explicit classes before the byte
    # scans. Both the gate and the scans stay scalar so this remains
    # comptime-evaluable (see `_has_range_seq`).
    if pattern.startswith("[") and pattern.endswith("]"):
        if (
            pattern.byte_length() - 2 > COMPLEX_CHAR_CLASS_THRESHOLD
            and _has_range_seq(pattern, char["a"], char["z"])
            and _has_range_seq(pattern, char["A"], char["Z"])
            and _has_range_seq(pattern, char["0"], char["9"])
        ):
            return RangeKind.complex_alnum
    return RangeKind.other


def RangeElement(var value: String, is_positive_logic: Bool = True) -> ASTNode:
    """Create a character class node, classifying its range up front."""
    var kind = classify_range_kind(value)
    return ASTNode(
        NodeKind.range,
        value^,
        positive_logic=is_positive_logic,
        range_kind=kind,
    )


def StartElement() -> ASTNode:
    """Create a `^` anchor node."""
    return ASTNode(NodeKind.start, "^")


def EndElement() -> ASTNode:
    """Create a `$` anchor node."""
    return ASTNode(NodeKind.end, "$")


def WordBoundaryElement(is_positive_logic: Bool = True) -> ASTNode:
    """Create a `\\b` node, or a `\\B` one."""
    return ASTNode(
        NodeKind.word_boundary,
        "\\b" if is_positive_logic else "\\B",
        positive_logic=is_positive_logic,
    )


def OrNode(var left: ASTNode, var right: ASTNode) -> ASTNode:
    """Create an alternation between two branches."""
    return ASTNode(NodeKind.alternation, children=[left^, right^])


def NotNode(var child: ASTNode) -> ASTNode:
    """Create a negation of `child`."""
    return ASTNode(NodeKind.negation, children=[child^], min=0, max=0)


def GroupNode(
    var children: List[ASTNode],
    capturing_group: Bool = False,
    group_id: Int = -1,
) -> ASTNode:
    """Create a group matching `children` in sequence."""
    return ASTNode(
        NodeKind.group,
        children=children^,
        capturing_group=capturing_group,
        group_id=group_id,
    )
