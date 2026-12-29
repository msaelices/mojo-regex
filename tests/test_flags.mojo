from std.testing import assert_equal, assert_raises, TestSuite

from regex import captures, comptime_regex, find_iter, full_match, search, sub


def _all(pattern: String, text: String) raises -> String:
    """Join the matches with a `|` after each."""
    var out = String()
    for m in find_iter(pattern, text):
        out.write(m.get_match_text(), "|")
    return out^


def test_ignore_case() raises:
    assert_equal(_all("(?i)hello", "Hello HELLO help"), "Hello|HELLO|")
    assert_equal(_all("(?i)[a-c]+", "abCD"), "abC|")
    assert_equal(_all("(?i)[^a]", "aAb"), "b|")
    assert_equal(_all("(?i)[X-c]+", "xYz[A_d"), "xYz[A_|")
    assert_equal(_all("(?i)\\x41\\u0062", "aB"), "aB|")
    assert_equal(_all("(?i)a-1", "A-1"), "A-1|")
    assert_equal(_all("(?i)k@", "K@ k@ [@"), "K@|k@|")
    # Only ASCII letters have two cases
    assert_equal(_all("(?i)ñ", "ñÑ"), "ñ|")


def test_multiline() raises:
    assert_equal(_all("(?m)^\\w+$", "ab\nc d\nef"), "ab|ef|")
    assert_equal(_all("(?m)^a", "a\nba\na"), "a|a|")
    assert_equal(_all("(?m)a$", "ab\na\na"), "a|a|")
    assert_equal(_all("(?m)a\\n^b", "a\nb"), "a\nb|")
    assert_equal(_all("(?m)a$\\n", "a\n"), "a\n|")
    assert_equal(_all("(?m)^$", "a\n\nb"), "|")
    assert_equal(_all("(?m)\\bfoo\\b$", "foo bar\na foo"), "foo|")
    assert_equal(sub("(?m)^", "> ", "x\ny\n"), "> x\n> y\n> ")
    # They keep their meaning
    assert_equal(_all("(?m)\\Aa", "a\na"), "a|")
    assert_equal(_all("(?m)a\\Z", "a\na"), "a|")
    assert_equal(search("(?m)a\\Z", "a\na").value().start_idx, 2)


def test_multiline_is_off_by_default() raises:
    assert_equal(_all("^a", "a\na"), "a|")
    assert_equal(search("a$", "a\na").value().start_idx, 2)


def test_multiline_captures() raises:
    guard case .some(m) = captures(
        "(?m)^(\\w+)=(\\w*)$", "# x\na=1 2\nb=2"
    ) else:
        raise Error("no match")
    assert_equal(m.group(1).value(), "b")
    assert_equal(m.group(2).value(), "2")


def test_dot_all() raises:
    assert_equal(_all("(?s)a.b", "a\nb"), "a\nb|")
    assert_equal(_all("(?s)a.*", "xa\nb\n"), "a\nb\n|")
    assert_equal(_all("(?s).*b", "a\nb\nc"), "a\nb|")
    assert_equal(full_match("(?s).*", "a\nb").value().end_idx, 3)
    assert_equal(_all("a.b", "a\nb"), "")


def test_several_flags() raises:
    assert_equal(_all("(?im)^a.b$", "A.B\naxb"), "A.B|axb|")
    assert_equal(_all("(?i)(?s)a.b", "A\nB"), "A\nB|")
    assert_equal(_all("(?#why)(?i)a", "A"), "A|")


def test_flags_for_a_group() raises:
    assert_equal(_all("a(?i:b)c", "aBc aBC abc"), "aBc|abc|")
    assert_equal(_all("(?i)a(?-i:b)", "Ab AB ab"), "Ab|ab|")
    assert_equal(_all("(?i:a|b)+c", "aBc aBC"), "aBc|")
    assert_equal(_all("(?s:.)b.", "\nb\nbx"), "\nbx|")
    assert_equal(_all("(?m:^)a", "a\na"), "a|a|")
    assert_equal(_all("(?i-s:a.)b", "A\nb Axb"), "Axb|")
    # They are not capture groups
    guard case .some(m) = captures("(?i:a)(b)", "Ab") else:
        raise Error("no match")
    assert_equal(len(m.groups()), 1)
    assert_equal(m.group(1).value(), "b")


def test_flags_at_compile_time() raises:
    assert_equal(len(comptime_regex.find_all["(?i)ab"]("AB ab")), 2)
    assert_equal(len(comptime_regex.find_all["(?m)^a"]("a\na")), 2)


def test_bad_flags_raise() raises:
    var patterns: List[String] = [
        "a(?i)b",
        "(a(?i)b)",
        "(?x)a",
        "(?ix)a",
        "(?-i)a",
        "(?i-:a)",
        "(?-:a)",
        "(?i-i:a)",
        "(?i--m:a)",
        "(?i",
        "(?i:a",
        "(?i)*",
        "(?m)^*",
    ]
    for pattern in patterns:
        with assert_raises():
            _ = search(pattern, "a")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
