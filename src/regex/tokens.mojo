from regex.aliases import (
    DIGITS,
    CHAR_LIT_TAB,
    CHAR_LIT_SPACE,
    CHAR_DIGIT,
    CHAR_WORD,
    CHAR_COLON,
    CHAR_DOT,
    CHAR_SLASH,
    CHAR_LEFT_PAREN,
    CHAR_RIGHT_PAREN,
    CHAR_LEFT_BRACKET,
    CHAR_RIGHT_BRACKET,
    CHAR_LEFT_CURLY,
    CHAR_RIGHT_CURLY,
    CHAR_CIRCUMFLEX,
    CHAR_VERTICAL_BAR,
    CHAR_DASH,
    CHAR_COMMA,
    CHAR_ASTERISK,
    CHAR_PLUS,
    CHAR_QUESTION_MARK,
    CHAR_END,
    CHAR_ZERO,
    CHAR_NINE,
    CHAR_A,
    CHAR_Z,
    CHAR_A_UPPER,
    CHAR_Z_UPPER,
    CHAR_NEWLINE,
)


enum TokenKind(Writable):
    """The kind of a lexer token."""

    case element
    """Token that are not associated to special meaning."""
    case wildcard
    """Token using "." as wildcard."""
    case space
    """Token of a space."""
    case digit
    """Token of a digit."""
    case word
    """Token of a word character."""
    case not_space
    """Token of anything but a space."""
    case not_digit
    """Token of anything but a digit."""
    case not_word
    """Token of anything but a word character."""
    case start
    """Token of match start."""
    case end
    """Token of match end."""
    case escape
    """Token of the escape character."""
    case comma
    """Token of a comma."""
    case parenthesis
    """Token of a parenthesis."""
    case left_parenthesis
    """Left parenthesis token."""
    case right_parenthesis
    """Right parenthesis token."""
    case curly_brace
    """Curly brace token."""
    case left_curly_brace
    """Left curly brace token."""
    case right_curly_brace
    """Right curly brace token."""
    case bracket
    """Brackets token."""
    case left_bracket
    """Left bracket token."""
    case right_bracket
    """Right bracket token."""
    case quantifier
    """Quantifier token."""
    case zero_or_more
    """Quantifier 'zero or more' token."""
    case one_or_more
    """Quantifier 'one or more' token."""
    case zero_or_one
    """Quantifier 'zero or one' token."""
    case asterisk
    """Quantifier 'zero or more' token using character '*'."""
    case plus
    """Quantifier 'one or more' token using character '+'."""
    case question_mark
    """Quantifier 'zero or one' token using character '?'."""
    case or_token
    """Token of the or."""
    case vertical_bar
    """Token of the or using '|'."""
    case not_token
    """Token of the negation."""
    case circumflex
    """Token of the negation using '^'."""
    case dash
    """Token of the dash '-'."""


struct Token(Boolable, Equatable, ImplicitlyCopyable, Movable):
    """Token struct."""

    var type: TokenKind
    """Type of the token (e.g., ELEMENT, WILDCARD, DIGIT, etc.)."""
    var char: Int
    """The character code associated with this token."""
    var start_pos: Int
    """Position in original pattern where this token starts."""

    def __init__(out self, type: TokenKind):
        var char: Int
        match type:
            case .wildcard:
                char = CHAR_DOT
            case .word:
                char = CHAR_WORD
            case .start:
                char = CHAR_CIRCUMFLEX
            case .end:
                char = CHAR_END
            case .escape:
                char = CHAR_SLASH
            case .comma:
                char = CHAR_COMMA
            case .left_parenthesis:
                char = CHAR_LEFT_PAREN
            case .right_parenthesis:
                char = CHAR_RIGHT_PAREN
            case .left_curly_brace:
                char = CHAR_LEFT_CURLY
            case .right_curly_brace:
                char = CHAR_RIGHT_CURLY
            case .left_bracket:
                char = CHAR_LEFT_BRACKET
            case .right_bracket:
                char = CHAR_RIGHT_BRACKET
            case .asterisk:
                char = CHAR_ASTERISK
            case .plus:
                char = CHAR_PLUS
            case .question_mark:
                char = CHAR_QUESTION_MARK
            case .vertical_bar:
                char = CHAR_VERTICAL_BAR
            case .circumflex:
                char = CHAR_CIRCUMFLEX
            case .dash:
                char = CHAR_DASH
            case .or_token:
                char = CHAR_VERTICAL_BAR
            case _:
                char = 0  # Null codepoint
        self.type = type
        self.char = char
        self.start_pos = 0  # Default to 0, will be set by lexer

    def __init__(out self, type: TokenKind, char: Int):
        """Initialize a Token with a specific type and character.
        Args:
            type: The type of the token.
            char: The character associated with the token.
        """
        self.type = type
        self.char = char
        self.start_pos = 0  # Default to 0, will be set by lexer

    def __init__(out self, type: TokenKind, char: Int, start_pos: Int):
        """Initialize a Token with a specific type, character and position.
        Args:
            type: The type of the token.
            char: The character associated with the token.
            start_pos: Position in original pattern where this token starts.
        """
        self.type = type
        self.char = char
        self.start_pos = start_pos

    def __eq__(self, other: Self) -> Bool:
        """Equality operator for Token."""
        return self.type == other.type and self.char == other.char

    def __ne__(self, other: Self) -> Bool:
        """Inequality operator for Token."""
        return not self.__eq__(other)

    def __bool__(self: Self) -> Bool:
        """Boolean conversion for Token."""
        return self.type != .element or self.char != Int(0)

    def __as_bool__(self) -> Bool:
        """Get the boolean representation of the value.

        Returns:
            The boolean representation of the value.
        """
        return self.__bool__()


@always_inline
def Asterisk() -> Token:
    """Quantifier 'zero or more' token using character '*'."""
    return Token(TokenKind.asterisk)


@always_inline
def Wildcard() -> Token:
    """Token using '.' as wildcard."""
    return Token(TokenKind.wildcard)


@always_inline
def NotToken(char: Int) -> Token:
    """Token of the negation."""
    return Token(TokenKind.not_token, char=char)


@always_inline
def StartToken(char: Int) -> Token:
    """Token of match start."""
    return Token(TokenKind.start, char=char)


@always_inline
def Start() -> Token:
    """Token using '^' to match start."""
    return Token(TokenKind.start)


@always_inline
def EndToken(char: Int) -> Token:
    """Token of match end."""
    return Token(TokenKind.end, char=char)


@always_inline
def End() -> Token:
    """Token using '$' to match end."""
    return Token(TokenKind.end)


@always_inline
def Escape() -> Token:
    """Token of the escape character."""
    return Token(TokenKind.escape)


@always_inline
def Comma() -> Token:
    """Token of a comma."""
    return Token(TokenKind.comma)


@always_inline
def LeftParenthesis() -> Token:
    """Left parenthesis token."""
    return Token(TokenKind.left_parenthesis)


@always_inline
def RightParenthesis() -> Token:
    """Right parenthesis token."""
    return Token(TokenKind.right_parenthesis)


@always_inline
def LeftCurlyBrace() -> Token:
    """Left curly brace token."""
    return Token(TokenKind.left_curly_brace)


@always_inline
def RightCurlyBrace() -> Token:
    """Right curly brace token."""
    return Token(TokenKind.right_curly_brace)


@always_inline
def LeftBracket() -> Token:
    """Left bracket token."""
    return Token(TokenKind.left_bracket)


@always_inline
def RightBracket() -> Token:
    """Right bracket token."""
    return Token(TokenKind.right_bracket)


@always_inline
def ZeroOrMore(char: Int) -> Token:
    """Quantifier 'zero or more' token."""
    return Token(type=TokenKind.zero_or_more, char=char)


@always_inline
def OneOrMore(char: Int) -> Token:
    """Quantifier 'one or more' token."""
    return Token(type=TokenKind.one_or_more, char=char)


@always_inline
def ZeroOrOne(char: Int) -> Token:
    """Quantifier 'zero or one' token."""
    return Token(type=TokenKind.zero_or_one, char=char)


@always_inline
def Plus() -> Token:
    """Quantifier 'one or more' token using character '+'."""
    return Token(TokenKind.plus)


@always_inline
def QuestionMark() -> Token:
    """Quantifier 'zero or one' token using character '?'."""
    return Token(TokenKind.question_mark)


@always_inline
def OrToken(char: Int) -> Token:
    """Token of the or."""
    return Token(type=TokenKind.or_token, char=char)


@always_inline
def VerticalBar() -> Token:
    """Token of the or using '|'."""
    return Token(TokenKind.vertical_bar)


@always_inline
def Circumflex() -> Token:
    """Token of the negation using '^'."""
    return Token(TokenKind.circumflex)


@always_inline
def Dash() -> Token:
    """Token of the dash '-'."""
    return Token(TokenKind.dash)


@always_inline
def ElementToken(char: Int) -> Token:
    """Token that are not associated to special meaning."""
    return Token(type=TokenKind.element, char=char)


@always_inline
def SpaceToken(char: Int) -> Token:
    """Token of a space."""
    return Token(type=TokenKind.space, char=char)


@always_inline
def DigitToken(char: Int) -> Token:
    """Token of a digit."""
    return Token(type=TokenKind.digit, char=char)


@always_inline
def WordToken(char: Int) -> Token:
    """Token of a word character."""
    return Token(type=TokenKind.word, char=char)
