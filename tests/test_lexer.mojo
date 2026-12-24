from std.testing import assert_equal, assert_raises, assert_true, TestSuite
from testutils import assert_char_equal

from regex.lexer import scan


from regex.tokens import (
    TokenKind,
    Token,
    ElementToken,
    Comma,
    Start,
    End,
    SpaceToken,
    Dash,
    Wildcard,
    LeftParenthesis,
    RightParenthesis,
    LeftBracket,
    RightBracket,
    LeftCurlyBrace,
    RightCurlyBrace,
    Asterisk,
    Plus,
    QuestionMark,
    VerticalBar,
)


def test_simple_re_lexing() raises:
    var tokens = scan("a")
    assert_char_equal(tokens[0].char, "a")
    assert_equal(tokens[0].type, TokenKind.element)


def test_escaping_char() raises:
    var tokens = scan("a\\\\a\\\\t\\.")
    assert_equal(tokens[1].type, TokenKind.element)
    assert_char_equal(tokens[1].char, "\\")


def test_escaping_get_tab() raises:
    var tokens = scan("a\\-\\t")
    assert_equal(tokens[2].type, TokenKind.element)
    assert_char_equal(tokens[2].char, "\t")


def test_escaping_wildcard() raises:
    var tokens = scan("\\.")
    assert_equal(tokens[0].type, TokenKind.element)
    assert_char_equal(tokens[0].char, ".")


def test_get_comma() raises:
    var tokens = scan("a{3,5}")
    assert_equal(tokens[3].type, TokenKind.comma)


def test_comma_is_element() raises:
    var tokens = scan("a,")
    assert_equal(tokens[1].type, TokenKind.element)


def test_match_start() raises:
    var tokens = scan("^a")
    assert_equal(tokens[0].type, TokenKind.start)


def test_match_end() raises:
    var tokens = scan("fdsad\\$cs$")
    assert_equal(tokens[len(tokens) - 1].type, TokenKind.end)


def test_fail_curly() raises:
    with assert_raises():
        _ = scan("advfe{a}")


def test_lexer_1() raises:
    var tokens = scan("-\\\\/\\s~")
    assert_equal(len(tokens), 5)
    assert_equal(tokens[0].type, TokenKind.dash)
    assert_equal(tokens[1].type, TokenKind.element)
    assert_equal(tokens[2].type, TokenKind.element)
    assert_equal(tokens[3].type, TokenKind.space)
    assert_equal(tokens[4].type, TokenKind.element)


def test_wildcard_lexing() raises:
    var tokens = scan(".")
    assert_equal(tokens[0].type, TokenKind.wildcard)
    assert_char_equal(tokens[0].char, ".")


def test_parenthesis_lexing() raises:
    var tokens = scan("()")
    assert_equal(tokens[0].type, TokenKind.left_parenthesis)
    assert_equal(tokens[1].type, TokenKind.right_parenthesis)


def test_bracket_lexing() raises:
    var tokens = scan("[a]")
    assert_equal(tokens[0].type, TokenKind.left_bracket)
    assert_equal(tokens[1].type, TokenKind.element)
    assert_equal(tokens[2].type, TokenKind.right_bracket)


def test_curly_brace_lexing() raises:
    var tokens = scan("{1}")
    assert_equal(tokens[0].type, TokenKind.left_curly_brace)
    assert_equal(tokens[1].type, TokenKind.element)
    assert_equal(tokens[2].type, TokenKind.right_curly_brace)


def test_quantifiers_lexing() raises:
    var tokens = scan("*+?")
    assert_equal(tokens[0].type, TokenKind.asterisk)
    assert_equal(tokens[1].type, TokenKind.plus)
    assert_equal(tokens[2].type, TokenKind.question_mark)


def test_vertical_bar_lexing() raises:
    var tokens = scan("|")
    assert_equal(tokens[0].type, TokenKind.vertical_bar)


def test_dash_lexing() raises:
    var tokens = scan("-")
    assert_equal(tokens[0].type, TokenKind.dash)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
