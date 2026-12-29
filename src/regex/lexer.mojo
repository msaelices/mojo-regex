from regex.aliases import char
from regex.tokens import Token, TokenKind


@always_inline
def _is_digit(ch: Int) -> Bool:
    return ch >= char["0"] and ch <= char["9"]


def _token_kind(c: Int) -> TokenKind:
    """Classify an unescaped pattern byte."""
    match c:
        case == char["."]:
            return .wildcard
        case == char["("]:
            return .left_parenthesis
        case == char[")"]:
            return .right_parenthesis
        case == char["["]:
            return .left_bracket
        case == char["]"]:
            return .right_bracket
        case == char["{"]:
            return .left_curly_brace
        case == char["}"]:
            return .right_curly_brace
        case == char["-"]:
            return .dash
        case == char["^"]:
            return .circumflex
        case == char["$"]:
            return .end
        case == char["?"]:
            return .question_mark
        case == char["*"]:
            return .asterisk
        case == char["+"]:
            return .plus
        case == char["|"]:
            return .vertical_bar
        case _:
            return .element


def _escaped_token(c: Int, pos: Int) raises -> Token:
    """Build the token for `\\c`, where `c` is at `pos`."""
    # Classes start at the backslash, escaped literals at the literal.
    match c:
        case == char["t"]:
            return Token(.element, char["\t"], pos - 1)
        case == char["n"]:
            return Token(.element, char["\n"], pos - 1)
        case == char["r"]:
            return Token(.element, char["\r"], pos - 1)
        case == char["f"]:
            return Token(.element, char["\f"], pos - 1)
        case == char["v"]:
            return Token(.element, char["\v"], pos - 1)
        case == char["a"]:
            return Token(.element, char["\a"], pos - 1)
        case == char["s"]:
            return Token(.space, c, pos - 1)
        case == char["d"]:
            return Token(.digit, c, pos - 1)
        case == char["w"]:
            return Token(.word, c, pos - 1)
        case == char["S"]:
            return Token(.not_space, c, pos - 1)
        case == char["D"]:
            return Token(.not_digit, c, pos - 1)
        case == char["W"]:
            return Token(.not_word, c, pos - 1)
        case == char["b"]:
            return Token(.word_boundary, c, pos - 1)
        case == char["B"]:
            return Token(.not_word_boundary, c, pos - 1)
        case == char["A"]:
            return Token(.start, c, pos - 1)
        case == char["Z"]:
            return Token(.end, c, pos - 1)
        case _:
            pass
    # Punctuation is escaped to be literal, but a letter or a digit asks for
    # something this library lacks. Matching it literally would be silent.
    if (
        _is_digit(c)
        or char["a"] <= c <= char["z"]
        or char["A"] <= c <= char["Z"]
    ):
        raise Error("Unsupported escape '\\", chr(c), "' at index ", pos - 1)
    return Token(.element, c, pos)


def _hex_digit(c: Int) -> Int:
    """Return the value of a hexadecimal digit, or -1."""
    if _is_digit(c):
        return c - char["0"]
    var lower = c | 0x20
    if char["a"] <= lower <= char["f"]:
        return lower - char["a"] + 10
    return -1


def _octal_length(digits: Span[Byte, _], in_class: Bool) -> Int:
    """Count the digits of an octal escape, or return 0 if it is not one.

    Follows Python: `\\0` takes up to two more digits. The rest need three, as
    they would be references to groups, except in a class.
    """
    var length = 0
    while length < min(3, len(digits)) and (
        char["0"] <= Int(digits[length]) <= char["7"]
    ):
        length += 1
    if in_class or length == 3 or (length > 0 and Int(digits[0]) == char["0"]):
        return length
    return 0


def _scan_unicode_escape(
    bytes: Span[Byte, _], slash: Int, mut tokens: List[Token]
) raises -> Int:
    """Scan the `\\uXXXX` or `\\UXXXXXXXX` whose backslash is at `slash`.

    Returns:
        The position of the last byte of the sequence.
    """
    var end = slash + (6 if Int(bytes[slash + 1]) == char["u"] else 10)
    var value = 0
    for i in range(slash + 2, end):
        var digit = _hex_digit(Int(bytes[i])) if i < len(bytes) else -1
        if digit < 0:
            raise Error("Incomplete unicode escape at index ", slash)
        value = value * 16 + digit
    _append_character(value, slash, tokens)
    return end - 1


def _append_character(value: Int, slash: Int, mut tokens: List[Token]) raises:
    """Add the tokens of an escaped character, one for each of its bytes."""
    guard case .some(codepoint) = Codepoint.from_u32(UInt32(value)) else:
        raise Error("Bad character in the escape at index ", slash)
    for byte in String(codepoint).as_bytes():
        tokens.append(Token(.element, Int(byte), slash))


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
    var c = Int(bytes[pos])

    if c == char["x"]:
        var hi = _hex_digit(Int(bytes[pos + 1])) if pos + 2 < len(bytes) else -1
        var lo = _hex_digit(Int(bytes[pos + 2])) if pos + 2 < len(bytes) else -1
        if hi < 0 or lo < 0:
            raise Error("Incomplete escape '\\x' at index ", slash)
        _append_character(hi * 16 + lo, slash, tokens)
        return pos + 2

    if c == char["u"] or c == char["U"]:
        return _scan_unicode_escape(bytes, slash, tokens)

    var octal_length = _octal_length(bytes[pos:], in_class)
    if octal_length > 0:
        var value = 0
        for digit in bytes[pos : pos + octal_length]:
            value = value * 8 + Int(digit) - char["0"]
        if value >= 256:
            raise Error("Octal escape bigger than 0o377 at index ", slash)
        _append_character(value, slash, tokens)
        return pos + octal_length - 1

    if in_class and c == char["b"]:
        tokens.append(Token(.element, char["\b"], slash))
    else:
        tokens.append(_escaped_token(c, pos))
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
    if i < len(bytes) and Int(bytes[i]) == char["^"]:
        tokens.append(Token(.circumflex, char["^"], i))
        i += 1
    var first = i
    while i < len(bytes):
        var c = Int(bytes[i])
        if c == char["]"] and i > first:
            tokens.append(Token(.right_bracket, c, i))
            return i
        elif c == char["\\"]:
            i = _scan_escape(bytes, i, tokens, in_class=True)
        elif c == char["-"]:
            tokens.append(Token(.dash, c, i))
        else:
            # Includes a `]` in first position, which is a literal
            tokens.append(Token(.element, c, i))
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
        var c = Int(regex_bytes[i])

        if c == char["\\"]:
            i = _scan_escape(regex_bytes, i, tokens, in_class=False)
        elif (
            c == char["("]
            and i + 2 < len(regex_bytes)
            and Int(regex_bytes[i + 1]) == char["?"]
            and Int(regex_bytes[i + 2]) == char["#"]
        ):
            var start = i
            while i < len(regex_bytes) and Int(regex_bytes[i]) != char[")"]:
                i += 1
            if i == len(regex_bytes):
                raise Error("Missing ')' of the comment at index ", start)
        elif c == char["^"] and i == 0:
            tokens.append(Token(.start, c, i))
        else:
            tokens.append(Token(_token_kind(c), c, i))
            if c == char["{"]:
                i = _scan_repetition(regex_bytes, i + 1, tokens)
            elif c == char["["]:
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
        var c = Int(bytes[i])
        if c == char[","]:
            tokens.append(Token(.comma, c, i))
        elif _is_digit(c):
            tokens.append(Token(.element, c, i))
        elif c == char["}"]:
            tokens.append(Token(.right_curly_brace, c, i))
            return i
        else:
            raise Error("Bad token at index ", i, ".", chr(c))
    raise Error("Missing closing '}'.")
