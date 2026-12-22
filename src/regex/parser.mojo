from regex.aliases import CHAR_COLON, CHAR_ZERO, CHAR_NINE
from regex.lexer import scan
from regex.tokens import Token
from regex.ast import (
    ASTNode,
    Element,
    WildcardElement,
    SpaceElement,
    DigitElement,
    WordElement,
    RangeElement,
    StartElement,
    EndElement,
    OrNode,
    GroupNode,
    RE,
    GROUP,
)


@always_inline
def check_for_quantifiers(
    mut i: Int, mut elem: ASTNode, tokens: Span[Token, _]
) raises:
    """Check for quantifiers after an element and set min/max accordingly."""
    if i + 1 >= len(tokens):
        return
    ref next_token = tokens[i + 1]
    if next_token.type == Token.ASTERISK:
        elem.min = 0
        elem.max = -1  # -1 means unlimited
        i += 1  # Skip quantifier
    elif next_token.type == Token.PLUS:
        elem.min = 1
        elem.max = -1
        i += 1  # Skip quantifier
    elif next_token.type == Token.QUESTIONMARK:
        elem.min = 0
        elem.max = 1
        i += 1  # Skip quantifier
    elif next_token.type == Token.LEFTCURLYBRACE:
        # Parse curly brace quantifiers
        i += 2  # Skip element and {
        var min_val = 0
        var max_val = 0
        var has_min = False
        var has_max = False

        # Parse min value directly as integer
        while i < len(tokens) and tokens[i].type == Token.ELEMENT:
            var digit_char = tokens[i].char
            if digit_char >= CHAR_ZERO and digit_char <= CHAR_NINE:
                min_val = min_val * 10 + (digit_char - CHAR_ZERO)
                has_min = True
            else:
                raise Error("Invalid digit in quantifier")
            i += 1

        elem.min = min_val if has_min else 0

        # Check for comma (range) or closing brace (exact)
        if i < len(tokens) and tokens[i].type == Token.COMMA:
            i += 1  # Skip comma
            # Parse max value directly as integer
            while i < len(tokens) and tokens[i].type == Token.ELEMENT:
                var digit_char = tokens[i].char
                if digit_char >= ord("0") and digit_char <= ord("9"):
                    max_val = max_val * 10 + (digit_char - ord("0"))
                    has_max = True
                else:
                    raise Error("Invalid digit in quantifier")
                i += 1
            elem.max = max_val if has_max else -1
        else:
            # Exact quantifier {n}
            elem.max = elem.min

        # Skip closing brace
        if i < len(tokens) and tokens[i].type == Token.RIGHTCURLYBRACE:
            i += 1
        # Don't increment i again - continue processing next token
        i -= 1  # Compensate for the i += 1 at the end of the loop


def _empty_group() -> ASTNode:
    """Create the group an empty (sub)pattern parses to."""
    return GroupNode(List[ASTNode](), capturing_group=True, group_id=0)


def _literal(token: Token) -> ASTNode:
    """Create the ELEMENT for a one-byte literal token."""
    var byte: List[Byte] = [Byte(token.char)]
    # SAFETY: a lone byte of a multi-byte codepoint is not valid UTF-8, but
    # literals are only ever compared and concatenated bytewise.
    return Element(String(StringSpan(unsafe_from_utf8=byte)))


def parse_token_list(
    pattern: StringSpan,
    tokens: Span[Token, _],
    mut group_counter: Int,
) raises -> ASTNode:
    """Parse a run of tokens into a GROUP or OR node.

    Args:
        pattern: The whole pattern, which token positions refer to.
        tokens: The tokens to parse. Groups recurse on a sub-span.
        group_counter: Number of capturing groups seen so far.

    Returns:
        The node for the parsed tokens.
    """
    if len(tokens) == 0:
        return _empty_group()

    # Handle OR at the top level by finding the first OR token outside of groups
    var paren_depth = 0
    for k in range(len(tokens)):
        if tokens[k].type == Token.LEFTPARENTHESIS:
            paren_depth += 1
        elif tokens[k].type == Token.RIGHTPARENTHESIS:
            paren_depth -= 1
        elif tokens[k].type == Token.VERTICALBAR and paren_depth == 0:
            var left = parse_token_list(pattern, tokens[:k], group_counter)
            var right = parse_token_list(
                pattern, tokens[k + 1 :], group_counter
            )
            return OrNode(left^, right^)

    # Validate tokens for unescaped closing brackets and parentheses
    var bracket_depth = 0
    var paren_depth_validation = 0
    for ref validation_token in tokens:
        if validation_token.type == Token.LEFTBRACKET:
            bracket_depth += 1
        elif validation_token.type == Token.RIGHTBRACKET:
            bracket_depth -= 1
            if bracket_depth < 0:
                raise Error(
                    "Unescaped closing bracket ']' at position "
                    + String(validation_token.start_pos)
                )
        elif validation_token.type == Token.LEFTPARENTHESIS:
            paren_depth_validation += 1
        elif validation_token.type == Token.RIGHTPARENTHESIS:
            paren_depth_validation -= 1
            if paren_depth_validation < 0:
                raise Error(
                    "Unescaped closing parenthesis ')' at position "
                    + String(validation_token.start_pos)
                )

    # No OR found, parse elements sequentially
    var elements = List[ASTNode](capacity=len(tokens))
    var i = 0

    while i < len(tokens):
        ref token = tokens[i]
        var elem: ASTNode

        if token.type == Token.ELEMENT or token.type == Token.DASH:
            # A dash outside brackets is a literal '-'
            elem = _literal(token)
        elif token.type == Token.WILDCARD:
            elem = WildcardElement()
        elif token.type == Token.SPACE:
            elem = SpaceElement()
        elif token.type == Token.DIGIT:
            elem = DigitElement()
        elif token.type == Token.WORD:
            elem = WordElement()
        elif token.type == Token.START or token.type == Token.END:
            # Anchors take no quantifier
            elements.append(
                StartElement() if token.type == Token.START else EndElement()
            )
            i += 1
            continue
        elif token.type == Token.LEFTBRACKET:
            elem = _parse_bracket(pattern, tokens, i)
        elif token.type == Token.LEFTPARENTHESIS:
            elem = _parse_group(pattern, tokens, i, group_counter)
        else:
            i += 1
            continue

        check_for_quantifiers(i, elem, tokens)
        elements.append(elem^)
        i += 1

    return GroupNode(elements^, capturing_group=True, group_id=0)


def _parse_bracket(
    pattern: StringSpan, tokens: Span[Token, _], mut i: Int
) raises -> ASTNode:
    """Parse a character class. Moves `i` from its `[` to its `]`."""
    var start = tokens[i].start_pos
    i += 1
    var positive_logic = True

    if i < len(tokens) and (
        tokens[i].type == Token.NOTTOKEN or tokens[i].type == Token.CIRCUMFLEX
    ):
        positive_logic = False
        i += 1

    while i < len(tokens) and tokens[i].type != Token.RIGHTBRACKET:
        # Check for range pattern like 'a-z'
        if (
            i + 2 < len(tokens)
            and tokens[i + 1].type == Token.DASH
            and tokens[i + 2].type == Token.ELEMENT
        ):
            i += 3  # Skip start, dash, and end
        else:
            i += 1

    if i >= len(tokens):
        raise Error("Missing closing ']'.")

    # The node keeps the brackets as part of its text
    var text = String(pattern[byte = start : tokens[i].start_pos + 1])
    return RangeElement(text^, is_positive_logic=positive_logic)


def _parse_group(
    pattern: StringSpan,
    tokens: Span[Token, _],
    mut i: Int,
    mut group_counter: Int,
) raises -> ASTNode:
    """Parse a parenthesized group. Moves `i` from its `(` to its `)`."""
    i += 1
    var is_capturing = True

    # Check if this is a non-capturing group (?:...)
    if (
        i + 1 < len(tokens)
        and tokens[i].type == Token.QUESTIONMARK
        and tokens[i + 1].type == Token.ELEMENT
        and tokens[i + 1].char == CHAR_COLON
    ):
        is_capturing = False
        i += 2  # Skip ? and :

    # Find the matching closing parenthesis
    var start = i
    var paren_count = 1
    while i < len(tokens):
        if tokens[i].type == Token.LEFTPARENTHESIS:
            paren_count += 1
        elif tokens[i].type == Token.RIGHTPARENTHESIS:
            paren_count -= 1
            if paren_count == 0:
                break
        i += 1

    if paren_count > 0:
        raise Error("Missing closing parenthesis ')'.")

    # Assign group ID for capturing groups (1-based)
    var group_id = -1
    if is_capturing:
        group_counter += 1
        group_id = group_counter

    var content = parse_token_list(pattern, tokens[start:i], group_counter)
    if content.type == GROUP:
        # A plain sequence is already a group, so relabel it
        content.capturing_group = is_capturing
        content.group_id = group_id
        return content^
    return GroupNode(
        [content^], capturing_group=is_capturing, group_id=group_id
    )


def parse(pattern: String) raises -> ASTNode:
    """Parses a regular expression.

    Parses a regex and returns the corresponding AST.
    If the regex contains errors raises an Exception.

    Args:
        pattern: A regular expression pattern string.

    Returns:
        The root node of the regular expression's AST.
    """
    var tokens = scan(pattern)
    var group_counter = 0
    var parsed = parse_token_list(pattern, tokens, group_counter)
    # The root is an RE node wrapping the parsed GROUP or OR
    return ASTNode(RE, children=[parsed^], min=0, max=0)
