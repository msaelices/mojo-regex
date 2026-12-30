from std.testing import (
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
    TestSuite,
)

from regex import (
    Captures,
    captures_iter,
    escape,
    find_all,
    find_iter,
    full_match,
    sub,
    subn,
)
from regex.matcher import CompiledRegex, clear_regex_cache


def test_full_match() raises:
    var cases: List[Tuple[String, String, Bool]] = [
        ("\\d+", "123", True),
        ("\\d+", "123a", False),
        ("\\d+", "a123", False),
        # The first alternative matches, but only the second gets to the end
        ("a|ab", "ab", True),
        ("(a|ab)(c|bcd)", "abcd", True),
        ("a+?", "aaa", True),
        ("a*?b??", "aab", True),
        ("hello", "hello", True),
        ("hello", "hello!", False),
        (".*", "abc", True),
        (".*", "a\nb", False),
        ("", "", True),
        ("", "a", False),
        ("^a$", "a", True),
        ("a$|ab", "ab", True),
        ("\\ba|ab\\b", "ab", True),
    ]
    for case_ in cases:
        # The second time, everything is already compiled
        for _ in range(2):
            var found = full_match(case_[0], case_[1])
            assert_equal(Bool(found), case_[2], case_[0])
            if case .some(m) = found:
                assert_equal(m.get_match_text(), case_[1])


def test_full_match_from_a_position() raises:
    var regex = CompiledRegex("a|ab")
    assert_true(regex.full_match("xab", 1))
    assert_false(regex.full_match("xab"))
    assert_false(regex.full_match("xab", 4))
    assert_false(CompiledRegex("a*").full_match("a", 2))


def test_full_match_in_a_copy() raises:
    var regex = CompiledRegex("a|ab")
    assert_true(regex.full_match("ab"))
    var copy = regex
    assert_true(copy.full_match("ab"))
    assert_false(copy.full_match("abc"))


def test_find_iter() raises:
    var words = List[String]()
    for m in find_iter("[a-z]+", "one, two three"):
        words.append(String(m.get_match_text()))
    assert_equal(words, ["one", "two", "three"])


def test_find_iter_is_findall() raises:
    for pattern in ["a*", "", ".*", "a", "^a", "b$", "\\b", "x", "a.*", ".*b"]:
        for text in ["", "a", "aab ab\nba", "ñab"]:
            var matches = find_all(pattern, text)
            var count = 0
            for m in find_iter(pattern, text):
                assert_equal(m.start_idx, matches[count].start_idx)
                assert_equal(m.end_idx, matches[count].end_idx)
                count += 1
            assert_equal(count, len(matches), pattern)


def test_find_iter_while_the_cache_changes() raises:
    var count = 0
    for m in find_iter("(\\w)\\w*", "one two three"):
        clear_regex_cache()
        for i in range(20):
            _ = find_all(String(m.get_match_text(), i), "x")
        count += 1
    assert_equal(count, 3)


def test_find_iter_of_a_compiled_regex() raises:
    var regex = CompiledRegex("\\d")
    var total = 0
    for m in regex.find_iter("1a2b3"):
        total += Int(m.get_match_text())
    assert_equal(total, 6)


def test_captures_iter() raises:
    var found = Dict[String, String]()
    for m in captures_iter("(?P<key>\\w+)=(\\w+)", "a=1, b=2"):
        found[String(m.group("key").value())] = String(m.group(2).value())
    assert_equal(len(found), 2)
    assert_equal(found["a"], "1")
    assert_equal(found["b"], "2")


def _upper(m: Captures) -> String:
    return m.get_match_text().upper()


def test_sub_with_a_function() raises:
    assert_equal(sub("[a-z]+", _upper, "one 2 two"), "ONE 2 TWO")
    assert_equal(sub("[a-z]+", _upper, "one 2 two", count=1), "ONE 2 two")
    assert_equal(sub("x", _upper, "abc"), "abc")
    assert_equal(CompiledRegex("b").sub(_upper, "abñb"), "aBñB")


def test_sub_with_a_closure() raises:
    var total = 0

    def double(m: Captures) raises {mut total} -> String:
        var number = Int(m.group(1).value())
        total += number
        return String(2 * number)

    assert_equal(sub("(\\d+)", double, "3 and 4"), "6 and 8")
    assert_equal(total, 7)


def test_sub_with_a_function_that_matches_nothing() raises:
    def mark(m: Captures) -> String:
        return "-"

    for pattern in ["b*", "", "\\b"]:
        assert_equal(sub(pattern, mark, "abc"), sub(pattern, "-", "abc"))


def test_sub_with_a_function_that_raises() raises:
    def fail(m: Captures) raises -> String:
        raise Error("not this one")

    with assert_raises(contains="not this one"):
        _ = sub("b", fail, "abc")


def test_sub_with_a_function_that_uses_regex() raises:
    def spaces(m: Captures) raises -> String:
        clear_regex_cache()
        return sub("(\\d)", "\\1 ", m.get_match_text())

    assert_equal(sub("\\d+", spaces, "12a34"), "1 2 a3 4 ")


def test_subn() raises:
    var cases: List[Tuple[String, String, String, Int, String, Int]] = [
        ("a", "b", "aca", 0, "bcb", 2),
        ("a", "b", "aca", 1, "bca", 1),
        ("x", "b", "aca", 0, "aca", 0),
        ("(\\w)", "\\1\\1", "ab", 0, "aabb", 2),
        ("(?P<n>\\w)", "\\g<n>.", "ab", 0, "a.b.", 2),
        ("(\\d{2})(\\d{2})", "\\2\\1", "1234", 0, "3412", 1),
        ("(\\d{2})(\\d{2})", "\\2\\1", "1234 5678", 0, "3412 7856", 2),
        ("(\\d{2})(\\d{2})", "\\2\\1", "12x4", 0, "12x4", 0),
    ]
    for case_ in cases:
        var result = subn(case_[0], case_[1], case_[2], case_[3])
        assert_equal(result[0], case_[4], case_[0])
        assert_equal(result[1], case_[5], case_[0])
    var result = subn("[a-z]", _upper, "a1b")
    assert_equal(result[0], "A1B")
    assert_equal(result[1], 2)


def test_escape() raises:
    # The same as in Python
    assert_equal(escape("a.b*c"), "a\\.b\\*c")
    assert_equal(escape("x-y #1&2~"), "x\\-y\\ \\#1\\&2\\~")
    assert_equal(escape("a_b/c:\"'%<>=!@,;`ñ"), "a_b/c:\"'%<>=!@,;`ñ")
    assert_equal(escape(""), "")
    var special = "()[]{}?*+-|^$\\.&~# \t\n\r\v\f"
    assert_equal(escape(special).byte_length(), 2 * special.byte_length())
    assert_true(full_match(escape(special), special))


def test_sub_of_the_whole_text_with_fixed_groups() raises:
    """It has its own path, which writes short and long results differently."""
    var pattern = "(\\d{3})(\\d{2})(\\d{2})(\\d{2})"
    var text = "612345678"
    assert_equal(sub(pattern, "\\1 \\2 \\3 \\4", text), "612 34 56 78")
    assert_equal(sub(pattern, "\\4\\1", text), "78612")
    assert_equal(sub(pattern, "\\g<0>", text), text)
    assert_equal(sub(pattern, "ñ\\2€", text), "ñ34€")
    assert_equal(
        sub(pattern, "+34 \\1 \\2 \\3 \\4 / \\g<0> / \\1", text),
        "+34 612 34 56 78 / 612345678 / 612",
    )
    assert_equal(sub(pattern, "\\1", "61234567x"), "61234567x")
    assert_equal(sub(pattern, "\\1", ""), "")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
