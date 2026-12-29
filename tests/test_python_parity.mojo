"""Cases where the result used to differ from Python's `re` silently."""

from std.testing import assert_equal, assert_raises, TestSuite

from regex import find_all, match_first, sub


def _all(pattern: String, text: String) raises -> String:
    """Return the matches, each one followed by a `|`."""
    var out = String()
    var matches = find_all(pattern, text)
    for i in range(len(matches)):
        out += matches[i].get_match_text()
        out += "|"
    return out


def test_escapes() raises:
    assert_equal(_all("\\n", "a\nb"), "\n|")
    assert_equal(_all("\\x41+", "xAA41"), "AA|")
    assert_equal(_all("\\s", "\v"), "\v|")


def test_unicode_escapes() raises:
    assert_equal(_all("\\u0061+", "aab"), "aa|")
    assert_equal(_all("\\u00f1+", "xññ"), "ññ|")
    assert_equal(_all("\\u20ac", "5€"), "€|")
    assert_equal(_all("\\U0001F600{2}", "😀😀😀"), "😀😀|")
    assert_equal(_all("\\u002e", "a."), ".|")
    assert_equal(_all("[\\u0061-\\u0063]+", "xabcd"), "abc|")


def test_octal_escapes() raises:
    assert_equal(_all("\\101+", "xAA"), "AA|")
    assert_equal(_all("\\0601", "01"), "01|")
    assert_equal(_all("\\08", "\08"), "\08|")
    assert_equal(_all("\\1011", "A1"), "A1|")
    assert_equal(_all("[\\101-\\103]+", "xABCD"), "ABC|")
    assert_equal(_all("[\\60\\7]", "0"), "0|")


def test_text_anchors() raises:
    assert_equal(_all("\\Aa", "aa"), "a|")
    assert_equal(_all("a\\Z", "aa"), "a|")
    assert_equal(_all("a\\Z", "a\n"), "")
    assert_equal(_all("\\Aa|b\\Z", "aabb"), "a|b|")


def test_comments() raises:
    assert_equal(_all("a(?#one)b", "ab"), "ab|")
    assert_equal(_all("a(?#(|[)+", "aa"), "aa|")
    assert_equal(_all("(?#x)", "a"), "||")
    assert_equal(_all("[(?#]", "#"), "#|")
    assert_equal(_all("\\(?#a", "(#a #a"), "(#a|#a|")


def test_escapes_in_class() raises:
    assert_equal(_all("[^\\d]+", "ab12cd"), "ab|cd|")
    assert_equal(_all("[\\d-]+", "1-2 a"), "1-2|")
    assert_equal(_all("[\\^a]", "^b"), "^|")
    assert_equal(_all("[\\]a]+", "]a["), "]a|")


def test_negated_predefined_classes() raises:
    assert_equal(_all("\\D+", "ab12c-"), "ab|c-|")
    assert_equal(_all("\\W", "a_1 -"), " |-|")
    assert_equal(_all("\\S+", "ab \t\nc,d"), "ab|c,d|")
    assert_equal(_all("\\S+", "año ñ"), "año|ñ|")
    assert_equal(_all("\\D{2}$", "1abc"), "bc|")
    assert_equal(sub("(\\S+)=(\\S+)", "\\2=\\1", "a=1 b=2"), "1=a 2=b")


def test_negated_predefined_classes_in_class() raises:
    assert_equal(_all("[\\D]+", "a1ñ"), "a|ñ|")
    assert_equal(_all("[\\D5]+", "a5b6"), "a5b|")
    assert_equal(_all("[^\\W]+", "ab_1 ñ"), "ab_1|")
    assert_equal(_all("[^\\S\\n]+", "a \t\n b"), " \t| |")
    assert_equal(_all("[^\\D1-9]", "a10"), "0|")
    assert_equal(_all("[\\s\\S]+", "a\nñ"), "a\nñ|")
    assert_equal(_all("[^\\s\\S]", "a\nñ"), "")


def test_non_greedy_quantifiers() raises:
    assert_equal(_all("<.+?>", "<a><b>"), "<a>|<b>|")
    assert_equal(_all("a*?b", "aab b"), "aab|b|")
    assert_equal(_all("a+?", "aaa"), "a|a|a|")
    assert_equal(_all("ab??", "ab"), "a|")
    assert_equal(_all("ab??c", "abc"), "abc|")
    assert_equal(_all("a{2,3}?", "aaaaa"), "aa|aa|")
    assert_equal(_all("a{2}?", "aaaa"), "aa|aa|")
    assert_equal(_all("(?:ab)+?", "abab"), "ab|ab|")
    assert_equal(_all("a+?$", "aaa"), "aaa|")
    assert_equal(_all(".*?\\n", "ab\nc\n"), "ab\n|c\n|")
    assert_equal(_all("x.*?", "xab"), "x|")
    assert_equal(_all(".*?ab", "abab"), "ab|ab|")


def test_non_greedy_groups() raises:
    assert_equal(sub("(a+?)(a*)", "<\\1|\\2>", "aaa"), "<a|aa>")
    assert_equal(sub('"(.*?)"', "<\\1>", '"a" "b"'), "<a> <b>")


def _match_lengths(pattern: String, text: String) raises -> String:
    var out = String()
    var matches = find_all(pattern, text)
    for i in range(len(matches)):
        out.write(matches[i].end_idx - matches[i].start_idx, "|")
    return out^


def test_big_patterns() raises:
    var text = String("ab" * 5000, "c")
    assert_equal(_match_lengths("(?:ab){5000}c", text), "10001|")
    assert_equal(_match_lengths("(?:ab){5000}c+?", text), "10001|")
    assert_equal(_match_lengths("\\b(?:ab){5000}c\\b", text), "10001|")
    assert_equal(_match_lengths("[ab]{0,9000}?c", text), "9001|")
    # Every thread is live at once, and following them is 9,000 splits deep
    assert_equal(_match_lengths("(?:a??){9000}b", "aaab"), "4|")


def test_more_states_than_the_cache_holds() raises:
    var text = String(" ", "a" * 80000, "b")
    assert_equal(_match_lengths("a{40000}", text), "40000|40000|")
    assert_equal(_match_lengths("\\ba{40000}(?:a{40000})?b", text), "80001|")
    assert_equal(_match_lengths("^a{40000}", text), "")


def test_word_boundaries() raises:
    assert_equal(_all("\\bcat\\b", "cat concat cats cat"), "cat|cat|")
    assert_equal(_all("\\b\\w+\\b", "ab, c_1!"), "ab|c_1|")
    assert_equal(_all("\\w+\\b", "ab cd"), "ab|cd|")
    assert_equal(_all("\\Bat\\b", "at cat cats"), "at|")
    assert_equal(_all("a\\B", "ab a"), "a|")
    assert_equal(_all("\\b", "ab c"), "||||")
    assert_equal(_all("\\b\\ba", "a ba"), "a|")
    assert_equal(_all("\\b", ""), "")
    assert_equal(_all("a$\\b", "ba"), "a|")
    assert_equal(_all("\\b^a", "a a"), "a|")
    assert_equal(_all("(?:\\ba|b)+", "ab ba"), "ab|b|")


def test_word_boundary_priority() raises:
    assert_equal(_all("ab\\b|a", "ab abc"), "ab|a|")
    assert_equal(_all("a\\b|ab", "ab a"), "ab|a|")
    assert_equal(_all("a+?\\b", "aaa"), "aaa|")


def test_sub_with_word_boundaries() raises:
    assert_equal(sub("\\b(\\w)(\\w*)\\b", "\\2\\1", "ab cde"), "ba dec")
    assert_equal(sub("\\b", "|", "ab c"), "|ab| |c|")


def test_special_characters_in_class() raises:
    assert_equal(_all("[a|b]+", "a|b"), "a|b|")
    assert_equal(_all("[(]", "(a"), "(|")
    assert_equal(_all("[]a]+", "]a["), "]a|")


def test_dash_is_not_a_member_of_ranges() raises:
    assert_equal(_all("[a-zA-Z0-9._%]+x", "a-bx"), "bx|")


def test_quantifier_applies_to_one_element() raises:
    assert_equal(_all("ab*", "abbab"), "abb|ab|")
    assert_equal(_all("ab?", "b"), "")


def test_quantified_group() raises:
    assert_equal(_all("(ab)+", "ababab"), "ababab|")
    assert_equal(_all("\\d{3,}", "12 1234"), "1234|")


def test_anchors() raises:
    assert_equal(_all("^\\w", "ab"), "a|")
    assert_equal(_all("\\w$", "ab"), "b|")
    assert_equal(_all("a|^b", "bba"), "b|a|")
    assert_equal(_all("(^a)", "aa"), "a|")


def test_dotstar_stops_at_newline() raises:
    assert_equal(_all(".*", "ab\ncd"), "ab||cd||")


def test_alternation_prefers_the_first_branch() raises:
    assert_equal(_all("a|ab", "ab"), "a|")
    assert_equal(_all("ab|a", "ab"), "ab|")


def test_matches_do_not_overlap() raises:
    assert_equal(_all("aa", "aaaaa"), "aa|aa|")


def test_quantified_non_ascii_character() raises:
    assert_equal(_all("ñ+", "ñññ a"), "ñññ|")


def test_big_pattern() raises:
    assert_equal(
        _all("(?:a|b){600}c", String("ab" * 300, "c")), String("ab" * 300, "c|")
    )


def test_sub_with_empty_matches() raises:
    assert_equal(sub("$", "#", "abc"), "abc#")
    assert_equal(sub("x*", "-", ""), "-")
    assert_equal(sub("x*", "-", "abc"), "-a-b-c-")


def test_sub_with_groups() raises:
    assert_equal(sub("(b)-?", "<\\1>", "xb-b"), "x<b><b>")
    assert_equal(sub("(\\d)-?(\\d)", "\\2\\1", "1-2 34"), "21 43")
    assert_equal(sub("^(\\d{2})", "<\\1>", "1234"), "<12>34")
    assert_equal(sub("(a|b)+", "<\\1>", "abx"), "<b>x")
    assert_equal(sub("(a)|b", "<\\1>", "ab"), "<a><>")


def test_unsupported_syntax_raises() raises:
    var patterns: List[String] = [
        "(a)\\1",
        "(?i)a",
        "(?P<>a)",
        "(?P<1n>a)",
        "(?P<a-b>a)",
        "(?P<\\x41>a)",
        "(?P=n)",
        "(?<!a)b",
        "a(?=b)",
        "(?<=a)b",
        "a++",
        "[áé]",
        "\\xe9",
    ]
    for pattern in patterns:
        with assert_raises(
            contains="Unsupported" if pattern != "\\xe9" else "Non-ASCII"
        ):
            _ = find_all(pattern, "a")


def test_invalid_patterns_raise() raises:
    var patterns: List[String] = [
        "*a",
        "\\A*",
        "\\Z+",
        "[\\A]",
        "[\\Z]",
        "[\\8]",
        "\\u12",
        "\\u12g4",
        "\\U0001F60",
        "\\ud800",
        "\\U00110000",
        "\\400",
        "[\\200]",
        "[\\u00f1]",
        "a(?#x",
        "(?#x)*",
        "a+(?#x)?",
        "((?#x)?:a)",
        "((?#x)?P<n>a)",
        "(?(?#x):a)",
        "(?P<n>a",
        "(?P<n>*a)",
        "(?P<n>a)(?P<n>b)",
        "(?P",
        "(?",
        "(?<",
        "a**",
        "a+??",
        "a*?+",
        "a|*",
        "^*",
        "\\b+",
        "[\\B]",
        "a{2,1}",
        "a{}",
        "a{2",
        "[z-a]",
        "[\\d-a]",
        "[\\D-a]",
        "[a-\\W]",
        "a\\",
        "\\x4",
    ]
    for pattern in patterns:
        with assert_raises():
            _ = find_all(pattern, "a")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
