from regex.aliases import (
    CHAR_ASTERISK,
    CHAR_CIRCUMFLEX,
    CHAR_COMMA,
    CHAR_DASH,
    CHAR_DIGIT,
    CHAR_WORD,
    CHAR_DOT,
    CHAR_END,
    CHAR_LEFT_BRACKET,
    CHAR_LEFT_CURLY,
    CHAR_LEFT_PAREN,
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
    CHAR_ZERO,
    DIGITS,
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


def _escaped_token(char: Int, pos: Int) -> Token:
    """Build the token for `\\char`, where `char` is at `pos`."""
    # Classes start at the backslash, escaped literals at the literal.
    match char:
        case == CHAR_LIT_TAB:
            return Token(.element, CHAR_TAB, pos - 1)
        case == CHAR_LIT_SPACE:
            return Token(.space, char, pos - 1)
        case == CHAR_DIGIT:
            return Token(.digit, char, pos - 1)
        case == CHAR_WORD:
            return Token(.word, char, pos - 1)
        case _:
            return Token(.element, char, pos)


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
    var escape_found = False
    var regex_bytes = regex.as_bytes()

    while i < len(regex_bytes):
        var char = Int(regex_bytes[i])

        if escape_found:
            tokens.append(_escaped_token(char, i))
            escape_found = False
        elif char == CHAR_SLASH:
            escape_found = True
        elif char == CHAR_CIRCUMFLEX and i == 0:
            tokens.append(Token(.start, char, i))
        else:
            tokens.append(Token(_token_kind(char), char, i))
            if char == CHAR_LEFT_CURLY:
                i = _scan_repetition(regex_bytes, i + 1, tokens)
        i += 1

    return tokens^


def _scan_repetition(
    bytes: Span[Byte, _], start: Int, mut tokens: List[Token]
) raises -> Int:
    """Scan the `n,m}` that follows a `{`.

    Returns:
        The position of the closing brace, or the end of the pattern.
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
    return len(bytes)
