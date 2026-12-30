from regex.case_pairs import CASE_RUNS
from regex.aliases import char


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
    case line_start
    """`^` in multiline mode."""
    case line_end
    """`$` in multiline mode."""
    case word_boundary
    """`\\b`, or `\\B` with negative logic."""
    case alternation
    """`a|b`, always with two children."""
    case group
    """A sequence, capturing or not."""


enum OtherMembers(Equatable, TrivialRegisterPassable, Writable):
    """The non-ASCII characters of a class, besides those in its text."""

    case nothing
    """None."""
    case words
    """Those of `\\w`."""
    case not_words
    """Those of `\\W`."""


struct ASTNode(Copyable, Equatable, Writable):
    """A node of the regex AST.

    A plain recursive value: a node owns its text and its children, so
    copying, moving and destroying a tree need no hand-written code and
    children are borrowed with `get_child()` under the parent's origin."""

    var type: NodeKind
    """The type of AST node (e.g., ELEMENT, GROUP, RANGE, etc.)."""
    var value: String
    """Pattern text of a leaf node, or the name of a GROUP. Empty for the
    rest."""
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
    var others: OtherMembers
    """More members of a class, before negating it. For word boundaries, whether
    they know about non-ASCII letters."""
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
        others: OtherMembers = .nothing,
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
        self.others = others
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


def group_names(ast: ASTNode) -> List[String]:
    """Return the name of every capture group by its number.

    Groups without a name have an empty one. So has the first element, which
    is group 0, the whole match.
    """
    var names: List[String] = [""]
    _add_group_names(ast, names)
    return names^


def _add_group_names(node: ASTNode, mut names: List[String]):
    # Groups are numbered by their opening parenthesis, which is this order
    if node.group_id > 0:
        names.append(node.value)
    for ref child in node.children:
        _add_group_names(child, names)


comptime ByteSet = Array[Bool, 256]
"""A flag for each byte. It takes no heap memory."""


def add_class_members(syntax: StringSpan, mut members: ByteSet):
    """Add to `members` the bytes of class text like `a-z_`, without brackets.

    This is the reading all engines share: `lo-hi` triples and single bytes,
    with no escapes. See `_parse_bracket`, which guarantees it is enough.

    Args:
        syntax: The text between the brackets, without a leading `^`.
        members: The set to add them to.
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


comptime CharacterRange = Tuple[Int, Int]
"""The first and the last codepoint of a range."""


def merge_ranges(var ranges: List[CharacterRange]) -> List[CharacterRange]:
    """Sort the ranges and join those that touch."""
    var merged = List[CharacterRange](capacity=len(ranges))
    while len(ranges) > 0:
        var first = 0
        for i in range(1, len(ranges)):
            if ranges[i][0] < ranges[first][0]:
                first = i
        var lo, hi = ranges.pop(first)
        var last = len(merged) - 1
        if last >= 0 and lo <= merged[last][1] + 1:
            merged[last] = (merged[last][0], max(merged[last][1], hi))
        else:
            merged.append((lo, hi))
    return merged^


def add_other_cases(
    var ranges: List[CharacterRange],
) -> List[CharacterRange]:
    """Add the other cases of some non-ASCII characters, and merge them all.

    None of them is ASCII: `K`, the sign of kelvin, does not match `k`.
    """
    var runs = materialize[CASE_RUNS]()
    var merged = merge_ranges(ranges^)
    while True:
        # Some have more than two, as `Σ`, `σ` and `ς`, so follow the pairs
        var found = List[CharacterRange]()
        for first, last, distance, step in runs:
            for lo, hi in merged:
                for shift in [0, distance]:
                    # The members of the run, or their pairs, in this range
                    var start = max(first + shift, lo)
                    start += (start - first - shift) % step
                    for c in range(start, min(last + shift, hi) + 1, step):
                        var other = c + distance if shift == 0 else c - distance
                        if not _is_in_ranges(other, merged):
                            found.append((other, other))
        if len(found) == 0:
            return merged^
        found.extend(merged^)
        merged = merge_ranges(found^)


def _is_in_ranges(c: Int, ranges: List[CharacterRange]) -> Bool:
    for lo, hi in ranges:
        if lo <= c <= hi:
            return True
    return False


def non_ascii_start(syntax: StringSpan) -> Int:
    """Return where the non-ASCII ranges start in the text of a class."""
    var bytes = syntax.as_bytes()
    var i = 0
    while i < len(bytes) and bytes[i] < 0x80:
        i += 1
    return i


def non_ascii_ranges(node: ASTNode) -> List[CharacterRange]:
    """Return the non-ASCII characters that a RANGE node matches, or nothing if
    its text has none. Then it matches all if it is negated, or none."""
    var ranges = List[CharacterRange]()
    guard case .some(text) = node.get_value() else:
        return ranges^
    var ends = List[Int]()
    var start = non_ascii_start(text)
    for codepoint in text[byte = start : text.byte_length()].codepoints():
        # The other ones are the `-` and the last bracket
        if Int(codepoint) >= 128:
            ends.append(Int(codepoint))
    if node.positive_logic or len(ends) == 0:
        for i in range(0, len(ends), 2):
            ranges.append((ends[i], ends[i + 1]))
        return ranges^
    var next = 128
    for i in range(0, len(ends), 2):
        if ends[i] > next:
            ranges.append((next, ends[i] - 1))
        next = ends[i + 1] + 1
    if next <= 0x10FFFF:
        ranges.append((next, 0x10FFFF))
    return ranges^


def has_non_ascii(node: ASTNode) -> Bool:
    """Check if a class has some non-ASCII characters, but not all."""
    guard case .some(text) = node.get_value() else:
        return False
    match node.type:
        case .word:
            return node.others != .nothing
        case .range:
            return (
                node.others != .nothing
                or non_ascii_start(text) < text.byte_length()
            )
        case _:
            return False


def is_word_class(node: ASTNode) -> Bool:
    """Check if a node is `\\w`, maybe with ASCII characters, as `[\\w.-]`."""
    match node.type:
        case .word:
            return node.others == .words
        case .range:
            return (
                node.others == .words
                and node.positive_logic
                and non_ascii_start(node.value) == node.value.byte_length()
            )
        case _:
            return False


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


def WordElement(others: OtherMembers = .nothing) -> ASTNode:
    """Create a `\\w` node. It is ASCII without `.words`."""
    return ASTNode(NodeKind.word, "\\w", others=others)


def RangeElement(
    var value: String,
    is_positive_logic: Bool = True,
    others: OtherMembers = .nothing,
) -> ASTNode:
    """Create a character class node."""
    return ASTNode(
        NodeKind.range,
        value^,
        positive_logic=is_positive_logic,
        others=others,
    )


def StartElement() -> ASTNode:
    """Create a `^` anchor node."""
    return ASTNode(NodeKind.start, "^")


def EndElement() -> ASTNode:
    """Create a `$` anchor node."""
    return ASTNode(NodeKind.end, "$")


def WordBoundaryElement(
    is_positive_logic: Bool = True, others: OtherMembers = .nothing
) -> ASTNode:
    """Create a `\\b` node, or a `\\B` one. It is ASCII without `.words`."""
    return ASTNode(
        NodeKind.word_boundary,
        "\\b" if is_positive_logic else "\\B",
        positive_logic=is_positive_logic,
        others=others,
    )


def OrNode(var left: ASTNode, var right: ASTNode) -> ASTNode:
    """Create an alternation between two branches."""
    return ASTNode(NodeKind.alternation, children=[left^, right^])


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
