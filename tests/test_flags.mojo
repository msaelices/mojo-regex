from std.testing import (
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
    TestSuite,
)

from regex import (
    captures,
    captures_iter,
    Captures,
    comptime_regex,
    find_all,
    find_iter,
    Flags,
    full_match,
    match_first,
    search,
    split,
    sub,
    subn,
)
from regex.matcher import CompiledRegex, clear_regex_cache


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


def test_ignore_case_non_ascii() raises:
    assert_equal(_all("(?i)ñ", "ñÑn"), "ñ|Ñ|")
    assert_equal(_all("ñ", "ñÑ"), "ñ|")
    assert_equal(
        _all("(?i)CAÑÓN", "cañón Cañón CAÑÓN canon"), "cañón|Cañón|CAÑÓN|"
    )
    assert_equal(_all("(?i)é+x", "éÉéX"), "éÉéX|")
    assert_equal(_all("(?i)\\xd1", "ñ"), "ñ|")
    assert_equal(_all("(?i)[à-ý]+", "ÀÉÝ×"), "ÀÉÝ|")
    assert_equal(_all("(?i)[^ñ]", "ñÑn"), "n|")
    assert_equal(_all("(?i)[a-zñ]+", "AñoÑÉ"), "AñoÑ|")
    assert_equal(_all("(?i:ñ)ñ", "Ññ ÑÑ"), "Ññ|")
    assert_equal(_all("(?i)a(?-i:ñ)", "Añ AÑ"), "Añ|")
    # With pairs of different lengths, with three cases and without any
    assert_equal(_all("(?i)ⱥ", "Ⱥⱥ"), "Ⱥ|ⱥ|")
    assert_equal(_all("(?i)Σ", "Σσς"), "Σ|σ|ς|")
    assert_equal(_all("(?i)ς", "Σσς"), "Σ|σ|ς|")
    assert_equal(_all("(?i)€+", "€€"), "€€|")
    assert_equal(_all("(?i)[ж-и]+", "ЖЗИК"), "ЖЗИ|")
    # An ASCII letter only matches ASCII
    assert_equal(_all("(?i)[ks]", "K\u212A\u017Fs"), "K|s|")
    assert_equal(_all("(?i)\u212A", "kK\u212A"), "\u212A|")
    assert_equal(len(comptime_regex.find_all["(?i)ñ"]("ñÑ")), 2)
    assert_equal(len(find_all("ñ", "ñÑ", flags=.IGNORE_CASE)), 2)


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


def test_ascii() raises:
    var text = "año €5"
    assert_equal(_all("(?a)\\w+", text), "a|o|5|")
    assert_equal(_all("(?a)\\W+", text), "ñ| €|")
    assert_equal(_all("(?a)\\bo", text), "o|")
    assert_equal(_all("(?a)o\\b|a\\B", text), "o|")
    assert_equal(_all("(?a)[\\wñ]+", text), "año|5|")
    assert_equal(_all("(?a)[^\\W]+", text), "a|o|5|")
    assert_equal(len(find_all("\\w+", text, flags=.ASCII)), 3)
    assert_equal(len(comptime_regex.find_all["\\w+", .ASCII](text)), 3)
    assert_equal(len(comptime_regex.find_all["\\w+"](text)), 2)
    # For a part of the pattern
    assert_equal(_all("(?a:\\w)\\w", "ña añ"), "añ|")
    assert_equal(_all("(?a:\\b)o\\b", "ño"), "o|")
    assert_equal(_all("\\bo(?a:\\b)", "ño oñ"), "o|")
    with assert_raises(contains="Unsupported flags"):
        _ = find_all("(?-a:b)", text)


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


def _brackets(m: Captures) raises -> String:
    return String("[", m.get_match_text(), "]")


def test_flags_argument() raises:
    assert_equal(search("b", "aB", flags=.IGNORE_CASE).value().start_idx, 1)
    assert_true(full_match("ab", "aB", flags=.IGNORE_CASE))
    assert_true(match_first("a", "AB", flags=.IGNORE_CASE))
    assert_true(captures("(b)", "aB", flags=.IGNORE_CASE))
    assert_equal(len(find_all("^a$", "a\nb\na", flags=.MULTILINE)), 2)
    assert_equal(len(find_all("a.", "a\n", flags=.DOT_ALL)), 1)
    assert_equal(len(split("x", "aXbxc", flags=.IGNORE_CASE)), 3)
    assert_equal(sub("a", "-", "aA", flags=.IGNORE_CASE), "--")
    assert_equal(sub("a", "-", "aAa", 2, .IGNORE_CASE), "--a")
    assert_equal(sub("a", _brackets, "bA", flags=.IGNORE_CASE), "b[A]")
    assert_equal(subn("a", "-", "aA", flags=.IGNORE_CASE)[1], 2)
    assert_equal(subn("a", _brackets, "aA", flags=.IGNORE_CASE)[1], 2)
    var count = 0
    for _ in find_iter("a", "aA", flags=.IGNORE_CASE):
        count += 1
    for _ in captures_iter("(a)", "aA", flags=.IGNORE_CASE):
        count += 1
    assert_equal(count, 4)
    # `.*` has its own path, for each line
    assert_equal(len(find_all(".*", "a\nb")), 4)
    assert_equal(find_all(".*", "a\nb", flags=.DOT_ALL)[0].end_idx, 3)
    assert_equal(len(CompiledRegex("a", .IGNORE_CASE).match_all("aA")), 2)


def test_flags_together() raises:
    var both = Flags.IGNORE_CASE | Flags.MULTILINE
    assert_equal(len(find_all("^a", "a\nA\nb", flags=both)), 2)
    # With the ones in the pattern, which can turn them off for a part
    assert_equal(len(find_all("(?m)^a", "a\nA", flags=.IGNORE_CASE)), 2)
    assert_equal(len(find_all("(?-i:a)b", "aB AB", flags=.IGNORE_CASE)), 1)


def test_cache_tells_flags_apart() raises:
    clear_regex_cache()
    for _ in range(2):
        assert_equal(len(find_all("a", "aA")), 1)
        assert_equal(len(find_all("a", "aA", flags=.IGNORE_CASE)), 2)
        assert_equal(sub("a", "-", "aA"), "-A")
        assert_equal(sub("a", "-", "aA", flags=.IGNORE_CASE), "--")


def test_compile_time_flags() raises:
    assert_true(comptime_regex.search["hello", .IGNORE_CASE]("HeLLo"))
    assert_false(comptime_regex.search["hello"]("HeLLo"))
    assert_true(comptime_regex.match_first["a.b", .DOT_ALL]("a\nb"))
    # The runtime engine runs this one
    assert_equal(len(comptime_regex.find_all["^a", .MULTILINE]("a\na")), 2)
    assert_equal(len(comptime_regex.find_all["^a"]("a\na")), 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
