"""Patterns and texts that could take too much time or memory."""

from std.testing import assert_equal, assert_false, assert_true, TestSuite
from std.testing import assert_raises
from std.time import perf_counter_ns

from regex import captures, find_all, find_iter, full_match, search, sub
from regex.matcher import CompiledRegex


def test_searches_are_linear() raises:
    """Each of these takes minutes if every start reads the rest of the text."""
    var text = "a" * 300_000
    var start = perf_counter_ns()
    for pattern in ["a+b", "(a+)+$b", "(a|aa)+b", "(.*a){12}b", "a{5,}b"]:
        assert_false(search(pattern, text), pattern)
        assert_equal(len(find_all(pattern, text)), 0, pattern)
        assert_false(captures(pattern, text), pattern)
    assert_equal(sub("(a+)b", "\\1", text), text)
    assert_true(perf_counter_ns() - start < 60_000_000_000)


def test_slow_searches_find_matches() raises:
    """The matches after the text that makes the search change its method."""
    var many = "a" * 20_000
    var text = String(many, "\n", "aab ñ aaab\n", many, "\nab")
    for pattern in [
        "a+b",
        "\\ba+b\\b",
        "(?m)^a+b",
        "a+?b",
        "[añ]+b",
        "a{1,9}b",
    ]:
        var found = List[String]()
        for m in find_all(pattern, text):
            found.append(String(m.get_match_text()))
        var wanted: List[String] = ["aab", "aaab", "ab"]
        if pattern == "(?m)^a+b":
            wanted = ["aab", "ab"]
        assert_equal(found, wanted, pattern)
        var count = 0
        for m in find_iter(pattern, text):
            assert_equal(String(m.get_match_text()), wanted[count], pattern)
            count += 1
        assert_equal(count, len(wanted), pattern)
    # With a required byte
    var ats = String("a" * 20_000, "@" * 20_000, "\na@b!")
    assert_equal(len(find_all("[a-z]+@[^!\n]+!", ats)), 1)
    assert_equal(len(find_all("[a-z]{1,3}@[^!\n]+!", ats)), 1)


def test_linear_search_is_the_same() raises:
    var text = "foo ñandú_1 bar\nabab 12-34 ñ"
    for pattern in [
        "\\w+",
        "\\b\\w",
        "\\B",
        "a|ab",
        "(ab)*",
        "$",
        "(?m)$",
        "(?m)^\\w+$",
        "\\d+-\\d+|ñ",
        "[^a-z]+?",
        "\\W",
        "o*",
    ]:
        var regex = CompiledRegex(pattern)
        ref lazy_dfa = regex.matcher.lazy_dfa_matcher._lazy_dfa_ptr[]
        for start in [0, 3, 4, 6, 11, 18, 29]:
            var wanted = lazy_dfa.match_next(text, start)
            var found = lazy_dfa.match_next_linear(text, start)
            assert_equal(Bool(found), Bool(wanted), pattern)
            if found:
                assert_equal(
                    found.value().start_idx, wanted.value().start_idx, pattern
                )
                assert_equal(
                    found.value().end_idx, wanted.value().end_idx, pattern
                )
        _ = regex^  # `lazy_dfa` does not keep it alive


def test_too_big_patterns() raises:
    """They are an error, and do not take all the memory."""
    for pattern in [
        "a{99999999999999999999}",
        "a{0,99999999999999999999}",
        "(((a{1000}){1000}){1000}){1000}",
        "((a?){2000}){2000}",
        "(a{2000}){0,2000}",
    ]:
        with assert_raises(contains="Pattern too big"):
            _ = CompiledRegex(pattern)
    assert_true(full_match("((a{100}){10}){10}", "a" * 10_000))
    assert_true(full_match("(){1000000}", ""))


def test_nested_groups() raises:
    assert_true(full_match(String("(" * 1000, "a", ")" * 1000), "a"))
    with assert_raises(contains="Too many nested groups"):
        _ = search(String("(" * 100_000, "a", ")" * 100_000), "a")


def test_many_alternatives() raises:
    """A long list of words does not overflow the call stack."""
    var words = String()
    for i in range(20_000):
        words.write("w", i, "|")
    words += "end"
    var regex = CompiledRegex(words)
    assert_true(regex.full_match("w19999"))
    assert_true(regex.full_match("end"))
    assert_false(regex.full_match("w20000"))
    # The first one that matches has priority
    var found = regex.match_next("w12")
    assert_equal(String(found.value().get_match_text()), "w1")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
