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


def RangeElement(var value: String, is_positive_logic: Bool = True) -> ASTNode:
    """Create a character class node."""
    return ASTNode(NodeKind.range, value^, positive_logic=is_positive_logic)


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
