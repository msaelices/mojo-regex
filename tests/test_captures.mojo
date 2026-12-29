from std.testing import (
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
    TestSuite,
)

from regex import captures, sub
from regex.matcher import CompiledRegex


def test_groups_by_number() raises:
    var found = captures("(\\d{3})-(\\d{4})", "call 555-1234 now")
    guard case .some(m) = found else:
        raise Error("no match")
    assert_equal(m.get_match_text(), "555-1234")
    assert_equal(m.group().value(), "555-1234")
    assert_equal(m.group(1).value(), "555")
    assert_equal(m.group(2).value(), "1234")
    assert_equal(m.start(), 5)
    assert_equal(m.end(), 13)
    assert_equal(m.start(2), 9)
    assert_equal(m.end(2), 13)
    assert_equal(len(m.groups()), 2)
    assert_equal(m.groups()[0].value(), "555")


def test_groups_by_name() raises:
    var found = captures(
        "(?P<year>\\d{4})-(?<month>\\d\\d)-(\\d\\d)", "2026-12-29"
    )
    guard case .some(m) = found else:
        raise Error("no match")
    assert_equal(m.group("year").value(), "2026")
    assert_equal(m.group("month").value(), "12")
    assert_equal(m.group(3).value(), "29")
    assert_equal(m.start("month"), 5)
    assert_equal(m.end("month"), 7)
    var names = m.group_dict()
    assert_equal(len(names), 2)
    assert_equal(names["year"].value(), "2026")


def test_group_out_of_the_match() raises:
    guard case .some(m) = captures("(a)|(?P<b>b)", "a") else:
        raise Error("no match")
    assert_false(m.group(2))
    assert_false(m.group("b"))
    assert_false(m.group_dict()["b"])
    assert_equal(m.start("b"), -1)
    assert_equal(m.end(2), -1)


def test_group_that_cannot_match() raises:
    guard case .some(m) = captures("a(?P<never>b){0}", "a") else:
        raise Error("no match")
    assert_false(m.group("never"))


def test_missing_groups_raise() raises:
    guard case .some(m) = captures("(a)(?P<n>b)", "ab") else:
        raise Error("no match")
    for number in [-1, 3]:
        with assert_raises(contains="No such group"):
            _ = m.group(number)
    for name in ["x", ""]:
        with assert_raises(contains="No such group"):
            _ = m.group(name)


def test_patterns_without_groups() raises:
    for pattern in ["b+", ".*", "[a-z]+", "bb"]:
        guard case .some(m) = captures(pattern, "bb") else:
            raise Error("no match")
        assert_equal(m.group(0).value(), "bb", pattern)
        assert_equal(len(m.groups()), 0, pattern)


def test_no_match() raises:
    assert_false(captures("(a)", "b"))


def test_compiled_from_a_position() raises:
    var regex = CompiledRegex("(\\w)(\\d)")
    guard case .some(m) = regex.captures("a1 b2", 2) else:
        raise Error("no match")
    assert_equal(m.group(1).value(), "b")
    assert_equal(m.start(2), 4)


def test_outlives_the_cached_pattern() raises:
    """The captures own what they need of the pattern."""
    var regex = CompiledRegex("(?P<n>a)")
    var found = regex.captures("a")
    regex = CompiledRegex("b")
    assert_equal(found.value().group("n").value(), "a")
    assert_true(regex.captures("b"))


def test_group_splits_a_character() raises:
    guard case .some(m) = captures("([^a])", "é") else:
        raise Error("no match")
    assert_equal(m.group(1).value().byte_length(), 1)


def test_sub_with_named_references() raises:
    assert_equal(
        sub("(?P<a>\\w)=(?P<b>\\w)", "\\g<b>=\\g<a>", "x=1 y=2"), "1=x 2=y"
    )
    assert_equal(sub("(?P<a>\\w)", "\\g<a>\\g<a>", "ab"), "aabb")


def test_sub_with_numbered_references() raises:
    assert_equal(sub("(a)(b)", "\\g<2>0\\g<1>", "ab"), "b0a")
    assert_equal(sub("(a)(b)", "[\\g<0>]", "ab"), "[ab]")
    # Fixed-width groups have their own path
    assert_equal(sub("(\\d{2})(\\d{2})", "\\g<0>:\\g<2>", "1234"), "1234:34")
    assert_equal(sub("(\\d{2})-(\\d{2})", "\\g<0>:\\2", "x12-34"), "x12-34:34")
    var many = "(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)"
    assert_equal(sub(many, "\\g<11>\\g<10>", "abcdefghijk"), "kj")


def test_sub_with_bad_references_raises() raises:
    for repl in ["\\2", "\\g<2>", "\\g<x>", "\\g<1", "\\g<>", "\\g<-1>"]:
        with assert_raises():
            _ = sub("(\\w+)", repl, "ab")
        with assert_raises():
            _ = sub("(\\d{2})", repl, "ab")
    # The same replacement is valid again with another pattern
    assert_equal(sub("(a)(b)", "\\2", "ab"), "b")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
