"""Matches never split a UTF-8 character."""

from std.testing import (
    assert_equal,
    assert_false,
    assert_raises,
    TestSuite,
)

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
    assert_equal(_all("\\W", "a €"), " |€|")
    assert_equal(_all("\\D{2}", "ñ€1"), "ñ€|")
    assert_equal(_all("\\S", "ñ €"), "ñ|€|")
    assert_equal(_all("[^a]+b", "ñ€b"), "ñ€b|")


def test_non_ascii_classes() raises:
    assert_equal(_all("[áé]", "aáeé€"), "á|é|")
    assert_equal(_all("[^áé]", "aáeé€"), "a|e|€|")
    assert_equal(_all("[a-zñ]+", "año €b"), "año|b|")
    assert_equal(_all("[^ñ]+", "añ€b"), "a|€b|")
    assert_equal(_all("[áéí]{2}", "áéíáé"), "áé|íá|")
    assert_equal(_all("[€]", "€¬"), "€|")
    assert_equal(_all("[ñ-]+", "-ñ--"), "-ñ--|")
    assert_equal(_all("[\\Wñ]", "añ€"), "ñ|€|")
    assert_equal(_all("[^\\Wñ]", "añ€é"), "a|é|")


def test_non_ascii_ranges() raises:
    assert_equal(_all("[а-я]+", "Привет мир"), "ривет|мир|")
    assert_equal(_all("[一-龥]+", "ab漢字c"), "漢字|")
    assert_equal(_all("[a-é]+", "Zazéñ"), "azé|")
    assert_equal(_all("[😀-😂]", "😀😁😂😃"), "😀|😁|😂|")
    # The ends of each length in UTF-8, and next to the surrogates
    var text = "\x7f\u0080\u07ff\u0800\ud7ff\ue000\uffff\U00010000\U0010ffff"
    assert_equal(len(find_all("[\\x80-\\U0010ffff]", text)), 8)
    assert_equal(len(find_all("[\\u07ff-\\u0800]", text)), 2)
    assert_equal(len(find_all("[\\ud7ff-\\ue000]", text)), 2)
    assert_equal(len(find_all("[\\uffff-\\U00010000]", text)), 2)
    assert_equal(len(find_all("[^\\ue000-\\U0010ffff]", text)), 5)
    assert_equal(len(find_all("[^\\0-\\U0010ffff]", text)), 0)
    with assert_raises(contains="Bad character range"):
        _ = find_all("[é-a]", "")


def test_escapes_of_characters() raises:
    assert_equal(_all("\\xe9", "eé"), "é|")
    assert_equal(_all("\\351+", "eéé"), "éé|")
    assert_equal(_all("[\\xe0-\\xff]", "eéñ"), "é|ñ|")
    assert_equal(_all("[\\u00f1\\351]", "eéñ"), "é|ñ|")
    with assert_raises(contains="Octal escape"):
        _ = find_all("\\777", "")


def test_run_of_a_class_before_a_literal() raises:
    assert_equal(_all("[a-zñ]+@", "año@ ò€ñ@ @"), "año@|ñ@|")
    assert_equal(_all("[ñ]{1,3}@", "ññññ@"), "ñññ@|")


def test_empty_matches() raises:
    assert_equal(sub("", "-", "ñ€"), "-ñ-€-")
    assert_equal(sub("b*", "-", "ñb€"), "-ñ--€-")
    assert_equal(sub("(b*)", "<\\1>", "ñb€"), "<>ñ<b><>€<>")
    assert_equal(sub("\\B", "-", "€€"), "-€-€-")
    assert_equal(len(split("", "ñ€")), 4)


def test_loops_leave_whole_characters() raises:
    for pattern in ["([^a]+)([^a]+)", "(.+)(.+)", "(.*)(.)", "(.+)(.)"]:
        guard case .some(m) = captures(pattern, "ñ€") else:
            raise Error("no match")
        assert_equal(m.group(1).value(), "ñ", pattern)
        assert_equal(m.group(2).value(), "€", pattern)
    # `\B` is not true inside a character
    assert_equal(_all("[^b]+\\B", "ññ€b"), "ñ|")
    assert_equal(_all("(?a)[^b]+\\B", "ñ€b"), "ñ|")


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
    assert_equal(len(comptime_regex.find_all["[á-ú]+"]("ñ€éí")), 2)
    assert_equal(
        comptime_regex.search["a.c"]("xa€c").value().get_match_text(), "a€c"
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
