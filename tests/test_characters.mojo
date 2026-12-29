"""Matches never split a UTF-8 character."""

from std.testing import assert_equal, assert_false, TestSuite

from regex import (
    captures,
    comptime_regex,
    find_all,
    find_iter,
    full_match,
    search,
    split,
    sub,
)


def _all(pattern: String, text: String) raises -> String:
    """Join the matches with a `|` after each."""
    var out = String()
    for m in find_iter(pattern, text):
        out.write(m.get_match_text(), "|")
    # The two ways to search have to agree
    assert_equal(len(find_all(pattern, text)), out.count("|"), pattern)
    return out^


def test_wildcard() raises:
    assert_equal(_all(".", "añ€😀"), "a|ñ|€|😀|")
    assert_equal(_all(".{2}", "ñ€😀ab"), "ñ€|😀a|")
    assert_equal(_all("a.c", "añc a€c a😀c abc"), "añc|a€c|a😀c|abc|")
    assert_equal(_all("a.?c", "ac añc"), "ac|añc|")
    assert_equal(_all("(?s).", "ñ\n"), "ñ|\n|")
    assert_equal(_all(".+?", "ñ€"), "ñ|€|")
    assert_equal(_all(".*", "ñ€"), "ñ€||")


def test_negated_classes() raises:
    assert_equal(_all("[^a]", "añ€"), "ñ|€|")
    assert_equal(_all("\\W", "a ñ"), " |ñ|")
    assert_equal(_all("\\D{2}", "ñ€1"), "ñ€|")
    assert_equal(_all("\\S", "ñ €"), "ñ|€|")
    assert_equal(_all("[^a]+b", "ñ€b"), "ñ€b|")


def test_empty_matches() raises:
    assert_equal(sub("", "-", "ñ€"), "-ñ-€-")
    assert_equal(sub("b*", "-", "ñb€"), "-ñ--€-")
    assert_equal(sub("(b*)", "<\\1>", "ñb€"), "<>ñ<b><>€<>")
    assert_equal(sub("\\B", "-", "ñ€"), "-ñ-€-")
    assert_equal(len(split("", "ñ€")), 4)


def test_loops_leave_whole_characters() raises:
    for pattern in ["([^a]+)([^a]+)", "(.+)(.+)", "(.*)(.)", "(.+)(.)"]:
        guard case .some(m) = captures(pattern, "ñ€") else:
            raise Error("no match")
        assert_equal(m.group(1).value(), "ñ", pattern)
        assert_equal(m.group(2).value(), "€", pattern)
    # `\B` is true inside a character
    assert_equal(_all("[^b]+\\B", "ñ€b"), "ñ|")


def test_required_byte_after_a_character() raises:
    """The search for the literal knows how long a character can be."""
    assert_equal(_all("[0-9].@", "1€@ 2a@ 3😀@"), "1€@|2a@|3😀@|")
    assert_equal(_all("[0-9][^x]{2}@", "1€😀@"), "1€😀@|")
    # Far from the start of the text, and with more characters than it needs
    assert_equal(_all("[0-9].@", "abcdefghij 1€@ ñ€😀2ñ@"), "1€@|2ñ@|")
    assert_equal(_all("[0-9].?@", "€€€€€1@ 1€€@"), "1@|")


def test_full_match() raises:
    assert_equal(full_match(".", "😀").value().end_idx, 4)
    assert_false(full_match(".", "ñ€"))
    assert_equal(search(".$", "a€").value().start_idx, 1)


def test_compile_time() raises:
    assert_equal(len(comptime_regex.find_all["."]("ñ€a")), 3)
    assert_equal(len(comptime_regex.find_all["[^a]"]("ñ€a")), 2)
    assert_equal(len(comptime_regex.find_all["b*"]("ñ€")), 3)
    assert_equal(
        comptime_regex.search["a.c"]("xa€c").value().get_match_text(), "a€c"
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
