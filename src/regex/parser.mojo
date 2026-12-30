from regex.aliases import (
    char,
    is_word_byte,
    MAX_INSTRUCTIONS,
    MAX_NESTED_GROUPS,
)
from regex.flags import Flags
from regex.lexer import scan
from regex.tokens import Token
from regex.ast import (
    NodeKind,
    ASTNode,
    Element,
    WildcardElement,
    SpaceElement,
    DigitElement,
    WordElement,
    RangeElement,
    StartElement,
    EndElement,
    WordBoundaryElement,
    OrNode,
    GroupNode,
    add_class_members,
    ByteSet,
    add_other_cases,
    CharacterRange,
    merge_ranges,
    OtherMembers,
)
from regex.words import is_word_codepoint


comptime DIGIT_CLASS = "0-9"
comptime WORD_CLASS = "a-zA-Z0-9_"
comptime SPACE_CLASS = " \t\n\r\f\v"


def _read_flags(syntax: Span[Byte, _], mut flags: Flags) raises -> Int:
    """Read the flags of `(?im)` or `(?i-m:...)`, after its `(?`.

    Args:
        syntax: The pattern from the first flag.
        flags: The flags to change.

    Returns:
        The number of bytes before the `)` or `:`, or 0 if it is other syntax.
    """
    var length = 0
    var turned_on = Flags.NONE
    var turned_off = Flags.NONE
    var is_off = False
    while length < len(syntax):
        var flag: Flags
        match Int(syntax[length]):
            case == char["i"]:
                flag = .IGNORE_CASE
            case == char["m"]:
                flag = .MULTILINE
            case == char["s"]:
                flag = .DOT_ALL
            case == char["a"]:
                flag = .ASCII
            case == char["-"] if not is_off:
                is_off = True
                flag = .NONE
            case _:
                break
        if is_off:
            turned_off = turned_off | flag
        else:
            turned_on = turned_on | flag
        length += 1
    if length == 0:
        return 0
    var end = Int(syntax[length]) if length < len(syntax) else -1
    if (
        (end != char[":"] and (end != char[")"] or is_off))
        or Int(syntax[length - 1]) == char["-"]
        or turned_on.bits & turned_off.bits != 0
        or Flags.ASCII in turned_off
    ):
        raise Error("Unsupported flags in the pattern")
    flags = Flags((flags | turned_on).bits & ~turned_off.bits)
    return length


def _is_quantifier(token: Token) -> Bool:
    """Check if a token starts a quantifier."""
    match token.type:
        case .asterisk | .plus | .question_mark | .left_curly_brace:
            return True
        case _:
            return False


def check_for_quantifiers(
    mut i: Int, mut elem: ASTNode, tokens: Span[Token, _]
) raises:
    """Check for quantifiers after an element and set min/max accordingly."""
    if i + 1 >= len(tokens):
        return
    ref next_token = tokens[i + 1]
    match next_token.type:
        case .asterisk:
            elem.min = 0
            elem.max = -1  # -1 means unlimited
            i += 1  # Skip quantifier
        case .plus:
            elem.min = 1
            elem.max = -1
            i += 1  # Skip quantifier
        case .question_mark:
            elem.min = 0
            elem.max = 1
            i += 1  # Skip quantifier
        case .left_curly_brace:
            # Parse curly brace quantifiers
            i += 2  # Skip element and {
            var min_val = 0
            var max_val = 0
            var has_min = False
            var has_max = False

            # Parse min value directly as integer
            while i < len(tokens) and tokens[i].type == .element:
                var digit_char = tokens[i].char
                if digit_char >= char["0"] and digit_char <= char["9"]:
                    min_val = min_val * 10 + (digit_char - char["0"])
                    _check_repeats(min_val)
                    has_min = True
                else:
                    raise Error("Invalid digit in quantifier")
                i += 1

            elem.min = min_val if has_min else 0

            # Check for comma (range) or closing brace (exact)
            if i < len(tokens) and tokens[i].type == .comma:
                i += 1  # Skip comma
                # Parse max value directly as integer
                while i < len(tokens) and tokens[i].type == .element:
                    var digit_char = tokens[i].char
                    if digit_char >= char["0"] and digit_char <= char["9"]:
                        max_val = max_val * 10 + (digit_char - char["0"])
                        _check_repeats(max_val)
                        has_max = True
                    else:
                        raise Error("Invalid digit in quantifier")
                    i += 1
                elem.max = max_val if has_max else -1
            else:
                # Exact quantifier {n}
                elem.max = elem.min

            # `i` is left at the closing brace, the last quantifier token
            if i >= len(tokens) or tokens[i].type != .right_curly_brace:
                raise Error("Invalid '{}' quantifier")
            if not has_min and not has_max and tokens[i - 1].type != .comma:
                raise Error("Empty '{}' quantifier")
            if elem.max != -1 and elem.min > elem.max:
                raise Error("Quantifier minimum is greater than its maximum")
        case _:
            return

    # A comment in between makes it another quantifier
    if (
        i + 1 < len(tokens)
        and tokens[i + 1].type == .question_mark
        and tokens[i + 1].start_pos == tokens[i].start_pos + 1
    ):
        elem.lazy = True
        i += 1

    if i + 1 < len(tokens) and _is_quantifier(tokens[i + 1]):
        ref extra = tokens[i + 1]
        if extra.type == .plus and not elem.lazy:
            raise Error(
                "Unsupported possessive quantifier at index ", extra.start_pos
            )
        raise Error("Multiple repeat at index ", extra.start_pos)


def _check_repeats(count: Int) raises:
    """Raise if a quantifier has a number that no pattern can use."""
    if count > MAX_INSTRUCTIONS:
        raise Error("Pattern too big: a quantifier repeats too many times")


def _empty_group() -> ASTNode:
    """Create the group an empty (sub)pattern parses to."""
    return GroupNode(List[ASTNode](), capturing_group=True, group_id=0)


def _literal(token: Token) -> ASTNode:
    """Create the ELEMENT for a one-byte literal token."""
    var byte = [Byte(token.char)]
    # SAFETY: a lone byte of a multi-byte codepoint is not valid UTF-8, but
    # literals are only ever compared and concatenated bytewise.
    return Element(String(StringSpan(unsafe_from_utf8=byte)))


def _literal(token: Token, flags: Flags) -> ASTNode:
    """Create the node for a one-byte literal, in both cases if needed."""
    var lower = token.char | 0x20
    if Flags.IGNORE_CASE in flags and char["a"] <= lower <= char["z"]:
        return RangeElement(String("[", chr(lower - 32), chr(lower), "]"))
    return _literal(token)


def parse_token_list(
    pattern: StringSpan,
    tokens: Span[Token, _],
    mut group_names: List[String],
    flags: Flags,
) raises -> ASTNode:
    """Parse a run of tokens into a GROUP or OR node.

    Args:
        pattern: The whole pattern, which token positions refer to.
        tokens: The tokens to parse. Groups recurse on a sub-span.
        group_names: Names of the groups seen so far, as in `group_names()`.
        flags: The flags that are on.

    Returns:
        The node for the parsed tokens.
    """
    if len(tokens) == 0:
        return _empty_group()

    # Split at the middle `|` outside of groups, so that a long list of words
    # does not nest as many calls
    var paren_depth = 0
    var bars = List[Int]()
    for k in range(len(tokens)):
        if tokens[k].type == .left_parenthesis:
            paren_depth += 1
        elif tokens[k].type == .right_parenthesis:
            paren_depth -= 1
        elif tokens[k].type == .vertical_bar and paren_depth == 0:
            bars.append(k)
    if len(bars) > 0:
        var bar = bars[(len(bars) - 1) // 2]
        var left = parse_token_list(pattern, tokens[:bar], group_names, flags)
        var right = parse_token_list(
            pattern, tokens[bar + 1 :], group_names, flags
        )
        return OrNode(left^, right^)

    # Validate tokens for unescaped closing brackets and parentheses
    var bracket_depth = 0
    var paren_depth_validation = 0
    for ref validation_token in tokens:
        match validation_token.type:
            case .left_bracket:
                bracket_depth += 1
            case .right_bracket:
                bracket_depth -= 1
                if bracket_depth < 0:
                    raise Error(
                        t"Unescaped closing bracket ']' at position"
                        t" {validation_token.start_pos}"
                    )
            case .left_parenthesis:
                paren_depth_validation += 1
            case .right_parenthesis:
                paren_depth_validation -= 1
                if paren_depth_validation < 0:
                    raise Error(
                        t"Unescaped closing parenthesis ')' at position"
                        t" {validation_token.start_pos}"
                    )
            case _:
                pass

    # No OR found, parse elements sequentially
    var elements = List[ASTNode]()
    var words: OtherMembers = .nothing if Flags.ASCII in flags else .words
    var i = 0

    while i < len(tokens):
        ref token = tokens[i]
        var elem: ASTNode

        match token.type:
            case .element | .dash | .right_curly_brace | .comma:
                # `-`, `}` and `,` are only special in classes and quantifiers
                var length = _quantified_codepoint_length(tokens, i)
                var cases = List[CharacterRange]()
                if Flags.IGNORE_CASE in flags and token.char >= 0xC0:
                    var last = i
                    var c = _class_character(tokens, last)
                    cases = add_other_cases([(c, c)])
                    if cases != [(c, c)]:
                        i = last
                    else:
                        cases = []
                if len(cases) > 0:
                    elem = RangeElement(
                        _class_text(ByteSet(fill=False), True, cases)
                    )
                elif length > 1:
                    elem = GroupNode(
                        [_literal(tokens[i + k]) for k in range(length)]
                    )
                    i += length - 1
                else:
                    elem = _literal(token, flags)
            case .wildcard:
                if Flags.DOT_ALL in flags:
                    elem = _negated_class("")
                else:
                    elem = WildcardElement()
            case .space:
                elem = SpaceElement()
            case .digit:
                elem = DigitElement()
            case .word:
                elem = WordElement(words)
            case .not_space:
                elem = _negated_class(SPACE_CLASS)
            case .not_digit:
                elem = _negated_class(DIGIT_CLASS)
            case .not_word:
                elem = _negated_class(WORD_CLASS, words)
            case (
                .start
                | .circumflex
                | .end
                | .word_boundary
                | .not_word_boundary
            ):
                # Anchors take no quantifier
                if i + 1 < len(tokens) and _is_quantifier(tokens[i + 1]):
                    raise Error(
                        "Nothing to repeat at index ", tokens[i + 1].start_pos
                    )
                match token.type:
                    case .end:
                        # `\\Z` gives the same kind of token
                        if Flags.MULTILINE in flags and token.char == char["$"]:
                            elements.append(ASTNode(NodeKind.line_end))
                        else:
                            elements.append(EndElement())
                    case .word_boundary:
                        elements.append(WordBoundaryElement(True, words))
                    case .not_word_boundary:
                        elements.append(WordBoundaryElement(False, words))
                    case _:
                        if Flags.MULTILINE in flags and token.char == char["^"]:
                            elements.append(ASTNode(NodeKind.line_start))
                        else:
                            elements.append(StartElement())
                i += 1
                continue
            case .left_bracket:
                elem = _parse_bracket(pattern, tokens, i, flags)
            case .left_parenthesis:
                elem = _parse_group(pattern, tokens, i, group_names, flags)
            case _:
                # Quantifiers are consumed with the element they follow
                raise Error("Nothing to repeat at index ", token.start_pos)

        check_for_quantifiers(i, elem, tokens)
        elements.append(elem^)
        i += 1

    return GroupNode(elements^, capturing_group=True, group_id=0)


def _quantified_codepoint_length(tokens: Span[Token, _], i: Int) -> Int:
    """Measure the multi-byte codepoint at `i` if a quantifier follows it.

    Literals are one-byte nodes, so the quantifier of a non-ASCII character
    has to apply to a group with all its bytes.

    Returns:
        The number of bytes, or 1 if the token can be parsed on its own.
    """
    if tokens[i].char < 0xC0:
        return 1
    var end = i + 1
    while (
        end < len(tokens)
        and tokens[end].type == .element
        and 0x80 <= tokens[end].char < 0xC0
    ):
        end += 1
    if end < len(tokens) and _is_quantifier(tokens[end]):
        return end - i
    return 1


def _negated_class(
    members: StringSpan, others: OtherMembers = .nothing
) -> ASTNode:
    """Create the class of the characters that are not in `members`."""
    return RangeElement(
        String("[^", members, "]"), is_positive_logic=False, others=others
    )


def _add_complement(syntax: StringSpan, mut members: ByteSet):
    """Add to `members` the bytes that are not in the class text `syntax`."""
    var excluded = ByteSet(fill=False)
    add_class_members(syntax, excluded)
    for c in range(256):
        if not excluded[c]:
            members[c] = True


def _without_words(
    var ranges: List[CharacterRange],
) -> List[CharacterRange]:
    """Remove the ranges that only have characters of `\\w`, as in `[\\wñ]`."""
    var left = List[CharacterRange]()
    for lo, hi in ranges:
        var c = lo
        # The long ones are not worth the time
        while c <= hi and c - lo < 256 and is_word_codepoint(c):
            c += 1
        if c <= hi:
            left.append((lo, hi))
    return left^


def _class_character(tokens: Span[Token, _], mut i: Int) raises -> Int:
    """Return the codepoint of a literal in a character class. Moves `i` to its
    last byte."""
    ref token = tokens[i]
    if token.type != .element and token.type != .dash:
        raise Error("Bad character range at index ", token.start_pos)
    if token.char < 0x80:
        return token.char
    # The first byte of a character has a leading 1 for each of its bytes
    var length = 2 + Int(token.char >= 0xE0) + Int(token.char >= 0xF0)
    var codepoint = token.char & (0xFF >> (length + 1))
    for _ in range(length - 1):
        i += 1
        codepoint = codepoint << 6 | tokens[i].char & 0x3F
    return codepoint


def _parse_bracket(
    pattern: StringSpan, tokens: Span[Token, _], mut i: Int, flags: Flags
) raises -> ASTNode:
    """Parse a character class. Moves `i` from its `[` to its `]`."""
    var start = tokens[i].start_pos
    i += 1
    var positive_logic = True

    if i < len(tokens) and tokens[i].type == .circumflex:
        positive_logic = False
        i += 1

    # Bytes from 128 are only here for `\D`, `\W` and `\S`, which have them all
    var members = ByteSet(fill=False)
    var non_ascii = List[CharacterRange]()
    var is_ascii = Flags.ASCII in flags
    var has_words = False
    var has_not_words = False
    while i < len(tokens) and tokens[i].type != .right_bracket:
        ref token = tokens[i]
        var is_predefined = True
        match token.type:
            case .digit:
                add_class_members(DIGIT_CLASS, members)
            case .word:
                add_class_members(WORD_CLASS, members)
                has_words = not is_ascii
            case .space:
                add_class_members(SPACE_CLASS, members)
            case .not_digit:
                _add_complement(DIGIT_CLASS, members)
            case .not_word:
                if is_ascii:
                    _add_complement(WORD_CLASS, members)
                else:
                    for c in range(128):
                        members[c] = members[c] or not is_word_byte(c)
                    has_not_words = True
            case .not_space:
                _add_complement(SPACE_CLASS, members)
            case _:
                is_predefined = False
        var lo = 0 if is_predefined else _class_character(tokens, i)
        i += 1
        var is_range = (
            i + 1 < len(tokens)
            and tokens[i].type == .dash
            and tokens[i + 1].type != .right_bracket
        )
        if is_predefined:
            if is_range:
                raise Error("Bad character range at index ", token.start_pos)
            continue
        var hi = lo
        if is_range:
            i += 1
            hi = _class_character(tokens, i)
            i += 1
            if lo > hi:
                raise Error("Bad character range at index ", token.start_pos)
        for c in range(lo, min(hi, 127) + 1):
            members[c] = True
        if hi >= 128:
            non_ascii.append((max(lo, 128), hi))

    if i >= len(tokens):
        raise Error("Missing closing ']'.")

    if Flags.IGNORE_CASE in flags:
        for c in range(char["a"], char["z"] + 1):
            var is_member = members[c] or members[c - 32]
            members[c] = is_member
            members[c - 32] = is_member
        if len(non_ascii) > 0:
            non_ascii = add_other_cases(non_ascii^)

    if has_words and has_not_words:
        for c in range(128, 256):
            members[c] = True
    var others: OtherMembers = .nothing
    if has_words:
        others = .words
        non_ascii = _without_words(non_ascii^)
    elif has_not_words:
        others = .not_words
    if (len(non_ascii) > 0 or others != .nothing) and not members[128]:
        return RangeElement(
            _class_text(members, positive_logic, merge_ranges(non_ascii^)),
            is_positive_logic=positive_logic,
            others=others,
        )

    # The rest of class texts are ASCII. Only `\D`, `\S` and the ASCII `\W` add
    # the other bytes, or `\w` with `\W`, and they add them all, so the opposite
    # class can always be written.
    var is_flipped = members[128]
    if is_flipped:
        for c in range(256):
            members[c] = not members[c]
        positive_logic = not positive_logic

    # The engines read the class back from the node's text, where they only
    # know about `lo-hi` ranges and single bytes. Keep the source text when it
    # already means the same that way, and rewrite it otherwise.
    var text = String(pattern[byte = start : tokens[i].start_pos + 1])
    var as_read = ByteSet(fill=False)
    if not is_flipped:
        add_class_members(
            text[byte = (1 if positive_logic else 2) : text.byte_length() - 1],
            as_read,
        )
    if is_flipped or as_read != members:
        if positive_logic:
            var count = 0
            var last = 0
            for c in range(256):
                if members[c]:
                    count += 1
                    last = c
            if count == 1:
                return _literal(Token(.element, last, 0))
        text = _class_text(members, positive_logic)
    return RangeElement(text^, is_positive_logic=positive_logic)


def _class_text(
    members: ByteSet,
    positive_logic: Bool,
    non_ascii: List[CharacterRange] = [],
) -> String:
    """Write a set of characters as a class without escapes.

    The non-ASCII ones go last, always as `lo-hi`, for `non_ascii_ranges`.
    """
    var bytes: List[Byte] = [Byte(char["["])]
    if not positive_logic:
        bytes.append(Byte(char["^"]))
    var c = 0
    var has_runs = False
    while c < 128:
        if not members[c] or c == char["^"] or c == char["-"]:
            c += 1
            continue
        var end = c
        while (
            end + 1 < 128
            and members[end + 1]
            and end + 1 != char["^"]
            and end + 1 != char["-"]
        ):
            end += 1
        bytes.append(Byte(c))
        if end > c + 1:
            bytes.append(Byte(char["-"]))
        if end > c:
            bytes.append(Byte(end))
        has_runs = True
        c = end + 1
    # A leading `^` would negate the class, and a `-` between two members
    # would be a range, so these two go last.
    if has_runs and members[char["^"]]:
        bytes.append(Byte(char["^"]))
    if members[char["-"]]:
        bytes.append(Byte(char["-"]))
    if not has_runs and members[char["^"]]:
        bytes.append(Byte(char["^"]))
    for lo, hi in non_ascii:
        bytes.extend(chr(lo).as_bytes())
        bytes.append(Byte(char["-"]))
        bytes.extend(chr(hi).as_bytes())
    bytes.append(Byte(char["]"]))
    # SAFETY: they are ASCII bytes and whole characters.
    return String(StringSpan(unsafe_from_utf8=bytes))


def _group_name(syntax: Span[Byte, _]) -> StringSpan[syntax.origin]:
    """Return the name if `syntax` starts with `?P<name>` or `?<name>`.

    It is empty for anything else, such as `?=` or a name with other
    characters than those of `\\w`.
    """
    var start = 3 if len(syntax) > 1 and Int(syntax[1]) == char["P"] else 2
    var end = start
    if len(syntax) > start and Int(syntax[start - 1]) == char["<"]:
        while end < len(syntax) and is_word_byte(Int(syntax[end])):
            end += 1
        if (
            end == len(syntax)
            or Int(syntax[end]) != char[">"]
            or char["0"] <= Int(syntax[start]) <= char["9"]
        ):
            end = start
    # SAFETY: the bytes of `\\w` are ASCII.
    return StringSpan(
        unsafe_from_utf8=syntax[min(start, len(syntax)) : min(end, len(syntax))]
    )


def _parse_group(
    pattern: StringSpan,
    tokens: Span[Token, _],
    mut i: Int,
    mut group_names: List[String],
    flags: Flags,
) raises -> ASTNode:
    """Parse a parenthesized group. Moves `i` from its `(` to its `)`."""
    var open = tokens[i].start_pos
    i += 1
    var is_capturing = True
    var name = String()
    var inner = flags

    # Check if this is a non-capturing group (?:...)
    if (
        i + 1 < len(tokens)
        and tokens[i].type == .question_mark
        and tokens[i + 1].type == .element
        and tokens[i + 1].char == char[":"]
        # Without comments in between
        and tokens[i + 1].start_pos == open + 2
    ):
        is_capturing = False
        i += 2  # Skip ? and :
    elif i < len(tokens) and tokens[i].type == .question_mark:
        name = String(_group_name(pattern.as_bytes()[open + 1 :]))
        var flags_length = 0
        if tokens[i].start_pos == open + 1:
            flags_length = _read_flags(pattern.as_bytes()[open + 2 :], inner)
        if flags_length > 0:
            is_capturing = False
            i += 1 + flags_length  # There is a token per byte
            if tokens[i].type == .right_parenthesis:
                raise Error(
                    "Unsupported flags at index ",
                    open,
                    (
                        ": (?i) has to be at the start of the pattern. For a"
                        " part of it, use (?i:...)"
                    ),
                )
            i += 1
        elif name.byte_length() > 0:
            if name in group_names:
                raise Error("Duplicate group name '", name, "'")
            # There is a token per byte
            while tokens[i].char != char[">"]:
                i += 1
            i += 1
    if i < len(tokens) and tokens[i].type == .question_mark:
        raise Error(
            "Unsupported group syntax '(?' at index ", tokens[i].start_pos - 1
        )

    # Find the matching closing parenthesis
    var start = i
    var paren_count = 1
    while i < len(tokens):
        if tokens[i].type == .left_parenthesis:
            paren_count += 1
        elif tokens[i].type == .right_parenthesis:
            paren_count -= 1
            if paren_count == 0:
                break
        i += 1

    if paren_count > 0:
        raise Error("Missing closing parenthesis ')'.")

    # Assign group ID for capturing groups (1-based)
    var group_id = -1
    if is_capturing:
        group_id = len(group_names)
        group_names.append(name)

    var content = parse_token_list(pattern, tokens[start:i], group_names, inner)
    if content.type == .group:
        # A plain sequence is already a group, so relabel it
        content.capturing_group = is_capturing
        content.group_id = group_id
        content.value = name^
        return content^
    var group = GroupNode(
        [content^], capturing_group=is_capturing, group_id=group_id
    )
    group.value = name^
    return group^


def parse(pattern: String, flags: Flags = .NONE) raises -> ASTNode:
    """Parses a regular expression.

    Parses a regex and returns the corresponding AST.
    If the regex contains errors raises an Exception.

    Args:
        pattern: A regular expression pattern string.
        flags: The flags for all the pattern, besides those in it.

    Returns:
        The root node of the regular expression's AST.
    """
    var tokens = scan(pattern)
    var depth = 0
    for token in tokens:
        if token.type == .left_parenthesis:
            depth += 1
            if depth > MAX_NESTED_GROUPS:
                raise Error("Too many nested groups")
        elif token.type == .right_parenthesis:
            depth -= 1
    var names: List[String] = [""]  # Group 0, the whole match
    var all_flags = flags
    var start = 0
    while (
        start + 3 < len(tokens)
        and tokens[start].type == .left_parenthesis
        and tokens[start + 1].type == .question_mark
        and tokens[start + 1].start_pos == tokens[start].start_pos + 1
    ):
        # Flags for all the pattern
        var with_these = all_flags
        var syntax = pattern.as_bytes()[tokens[start].start_pos + 2 :]
        var length = _read_flags(syntax, with_these)
        if length == 0 or Int(syntax[length]) != char[")"]:
            break
        all_flags = with_these
        start += 3 + length
    var parsed = parse_token_list(
        pattern, Span(tokens)[start:], names, all_flags
    )
    # The root is an RE node wrapping the parsed GROUP or OR
    return ASTNode(NodeKind.root, children=[parsed^], min=0, max=0)
