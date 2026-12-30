"""`\\w` and `\\b` know all the letters."""

from std.testing import assert_equal, assert_false, assert_true, TestSuite

from regex import captures, find_all, find_iter, full_match, search, split, sub
from regex.matcher import CompiledRegex
from regex.words import is_word_codepoint


def _all(pattern: String, text: String) raises -> String:
    """Join the matches with a `|` after each."""
    var out = String()
    for m in find_iter(pattern, text):
        out.write(m.get_match_text(), "|")
    # The two ways to search have to agree
    assert_equal(len(find_all(pattern, text)), out.count("|"), pattern)
    return out^


def test_table() raises:
    """The numbers are those of Python 3.14, which has Unicode 16."""
    var count = 0
    var total = 0
    for c in range(0x110000):
        if is_word_codepoint(c):
            count += 1
            total += c
    assert_equal(count, 142940)
    assert_equal(total, 15351581248)


def test_words() raises:
    var text = "El niño comió 25 piñas, ¿sí? 中文 Привет €"
    assert_equal(_all("\\w+", text), "El|niño|comió|25|piñas|sí|中文|Привет|")
    assert_equal(_all("\\w{5}", text), "comió|piñas|Приве|")
    assert_equal(_all("\\w+?", "ñ€a"), "ñ|a|")
    assert_equal(_all("ñ\\w*", text), "ño|ñas|")
    assert_equal(_all("\\w+$", "a ño"), "ño|")
    assert_equal(_all("^\\w+", "ño a"), "ño|")
    # Marks are not letters, as in Python
    assert_equal(_all("\\w+", "e\u0301a"), "e|a|")


def test_not_words() raises:
    assert_equal(_all("\\W", "a ñ€¿"), " |€|¿|")
    assert_equal(_all("\\W+", "ña €¿b"), " €¿|")
    assert_equal(len(split("\\W+", "ño, sí; é")), 3)


def test_classes() raises:
    assert_equal(_all("[\\w.]+", "año.b €"), "año.b|")
    assert_equal(_all("[\\wñ]+", "año é"), "año|é|")
    assert_equal(_all("[\\w€]+", "año€ ¿"), "año€|")
    assert_equal(_all("[^\\w ]", "a ñ€-"), "€|-|")
    assert_equal(_all("[^\\w€]", "ñ€¿"), "¿|")
    assert_equal(_all("[^\\W\\d_]+", "año_25é"), "año|é|")
    assert_equal(_all("[\\Wñ]", "aéñ€"), "ñ|€|")
    assert_equal(_all("[\\w\\W]+", "ñ€ a"), "ñ€ a|")
    assert_equal(_all("[^\\w\\W]", "ñ€ a"), "")
    assert_equal(_all("[\\W\\d]+", "ñ1€a"), "1€|")


def test_boundaries() raises:
    assert_equal(sub("\\b", "|", "ñu año€"), "|ñu| |año|€")
    assert_equal(_all("\\bn\\w+", "año niño"), "niño|")
    assert_equal(_all("\\bo", "ño o"), "o|")
    assert_equal(_all("a\\b", "añ a€ a"), "a|a|")
    assert_equal(_all("\\Bo", "ño €o o"), "o|")
    assert_equal(_all(".\\b", "ñ€"), "ñ|")
    assert_equal(_all("[^x]+\\b", "€ñ€"), "€ñ|")
    assert_equal(_all("\\b[a-z]+\\b", "año sol más mar"), "sol|mar|")


def test_ascii_then_letters() raises:
    """Runs start with SIMD, and go on if there are other letters."""
    var run = "a" * 100
    var texts: List[String] = [
        String(run, "ñ", run),
        String("ñ", run),
        String(run, "ñ"),
        String(run, run),
    ]
    var regex = CompiledRegex("\\w+")
    for text in texts:
        var befores: List[String] = ["", "  ", " €" * 50]
        for before in befores:
            var whole = String(before, text, "€", text)
            var start = before.byte_length()
            var end = start + text.byte_length()
            assert_equal(regex.match_next(whole).value().start_idx, start)
            assert_equal(regex.match_next(whole).value().end_idx, end)
            assert_equal(regex.match_first(whole, start).value().end_idx, end)
            assert_true(regex.is_match(whole, start))
            assert_equal(len(regex.match_all(whole)), 2)
        assert_true(full_match("\\w+", text))
        assert_false(full_match("\\w+", String(text, "€")))
    assert_false(search("\\w+", "€ ¿" * 40))


def test_word_before_a_literal() raises:
    var filler = "lorem ipsum €" * 10
    assert_equal(
        _all("\\w+@\\w+\\.com", String(filler, " peña@año.com ", filler)),
        "peña@año.com|",
    )
    assert_equal(_all("\\w+@", "€ñ@ a€@ @ añb@"), "ñ@|añb@|")
    assert_equal(_all("[\\w.-]+@", "€ñ.a-é@"), "ñ.a-é@|")
    assert_equal(_all("\\w.@", "ñ€@ €a@"), "ñ€@|")


def test_long_runs() raises:
    assert_equal(_all("\\w{6,8}", "año españoles niñ"), "españole|")
    assert_equal(_all("\\w{5}-", "ñandú- ñan-"), "ñandú-|")


def test_captures() raises:
    guard case .some(m) = captures("(\\w+) (\\W)(\\w)", "¿año €ño") else:
        raise Error("no match")
    assert_equal(m.group(1).value(), "año")
    assert_equal(m.group(2).value(), "€")
    assert_equal(m.group(3).value(), "ñ")
    assert_equal(sub("(\\w)(\\w*)", "\\2\\1", "ñu 中b"), "uñ b中")
    assert_equal(sub("(\\w+?)\\B(\\w)", "<\\1,\\2>", "中文ñ"), "<中,文>ñ")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
