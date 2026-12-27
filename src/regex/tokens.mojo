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
    case word_boundary
    """Token of `\\b`."""
    case not_word_boundary
    """Token of `\\B`."""
    case comma
    """Token of a comma."""
    case left_parenthesis
    """Left parenthesis token."""
    case right_parenthesis
    """Right parenthesis token."""
    case left_curly_brace
    """Left curly brace token."""
    case right_curly_brace
    """Right curly brace token."""
    case left_bracket
    """Left bracket token."""
    case right_bracket
    """Right bracket token."""
    case asterisk
    """Quantifier 'zero or more' token using character '*'."""
    case plus
    """Quantifier 'one or more' token using character '+'."""
    case question_mark
    """Quantifier 'zero or one' token using character '?'."""
    case vertical_bar
    """Token of the or using '|'."""
    case circumflex
    """Token of the negation using '^'."""
    case dash
    """Token of the dash '-'."""


@fieldwise_init
struct Token(ImplicitlyCopyable):
    """A token of the pattern."""

    var type: TokenKind
    """Type of the token."""
    var char: Int
    """The character code associated with this token."""
    var start_pos: Int
    """Position in original pattern where this token starts."""
