from regex.aliases import (
    CHAR_A,
    CHAR_A_UPPER,
    CHAR_ASTERISK,
    CHAR_BACKSPACE,
    CHAR_BEL,
    CHAR_CIRCUMFLEX,
    CHAR_COMMA,
    CHAR_CR,
    CHAR_DASH,
    CHAR_DIGIT,
    CHAR_WORD,
    CHAR_DOT,
    CHAR_END,
    CHAR_FF,
    CHAR_LEFT_BRACKET,
    CHAR_LEFT_CURLY,
    CHAR_LEFT_PAREN,
    CHAR_NEWLINE,
    CHAR_NINE,
    CHAR_PLUS,
    CHAR_QUESTION_MARK,
    CHAR_RIGHT_BRACKET,
    CHAR_RIGHT_CURLY,
    CHAR_RIGHT_PAREN,
    CHAR_SLASH,
    CHAR_LIT_SPACE,
    CHAR_LIT_TAB,
    CHAR_TAB,
    CHAR_VERTICAL_BAR,
    CHAR_VT,
    CHAR_Z,
    CHAR_Z_UPPER,
    CHAR_ZERO,
)
from regex.tokens import Token, TokenKind


@always_inline
def _is_digit(ch: Int) -> Bool:
    return ch >= CHAR_ZERO and ch <= CHAR_NINE


def _token_kind(char: Int) -> TokenKind:
    """Classify an unescaped pattern byte."""
    match char:
        case == CHAR_DOT:
            return .wildcard
        case == CHAR_LEFT_PAREN:
            return .left_parenthesis
        case == CHAR_RIGHT_PAREN:
            return .right_parenthesis
        case == CHAR_LEFT_BRACKET:
            return .left_bracket
        case == CHAR_RIGHT_BRACKET:
            return .right_bracket
        case == CHAR_LEFT_CURLY:
            return .left_curly_brace
        case == CHAR_RIGHT_CURLY:
            return .right_curly_brace
        case == CHAR_DASH:
            return .dash
        case == CHAR_CIRCUMFLEX:
            return .circumflex
        case == CHAR_END:
            return .end
        case == CHAR_QUESTION_MARK:
            return .question_mark
        case == CHAR_ASTERISK:
            return .asterisk
        case == CHAR_PLUS:
            return .plus
        case == CHAR_VERTICAL_BAR:
            return .vertical_bar
        case _:
            return .element


def _escaped_token(char: Int, pos: Int) raises -> Token:
    """Build the token for `\\char`, where `char` is at `pos`."""
    # Classes start at the backslash, escaped literals at the literal.
    match char:
        case == CHAR_LIT_TAB:
            return Token(.element, CHAR_TAB, pos - 1)
        case == ord("n"):
            return Token(.element, CHAR_NEWLINE, pos - 1)
        case == ord("r"):
            return Token(.element, CHAR_CR, pos - 1)
        case == ord("f"):
            return Token(.element, CHAR_FF, pos - 1)
        case == ord("v"):
            return Token(.element, CHAR_VT, pos - 1)
        case == ord("a"):
            return Token(.element, CHAR_BEL, pos - 1)
        case == CHAR_ZERO:
            return Token(.element, 0, pos - 1)
        case == CHAR_LIT_SPACE:
            return Token(.space, char, pos - 1)
        case == CHAR_DIGIT:
            return Token(.digit, char, pos - 1)
        case == CHAR_WORD:
            return Token(.word, char, pos - 1)
        case == ord("S"):
            return Token(.not_space, char, pos - 1)
        case == ord("D"):
            return Token(.not_digit, char, pos - 1)
        case == ord("W"):
            return Token(.not_word, char, pos - 1)
        case _:
            pass
    # Punctuation is escaped to be literal, but a letter or a digit asks for
    # something this library lacks. Matching it literally would be silent.
    if (
        _is_digit(char)
        or CHAR_A <= char <= CHAR_Z
        or CHAR_A_UPPER <= char <= CHAR_Z_UPPER
    ):
        raise Error("Unsupported escape '\\", chr(char), "' at index ", pos - 1)
    return Token(.element, char, pos)


def _hex_digit(char: Int) -> Int:
    """Return the value of a hexadecimal digit, or -1."""
    if _is_digit(char):
        return char - CHAR_ZERO
    var lower = char | 0x20
    if CHAR_A <= lower <= ord("f"):
        return lower - CHAR_A + 10
    return -1


def _scan_escape(
    bytes: Span[Byte, _], slash: Int, mut tokens: List[Token], in_class: Bool
) raises -> Int:
    """Scan the escape sequence whose backslash is at `slash`.

    Returns:
        The position of the last byte of the sequence.
    """
    var pos = slash + 1
    if pos >= len(bytes):
        raise Error("Trailing backslash at index ", slash)
    var char = Int(bytes[pos])

    if char == ord("x"):
        var hi = _hex_digit(Int(bytes[pos + 1])) if pos + 2 < len(bytes) else -1
        var lo = _hex_digit(Int(bytes[pos + 2])) if pos + 2 < len(bytes) else -1
        if hi < 0 or lo < 0:
            raise Error("Incomplete escape '\\x' at index ", slash)
        if hi >= 8:
            raise Error("Non-ASCII '\\x' escape at index ", slash)
        tokens.append(Token(.element, hi * 16 + lo, slash))
        return pos + 2

    if (
        char == CHAR_ZERO
        and pos + 1 < len(bytes)
        and _is_digit(Int(bytes[pos + 1]))
    ):
        raise Error("Unsupported octal escape at index ", slash)

    if in_class and char == ord("b"):
        tokens.append(Token(.element, CHAR_BACKSPACE, slash))
    else:
        tokens.append(_escaped_token(char, pos))
    return pos


def _scan_class(
    bytes: Span[Byte, _], start: Int, mut tokens: List[Token]
) raises -> Int:
    """Scan the character class whose `[` is just before `start`.

    Only `^` in first position, unescaped `-` and the closing `]` are special
    here, so everything else becomes a literal or a predefined class.

    Returns:
        The position of the closing bracket.
    """
    var i = start
    if i < len(bytes) and Int(bytes[i]) == CHAR_CIRCUMFLEX:
        tokens.append(Token(.circumflex, CHAR_CIRCUMFLEX, i))
        i += 1
    var first = i
    while i < len(bytes):
        var char = Int(bytes[i])
        if char == CHAR_RIGHT_BRACKET and i > first:
            tokens.append(Token(.right_bracket, char, i))
            return i
        elif char == CHAR_SLASH:
            i = _scan_escape(bytes, i, tokens, in_class=True)
        elif char == CHAR_DASH:
            tokens.append(Token(.dash, char, i))
        else:
            # Includes a `]` in first position, which is a literal
            tokens.append(Token(.element, char, i))
        i += 1
    raise Error("Missing closing ']'.")


def scan(regex: String) raises -> List[Token]:
    """
    Scans the input regex string and returns a list of tokens.

    Args:
        regex: The regular expression string to scan.
    Returns:
        A list of tokens parsed from the regex string.
    """
    var tokens = List[Token](capacity=regex.byte_length())
    var i = 0
    var regex_bytes = regex.as_bytes()

    while i < len(regex_bytes):
        var char = Int(regex_bytes[i])

        if char == CHAR_SLASH:
            i = _scan_escape(regex_bytes, i, tokens, in_class=False)
        elif char == CHAR_CIRCUMFLEX and i == 0:
            tokens.append(Token(.start, char, i))
        else:
            tokens.append(Token(_token_kind(char), char, i))
            if char == CHAR_LEFT_CURLY:
                i = _scan_repetition(regex_bytes, i + 1, tokens)
            elif char == CHAR_LEFT_BRACKET:
                i = _scan_class(regex_bytes, i + 1, tokens)
        i += 1

    return tokens^


def _scan_repetition(
    bytes: Span[Byte, _], start: Int, mut tokens: List[Token]
) raises -> Int:
    """Scan the `n,m}` that follows a `{`.

    Returns:
        The position of the closing brace.
    """
    for i in range(start, len(bytes)):
        var char = Int(bytes[i])
        if char == CHAR_COMMA:
            tokens.append(Token(.comma, char, i))
        elif _is_digit(char):
            tokens.append(Token(.element, char, i))
        elif char == CHAR_RIGHT_CURLY:
            tokens.append(Token(.right_curly_brace, char, i))
            return i
        else:
            raise Error("Bad token at index ", i, ".", chr(char))
    raise Error("Missing closing '}'.")
